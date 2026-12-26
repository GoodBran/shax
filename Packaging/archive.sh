#!/bin/bash
# Assemble a Developer ID candidate independently from the local-use dist app.
set -euo pipefail
cd "$(dirname "$0")/.."
: "$DEVELOPMENT_TEAM" "$SIGNING_IDENTITY"
[[ "$DEVELOPMENT_TEAM" =~ ^[A-Z0-9]{10}$ && -n "$SIGNING_IDENTITY" && "$SIGNING_IDENTITY" != "-" ]]
Packaging/engine.sh
base="$PWD/.build/distribution"
build="$base/swift"
work=$(mktemp -d "$base/archive.XXXXXX")
archive="$work/Span.xcarchive"
app="$archive/Products/Applications/Span.app"
contents="$app/Contents"
mkdir -p "$contents/"{MacOS,Helpers,Resources}
mkdir -p "$contents/Library/LaunchDaemons"
cp Packaging/network-helper.plist "$contents/Library/LaunchDaemons/com.goodbran.shax.guard.plist"
plutil -lint "$contents/Library/LaunchDaemons/com.goodbran.shax.guard.plist"
# Keep the two SwiftPM trees independent. Merge every executable before signing.
for arch in arm64 x86_64; do
    swift build --configuration release --arch "$arch" --scratch-path "$build-$arch" \
        -Xswiftc -DSHAX_DISTRIBUTION -Xswiftc -file-prefix-map -Xswiftc "$PWD=." \
        -Xswiftc -gnone -Xlinker -dead_strip
done
for binary in MacOS/Span Helpers/ShaxGuard; do
    lipo -create "$build-arm64/release/${binary##*/}" "$build-x86_64/release/${binary##*/}" -output "$contents/$binary"
done
cp -R Sources/Shax/Artwork/{Span.icns,Assets.car,World.geojson,Coasts.geojson,Flags} Packaging/THIRD-PARTY.txt "$base/vendor/Mihomo-LICENSE.txt" "$contents/Resources/"
cp Packaging/Info.plist "$contents/"
cp "$base/vendor/mihomo" "$contents/Helpers/"
strip -S -x "$contents/MacOS/Span" "$contents/Helpers/ShaxGuard"
for binary in "$contents/MacOS/Span" "$contents/Helpers/"*; do
    lipo "$binary" -verify_arch arm64 x86_64
    if LC_ALL=C grep -aqF "$HOME/" "$binary"; then
        echo "Found a local home path in $(basename "$binary")." >&2
        exit 1
    fi
done
python3 - "$archive" <<'PY'
import datetime, os, plistlib, sys
from pathlib import Path
root = Path(sys.argv[1])
path = root / 'Products/Applications/Span.app/Contents/Info.plist'
app = plistlib.loads(path.read_bytes())
app.update(CFBundleIdentifier="com.goodbran.shax",
           CFBundleSupportedPlatforms=["MacOSX"], DTPlatformName="macosx",
           NSPrincipalClass="NSApplication")
notice = path.parent / "Resources/THIRD-PARTY.txt"
notice.write_text(notice.read_text().replace("@SHAX_VERSION@", app["CFBundleShortVersionString"]))
path.write_bytes(plistlib.dumps(app))
properties = dict(ApplicationPath="Applications/Span.app", Architectures=["arm64", "x86_64"],
                  Team=os.environ["DEVELOPMENT_TEAM"], SigningIdentity=os.environ["SIGNING_IDENTITY"])
for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"):
    properties[key] = app[key]
meta = dict(ApplicationProperties=properties, ArchiveVersion=2, CreationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
            Name="Span", SchemeName="Span")
(root / "Info.plist").write_bytes(plistlib.dumps(meta))
PY
xattr -cr "$app"
sign() {
    local stamp="--timestamp=none"
    if [[ "$SIGNING_IDENTITY" == "Developer ID Application:"* ]]; then stamp="--timestamp"; fi
    codesign --force --sign "$SIGNING_IDENTITY" "$stamp" --options runtime --identifier "$1" "$2"
}
sign com.goodbran.shax.mihomo "$contents/Helpers/mihomo"
sign com.goodbran.shax.guard "$contents/Helpers/ShaxGuard"
sign com.goodbran.shax "$app"
codesign --verify --strict --deep --all-architectures "$app"
codesign -dv "$app" 2>&1 | grep -Fx "TeamIdentifier=$DEVELOPMENT_TEAM" > /dev/null
# The privileged helper limits the size of the staged engine, including its signatures.
[[ $(stat -f %z "$contents/Helpers/mihomo") -le 134217728 ]]
echo "$archive" > "$base/current-archive"
echo "Archive ready in $archive"
