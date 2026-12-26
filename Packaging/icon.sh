#!/bin/sh
# Compile the Icon Composer document. Needs Xcode 26. Commit the results.
set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
xcrun actool Packaging/Span.icon --compile "$work" --app-icon Span --platform macosx \
  --minimum-deployment-target 26.0 --output-partial-info-plist "$work/Info.plist" \
  --errors --warnings --output-format human-readable-text
cp "$work/Span.icns" "$work/Assets.car" Sources/Shax/Artwork/
