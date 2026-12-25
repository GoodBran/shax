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
archive="$work/Shax.xcarchive"
app="$archive/Products/Applications/Shax.app"
contents="$app/Contents"
mkdir -p "$contents/"{MacOS,Helpers,Resources} "$work/icons"
mkdir -p "$contents/Library/LaunchDaemons"
cp Packaging/network-helper.plist "$contents/Library/LaunchDaemons/com.goodbran.shax.guard.plist"
plutil -lint "$contents/Library/LaunchDaemons/com.goodbran.shax.guard.plist"
swift build --configuration release --arch arm64 --scratch-path "$build" \
    -Xswiftc -DSHAX_DISTRIBUTION -Xswiftc -file-prefix-map -Xswiftc "$PWD=." \
    -Xswiftc -gnone -Xlinker -dead_strip
xcrun actool Packaging/Shax.icon --compile "$work/icons" --app-icon Shax \
    --output-partial-info-plist "$work/icons/IconInfo.plist" --platform macosx \
    --minimum-deployment-target 26.0 --target-device mac --output-format human-readable-text --warnings --errors
cp "$work/icons/"{Shax.icns,Assets.car} Sources/Shax/Artwork/Globe.png \
    Packaging/THIRD-PARTY.txt "$base/vendor/Mihomo-LICENSE.txt" "$contents/Resources/"
cp Packaging/Info.plist "$contents/"
cp "$build/release/Shax" "$contents/MacOS/"
cp "$build/release/ShaxGuard" "$contents/Helpers/"
cp "$base/vendor/mihomo" "$contents/Helpers/"
strip -S -x "$contents/MacOS/Shax" "$contents/Helpers/ShaxGuard"
for binary in "$contents/MacOS/Shax" "$contents/Helpers/"*; do
    if LC_ALL=C grep -aqF "$HOME/" "$binary"; then
        echo "Found a local home path in $(basename "$binary")." >&2
        exit 1
    fi
done
python3 - "$archive" <<'PY'
import datetime, os, plistlib, sys
from pathlib import Path
root = Path(sys.argv[1])
path = root / 'Products/Applications/Shax.app/Contents/Info.plist'
app = plistlib.loads(path.read_bytes())
app.update(CFBundleIdentifier="com.goodbran.shax",
           CFBundleSupportedPlatforms=["MacOSX"], DTPlatformName="macosx",
           NSPrincipalClass="NSApplication")
notice = path.parent / "Resources/THIRD-PARTY.txt"
notice.write_text(notice.read_text().replace("@SHAX_VERSION@", app["CFBundleShortVersionString"]))
path.write_bytes(plistlib.dumps(app))
properties = dict(ApplicationPath="Applications/Shax.app", Architectures=["arm64"],
                  Team=os.environ["DEVELOPMENT_TEAM"], SigningIdentity=os.environ["SIGNING_IDENTITY"])
for key in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion"):
    properties[key] = app[key]
meta = dict(ApplicationProperties=properties, ArchiveVersion=2, CreationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
            Name="Shax", SchemeName="Shax")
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
codesign --verify --strict --deep "$app"
codesign -dv "$app" 2>&1 | grep -Fx "TeamIdentifier=$DEVELOPMENT_TEAM" > /dev/null
echo "$archive" > "$base/current-archive"
echo "Archive ready in $archive"
