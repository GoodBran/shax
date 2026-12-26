import Foundation
import Security
import Testing
@testable import Shax
@testable import ShaxKit

private func exampleRequest() -> NetworkRequest {
    NetworkRequest(id: UUID(), appPID: 10, corePID: 11, port: 17890, link: homeLAN)
}

@Test func helperOnlyAcceptsBoundConsoleSessions() throws {
    let data = try JSONEncoder().encode(exampleRequest())
    func decode(_ payload: Data, _ pid: pid_t, _ user: uid_t, _ console: uid_t, _ link: Link?) throws -> NetworkRequest {
        try HelperService.request(from: payload, peerPID: pid, user: user, consoleUser: console, link: link)
    }
    #expect(try decode(data, 10, 501, 501, homeLAN).mode == .tun)
    #expect(throws: Problem.self) { try decode(data, 12, 501, 501, homeLAN) }
    #expect(throws: Problem.self) { try decode(data, 10, 502, 501, homeLAN) }
    #expect(throws: Problem.self) { try decode(data, 10, 0, 0, homeLAN) }
    #expect(throws: Problem.self) { try decode(data, 10, 501, 501, nil) }
    #expect(throws: Problem.self) { try decode(Data(), 10, 501, 501, homeLAN) }
    #expect(throws: Problem.self) { try decode(data + Data(repeating: 32, count: 8192), 10, 501, 501, homeLAN) }
    // Earlier versions could ask for a system proxy. That is refused, not turned into something else.
    let earlier = Data(String(decoding: data, as: UTF8.self).replacing(#""TUN""#, with: #""System Proxy""#).utf8)
    #expect(earlier != data)
    #expect(throws: Problem.self) { try decode(earlier, 10, 501, 501, homeLAN) }
    let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(fields.keys) == ["id", "appPID", "corePID", "mode", "port", "link", "gateway"])
}

@Test func signingRulesAreValidAndDistinct() throws {
    let team = "A123456789"
    for component in [Distribution.Component.guardTool, .app] {
        let rule = try Distribution.requirement(for: component, team: team)
        #expect(rule.contains(team) && rule.contains(component.rawValue))
        var requirement: SecRequirement?
        let status = SecRequirementCreateWithString(rule as CFString, [], &requirement)
        #expect(status == errSecSuccess && requirement != nil)
        #expect(throws: Problem.self) { try Distribution.verify(URL(filePath: "/bin/true"), against: rule) }
    }
    #expect(throws: Problem.self) { try Distribution.requirement(for: .app, team: "invalid") }
}

@Test func launchDaemonIsOnDemandAndBundleRelative() throws {
    let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "Packaging/network-helper.plist")
    let raw = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
    let plist = try #require(raw as? [String: Any])
    let label = try #require(plist["Label"] as? String)
    #expect(plist["BundleProgram"] as? String == "Contents/Helpers/ShaxGuard")
    #expect(plist["MachServices"] as? [String: Bool] == [label: true])
    #expect(plist["ProgramArguments"] == nil && plist["RunAtLoad"] == nil && plist["KeepAlive"] == nil)
}

// Exercise the actual bidirectional XPC interface without registering anything
// with launchd, acquiring administrator rights, or changing the Mac's network.
final class TestService: NSObject, NSXPCListenerDelegate, HelperProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private let version: Int
    private var reply: (@Sendable (String?) -> Void)?
    private var completed = 0
    private var refusals = [String]()
    private var accepted = [NetworkRequest]()
    /// Requests that were let through, in order.
    var sessions: [NetworkRequest] { lock.withLock { accepted } }
    /// Turn down the next requests, one reason each.
    func refuse(_ reasons: String...) { lock.withLock { refusals += reasons } }
    var stops: Int { lock.withLock { completed } }

    init(version: Int = HelperService.version) {
        self.version = version
        super.init()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.remoteObjectInterface = NSXPCInterface(with: HelperClient.self)
        connection.exportedObject = self
        connection.invalidationHandler = { [weak self] in self?.end() }
        connection.resume()
        return true
    }

    func check(reply: @escaping @Sendable (Int) -> Void) { reply(version) }

    func begin(_ payload: Data, reply: @escaping @Sendable (String?) -> Void) {
        guard let client = NSXPCConnection.current()?.remoteObjectProxy as? HelperClient,
              let request = try? JSONDecoder().decode(NetworkRequest.self, from: payload),
              request.mode == .tun else { reply("Rejected"); return }
        let refusal = lock.withLock { () -> String? in
            if !refusals.isEmpty { return refusals.removeFirst() }
            self.reply = reply
            accepted.append(request)
            return nil
        }
        if let refusal { return reply(refusal) }
        client.networkReady()
    }

    func end() {
        let callback = lock.withLock {
            if reply != nil { completed += 1 }
            defer { reply = nil }
            return reply
        }
        callback?(nil)
    }
}

@Test func incompatibleHelperCannotStartASession() async throws {
    let service = TestService(version: HelperService.version + 1)
    let listener = NSXPCListener.anonymous()
    listener.delegate = service
    listener.resume()
    defer { listener.invalidate() }
    let channel = NetworkSession(connection: NSXPCConnection(listenerEndpoint: listener.endpoint))
    defer { channel.release() }
    do {
        try await channel.start(exampleRequest())
        Issue.record("An incompatible helper was allowed to start.")
    } catch let error as Problem {
        #expect(error.message.contains("Update the network helper"))
    }
    #expect(!channel.ready)
    try await channel.stop()
    #expect(service.stops == 0)
}

@Test func helperConnectsTwiceAndReleasesOnExit() async throws {
    let service = TestService()
    let listener = NSXPCListener.anonymous()
    listener.delegate = service
    listener.resume()
    defer { listener.invalidate() }
    func client() -> NetworkSession {
        NetworkSession(connection: NSXPCConnection(listenerEndpoint: listener.endpoint))
    }
    for index in 1...2 {
        let channel = client()
        try await channel.check()
        #expect(!channel.ready)
        try await channel.begin(exampleRequest())
        #expect(channel.ready)
        try await channel.stop()
        #expect(!channel.ready && service.stops == index)
    }
    let failed = client()
    service.refuse("Not now")
    await #expect(throws: Problem.self) { try await failed.begin(exampleRequest()) }
    #expect(failed.failure().message == "Not now")
    let last = client()
    try await last.begin(exampleRequest())
    last.release()
    for _ in 0..<100 where service.stops < 3 { try await Task.sleep(for: .milliseconds(10)) }
    #expect(service.stops == 3)
}
