import Foundation
import ShaxKit

/// The XPC connection owns a single network session. Its invalidation is also
/// a stop signal, even when the app dies before it can send an explicit end.
final class NetworkSession: @unchecked Sendable {
    private final class State: NSObject, HelperClient, @unchecked Sendable {
        private let lock = NSLock()
        private var version: Int?
        private var running = false
        private var ended = false
        private var error: String?

        var checkedVersion: Int? { lock.withLock { version } }
        var ready: Bool { lock.withLock { running && !ended } }
        var done: Bool { lock.withLock { ended } }
        var message: String? { lock.withLock { error } }

        func checked(_ value: Int) { lock.withLock { version = value } }
        func networkReady() { lock.withLock { running = true } }
        func finish(_ reason: String?) {
            lock.withLock {
                guard !ended else { return }
                ended = true
                error = reason
            }
        }

        func lostContact() {
            finish("Lost contact with the network helper. Check Connection → Network Helper.")
        }
    }

    private let connection: NSXPCConnection
    private let state = State()

    convenience init() throws {
        let requirement = try Distribution.requirement(for: .guardTool)
        let connection = NSXPCConnection(machServiceName: HelperService.name, options: .privileged)
        connection.setCodeSigningRequirement(requirement)
        self.init(connection: connection)
    }

    init(connection: NSXPCConnection) {
        self.connection = connection
        connection.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.exportedInterface = NSXPCInterface(with: HelperClient.self)
        connection.exportedObject = state
        connection.invalidationHandler = { [state] in state.lostContact() }
        connection.interruptionHandler = { [state] in state.lostContact() }
        connection.resume()
    }

    private func remote() throws -> HelperProtocol {
        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ [state] _ in state.lostContact() })
            as? HelperProtocol else { throw failure() }
        return proxy
    }

    /// A signed round trip with no privileges exercised or network changes.
    func check() async throws {
        try remote().check { [state] in state.checked($0) }
        for _ in 0..<100 {
            try Task.checkCancellation()
            if state.done { throw failure() }
            if let version = state.checkedVersion {
                guard version == HelperService.version else {
                    throw Problem("Update the network helper from Connection → Network Helper.")
                }
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Problem("The network helper didn’t respond. Check Connection → Network Helper.")
    }

    func start(_ request: NetworkRequest, on link: Link? = .current()) async throws {
        try await check()
        try request.validate(current: link)
        try await begin(request)
    }

    func begin(_ request: NetworkRequest) async throws {
        let payload = try JSONEncoder().encode(request)
        try remote().begin(payload) { [state] in state.finish($0) }
        for _ in 0..<300 {
            try Task.checkCancellation()
            if state.done { throw failure() }
            if ready { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Problem("The network service didn’t start in time.")
    }

    var ready: Bool { state.ready }
    func failure() -> Problem { Problem(state.message ?? "The network session stopped.") }

    func stop() async throws {
        defer { release() }
        guard !state.done, state.checkedVersion == HelperService.version else { return }
        try remote().end()
        for _ in 0..<240 {
            if state.done {
                if let message = state.message { throw Problem(message) }
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Problem("Network cleanup is still pending. Check the proxy and DNS settings for this network.")
    }

    func release() { connection.invalidate() }
    deinit { release() }
}
