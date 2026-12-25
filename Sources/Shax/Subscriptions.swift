import CryptoKit
import Foundation
import Security
import ShaxKit

final class HTTPSOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let raw = request.url?.absoluteString, Subscription.validatedURL(raw) != nil else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

enum Importer {
    static func download(_ url: URL) async throws -> Data {
        guard Subscription.validatedURL(url.absoluteString) != nil else {
            throw Problem("Use an HTTPS subscription link without embedded login details.")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 45
        let session = URLSession(configuration: configuration, delegate: HTTPSOnly(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        request.setValue("clash.meta/1.19 Shax/\(version)", forHTTPHeaderField: "User-Agent")
        do {
            let (stream, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw Problem("The provider returned HTTP \(status). Check your link and subscription.")
            }
            var bytes = Data()
            for try await byte in stream {
                guard bytes.count < Subscription.limit else { throw Problem("This subscription exceeds 8 MB.") }
                bytes.append(byte)
            }
            return try Subscription.checked(bytes)
        } catch let problem as Problem {
            throw problem
        } catch {
            // URL loading errors can include the full URL and its secret token.
            throw Problem("The subscription could not be downloaded. Check your connection and HTTPS link.")
        }
    }

    static func file(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Problem("Choose a regular YAML or text profile.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try Subscription.checked(file.read(upToCount: Subscription.limit + 1) ?? Data())
    }

    static func parse(_ input: Subscription) async throws -> Subscription {
        var feed = input
        var prefs = Preferences()
        prefs.feeds = [feed]
        let parser = Core()
        // A provider file is data, never a runnable Mihomo application config.
        feed.servers = try await parser.launch(prefs)
        await parser.stop()
        feed.updated = .now
        return feed
    }
}

/// One vault per running app. Keep the profile key in memory only for this session.
final class Vault {
    #if SHAX_DISTRIBUTION
    private static let directory = "com.goodbran.shax"
    private static let service = "com.goodbran.shax.vault"
    #else
    private static let directory = "Shax"
    private static let service = "local.shax.proxy.vault"
    #endif
    let location: URL
    private let loadKey: (_ allowCreation: Bool) throws -> SymmetricKey
    private var sessionKey: SymmetricKey?

    init(
        location: URL = URL.applicationSupportDirectory.appending(path: Vault.directory + "/v1.sealed"),
        loadKey: @escaping (_ allowCreation: Bool) throws -> SymmetricKey = Vault.keychainKey
    ) {
        self.location = location
        self.loadKey = loadKey
    }

    convenience init(location: URL, key: SymmetricKey) {
        self.init(location: location) { _ in key }
    }

    private static func keychainKey(create: Bool) throws -> SymmetricKey {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service,
            kSecAttrAccount: "profiles-v1",
        ]
        var fetch = query
        fetch[kSecReturnData] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(fetch as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        if status == errSecItemNotFound, create {
            let key = SymmetricKey(size: .bits256)
            var add = query
            add[kSecAttrLabel] = "Shax encrypted profiles"
            add[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            add[kSecValueData] = key.withUnsafeBytes { Data($0) }
            if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { return key }
        }
        throw Problem("Shax couldn’t access its encryption key. Unlock your login keychain and reopen Shax.")
    }

    func read() throws -> Preferences {
        guard FileManager.default.fileExists(atPath: location.path) else { return Preferences() }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: location))
        let key = try sessionKey ?? loadKey(false)
        let data = try AES.GCM.open(box, using: key)
        let preferences = try JSONDecoder().decode(Preferences.self, from: data)
        sessionKey = key
        return preferences
    }

    func write(_ preferences: Preferences) throws {
        let json = try JSONEncoder().encode(preferences)
        // An empty installation doesn't need a key until its first save.
        let key = try sessionKey ?? loadKey(!FileManager.default.fileExists(atPath: location.path))
        guard let sealed = try AES.GCM.seal(json, using: key).combined else {
            throw Problem("Unable to encrypt the profile.")
        }
        sessionKey = key
        try FileManager.default.createDirectory(
            at: location.deletingLastPathComponent(),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try sealed.write(to: location, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: location.path)
    }
}
