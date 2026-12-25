import Darwin
import Foundation
import MachO
import ShaxKit
import SystemConfiguration

private func tunnelInterface() -> String? {
    guard let route = try? run("/sbin/route", ["-n", "get", "-inet", "1.1.1.1"]),
        let match = route.firstMatch(of: /interface:\s+(utun[0-9]+)/)
    else { return nil }
    return String(match.1)
}

// Stage only the signed engine next to this helper, never a path from a client.
// Open it without following links and validate the private copy before execution.
private func stageBridge(in folder: URL) throws -> URL {
    #if SHAX_DISTRIBUTION
    let name = "mihomo"
    let requirement = try Distribution.requirement(for: .engine)
    #else
    let name = "verge-mihomo"
    let requirement = EngineLocation.signature
    #endif
    var length = UInt32(MAXPATHLEN)
    var path = [CChar](repeating: 0, count: Int(length))
    guard _NSGetExecutablePath(&path, &length) == 0 else { throw Problem("Cannot locate ShaxGuard.") }
    let executable = path.withUnsafeBufferPointer { URL(filePath: String(cString: $0.baseAddress!)) }
    let source = executable.deletingLastPathComponent().appending(path: name)
    let fd = open(source.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
    guard fd >= 0 else { throw Problem("TUN needs the signed engine bundled with Shax.") }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
          (1...134_217_728).contains(info.st_size),
          let data = try file.read(upToCount: Int(info.st_size)), data.count == info.st_size else {
        throw Problem("Invalid Shax engine.")
    }
    let copy = folder.appending(path: "bridge")
    try data.write(to: copy, options: .withoutOverwriting)
    guard chmod(copy.path, 0o700) == 0 else { throw Problem("Cannot prepare the TUN engine.") }
    try Distribution.verify(copy, against: requirement)
    return copy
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

func session(_ request: NetworkRequest, owner: SessionOwner) throws {
    let folder = request.root
    func alive() -> Bool {
        owner.active && kill(request.appPID, 0) == 0 && kill(request.corePID, 0) == 0
    }
    guard getuid() == 0, alive() else { throw Problem("The Shax session has already ended.") }
    try request.validate(current: Link.current())
    let proxies = SCDynamicStoreCopyProxies(nil) as? [String: Any] ?? [:]
    if ["HTTP", "HTTPS", "SOCKS", "ProxyAutoConfig", "ProxyAutoDiscovery"].contains(where: {
        (proxies[$0 + "Enable"] as? NSNumber)?.boolValue == true
    }) {
        throw Problem("Another system proxy is active. Turn it off or use Local Proxy mode.")
    }
    let lock = Darwin.open("/private/var/run/shax-session.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard lock >= 0 else { throw Problem("Unable to open the network session lock.") }
    defer { close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else {
        throw Problem("A Shax network session is already running.")
    }
    guard mkdir(folder.path, 0o700) == 0 else { throw Problem("Unable to prepare a private session.") }
    defer { try? FileManager.default.removeItem(at: folder) }
    let service = ServiceSettings(request)
    let gateway = Gateway(request)
    let bridge = Process()
    var tunnel: String?
    var issue: Error?
    do {
        if request.mode == .tun {
            let exe = try stageBridge(in: folder)
            guard alive() else { throw Problem("Session cancelled.") }
            guard tunnelInterface() == nil else { throw Problem("Disconnect the other VPN before enabling TUN.") }
            guard dnsPort(request.dnsAddress, available: true) else {
                throw Problem("DNS port 53 is already in use on the selected address.")
            }
            if request.sharing { try gateway.prepare() }
            let config = folder.appending(path: "bridge.json")
            try request.bridgeConfiguration().write(to: config)
            bridge.currentDirectoryURL = folder
            bridge.environment = ["HOME": folder.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
            bridge.executableURL = exe
            bridge.arguments = ["-d", folder.path, "-f", config.path]
            bridge.standardInput = FileHandle.nullDevice
            bridge.standardOutput = FileHandle.nullDevice
            bridge.standardError = FileHandle.nullDevice
            try bridge.run()
            for _ in 0..<60 {
                Thread.sleep(forTimeInterval: 0.1)
                guard bridge.isRunning, alive() else { break }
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
        guard alive() else { throw Problem("Session cancelled.") }
        try service.apply()
        owner.ready()
        var tick = 0
        while alive() {
            if request.mode == .tun && !bridge.isRunning { throw Problem("The tunnel exited.") }
            if tick % 10 == 0 {
                guard owner.isConsoleUser else { throw Problem("The active Mac user changed.") }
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
        for _ in 0..<50 where bridge.isRunning { Thread.sleep(forTimeInterval: 0.05) }
        if bridge.isRunning { _ = kill(bridge.processIdentifier, SIGKILL) }
        bridge.waitUntilExit()
    }
    do { try gateway.removeFilter() } catch { failed = true }
    if failed { throw Problem("Restore failed. Inspect the network service and sharing settings.") }
    if let issue { throw issue }
}
