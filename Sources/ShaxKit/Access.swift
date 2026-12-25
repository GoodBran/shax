import Foundation

extension NetworkRequest {
    public func dnsFilter() throws -> String {
        guard sharing, clients.allSatisfy(link.accepts) else { throw Problem("Check the allowed devices.") }
        return """
            table <resolvers> const { \(clients.joined(separator: ", ")), \(link.address), 127.0.0.1 }
            block drop in quick inet proto { tcp, udp } from ! <resolvers> to \(link.address) port 53

            """
    }
    /// Restrict forwarded IPv4 and DNS without replacing the host's main PF ruleset.
    public func filter(tunnel: String) throws -> String {
        guard sharing, clients.allSatisfy(link.accepts), tunnel.wholeMatch(of: /utun[0-9]+/) != nil else {
            throw Problem("Invalid network or client list.")
        }
        let peers = clients.joined(separator: ", ")
        return """
            table <clients> const { \(peers) }
            table <local> const { self, 224.0.0.0/4, 255.255.255.255 }
            \(try dnsFilter())
            block drop in quick on ! \(link.interface) inet from <clients> to any
            block drop in quick on ! \(tunnel) inet from ! <clients> to ! <local>
            block drop out quick on ! \(tunnel) inet from <clients> to any

            """
    }
}
