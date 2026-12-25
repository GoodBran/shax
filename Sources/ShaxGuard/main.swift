import Darwin
import Foundation
import ShaxKit
import SystemConfiguration

private func tunnelInterface() -> String? {
    guard let route = try? run("/sbin/route", ["-n", "get", "-inet", "1.1.1.1"]),
        let match = route.firstMatch(of: /interface:\s+(utun[0-9]+)/)
    else { return nil }
    return String(match.1)
}

private func alive(_ request: NetworkRequest) -> Bool {
    kill(request.appPID, 0) == 0 && kill(request.corePID, 0) == 0
        && FileManager.default.fileExists(atPath: request.lease.path)
}

private func dnsPort(_ address: String, available: Bool) -> Bool {
    for kind in [SOCK_STREAM, SOCK_DGRAM] {
        let fd = socket(AF_INET, kind, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(53).bigEndian
        addr.sin_addr.s_addr = inet_addr(address)
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if available ? result != 0 : (result == 0 || errno != EADDRINUSE) { return false }
    }
    return true
}

private func session(_ request: NetworkRequest) throws {
    let fm = FileManager.default
    let folder = request.root.appending(path: "private")
    guard getuid() == 0, fm.currentDirectoryPath == folder.path,
        (try fm.attributesOfItem(atPath: folder.path)[.ownerAccountID] as? NSNumber)?.intValue == 0
    else {
        throw Problem("Start the network helper from Shax.")
    }
    defer { try? fm.removeItem(at: request.root) }
    try request.validate(current: Link.current())
    guard alive(request) else { return }
    let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
    if ["HTTP", "HTTPS", "SOCKS", "ProxyAutoConfig", "ProxyAutoDiscovery"].contains(where: {
        (proxies[$0 + "Enable"] as? NSNumber)?.boolValue == true
    }) {
        throw Problem("Another system proxy is active. Turn it off or use Local Proxy mode.")
    }
    let lock = Darwin.open("/private/var/run/shax-session.lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
        throw Problem("A Shax network session is already running.")
    }
    defer { close(lock) }
    let service = ServiceSettings(request)
    let gateway = Gateway(request)
    let bridge = Process()
    var tunnel: String?
    var issue: Error?
    do {
        if request.mode == .tun {
            let exe = folder.appending(path: "bridge")
            #if SHAX_DISTRIBUTION
            let requirement = try Distribution.requirement(for: .engine)
            do {
                _ = try run("/usr/bin/codesign", ["--verify", "--strict", "-R=" + requirement, exe.path])
            } catch { throw Problem("The signed Shax engine could not be verified. Reinstall Shax.") }
            #else
            do {
                _ = try run(
                    "/usr/bin/codesign", ["--verify", "--strict", "-R=" + EngineLocation.signature, exe.path])
            } catch { throw Problem("TUN requires the signed stable Mihomo engine from Clash Verge.") }
            #endif
            guard tunnelInterface() == nil else { throw Problem("Disconnect the other VPN before enabling TUN.") }
            guard dnsPort(request.dnsAddress, available: true) else {
                throw Problem("DNS port 53 is already in use on the selected address.")
            }
            if request.sharing { try gateway.prepare() }
            let config = folder.appending(path: "bridge.json")
            try request.bridgeConfiguration().write(to: config)
            bridge.executableURL = exe
            bridge.arguments = ["-d", folder.path, "-f", config.path]
            bridge.standardInput = FileHandle.nullDevice
            bridge.standardOutput = FileHandle.nullDevice
            bridge.standardError = FileHandle.nullDevice
            try bridge.run()
            for _ in 0..<60 {
                Thread.sleep(forTimeInterval: 0.1)
                guard bridge.isRunning, alive(request) else { break }
                if let name = tunnelInterface(), dnsPort(request.dnsAddress, available: false),
                    try run("/sbin/ifconfig", [name]).contains("inet 198.18.")
                {
                    tunnel = name
                    break
                }
            }
            guard let tunnel else {
                throw Problem(
                    "Couldn’t verify the TUN route and DNS listener. Disconnect other VPNs and try again.")
            }
            if request.sharing { try gateway.enable(on: tunnel) }
        }
        guard alive(request) else { throw Problem("Session cancelled.") }
        try service.apply()
        try Data("ready".utf8).write(to: request.status)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: request.status.path)
        var tick = 0
        while alive(request) {
            if request.mode == .tun && !bridge.isRunning { throw Problem("The tunnel exited.") }
            if tick % 10 == 0 {
                guard Link.current() == request.link else {
                    throw Problem("The network changed. Reconnect on the new network.")
                }
                if let tunnel, tunnelInterface() != tunnel {
                    throw Problem("The TUN route changed. Reconnect after checking your network.")
                }
            }
            Thread.sleep(forTimeInterval: 0.3)
            tick += 1
        }
    } catch { issue = error }

    var failed = false
    do { try gateway.stopForwarding() } catch { failed = true }
    do { try service.restore() } catch { failed = true }
    if bridge.isRunning {
        bridge.terminate()
        bridge.waitUntilExit()
    }
    do { try gateway.removeFilter() } catch { failed = true }
    if failed { throw Problem("Restore failed. Inspect the network service and sharing settings.") }
    if let issue { throw issue }
}

do {
    guard CommandLine.arguments.count == 2,
        let data = Data(base64Encoded: CommandLine.arguments[1])
    else { throw Problem("Open Shax to start a session.") }
    try session(JSONDecoder().decode(NetworkRequest.self, from: data))
} catch {
    print("Shax: " + ((error as? Problem)?.message ?? "Unable to start the network helper."))
    exit(0)  // osascript returns the sanitized explanation to the app.
}
