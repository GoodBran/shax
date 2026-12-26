import Foundation
import SystemConfiguration

public struct Problem: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// What the helper is asked to do. Earlier versions had more, so it stays in the request and anything else is refused.
public enum Mode: String, Codable, Sendable {
    case tun = "TUN"
}

public struct Link: Equatable, Codable, Sendable {
    public let service, interface, address, mask, router: String
    public init(service: String, interface: String, address: String, mask: String, router: String) {
        self.service = service
        self.interface = interface
        self.address = address
        self.mask = mask
        self.router = router
    }

    public static func current() -> Link? {
        func entry(_ key: String) -> [String: Any]? {
            SCDynamicStoreCopyValue(nil, key as CFString) as? [String: Any]
        }
        guard let state = entry("State:/Network/Global/IPv4"),
            let service = state["PrimaryService"] as? String,
            let name = state["PrimaryInterface"] as? String,
            let values = entry("State:/Network/Service/\(service)/IPv4"),
            let ip = (values["Addresses"] as? [String])?.first,
            let mask = (values["SubnetMasks"] as? [String])?.first
        else { return nil }
        return Link(
            service: service, interface: name, address: ip, mask: mask,
            router: state["Router"] as? String ?? "")
    }

    /// Names this network by its router's hardware, which another network with the same addresses doesn't share.
    public var signature: String? {
        let values = SCDynamicStoreCopyValue(nil, "State:/Network/Service/\(service)/IPv4" as CFString) as? [String: Any]
        guard let text = values?["NetworkSignature"] as? String, text.contains("HardwareAddress=") else { return nil }
        return text
    }

    static func ipv4(_ input: String) -> UInt32? {
        let components = input.split(separator: ".", omittingEmptySubsequences: false)
        guard components.count == 4 else { return nil }
        var result: UInt32 = 0
        for component in components {
            guard let octet = UInt8(component), String(octet) == component else { return nil }
            result = (result << 8) | UInt32(octet)
        }
        return result
    }

    public var physical: Bool { interface.wholeMatch(of: /en[0-9]+/) != nil }
    public var privateLAN: Bool { privateSubnet != nil }
    public var subnetCIDR: String? { privateSubnet?.cidr }

    struct Subnet {
        let network, broadcast: UInt32
        let prefix: Int

        private func dotted(_ value: UInt32) -> String {
            [24, 16, 8, 0].map { String((value >> $0) & 255) }.joined(separator: ".")
        }

        var cidr: String { "\(dotted(network))/\(prefix)" }
        var networkAddress: String { dotted(network) }
        var broadcastAddress: String { dotted(broadcast) }
        func containsHost(_ ip: UInt32) -> Bool { ip > network && ip < broadcast }
    }

    var privateSubnet: Subnet? {
        guard physical, let ip = Self.ipv4(address), let mask = Self.ipv4(mask) else { return nil }
        let prefix = mask.nonzeroBitCount
        guard prefix >= 8, prefix <= 30, mask.leadingZeroBitCount == 0,
            mask.trailingZeroBitCount == 32 - prefix,
            ip >> 24 == 10 || (ip >> 20 == 0xac1 && prefix >= 12) || (ip >> 16 == 0xc0a8 && prefix >= 16)
        else { return nil }
        let subnet = Subnet(network: ip & mask, broadcast: ip | ~mask, prefix: prefix)
        return subnet.containsHost(ip) ? subnet : nil
    }

    public func accepts(_ client: String) -> Bool {
        guard client != address, client != router, let ip = Self.ipv4(client) else { return false }
        return privateSubnet?.containsHost(ip) == true
    }
}

public enum EngineLocation {
    #if SHAX_DISTRIBUTION
    public static var binary: String? {
        let file = Bundle.main.bundleURL.appending(path: "Contents/Helpers/mihomo")
        return FileManager.default.isExecutableFile(atPath: file.path) ? file.path : nil
    }
    #else
    public static let verge = "/Applications/Clash Verge.app/Contents/MacOS/verge-mihomo"
    public static let signature =
        #"anchor apple generic and certificate leaf[subject.OU] = "JPH3Z7PPBB" and identifier "verge-mihomo""#
    public static var binary: String? {
        #if DEBUG
        if Bundle.main.bundleIdentifier == "local.shax.demo" { return nil }
        if let fixture = ProcessInfo.processInfo.environment["SHAX_TEST_ENGINE"],
           Bundle.main.bundleURL.pathExtension != "app", FileManager.default.isExecutableFile(atPath: fixture) {
            return fixture
        }
        #endif
        let bundled = Bundle.main.bundleURL.appending(path: "Contents/Helpers/verge-mihomo").path
        return [bundled, verge, "/opt/homebrew/bin/mihomo", "/usr/local/bin/mihomo"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    #endif
}

// Only this narrow, typed request crosses the admin boundary. No feed, URL, or rule is included.
public struct NetworkRequest: Codable, Sendable {
    public let id: UUID
    public let appPID: Int32
    public let corePID: Int32
    public let mode: Mode
    public let port: Int
    public let link: Link
    public let gateway: GatewayAccess
    public init(id: UUID, appPID: Int32, corePID: Int32, port: Int, link: Link, gateway: GatewayAccess = .off) {
        self.id = id
        self.appPID = appPID
        self.corePID = corePID
        mode = .tun
        self.port = port
        self.link = link
        self.gateway = gateway
    }
    public var root: URL { URL(filePath: "/private/var/run/shax-\(id.uuidString)") }
    public var sharing: Bool { gateway != .off }
    public var dnsAddress: String { sharing ? link.address : "127.0.0.1" }

    public func validate(current: Link?) throws {
        guard link == current, link.physical, (1024...65535).contains(port),
            appPID > 1, corePID > 1, appPID != corePID
        else {
            throw Problem("Connect to Wi-Fi or Ethernet and disconnect other VPNs first.")
        }
        if sharing { _ = try gatewaySources() }
    }

    // The elevated instance only bridges the TUN to a loopback SOCKS server. It has no API.
    public func bridgeConfiguration() throws -> Data {
        let dns: [String: Any] = [
            "enable": true, "listen": "\(dnsAddress):53", "ipv6": false,
            "enhanced-mode": "fake-ip", "fake-ip-range": "198.18.0.1/16",
            "fake-ip-filter": ["+.local", "+.lan", "localhost"],
            "nameserver": ["https://1.1.1.1/dns-query", "https://8.8.8.8/dns-query"],
        ]
        let tun: [String: Any] = [
            "enable": true, "auto-route": true, "auto-detect-interface": true, "mtu": 1500,
            "stack": "gvisor", "dns-hijack": ["any:53", "tcp://any:53"],
        ]
        let bridge: [String: Any] = [
            "name": "Shax", "type": "socks5", "server": "127.0.0.1", "port": port, "udp": true,
        ]
        let config: [String: Any] = [
            "mode": "rule", "log-level": "error", "allow-lan": false, "ipv6": true,
            "tun": tun, "dns": dns, "proxies": [bridge], "rules": ["MATCH,Shax"],
        ]
        return try JSONSerialization.data(withJSONObject: config, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

/// Whether a session can go on. Sleep and short Wi-Fi gaps leave no network at all for a while.
/// The tunnel stays up through those, so nothing goes around it and the same network simply picks up again.
public struct Continuity {
    private let link: Link
    private var strikes = 0
    public init(_ link: Link) { self.link = link }

    /// Call every few seconds. A different network has to last, since details arrive one by one after waking.
    public mutating func holds(on current: Link?, tunnel: Bool) -> Bool {
        guard let current else {
            strikes = 0
            return true
        }
        strikes = current == link && tunnel ? 0 : strikes + 1
        return strikes < 3
    }
}
