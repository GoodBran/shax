[![Span, the proxy app for your Mac](site/public/images/share.png)](https://span.goodbran.com/)

# Span for Mac

Bring your own servers. Compare latency, switch locations from the menu bar, and decide which domains go through your proxy.

**[Download for Mac](https://github.com/GoodBran/span/releases/download/v0.5.0/Span-0.5.0-macOS-universal.zip)** · [Website](https://span.goodbran.com/) · [Setup](https://span.goodbran.com/support/) · [Privacy](https://span.goodbran.com/privacy/) · [Releases](https://github.com/GoodBran/span/releases)

One signed, notarized app for **Apple silicon and Intel** Macs running **macOS 26 or later**.

## Get started

1. Unzip Span and move it to Applications. If you’re upgrading from Shax, disconnect and quit Shax first. Span keeps your saved profiles and mode.
2. Choose **Add Link** or **Import File**. Review your subscription, then choose a location and server.
3. Click **Connect**. TUN, System Proxy, and Gateway require the [Network Helper](https://span.goodbran.com/support/#helper). For individual apps without administrator approval, use Local Proxy.

Span uses provider labels and an offline map to group servers. Correct any location with the map button beside a server. Set domain rules in **Settings → Rules**, or import a Clash, Surge-style or plain rule list from a link or file.

TUN and [Gateway](https://span.goodbran.com/support/#gateway) are experimental. Gateway shares IPv4 with selected devices or everyone on a trusted private subnet, including guests.

## Build from source

Use Xcode 26, Swift 6.2, and a local copy of [Mihomo](https://github.com/MetaCubeX/mihomo) or Clash Verge. Local builds keep profiles separate from the public release. Ad hoc builds support Local Proxy only.

```sh
swift test
swift build --configuration release
Packaging/assemble.sh release
open dist/Span.app
```

See [distribution and testing](Packaging/README.md) for Universal builds, engine tests, signing, and the website. Span uses [Natural Earth](https://www.naturalearthdata.com/) maps and runs Mihomo as a separate process. [Third-party notices](Packaging/THIRD-PARTY.txt)

Keep subscription links, credentials, and unredacted logs out of public issues.
