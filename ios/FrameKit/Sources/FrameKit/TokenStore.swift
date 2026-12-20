import Foundation
import Security

/// Where pairing tokens live, one per TV address.
public protocol TokenStore: Sendable {
    func token(for host: String) -> String?
    func setToken(_ token: String, for host: String)
}

/// The app's store: the Keychain, this device only.
public struct KeychainTokenStore: TokenStore {
    let service: String
    public init(service: String = "io.github.aryaxt.frameart.tv-token") { self.service = service }

    public func token(for host: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: host, kSecReturnData as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public func setToken(_ token: String, for host: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: host]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData as String] = Data(token.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// A file per TV, like the desktop app (`token-192_168_1_5.txt`). Used by the command-line tool.
public struct FileTokenStore: TokenStore {
    let dir: URL
    public init(dir: URL) { self.dir = dir }
    func file(_ host: String) -> URL { dir.appendingPathComponent("token-\(host.replacingOccurrences(of: ".", with: "_")).txt") }
    public func token(for host: String) -> String? {
        (try? String(contentsOf: file(host), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    public func setToken(_ token: String, for host: String) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? token.write(to: file(host), atomically: true, encoding: .utf8)
    }
}

/// For tests.
public final class MemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [String: String] = [:]
    public init() {}
    public func token(for host: String) -> String? { lock.withLock { tokens[host] } }
    public func setToken(_ token: String, for host: String) { lock.withLock { tokens[host] = token } }
}
