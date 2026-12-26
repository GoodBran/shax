import Foundation
import ShaxKit
import SystemConfiguration

/// Make one atomic update to the DNS servers of one service. Restore only keys still owned by Shax.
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
        guard let service = SCNetworkServiceCopy(prefs, request.link.service as CFString),
            let proto = SCNetworkServiceCopyProtocol(service, kSCNetworkProtocolTypeDNS),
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
            applied["ServerAddresses"] = [request.dnsAddress]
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
