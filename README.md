# Shax for Mac

Shax is a native SwiftUI proxy client for Apple silicon Macs running macOS 26 or later. Bring your own server or subscription. Shax starts disconnected and keeps running in the menu bar when you close its window.

**[Download Shax 0.3.0 for Mac](https://github.com/GoodBran/shax/releases/download/v0.3.0/Shax-0.3.0-macOS-arm64.zip)** · [Website](https://shax.goodbran.com/) · [Setup guide](https://shax.goodbran.com/support/) · [Privacy](https://shax.goodbran.com/privacy/) · [Releases](https://github.com/GoodBran/shax/releases)

Unzip the download and drag Shax to Applications. The app is signed with Developer ID and notarized by Apple. It includes Mihomo.

![The Shax connection window with sample traffic and servers](site/public/images/connection.webp)

## First connection

1. Choose **Add Link** and paste a trusted HTTPS subscription or a server share link. **Import File** accepts a local Clash YAML profile, a text list of links or a Base64 subscription up to 8 MB. Shax imports servers and keeps its own routing rules.
2. Choose a server. **Test Latency** and **Choose Fastest Server** send requests to `https://www.gstatic.com/generate_204` through the servers being tested.
3. Press **⌘1** and click **Connect**. The default **Local Proxy** listens on `127.0.0.1:17890`. Copy this HTTP and SOCKS5 address into each app you want to use with Shax. Check the remote server separately using **Test Latency**.
4. Choose **Rules** for domain suffix matching, **Direct**, **Proxy** or **Block**. The most specific match wins. The domain checker runs locally. **Proxy All** overrides these rules.

Disconnect before editing the port, mode, rules, device access or subscriptions. You can switch servers while connected. Use **⌘F** to search and **⌘1** through **⌘5** to switch panes. Click the traffic row to hide or show the last minute of activity.

## Modes and limits

| Mode | Behavior | Verification |
| --- | --- | --- |
| Local Proxy | HTTP and SOCKS5 on loopback without administrator approval. | Tested with local servers. |
| System Proxy | Sets HTTP, HTTPS and SOCKS proxies on the current network service. | Live changes and restoration need testing. |
| TUN | Uses a virtual interface and temporary DNS settings. | Experimental. Configuration tested without activating system routes. |
| Gateway | Shares IPv4 over TUN with allowed devices using a temporary packet filter. | Experimental. No end-to-end test with a second physical device. |

Turn off other system proxies and VPNs first. System Proxy, TUN and Gateway request administrator approval for a session helper. There is no permanent service. The helper attempts to restore settings when Shax disconnects, quits or loses the network. TUN and Gateway use Cloudflare and Google for DNS over HTTPS.

In Gateway, reserve the Mac’s IP and each device’s own IP on a trusted private network. Allow the device in Shax. Wait until sharing starts before changing its Router and DNS to the Mac’s address. Keep its own IP and subnet mask. Keep the Mac awake. IP addresses do not authenticate devices. IPv6 and encrypted DNS can take other paths.

**Restore the original router and DNS settings on clients before disconnecting.** If cleanup is interrupted, check **System Settings → Network → your service → Details** on the Mac. Restore your original proxies and DNS. Remove only stale Shax entries. See the [Gateway guide](https://shax.goodbran.com/support/#gateway).

## Storage

The distribution build uses `~/Library/Application Support/com.goodbran.shax/v1.sealed` and an AES-GCM key in the login Keychain. Local builds have a separate store. The engine reads temporary profiles during import, latency tests and connections. Normal shutdown removes temporary data. Forced termination can leave files behind. Scheduled refresh runs while Shax is open and disconnected. Refresh failures preserve the last working server list.

Never post subscription links, private keys, credentials or unredacted logs in an issue.

## Build from source

Use Xcode 26 and Swift 6.2 on macOS 26. For local testing, install Mihomo in a standard Homebrew location or install Clash Verge in Applications. The local assembly script uses a verified stable engine from Clash Verge when present. It never copies profiles or services. Only this verified engine can be elevated in local TUN or Gateway builds.

```sh
swift test
swift build --configuration release
Packaging/assemble.sh release
open dist/Shax.app
```

The test suite exercises local HTTP, SOCKS5, Trojan and Shadowsocks traffic, SSR imports, routing, latency, encrypted storage and helper checks. Engine tests require Mihomo. To test against the exact upstream version used for distribution, run the following.

```sh
Packaging/engine.sh
SHAX_TEST_ENGINE="$PWD/.build/distribution/vendor/mihomo" swift test
```

## Distribution

[Packaging](Packaging/README.md) covers the separate Developer ID build, helper checks, notarization and packaging. The release runs [Mihomo](https://github.com/MetaCubeX/mihomo/tree/d3dadabf36a8bc9b957f3b023e2b41d47cc17cd0) v1.19.36 as a separate executable. Its [GPLv3 license](https://github.com/MetaCubeX/mihomo/blob/v1.19.36/LICENSE) and [notices](Packaging/THIRD-PARTY.txt) are included with the app.

## Website

Build the static site with `node site/build.mjs`. Serve only `site/dist`. The build uses the source download until verified release metadata is present. The Cloudflare project lives in `site/cloudflare.config.ts`. The preview uses sample profiles and traffic. Figtree is self-hosted under the [SIL Open Font License](site/public/fonts/OFL.txt).
