import Foundation
import ShaxKit

func run(_ path: String, _ args: [String], input: String? = nil) throws -> String {
    let worker = Process()
    worker.executableURL = URL(filePath: path)
    worker.arguments = args
    let pipe = Pipe()
    worker.standardOutput = pipe
    worker.standardError = pipe
    let stdin = Pipe()
    if input != nil { worker.standardInput = stdin } else { worker.standardInput = FileHandle.nullDevice }
    try worker.run()
    if let input {
        try stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
        try stdin.fileHandleForWriting.close()
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    worker.waitUntilExit()
    guard worker.terminationStatus == 0 else {
        throw Problem("macOS rejected a network operation (\(worker.executableURL!.lastPathComponent)).")
    }
    return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

final class Gateway {
    let request: NetworkRequest
    let anchor: String
    private var pfToken: String?
    private var installed = false
    private var changedRedirects = false
    private var changedForwarding = false
    private let pf = "/sbin/pfctl"
    private let sys = "/usr/sbin/sysctl"
    init(_ request: NetworkRequest) {
        self.request = request
        self.anchor = "com.apple/shax-" + request.id.uuidString
    }

    private func load(_ policy: String) throws {
        _ = try run(pf, ["-a", anchor, "-n", "-f", "-"], input: policy)
        // The active network can change while the bridge starts between the two policy loads.
        guard Link.current() == request.link else {
            throw Problem("The network changed. Review device access before sharing.")
        }
        _ = try run(pf, ["-a", anchor, "-f", "-"], input: policy)
        installed = true
        guard try run(pf, ["-a", anchor, "-sr"]).contains("block") else {
            throw Problem("The device filter could not be verified.")
        }
    }

    // Install the source filter before there is a DNS listener on the LAN.
    func prepare() throws {
        guard try run(sys, ["-n", "net.inet.ip.forwarding"]) == "0" else {
            throw Problem("IPv4 forwarding is already in use. Turn off Internet Sharing before starting Gateway.")
        }
        guard try run(pf, ["-sr"]).contains("anchor \"com.apple/*\"") else {
            throw Problem("Gateway requires the standard macOS firewall anchor. No firewall rules were replaced.")
        }
        try load(request.dnsFilter())
        let response = try run(pf, ["-E"])
        guard let match = response.firstMatch(of: /Token\s*:\s*([0-9]+)/) else {
            throw Problem("The firewall did not return a session token. Forwarding remains off.")
        }
        pfToken = String(match.1)
    }

    func enable(on tunnel: String) throws {
        try load(request.filter(tunnel: tunnel))
        if try run(sys, ["-n", "net.inet.ip.redirect"]) == "1" {
            _ = try run(sys, ["-w", "net.inet.ip.redirect=0"])
            changedRedirects = true
        }
        _ = try run(sys, ["-w", "net.inet.ip.forwarding=1"])
        changedForwarding = true
    }

    func stopForwarding() throws {
        if changedForwarding {
            // Leave the restrictive filter in place if the OS refuses to turn forwarding off.
            _ = try run(sys, ["-w", "net.inet.ip.forwarding=0"])
            changedForwarding = false
        }
    }
    func removeFilter() throws {
        guard !changedForwarding else { throw Problem("Restore failed") }
        var failed = false
        if changedRedirects {
            do { _ = try run(sys, ["-w", "net.inet.ip.redirect=1"]) } catch { failed = true }
        }
        if installed {
            do {
                _ = try run(pf, ["-a", anchor, "-F", "rules"])
                _ = try run(pf, ["-a", anchor, "-F", "Tables"])
            } catch { failed = true }
        }
        if let pfToken {
            do { _ = try run(pf, ["-X", pfToken]) } catch { failed = true }
        }
        if failed { throw Problem("Restore failed") }
    }
}
