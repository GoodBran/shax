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
        try await download(url, limit: Subscription.limit, through: nil)
    }

    /// `through` is Span's own port while connected, so a list blocked on this network still arrives.
    static func list(_ url: URL, through port: Int?) async throws -> Data {
        try await download(url, limit: RuleSet.limit, through: port)
    }

    private static func download(_ url: URL, limit: Int, through port: Int?) async throws -> Data {
        let list = limit == RuleSet.limit
        guard Subscription.validatedURL(url.absoluteString) != nil else {
            throw Problem("Use an HTTPS link without embedded login details.")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = list ? 120 : 45
        if let port {
            configuration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPSEnable: 1, kCFNetworkProxiesHTTPSProxy: "127.0.0.1",
                kCFNetworkProxiesHTTPSPort: port,
            ]
        }
        let session = URLSession(configuration: configuration, delegate: HTTPSOnly(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        request.setValue("clash.meta/1.19 Span/\(version)", forHTTPHeaderField: "User-Agent")
        do {
            let (stream, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw Problem(
                    list
                        ? "The link returned HTTP \(status). Check that it opens the list itself."
                        : "The provider returned HTTP \(status). Check your link and subscription.")
            }
            var bytes = Data()
            for try await byte in stream {
                guard bytes.count < limit else {
                    throw Problem(list ? "This list exceeds 32 MB." : "This subscription exceeds 8 MB.")
                }
                bytes.append(byte)
            }
            return list ? bytes : try Subscription.checked(bytes)
        } catch let problem as Problem {
            throw problem
        } catch {
            // URL loading errors can include the full URL and its secret token.
            throw Problem(
                list && port == nil
                    ? "The list could not be downloaded. If your network blocks this site, connect first and try again."
                    : "The \(list ? "list" : "subscription") could not be downloaded. Check your connection and HTTPS link.")
        }
    }

    static func file(_ url: URL) throws -> Data { try file(url, limit: Subscription.limit) }

    static func file(_ url: URL, limit: Int) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Problem("Choose a regular YAML or text profile.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        if limit == Subscription.limit { return try Subscription.checked(data) }
        guard data.count <= limit else { throw Problem("This list exceeds 32 MB.") }
        return data
    }

    static func parse(_ input: Subscription) async throws -> Subscription {
        var feed = input
        var prefs = Preferences()
        // Ask for everything the provider sent, without earlier removals or edits.
        prefs.feeds = [Subscription(id: feed.id, name: feed.name, payload: feed.payload)]
        let parser = Core()
        // A provider file is data, never a runnable Mihomo application config.
        feed.provided = try await parser.launch(prefs)
        await parser.stop()
        feed.arrange()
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
            add[kSecAttrLabel] = "Span encrypted profiles"
            add[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            add[kSecValueData] = key.withUnsafeBytes { Data($0) }
            if SecItemAdd(add as CFDictionary, nil) == errSecSuccess { return key }
        }
        throw Problem("Span couldn’t access its encryption key. Unlock your login keychain and reopen Span.")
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

    /// Rule lists can be far larger than everything else, so each has a file and only its own changes rewrite it.
    private func listFile(_ id: UUID) -> URL {
        location.deletingLastPathComponent().appending(path: "rules-\(id.uuidString).sealed")
    }
    func readList(_ id: UUID) throws -> RuleSet {
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: listFile(id)))
        return try PropertyListDecoder().decode(RuleSet.self, from: AES.GCM.open(box, using: sessionKey ?? loadKey(false)))
    }
    func writeList(_ set: RuleSet, _ id: UUID) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try seal(encoder.encode(set), to: listFile(id))
    }
    func removeList(_ id: UUID) { try? FileManager.default.removeItem(at: listFile(id)) }

    func write(_ preferences: Preferences) throws {
        try seal(JSONEncoder().encode(preferences), to: location)
    }

    private func seal(_ data: Data, to file: URL) throws {
        // An empty installation doesn't need a key until its first save.
        let key = try sessionKey ?? loadKey(!FileManager.default.fileExists(atPath: location.path))
        guard let sealed = try AES.GCM.seal(data, using: key).combined else {
            throw Problem("Unable to encrypt the profile.")
        }
        sessionKey = key
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(),
            withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try sealed.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
