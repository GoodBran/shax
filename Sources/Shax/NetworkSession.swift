import CryptoKit
import Foundation
import ShaxKit

/// One permission prompt per live session. The lease is removed on disconnect;
/// the helper also checks both processes independently in case the app exits.
final class NetworkSession: @unchecked Sendable {
    let request: NetworkRequest
    private let process = Process()
    private let output = Pipe()
    private let lease = NSLock()
    private var ended = false
    private var launched = false
    init(_ request: NetworkRequest) { self.request = request }

    private static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func script(_ request: NetworkRequest, helper: URL, engine: URL, pinned: String) throws -> String {
        let digest = SHA256.hash(data: try Data(contentsOf: helper)).map { String(format: "%02x", $0) }.joined()
        guard digest == pinned else { throw Problem("The network helper changed. Rebuild Shax before continuing.") }
        let payload = try JSONEncoder().encode(request).base64EncodedString()
        #if SHAX_DISTRIBUTION
        let requirement = try Distribution.requirement(for: .guardTool)
        let check = "/usr/bin/codesign --verify --strict -R=" + quote(requirement) + " \"$d/private/guard\""
        #else
        let check = ":"
        #endif
        // Copy into a fresh root-owned folder and validate the copy before executing.
        // No root process opens any profile, link, user preferences file or user-provided script.
        let stage =
            request.mode == .tun
            ? "/bin/cp \(quote(engine.path)) \"$d/private/bridge\" && /bin/chmod 700 \"$d/private/bridge\""
            : ":"
        let command = """
            set -eu
            umask 077
            d=\(quote(request.root.path))
            /bin/mkdir "$d"
            /bin/chmod 711 "$d"
            /bin/mkdir "$d/private"
            /bin/cp \(quote(helper.path)) "$d/private/guard"
            /bin/chmod 700 "$d/private/guard"
            actual=$(/usr/bin/env -i PATH=/usr/bin:/bin /usr/bin/shasum -a 256 "$d/private/guard")
            [ "\u{24}{actual%% *}" = "\(digest)" ] || exit 1
            \(check)
            \(stage)
            cd "$d/private"
            exec /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$d/private" "$d/private/guard" \(payload)
            """
        let escaped = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(
            of: "\"", with: "\\\"")
        return
            "with timeout of 604800 seconds\ndo shell script \"\(escaped)\" with administrator privileges\nend timeout\n"
    }

    func start() async throws {
        try request.validate(current: Link.current())
        let helper = Bundle.main.bundleURL.appending(path: "Contents/Helpers/ShaxGuard")
        guard FileManager.default.isExecutableFile(atPath: helper.path), let engine = EngineLocation.binary else {
            throw Problem("Open the assembled Shax.app to use System Proxy or TUN.")
        }
        #if SHAX_DISTRIBUTION
        // Xcode signs nested code on export. Bind the exact bytes copied on this run
        // and independently require the app's Developer ID on the privileged copy.
        let digest = SHA256.hash(data: try Data(contentsOf: helper)).map { String(format: "%02x", $0) }.joined()
        #else
        guard let digest = Bundle.main.object(forInfoDictionaryKey: "ShaxHelperSHA256") as? String else {
            throw Problem("Shax’s network helper is missing its build signature.")
        }
        #endif
        let script = try Self.script(request, helper: helper, engine: URL(filePath: engine), pinned: digest)
        let input = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try lease.withLock {
            guard !ended else { throw CancellationError() }
            try FileManager.default.createDirectory(
                at: request.lease, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            try process.run()
            launched = true
        }
        try input.fileHandleForWriting.write(contentsOf: Data(script.utf8))
        try input.fileHandleForWriting.close()
        for _ in 0..<1200 {
            try Task.checkCancellation()
            if !process.isRunning { throw failure() }
            if ready { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Problem("The network service didn’t start in time.")
    }

    var ready: Bool {
        process.isRunning && (try? String(contentsOf: request.status, encoding: .utf8)) == "ready"
    }
    func failure() -> Problem {
        if !process.isRunning, let data = try? output.fileHandleForReading.readToEnd(),
            let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
            message.hasPrefix("Shax: ")
        {
            return Problem(String(message.dropFirst(6)))
        }
        return Problem(
            "Network authorization was cancelled or the helper stopped. Check for an existing VPN or proxy.")
    }
    func release() {
        lease.withLock {
            guard !ended else { return }
            ended = true
            try? FileManager.default.removeItem(at: request.lease)
        }
    }
    func stop() async throws {
        release()
        guard launched else { return }
        for _ in 0..<120 {
            if !process.isRunning { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        if FileManager.default.fileExists(atPath: request.status.path) {
            throw Problem("Network cleanup is still pending. Check the proxy and DNS settings for this network.")
        }
        if !process.isRunning, let data = try? output.fileHandleForReading.readToEnd(),
            let text = String(data: data, encoding: .utf8), text.contains("Restore failed")
        {
            throw Problem("Restore failed. Check this service’s proxy and DNS settings in System Settings.")
        }
    }
    deinit { release() }
}
