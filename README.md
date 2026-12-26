[![Span, the proxy app for your Mac](site/public/images/share.png)](https://span.goodbran.com/)

# Span for Mac

Bring your own servers. Compare latency, switch locations from the menu bar, and decide which domains go through your proxy.

**[Download for Mac](https://github.com/GoodBran/span/releases/download/v0.7.1/Span-0.7.1-macOS-universal.zip)** · [Website](https://span.goodbran.com/) · [Setup](https://span.goodbran.com/support/) · [Privacy](https://span.goodbran.com/privacy/) · [Releases](https://github.com/GoodBran/span/releases)

One signed, notarized app for **Apple silicon and Intel** Macs running **macOS 15 or later**.

## Get started

1. Unzip Span and move it to Applications. If you’re updating, disconnect and quit Span first. Your profiles and settings stay.
2. Choose **Add Link** or **Import File**. Review your subscription, then choose a location and server.
3. Click **Connect** and approve the [Network Helper](https://span.goodbran.com/support/#helper) once. Your whole Mac now uses Span. To use it only in some apps, without the helper, turn off **Use Span for this whole Mac** in **Settings → Connection**.

Span uses provider labels and an offline map to group servers. Correct any location with the map button beside a server. Set domain rules in **Settings → Rules**, or import a Clash, Surge-style or plain rule list from a link or file.

Rules, subscriptions and shared devices can all change while you’re connected. After sleep, a network change or a restart, Span reconnects by itself.

[Sharing](https://span.goodbran.com/support/#gateway) gives selected devices, or everyone on a trusted private network including guests, the same connection over IPv4.

## Build from source

Use Xcode 26, Swift 6.2, and a local copy of [Mihomo](https://github.com/MetaCubeX/mihomo) or Clash Verge. Local builds keep profiles separate from the public release. Ad hoc builds can’t use the Network Helper, so they work as a local proxy only.

```sh
swift test
swift build --configuration release
Packaging/assemble.sh release
open dist/Span.app
```

See [distribution and testing](Packaging/README.md) for Universal builds, engine tests, signing, and the website. Span uses [Natural Earth](https://www.naturalearthdata.com/) maps and runs Mihomo as a separate process. [Third-party notices](Packaging/THIRD-PARTY.txt)

Keep subscription links, credentials, and unredacted logs out of public issues.
