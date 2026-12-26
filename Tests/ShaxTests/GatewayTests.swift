import Foundation
import Testing
@testable import Shax
@testable import ShaxKit

private func request(_ access: GatewayAccess, on link: Link = homeLAN) -> NetworkRequest {
    NetworkRequest(id: UUID(), appPID: 10, corePID: 11, port: 17890, link: link, gateway: access)
}

@Test func gatewayUsesTheVerifiedPrivateSubnetForDNSAndForwarding() throws {
    let link = Link(service: "wifi", interface: "en1", address: "192.168.3.25",
                    mask: "255.255.254.0", router: "192.168.2.1")
    let data = try JSONEncoder().encode(request(.allDevices, on: link))
    let gateway = try HelperService.request(from: data, peerPID: 10, user: 501, consoleUser: 501, link: link)
    #expect(gateway.sharing && gateway.gateway == .allDevices && gateway.dnsAddress == link.address)
    #expect(throws: Problem.self) { try gateway.validate(current: homeLAN) }
    let dns = try gateway.dnsFilter()
    let rules = try gateway.filter(tunnel: "utun9")
    #expect(dns.contains("table <clients> const { 192.168.2.0/23, !192.168.2.0, !192.168.3.255, !192.168.3.25, !192.168.2.1 }"))
    #expect(dns.contains("block drop in quick on ! en1 inet from <clients> to any"))
    #expect(dns.contains("from ! <clients> to 192.168.3.25 port 53"))
    #expect(dns.contains("table <resolvers> const { 192.168.3.25, 127.0.0.1 }"))
    #expect(rules.contains(dns))
    #expect(rules.contains("block drop in quick on ! utun9 inet from ! <clients> to ! <local>"))
    #expect(rules.contains("block drop out quick on ! utun9 inet from <clients> to any"))
    let config = try #require(JSONSerialization.jsonObject(with: gateway.bridgeConfiguration()) as? [String: Any])
    #expect(config["allow-lan"] as? Bool == false)
    #expect((config["dns"] as? [String: Any])?["listen"] as? String == "192.168.3.25:53")
}

@Test func gatewayRequiresExplicitAccessAndValidAddresses() throws {
    let plain = request(.off)
    try plain.validate(current: homeLAN)
    #expect(!plain.sharing && plain.dnsAddress == "127.0.0.1")
    #expect(throws: Problem.self) { try plain.dnsFilter() }
    let selected = request(.selected(["192.168.2.31"]))
    #expect(try selected.dnsFilter().contains("table <clients> const { 192.168.2.31 }"))
    for invalid in [
        request(.selected([])), request(.selected(["192.168.2.0/24"])), request(.selected(["192.168.2.1"])),
        request(.selected(Array(repeating: "192.168.2.31", count: 65))),
    ] {
        #expect(throws: Problem.self) { try invalid.validate(current: homeLAN) }
        #expect(throws: Problem.self) { try invalid.filter(tunnel: "utun3") }
    }
    for (ip, mask, interface, router) in [
        ("192.168.2.20", "255.254.0.0", "en0", "192.168.2.1"),
        ("172.31.4.5", "255.224.0.0", "en0", "172.31.4.1"),
        ("10.2.1.50", "255.0.255.0", "en0", "10.2.1.1"),
        ("203.0.113.9", "255.255.255.0", "en0", "203.0.113.1"),
        ("192.168.2.20", "255.255.255.0", "utun1", "192.168.2.1"),
        ("192.168.2.20", "255.255.255.0", "en0", "192.168.2.1\npass"),
    ] {
        let link = Link(service: "wifi", interface: interface, address: ip, mask: mask, router: router)
        let invalid = request(.allDevices, on: link)
        #expect(throws: Problem.self) { try invalid.validate(current: link) }
        #expect(throws: Problem.self) { try invalid.dnsFilter() }
    }
}

@Test func gatewayRespectsSubnetBoundariesWithinAnOctet() throws {
    let link = Link(service: "lan", interface: "en2", address: "10.4.5.102",
                    mask: "255.255.255.224", router: "10.4.5.97")
    #expect(link.subnetCIDR == "10.4.5.96/27")
    #expect(try request(.allDevices, on: link).gatewaySources() ==
        ["10.4.5.96/27", "!10.4.5.96", "!10.4.5.127", "!10.4.5.102", "!10.4.5.97"])
    #expect(link.accepts("10.4.5.98") && link.accepts("10.4.5.126"))
    for last in [95, 96, 97, 102, 127, 128] { #expect(!link.accepts("10.4.5.\(last)")) }
}

@Test func gatewayFiltersParseWithoutLoadingFirewallRules() throws {
    for gateway in [request(.selected(["192.168.2.31"])), request(.allDevices)] {
        for rules in try [gateway.dnsFilter(), gateway.filter(tunnel: "utun2")] {
            let parser = Process()
            parser.executableURL = URL(filePath: "/sbin/pfctl")
            // -n only parses the input. Never install rules or change PF state in tests.
            parser.arguments = ["-n", "-a", "com.apple/shax-test", "-f", "-"]
            let input = Pipe()
            parser.standardInput = input
            let diagnostics = Pipe()
            parser.standardError = diagnostics
            try parser.run()
            try input.fileHandleForWriting.write(contentsOf: Data(rules.utf8))
            try input.fileHandleForWriting.close()
            let message = String(decoding: diagnostics.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            parser.waitUntilExit()
            #expect(parser.terminationStatus == 0, "\(message)")
        }
    }
}

#if DEBUG
@Test @MainActor func gatewayAllDevicesPreservesTheListAndWorksWithNoEntries() async throws {
    let model = AppModel.demo()
    defer { model.shutdown() }
    model.setConnected(false)
    while model.busy { await Task.yield() }
    model.prefs.devices[1].allowed = false
    let saved = try JSONEncoder().encode(model.prefs)
    #expect(try JSONDecoder().decode(Preferences.self, from: saved).allDevicesNetwork == nil)
    #expect(model.gatewayAccess == .selected(["192.168.1.31"]))
    model.allowAllDevices = true
    #expect(model.gatewayAccess == .allDevices && model.clients.isEmpty)
    let updated = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(model.prefs))
    #expect(updated.allDevicesNetwork == model.link)
    model.allowAllDevices = false
    #expect(model.gatewayAccess == .selected(["192.168.1.31"]))
    model.prefs.devices.removeAll()
    model.prefs.allDevicesNetwork = homeLAN
    #expect(model.gatewayAccess == .off)
    model.setConnected(true, share: true)
    #expect(!model.connected && model.problem != nil)
    model.problem = nil
    model.allowAllDevices = true
    model.setConnected(true, share: true)
    #expect(model.sharing && model.wholeMac && model.gatewayStatus == "All devices on this network")
    // Edited while sharing, it waits for the update. With nobody left to allow, there is nothing to update to.
    model.allowAllDevices = false
    #expect(model.accessChanged && model.gatewayStatus == "All devices on this network" && model.isAllowed("192.168.1.31"))
    model.share()
    #expect(model.accessChanged && model.sharing)
    model.prefs.deviceNetwork = model.link
    model.prefs.devices = [Device(name: "iPhone", id: "192.168.1.31")]
    model.share()
    #expect(!model.accessChanged && model.gatewayStatus == "1 device allowed" && !model.isAllowed("192.168.1.42"))
    model.stopSharing()
    #expect(!model.sharing && model.connected)
    model.setConnected(false)
    while model.busy { await Task.yield() }
    #expect(model.gatewayAccess == .selected(["192.168.1.31"]) && !model.sharing)
}
#endif
