# Distribution on macOS

The public app is a Universal build of Span, its network helper, and Mihomo. Intel and Apple silicon Macs use the same ZIP. The app requires macOS 15 or later.

## Test locally

Run `Packaging/engine.sh` to download the pinned engine binaries, verify their digests, and merge them with `lipo`. Use a native test runner for each architecture. On Apple silicon with Rosetta installed, run the following from the repository root.

```sh
Packaging/engine.sh
export SHAX_TEST_ENGINE="$PWD/.build/distribution/vendor/mihomo"
swift test --arch arm64 --scratch-path .build/span-arm64-suite
arch -x86_64 "$(xcrun -f swift-test)" --arch x86_64 --scratch-path .build/span-x86_64-suite
```

For an offline walkthrough, run `swift build`, `Packaging/assemble.sh demo`, then `open "dist/Span Demo.app"`. It uses fictional data, simulated traffic, and no network helper. The website screenshots use this data. Export them from a debug build with `Packaging/assemble.sh debug` followed by `".build/Span Export.app/Contents/MacOS/Span" --illustrate --website`, then run `python3 site/art.py` to make the web images.

For local helper testing, set `SHAX_LOCAL_SIGNING_IDENTITY` to a consistent Apple Development identity before running `Packaging/assemble.sh release`. Install the signed build in Applications. The development helper has a separate service label and only elevates the verified Clash Verge engine.

## App icon

Edit `Packaging/Span.icon` in Icon Composer, then run `Packaging/icon.sh`. It compiles the light, dark, tinted and clear versions into `Sources/Shax/Artwork/`. The menu bar icon and status light draw the same shape in `Sources/Shax/Merge.swift`.

`Packaging/coasts.py` cuts the detailed coastlines from Natural Earth, and `Packaging/flags.py` prepares the flags from flag-icons. Each names the file it needs at the top. Run them only to update that artwork.

## Sign and publish

1. Sign into Xcode with a team authorized for Developer ID. Set `DEVELOPMENT_TEAM` and `SIGNING_IDENTITY` to its ID and the exact name of an Apple Development identity. Keep credentials and logs out of the repository.
2. Set the version and increment the build number in `Packaging/Info.plist`. Run `Packaging/archive.sh`. It builds two SwiftPM trees, merges the executables before signing, and records the isolated archive path in `.build/distribution/current-archive`.
3. Run `Packaging/export.sh export` to check distribution signing through Xcode. Verify all architectures of the app and both helpers with `codesign` and `lipo`. Keep the existing bundle, Keychain, store, and launch daemon identifiers for upgrades.
4. Run `Packaging/export.sh upload` to submit the archive to Apple. After acceptance, run `Packaging/package.sh` to validate the stapled ticket, signatures, architectures, helper size limit, and Gatekeeper assessment. It repeats the signature and ticket checks after extracting the ZIP.
5. Inspect and scan the four files in `dist/release-<version>`. Publish `Span-<version>-macOS-universal.zip`, `mihomo-source.tar.gz`, `Mihomo-LICENSE.txt`, and `SHA256SUMS` with the matching version tag. Verify the public ZIP against the checksums and repeat Gatekeeper and signature checks after extraction.

The app includes the pinned Mihomo executables and has no fallback to a custom engine. The companion source archive includes the upstream build scripts and license. `source-archive.py` checks the upstream checksum and omits example configuration and test files containing sample keys. [Third-party notices](THIRD-PARTY.txt) identify the full revision.

For a new helper build, test fresh approval, two connections, and removal on an isolated Mac. Check the old registration can be removed and the updated helper registered. The app and helper check signing team and identifier over XPC. Distribution builds also require Developer ID.

## Website

Update the README download link and `site/release.json` with the release version and ZIP SHA-256. Run `node site/build.mjs`. From `site/`, use `cf deploy dist --dry-run` and then `cf deploy dist`. The static site at [span.goodbran.com](https://span.goodbran.com/) links directly to GitHub Releases.

Only `span-site` needs deployment. Cloudflare handles `shax.goodbran.com` with a proxied DNS record and a Single Redirect that preserves paths and query strings.

The site uses self-hosted [Figtree](../site/public/fonts/OFL.txt). Public images live under `site/public/images/`. Keep local profiles and app captures containing real provider data out of this directory.

The film is code too. `site/film/film.html` draws each frame from the time alone, and `site/film/music.py` composes the soundtrack, so nothing in it needs a license beyond the font and flags. Open the page in Chrome and press Space to preview it. After exporting the app images, run `node site/film/render.mjs` to write `site/public/film/span.mp4`, its poster, and the share image. This needs Chrome, ffmpeg, cwebp, and Python with numpy and Pillow. `--at 8,12` renders single frames to `.build/film/`, and `--stills` only the poster and share image.
