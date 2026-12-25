# Distribution on macOS

Use this workflow for distribution outside the Mac App Store. The separate `assemble.sh` workflow is for local development. The site only serves static files. The release ZIP belongs on GitHub Releases.

1. Sign into Xcode with a team authorized for Developer ID. Set the environment variables `DEVELOPMENT_TEAM` and `SIGNING_IDENTITY` using that team's ID and the exact name of its Apple Development identity. Keep credentials and export logs out of the repository.
2. Set the release version and increment the build number in `Packaging/Info.plist`. Run `Packaging/archive.sh`. It verifies the upstream engine and source checksums, builds for Apple silicon and signs an isolated archive. The script fills in the release tag in the bundled third-party notices. The archive path is recorded under the ignored `.build/distribution/` directory.
3. Run `Packaging/export.sh export` to check distribution signing through Xcode. Verify the main app and both helpers with `codesign`. The signed export must still go through notarization.
4. Run `Packaging/export.sh upload` to send the application to Apple's notary service. Once Apple accepts it, run `Packaging/package.sh` to retrieve the notarized app, validate the stapled ticket, check Gatekeeper acceptance and create a ZIP, engine source, license and checksums.
5. Inspect and scan the release assets. Publish only those four files with the matching version tag. Verify the downloaded ZIP against SHA256SUMS, extract it and recheck Gatekeeper and the nested signatures.
6. For a published release, create `site/release.json` with the keys `version` (without a leading v) and `sha256` (the ZIP digest). Rebuild with `node site/build.mjs`, then run `cf deploy dist --dry-run` and `cf deploy dist` from `site/` using the intended Cloudflare account.

## Engine and helper

The companion archive includes the build source, scripts and license for the pinned Mihomo revision. `source-archive.py` checks the upstream checksum and omits example configuration and test files that contain sample keys. [Third-party notices](THIRD-PARTY.txt) link to the complete upstream revision.

Distribution builds use the official Mihomo release pinned in `engine.sh`. The public app has no fallback to a machine's custom engine. Shax registers the bundled launch daemon through `SMAppService` after the user requests setup. The app and helper require each other’s identifier and signing team over XPC. Distribution builds also require Developer ID. The helper stages its bundled bridge in a fresh root-only folder and verifies the signature there before executing it. A local development build keeps the original Clash Verge engine signature and uses a separate service label.

For a new helper build, test fresh approval, two connections and removal on an isolated Mac. Confirm the old registration can be removed and set up again after updating. Check the exported and notarized app includes `Contents/Library/LaunchDaemons/com.goodbran.shax.guard.plist` and its matching executable in `Contents/Helpers`.

The app's layered icon lives in `Shax.icon`. The SwiftPM fallback in `Sources/Shax/Artwork` is compiled from it. The menu bar drawing is in `Sources/Shax/MenuIcon.swift`.
