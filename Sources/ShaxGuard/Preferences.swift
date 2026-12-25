import Foundation
import ShaxKit
import SystemConfiguration

/// Make one atomic update to one service. Restore only keys still owned by Shax.
final class ServiceSettings {
    let request: NetworkRequest
    var original: [String: Any]?
    var applied: [String: Any] = [:]
    var committed = false
    init(_ request: NetworkRequest) { self.request = request }

    private func update(restore: Bool) throws {
        let problem = Problem(restore ? "Restore failed" : "macOS couldn’t apply the network settings.")
        guard let prefs = SCPreferencesCreate(nil, "Shax" as CFString, nil),
            SCPreferencesLock(prefs, true)
        else { throw problem }
        defer { SCPreferencesUnlock(prefs) }
        let kind = request.mode == .system ? kSCNetworkProtocolTypeProxies : kSCNetworkProtocolTypeDNS
        guard let service = SCNetworkServiceCopy(prefs, request.link.service as CFString),
            let proto = SCNetworkServiceCopyProtocol(service, kind),
            SCNetworkProtocolGetEnabled(proto)
        else { throw problem }
        let existing = SCNetworkProtocolGetConfiguration(proto) as? [String: Any]
        var next = existing ?? [:]
        if restore {
            for (key, value) in applied {
                if let live = next[key] as? NSObject, live.isEqual(value) { next[key] = original?[key] }
            }
        } else {
            original = existing
            if request.mode == .system {
                let active = ["HTTP", "HTTPS", "SOCKS", "ProxyAutoConfig", "ProxyAutoDiscovery"]
                if active.contains(where: { (next[$0 + "Enable"] as? NSNumber)?.boolValue == true }) {
                    throw Problem("Another proxy is enabled. Turn it off first or use Local Proxy mode.")
                }
                for scheme in ["HTTP", "HTTPS", "SOCKS"] {
                    applied[scheme + "Enable"] = 1
                    applied[scheme + "Proxy"] = "127.0.0.1"
                    applied[scheme + "Port"] = request.port
                }
                let previous = next["ExceptionsList"] as? [String] ?? []
                applied["ExceptionsList"] =
                    previous + ["127.0.0.1", "localhost", "::1", "*.local"].filter { !previous.contains($0) }
            } else {
                applied["ServerAddresses"] = [request.dnsAddress]
            }
            next.merge(applied) { _, enabled in enabled }
        }
        let dictionary: CFDictionary? = restore && next.isEmpty && original == nil ? nil : next as CFDictionary
        guard SCNetworkProtocolSetConfiguration(proto, dictionary), SCPreferencesCommitChanges(prefs) else {
            throw problem
        }
        committed = !restore
        guard SCPreferencesApplyChanges(prefs) else { throw problem }
    }

    func apply() throws { try update(restore: false) }
    func restore() throws { if committed { try update(restore: true) } }
}
