import Darwin
import Foundation
import ShaxKit

/// HTTP/1.0 over an owner-only directory's Unix socket. No TCP control port, CORS, or tokens.
struct Controller: Sendable {
    let socketPath: String
    private let unavailable = Problem("Shax lost contact with the proxy engine.")

    func request(
        _ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: Int = 3, accepting: Int? = nil
    ) throws -> [String: Any] {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw unavailable }
        defer { close(fd) }
        var yes: Int32 = 1
        var deadline = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        for flag in [SO_RCVTIMEO, SO_SNDTIMEO] {
            setsockopt(fd, SOL_SOCKET, flag, &deadline, socklen_t(MemoryLayout<timeval>.size))
        }
        var address = sockaddr_un()
        let bytes = socketPath.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw unavailable }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes.map(UInt8.init(bitPattern:))) }
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { throw unavailable }
        let payload = try body.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
        var message = Data(
            "\(method) \(path) HTTP/1.0\r\nHost: localhost\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: \(payload.count)\r\n\r\n"
                .utf8)
        message.append(payload)
        try message.withUnsafeBytes { buffer in
            var offset = 0
            while offset < message.count {
                let count = send(fd, buffer.baseAddress!.advanced(by: offset), message.count - offset, 0)
                guard count > 0 else { throw unavailable }
                offset += count
            }
        }
        var response = Data()
        var buffer = [UInt8](repeating: 0, count: 32768)
        while true {
            let count = recv(fd, &buffer, buffer.count, 0)
            if count == 0 { break }
            guard count > 0, response.count + count <= 32 * 1024 * 1024 else { throw unavailable }
            response.append(buffer, count: count)
        }
        guard let boundary = response.range(of: Data("\r\n\r\n".utf8)),
            let headers = String(data: response[..<boundary.lowerBound], encoding: .utf8),
            let code = headers.split(separator: " ").dropFirst().first.flatMap({ Int($0) })
        else { throw unavailable }
        guard (200..<300).contains(code) || code == accepting else {
            throw Problem(
                "The engine could not complete the request (HTTP \(code)). Check the server and try again.")
        }
        let data = response[boundary.upperBound...]
        if data.isEmpty { return [:] }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw unavailable }
        return json
    }
}

enum Loopback {
    static func canBind(_ port: Int) -> Bool {
        guard (1024...65535).contains(port) else { return false }
        for kind in [SOCK_STREAM, SOCK_DGRAM] {
            let fd = socket(AF_INET, kind, 0)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            if kind == SOCK_STREAM {
                var yes: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, 4)
            }
            var address = endpoint(port)
            let result = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if result != 0 { return false }
        }
        return true
    }

    private static func endpoint(_ port: Int) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = UInt16(port).bigEndian
        return address
    }

    static func socksHandshake(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var yes: Int32 = 1
        var deadline = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &deadline, socklen_t(MemoryLayout<timeval>.size))
        var address = endpoint(port)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard result == 0 else { return false }
        let greeting: [UInt8] = [5, 1, 0]
        var reply = [UInt8](repeating: 0, count: 2)
        return send(fd, greeting, greeting.count, 0) == 3 && recv(fd, &reply, 2, MSG_WAITALL) == 2
            && reply == [5, 0]
    }
}
