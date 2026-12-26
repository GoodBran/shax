#!/bin/bash
# Produce public download assets only after Apple notarization and local validation.
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD/.build/distribution"
archive=$(cat "$base/current-archive")
team=$(plutil -extract ApplicationProperties.Team raw "$archive/Info.plist")
[[ "$team" =~ ^[A-Z0-9]{10}$ ]]
stage=$(mktemp -d "$base/notarized.XXXXXX")
xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$stage"
app="$stage/Span.app"
xcrun stapler validate "$app" || xcrun stapler staple "$app"
xcrun stapler validate "$app"
codesign --verify --all-architectures --strict --deep "$app"
spctl --assess --type execute --verbose=2 "$app"
check_signature() {
    local req="anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\" and identifier \"$1\""
    codesign --verify --all-architectures --strict -R="$req and !(entitlement[\"com.apple.security.get-task-allow\"] exists)" "$2"
    codesign -dv "$2" 2>&1 | grep 'flags=.*runtime' >/dev/null
}
for executable in MacOS/Span Helpers/ShaxGuard Helpers/mihomo; do
    lipo "$app/Contents/$executable" -verify_arch arm64 x86_64
done
[[ $(stat -f %z "$app/Contents/Helpers/mihomo") -le 134217728 ]]
check_signature com.goodbran.shax "$app"
check_signature com.goodbran.shax.guard "$app/Contents/Helpers/ShaxGuard"
check_signature com.goodbran.shax.mihomo "$app/Contents/Helpers/mihomo"
cmp Packaging/network-helper.plist "$app/Contents/Library/LaunchDaemons/com.goodbran.shax.guard.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
grep -Fx "https://github.com/GoodBran/span/releases/tag/v$version" "$app/Contents/Resources/THIRD-PARTY.txt" > /dev/null
folder="$PWD/dist/release-$version"
mkdir -p "$folder"
zip="Span-$version-macOS-universal.zip"
# The ticket is Contents/CodeResources. Drop local filesystem provenance.
ditto -c -k --keepParent --norsrc --noextattr "$app" "$folder/$zip"
mkdir -p "$stage/verification"
ditto -x -k "$folder/$zip" "$stage/verification"
unpacked="$stage/verification/Span.app"
codesign --verify --all-architectures --strict --deep "$unpacked"
xcrun stapler validate "$unpacked"
spctl --assess --type execute --verbose=2 "$unpacked"
python3 Packaging/source-archive.py "$base/vendor/mihomo-source.tar.gz" "$folder/mihomo-source.tar.gz"
cp "$base/vendor/Mihomo-LICENSE.txt" "$folder/"
(
  cd "$folder"
  shasum -a 256 "$zip" mihomo-source.tar.gz Mihomo-LICENSE.txt > SHA256SUMS
  shasum -a 256 -c SHA256SUMS
)
echo "Verified release assets are in $folder"
