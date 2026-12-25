# Shax for Mac

Shax is a native SwiftUI proxy client for Apple silicon Macs running macOS 26 or later. Bring your own server or subscription. Shax starts disconnected and keeps running in the menu bar when you close its window.

**[Download Shax 0.4.0 for Mac](https://github.com/GoodBran/shax/releases/download/v0.4.0/Shax-0.4.0-macOS-arm64.zip)** · [Website](https://shax.goodbran.com/) · [Setup guide](https://shax.goodbran.com/support/) · [Privacy](https://shax.goodbran.com/privacy/) · [Releases](https://github.com/GoodBran/shax/releases)

Unzip the download and drag Shax to Applications. The app is signed with Developer ID and notarized by Apple. It includes Mihomo.

**Upgrading?** Disconnect and quit Shax from the menu bar before replacing it in Applications. Your profiles and saved proxy mode carry over. [What’s new in 0.4.0](https://github.com/GoodBran/shax/releases/tag/v0.4.0)

![The Shax connection window with sample traffic and servers](site/public/images/connection.webp)

## First connection

1. Choose **Add Link** and paste a trusted HTTPS subscription or a server share link. **Import File** accepts a local Clash YAML profile, a text list of links or a Base64 subscription up to 8 MB. Enter a name or keep the suggested one. Shax imports servers and keeps its own routing rules.
2. Choose a server. Sort the list by lowest latency or search by name, protocol or subscription. **Test Latency** sends requests to `https://www.gstatic.com/generate_204` through the servers being tested and keeps your selection.
3. Press **⌘1** and click **Connect**. New setups start disconnected with **TUN** selected. The first time you connect in TUN mode, Shax opens [Network Helper setup](https://shax.goodbran.com/support/#helper). Shax remembers your saved mode, including after a Gateway session. For individual apps, select **Local Proxy** and enter `127.0.0.1:17890` in each app's HTTP or SOCKS5 settings.
4. Choose **Rules** for domain suffix matching, **Direct**, **Proxy** or **Block**. The most specific match wins. The domain checker runs locally. **Proxy All** overrides these rules.

To rename a subscription, double-click its name in **Subscriptions** or choose **… → Rename**. You can rename subscriptions and switch servers while connected. Disconnect before adding, refreshing or removing subscriptions or editing the port, mode, rules or device access. Use **⌘F** to search the sidebar, or the server list when **Servers** is open. **⌘1** through **⌘5** switch panes. **⌘K** connects or disconnects, **⌘T** tests latency and **⌘R** refreshes subscriptions. Click the traffic row to hide or show the last minute of activity.

## Quick Controls

Click the Shax icon in the menu bar or press **⇧⌘M** while Shax is active. Click the server to switch between recent choices or open **All Servers**. The panel shows the proxy mode picker while disconnected. During a session it shows the local address, traffic or allowed Gateway devices.

**Option-click** toggles the connection. **Right-click** or **Control-click** opens the native menu. **Show Speeds in Menu Bar** is optional and shows download and upload rates during a session. Recent server IDs stay in the encrypted profile store.

## Modes and limits

| Mode | Behavior | Verification |
| --- | --- | --- |
| Local Proxy | HTTP and SOCKS5 on loopback without administrator approval. | Tested with local servers. |
| System Proxy | Sets HTTP, HTTPS and SOCKS proxies on the current network service. | Live changes and restoration need testing. |
| TUN | Uses a virtual interface and temporary DNS settings. | Experimental. Configuration tested without activating system routes. |
| Gateway | Shares IPv4 over TUN with allowed devices using a temporary packet filter. | Experimental. No end-to-end test with a second physical device. |

Turn off other system proxies and VPNs first. Install the signed app in Applications and choose **Connection → Network Helper… → Set Up**. Allow Shax in **System Settings → General → Login Items & Extensions** and return to Shax. Once the helper says **Ready**, click **Done** and **Connect**. Setup itself leaves traffic unchanged.

macOS keeps the helper registered for TUN, System Proxy and Gateway across connections and reboots. The helper starts on demand. It accepts requests from the signed app in the active Mac session and attempts to restore settings on disconnect, quit, user switch or network change. Disconnect and choose **Connection → Network Helper… → Remove** to unregister it. Revoking access or replacing the helper may require setup again.

TUN and Gateway use Cloudflare and Google for DNS over HTTPS.

In Gateway, reserve the Mac’s IP and each device’s own IP on a trusted private network. Allow the device in Shax. Wait until sharing starts before changing its Router and DNS to the Mac’s address. Keep its own IP and subnet mask. Keep the Mac awake. IP addresses do not authenticate devices. IPv6 and encrypted DNS can take other paths.

**Restore the original router and DNS settings on clients before disconnecting.** If cleanup is interrupted, check **System Settings → Network → your service → Details** on the Mac. Restore your original proxies and DNS. Remove only stale Shax entries. See the [Gateway guide](https://shax.goodbran.com/support/#gateway).

## Storage

The distribution build uses `~/Library/Application Support/com.goodbran.shax/v1.sealed` and an AES-GCM key in the login Keychain. Local builds have a separate store. Shax loads the key when it opens saved profiles or first saves a new profile store. It keeps the key in memory until quit, so later refreshes, edits and server changes need no further Keychain access.

The engine reads temporary profiles during import, latency tests and connections. Normal shutdown removes temporary data. Forced termination can leave files behind. Scheduled refresh runs while Shax is open and disconnected. Refresh failures preserve the last working server list. A failed scheduled refresh is marked in **Subscriptions** without interrupting you.

Never post subscription links, private keys, credentials or unredacted logs in an issue.

## Build from source

Use Xcode 26 and Swift 6.2 on macOS 26. For local testing, install Mihomo in a standard Homebrew location or install Clash Verge in Applications. The local assembly script uses a verified stable engine from Clash Verge when present. It never copies profiles or services. Only this verified engine can be elevated in local TUN or Gateway builds.

```sh
swift test
swift build --configuration release
Packaging/assemble.sh release
open dist/Shax.app
```

For local helper testing, set `SHAX_LOCAL_SIGNING_IDENTITY` to the same Apple Development certificate name or fingerprint before running `Packaging/assemble.sh release`. Install the signed build in Applications. Ad hoc builds support Local Proxy only. Changing the app signature can also cause macOS to prompt for access to **Shax encrypted profiles**.

The test suite exercises local HTTP, SOCKS5, Trojan and Shadowsocks traffic, SSR imports, routing, latency, encrypted storage and helper checks. Engine tests require Mihomo. To test against the exact upstream version used for distribution, run the following.

```sh
Packaging/engine.sh
SHAX_TEST_ENGINE="$PWD/.build/distribution/vendor/mihomo" swift test
```

For an offline walkthrough, build the separate **Shax Demo**. The demo uses in-memory profiles and simulated traffic, with no engine, listeners or administrator helper. The menu bar icon is labeled **Demo**. Switch off its simulated connection before trying another mode or Gateway. Leave device router and DNS settings unchanged.

```sh
swift build
Packaging/assemble.sh demo
open "dist/Shax Demo.app"
```

## Distribution

[Packaging](Packaging/README.md) covers the separate Developer ID build, helper checks, notarization and packaging. The release runs [Mihomo](https://github.com/MetaCubeX/mihomo/tree/d3dadabf36a8bc9b957f3b023e2b41d47cc17cd0) v1.19.36 as a separate executable. Its [GPLv3 license](https://github.com/MetaCubeX/mihomo/blob/v1.19.36/LICENSE) and [notices](Packaging/THIRD-PARTY.txt) are included with the app.

## Website

Build the static site with `node site/build.mjs`. Serve only `site/dist`. The build uses the source download until verified release metadata is present. The Cloudflare project lives in `site/cloudflare.config.ts`. The preview uses sample profiles and traffic. Figtree is self-hosted under the [SIL Open Font License](site/public/fonts/OFL.txt).
