#!/bin/bash
# Fetch only the versioned, checksum-pinned engine and its corresponding source.
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/distribution/vendor
version=v1.19.36
revision=d3dadabf36a8bc9b957f3b023e2b41d47cc17cd0
mkdir -p "$out"
fetch() {
  local file="$out/$1" digest="$2" url="$3"
  if [[ ! -f "$file" ]]; then
    curl --proto '=https' --proto-redir '=https' --retry 2 -fsSL "$url" -o "$file.part"
    mv "$file.part" "$file"
  fi
  echo "$digest  $file" | shasum -a 256 -c -
}
fetch mihomo.gz 49ef7ee8877093f645c1c3b233af7846411591fca2c02c95e9626ae558536acb \
  "https://github.com/MetaCubeX/mihomo/releases/download/$version/mihomo-darwin-arm64-$version.gz"
fetch mihomo-x86_64.gz 727873a0c8d978bee015dfd2c14d89dac65b8b8e64b4e9af269566d50800d527 \
  "https://github.com/MetaCubeX/mihomo/releases/download/$version/mihomo-darwin-amd64-v1-$version.gz"
fetch mihomo-source.tar.gz b7a7576aae4317ede2e4fb1f211fe785aa79295a3fc4ea81f764a48b62201889 \
  "https://codeload.github.com/MetaCubeX/mihomo/tar.gz/$revision"
# Use the baseline AMD64 v1 build so Intel Macs need no optional CPU extensions.
gzip -dc "$out/mihomo.gz" > "$out/mihomo-arm64"
gzip -dc "$out/mihomo-x86_64.gz" > "$out/mihomo-x86_64"
chmod 755 "$out/mihomo-arm64" "$out/mihomo-x86_64"
lipo -create "$out/mihomo-arm64" "$out/mihomo-x86_64" -output "$out/mihomo.new"
lipo "$out/mihomo.new" -verify_arch arm64 x86_64
# Give development smoke tests a valid local signature. The distribution archive signs both slices again.
codesign --force --sign - --timestamp=none "$out/mihomo.new"
mv "$out/mihomo.new" "$out/mihomo"
tar -xOf "$out/mihomo-source.tar.gz" "mihomo-$revision/LICENSE" > "$out/Mihomo-LICENSE.txt"
