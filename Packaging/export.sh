#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
base="$PWD/.build/distribution"
archive=$(cat "$base/current-archive")
target=$(dirname "$archive")
mode="${1:-export}"
case "$mode" in
  export|upload) ;;
  *) echo 'Expected export or upload' >&2; exit 1 ;;
esac
team=$(plutil -extract ApplicationProperties.Team raw "$archive/Info.plist")
[[ "$team" =~ ^[A-Z0-9]{10}$ ]]
options="$target/$mode.plist"
plutil -create xml1 "$options"
plutil -insert method -string developer-id "$options"
plutil -insert destination -string "$mode" "$options"
plutil -insert signingStyle -string automatic "$options"
plutil -insert teamID -string "$team" "$options"
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$target/$mode" \
    -exportOptionsPlist "$options" -allowProvisioningUpdates
