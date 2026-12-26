#!/bin/sh
# Run swift build -c release (or swift build for debug) first.
set -eu
cd "$(dirname "$0")/.."
build="release"
case "$*" in
  ""|release) app="dist/Span.app" ;;
  debug) app=".build/Span Export.app"; build="debug" ;;
  demo) app="dist/Span Demo.app"; build="debug" ;;
  *) echo "Expected release, debug or demo" >&2; exit 1 ;;
esac
contents="$app/Contents"
identity=-
if [ "$build" = release ]; then
  identity="${SHAX_LOCAL_SIGNING_IDENTITY:--}"
fi
mkdir -p "$contents/MacOS" "$contents/Helpers" "$contents/Resources"
cp ".build/$build/Span" "$contents/MacOS/Span.new"
mv "$contents/MacOS/Span.new" "$contents/MacOS/Span"
cp Packaging/Info.plist "$contents/"
if [ "$*" = demo ]; then
  plutil -replace CFBundleIdentifier -string local.shax.demo "$contents/Info.plist"
  plutil -replace CFBundleName -string "Span Demo" "$contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "Span Demo" "$contents/Info.plist"
else
  cp ".build/$build/ShaxGuard" "$contents/Helpers/ShaxGuard.new"
  codesign --force --sign "$identity" --options runtime --timestamp=none --identifier local.shax.guard "$contents/Helpers/ShaxGuard.new"
  mv "$contents/Helpers/ShaxGuard.new" "$contents/Helpers/ShaxGuard"
  if [ "$build" = release ]; then
    mkdir -p "$contents/Library/LaunchDaemons"
    plist="$contents/Library/LaunchDaemons/local.shax.guard.plist"
    sed -e 's/com\.goodbran\.shax\.guard/local.shax.guard/g' -e 's/com\.goodbran\.shax/local.shax.proxy/g' \
      Packaging/network-helper.plist > "$plist"
    plutil -lint "$plist"
  fi
fi
if [ "$*" = debug ]; then
  plutil -replace CFBundleIdentifier -string local.shax.export "$contents/Info.plist"
  plutil -replace CFBundleName -string "Span Export" "$contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "Span Export" "$contents/Info.plist"
fi
# This machine's own signed engine, without service binaries, preferences or user data.
# No downloads. Never re-sign the engine or elevate a Homebrew/custom engine.
engine="/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo"
if [ "$*" != demo ] && [ -x "$engine" ]; then
  cp "$engine" "$contents/Helpers/verge-mihomo.new"
  codesign --verify --strict -R='anchor apple generic and certificate leaf[subject.OU] = "JPH3Z7PPBB" and identifier "verge-mihomo"' "$contents/Helpers/verge-mihomo.new"
  mv "$contents/Helpers/verge-mihomo.new" "$contents/Helpers/verge-mihomo"
fi
cp Sources/Shax/Artwork/Span.icns Sources/Shax/Artwork/Assets.car Sources/Shax/Artwork/World.geojson Sources/Shax/Artwork/Coasts.geojson "$contents/Resources/"
rm -rf "$contents/Resources/Flags"
cp -R Sources/Shax/Artwork/Flags "$contents/Resources/"
codesign --force --sign "$identity" --options runtime --timestamp=none "$app"
codesign --verify --deep --strict "$app"
echo "$app"
