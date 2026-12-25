import Darwin
import Foundation
import ShaxKit
import SystemConfiguration

private func consoleUID() -> uid_t {
    var uid = uid_t.max
    guard SCDynamicStoreCopyConsoleUser(nil, &uid, nil) != nil else { return .max }
    return uid
}

/// One signed connection owns at most one session. Closing it revokes the
/// session, including when the app quits or crashes before sending end().
final class SessionOwner: NSObject, HelperProtocol, @unchecked Sendable {
    private let pid: pid_t
    private let user: uid_t
    private weak var connection: NSXPCConnection?
    private let lock = NSLock()
    private var started = false
    private var cancelled = false
    private let service: Service

    init(_ connection: NSXPCConnection, service: Service) {
        self.connection = connection
        self.service = service
        pid = connection.processIdentifier
        user = connection.effectiveUserIdentifier
    }

    var active: Bool { lock.withLock { !cancelled } }
    var isConsoleUser: Bool { user == consoleUID() }

    func check(reply: @escaping @Sendable (Int) -> Void) {
        reply(isConsoleUser ? HelperService.version : 0)
    }

    func begin(_ payload: Data, reply: @escaping @Sendable (String?) -> Void) {
        do {
            let request = try HelperService.request(
                from: payload, peerPID: pid, user: user, consoleUser: consoleUID(), link: Link.current())
            let first = lock.withLock {
                guard !started && !cancelled else { return false }
                started = true
                return true
            }
            guard first, service.claim(self) else {
                reply("Another Shax network session is active. Try again after it disconnects.")
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                var failure: String?
                do { try session(request, owner: self) }
                catch { failure = (error as? Problem)?.message ?? "The network helper couldn’t start." }
                service.finished()
                reply(failure)
            }
        } catch {
            reply((error as? Problem)?.message ?? "Invalid Shax network request.")
        }
    }

    func ready() {
        guard let client = connection?.remoteObjectProxyWithErrorHandler({ [weak self] _ in self?.end() })
            as? HelperClient else { end(); return }
        client.networkReady()
    }

    func end() { lock.withLock { cancelled = true } }
}

final class Service: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var owner: SessionOwner?
    private var terminating = false

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let user = connection.effectiveUserIdentifier
        guard user != 0, user != uid_t.max, user == consoleUID() else { return false }
        let peer = SessionOwner(connection, service: self)
        connection.exportedInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.remoteObjectInterface = NSXPCInterface(with: HelperClient.self)
        connection.exportedObject = peer
        connection.invalidationHandler = { peer.end() }
        connection.interruptionHandler = { peer.end() }
        connection.resume()
        return true
    }

    func claim(_ peer: SessionOwner) -> Bool {
        lock.withLock {
            guard owner == nil, !terminating else { return false }
            owner = peer
            return true
        }
    }

    func finished() {
        let exiting = lock.withLock { owner = nil; return terminating }
        if exiting { exit(EXIT_SUCCESS) }
    }

    func terminate() {
        let current = lock.withLock { terminating = true; return owner }
        guard let current else { exit(EXIT_SUCCESS) }
        current.end()
    }
}

guard getuid() == 0, CommandLine.arguments.count == 1,
      let requirement = try? Distribution.requirement(for: .app) else { exit(EXIT_FAILURE) }

let service = Service()
let listener = NSXPCListener(machServiceName: HelperService.name)
listener.setConnectionCodeSigningRequirement(requirement)
listener.delegate = service
signal(SIGTERM, SIG_IGN)
let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
termination.setEventHandler { service.terminate() }
termination.resume()
listener.resume()
dispatchMain()
