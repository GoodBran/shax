import Foundation

public enum GatewayAccess: Codable, Equatable, Sendable {
    case off
    case selected([String])
    case allDevices
}

extension NetworkRequest {
    // The helper builds the subnet from the verified link. Callers can only supply individual hosts.
    func gatewaySources() throws -> [String] {
        guard mode == .tun, let subnet = link.privateSubnet else {
            throw Problem("Gateway requires TUN on a private IPv4 network.")
        }
        switch gateway {
        case .off:
            throw Problem("Gateway is off.")
        case .selected(let clients):
            guard (1...64).contains(clients.count), clients.allSatisfy(link.accepts) else {
                throw Problem("Allow only devices on this Mac’s private IPv4 network.")
            }
            return clients
        case .allDevices:
            var sources = [subnet.cidr, "!\(subnet.networkAddress)", "!\(subnet.broadcastAddress)", "!\(link.address)"]
            if !link.router.isEmpty {
                guard let router = Link.ipv4(link.router) else { throw Problem("Invalid router address.") }
                if subnet.containsHost(router), link.router != link.address { sources.append("!\(link.router)") }
            }
            return sources
        }
    }

    public func dnsFilter() throws -> String {
        let peers = try gatewaySources().joined(separator: ", ")
        return """
            table <clients> const { \(peers) }
            table <resolvers> const { \(link.address), 127.0.0.1 }
            block drop in quick on ! \(link.interface) inet from <clients> to any
            block drop in quick on ! lo0 inet proto { tcp, udp } from ! <clients> to \(link.address) port 53
            block drop in quick on lo0 inet proto { tcp, udp } from ! <resolvers> to \(link.address) port 53

            """
    }
    /// Restrict forwarded IPv4 and DNS without replacing the host's main PF ruleset.
    public func filter(tunnel: String) throws -> String {
        guard tunnel.wholeMatch(of: /utun[0-9]+/) != nil else {
            throw Problem("Invalid tunnel interface.")
        }
        return """
            table <local> const { self, 224.0.0.0/4, 255.255.255.255 }
            \(try dnsFilter())
            block drop in quick on ! \(tunnel) inet from ! <clients> to ! <local>
            block drop out quick on ! \(tunnel) inet from <clients> to any

            """
    }
}
