import Foundation
import Security
import CryptoKit
import UIKit
import LocalAuthentication

// MARK: - Hardware-Backed Keychain Helper (This Device Only)

enum KeychainVault {
    private static let service = "com.darkonion.browser.vault"

    @discardableResult
    static func saveData(_ data: Data, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }
        if updateStatus != errSecItemNotFound {
            return false
        }
        var addAttrs = query
        addAttrs[kSecValueData as String] = data
        addAttrs[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(addAttrs as CFDictionary, nil) == errSecSuccess
    }

    static func saveDataProtected(_ data: Data, account: String, requireUserPresence: Bool, context: LAContext? = nil) -> OSStatus {
        guard requireUserPresence else {
            return saveData(data, account: account) ? errSecSuccess : errSecIO
        }
        var cfErr: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            kCFAllocatorDefault,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            .userPresence,
            &cfErr
        ) else {
            return errSecParam
        }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if let context {
            query[kSecUseAuthenticationContext as String] = context
        }
        let updateAttrs: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return errSecSuccess
        }
        if updateStatus != errSecItemNotFound {
            return updateStatus
        }
        var addAttrs: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessControl as String: access
        ]
        if let context {
            addAttrs[kSecUseAuthenticationContext as String] = context
        }
        return SecItemAdd(addAttrs as CFDictionary, nil)
    }

    static func loadDataProtected(account: String, context: LAContext? = nil) -> (data: Data?, status: OSStatus) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        if let context {
            query[kSecUseAuthenticationContext as String] = context
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return (nil, status) }
        return (result as? Data, status)
    }

    static func loadDataWithStatus(account: String) -> (data: Data?, status: OSStatus) {
        loadDataProtected(account: account, context: nil)
    }

    static func loadData(account: String) -> Data? {
        loadDataWithStatus(account: account).data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func saveString(_ value: String, account: String) {
        if value.isEmpty {
            delete(account: account)
            return
        }
        if let data = value.data(using: .utf8) {
            _ = saveData(data, account: account)
        }
    }

    static func loadString(account: String) -> String {
        guard let data = loadData(account: account), let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }
}

// MARK: - AES-256-GCM Encrypted Persistence (CryptoKit + Keychain Master Key)

enum SecureCryptoBox {
    private static let masterKeyAccount = "master.aes256.key.v1"
    private static let keyLock = NSLock()
    private static var cachedKey: SymmetricKey?

    private static func masterKey() -> SymmetricKey? {
        keyLock.lock()
        defer { keyLock.unlock() }
        if let cached = cachedKey {
            return cached
        }
        let existing = KeychainVault.loadDataWithStatus(account: masterKeyAccount)
        if existing.status == errSecSuccess, let raw = existing.data, raw.count == 32 {
            let key = SymmetricKey(data: raw)
            cachedKey = key
            return key
        }
        // Only create a brand-new key when genuinely absent; never overwrite on transient errors (e.g. locked device)
        guard existing.status == errSecItemNotFound else {
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            return nil
        }
        let data = Data(bytes)
        if KeychainVault.saveData(data, account: masterKeyAccount) {
            let key = SymmetricKey(data: data)
            cachedKey = key
            return key
        }
        return nil
    }

    static func seal(_ plaintext: Data) -> Data? {
        guard let key = masterKey() else { return nil }
        do {
            let sealed = try AES.GCM.seal(plaintext, using: key)
            return sealed.combined
        } catch {
            return nil
        }
    }

    static func open(_ combined: Data) -> Data? {
        guard let key = masterKey() else { return nil }
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            return try AES.GCM.open(box, using: key)
        } catch {
            return nil
        }
    }

    @discardableResult
    static func saveEncrypted<T: Encodable>(_ value: T, forKey key: String) -> Bool {
        guard let json = try? JSONEncoder().encode(value),
              let sealed = seal(json) else { return false }
        UserDefaults.standard.set(sealed, forKey: key + ".enc")
        UserDefaults.standard.removeObject(forKey: key)
        return true
    }

    static func loadEncrypted<T: Codable>(_ type: T.Type, forKey key: String) -> T? {
        let d = UserDefaults.standard
        if let sealed = d.data(forKey: key + ".enc"),
           let json = open(sealed),
           let decoded = try? JSONDecoder().decode(T.self, from: json) {
            return decoded
        }
        // Seamless one-time migration from legacy plaintext UserDefaults key
        if let legacy = d.data(forKey: key),
           let decoded = try? JSONDecoder().decode(T.self, from: legacy) {
            saveEncrypted(decoded, forKey: key)
            return decoded
        }
        return nil
    }
}

// MARK: - Directory Encryption & iCloud Backup Exclusion

enum FileProtectionHelper {
    static func hardenDirectory(_ url: URL, excludeFromBackup: Bool = true, protection: FileProtectionType = .complete) {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true, attributes: [
                .protectionKey: protection
            ])
        } else {
            try? fm.setAttributes([.protectionKey: protection], ofItemAtPath: url.path)
        }
        if excludeFromBackup {
            var mutable = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? mutable.setResourceValues(values)
        }
    }
}

// MARK: - Sensitive Clipboard Guard (Local-Only + 30s Auto-Expire)

@MainActor
enum ClipboardGuard {
    static func copySensitive(_ value: String, expiresIn seconds: TimeInterval = 30) {
        guard !value.isEmpty else { return }
        UIPasteboard.general.setItems(
            [[UIPasteboard.typeAutomatic: value]],
            options: [
                .localOnly: true,
                .expirationDate: Date().addingTimeInterval(seconds)
            ]
        )
        Haptics.light()
    }
}

// MARK: - Cross-Host HTTP Redirect & SSRF Guard

final class SafeCrossHostRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = SafeCrossHostRedirectDelegate(allowedLocalHost: nil)

    private let allowedLocalHost: String?

    init(allowedLocalHost: String? = nil) {
        self.allowedLocalHost = allowedLocalHost?.lowercased()
        super.init()
    }

    static func isSafeFetchTarget(_ url: URL, activeHost: String?) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return false }
        if rawHost.hasSuffix(".onion") { return true }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let isLocal = isPrivateOrLoopbackHost(host)
        if isLocal {
            guard let active = activeHost?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
                  !active.isEmpty, active == host else {
                return false
            }
        }
        return true
    }

    private static func isPrivateOrLoopbackHost(_ host: String) -> Bool {
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") {
            return true
        }
        // Parse IPv4 including decimal, hex, octal, and shorthand forms (e.g. 2130706433, 0x7f000001, 127.1)
        var v4 = in_addr()
        if host.withCString({ inet_aton($0, &v4) }) != 0 {
            let ip = UInt32(bigEndian: v4.s_addr)
            return isPrivateIPv4(ip)
        }
        // Parse IPv6 including ::1, fc00::/7, fe80::/10, ::, and IPv4-mapped ::ffff:a.b.c.d
        var v6 = in6_addr()
        if host.withCString({ inet_pton(AF_INET6, $0, &v6) }) == 1 {
            let bytes = withUnsafeBytes(of: v6) { Array($0) }
            guard bytes.count == 16 else { return true }
            let allZero = bytes.allSatisfy { $0 == 0 }
            let isLoopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
            let isULA = (bytes[0] & 0xFE) == 0xFC           // fc00::/7
            let isLinkLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 // fe80::/10
            let isV4Mapped = bytes[0..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xFF && bytes[11] == 0xFF
            if allZero || isLoopback || isULA || isLinkLocal {
                return true
            }
            if isV4Mapped {
                let ip = (UInt32(bytes[12]) << 24)
                    | (UInt32(bytes[13]) << 16)
                    | (UInt32(bytes[14]) << 8)
                    | UInt32(bytes[15])
                return isPrivateIPv4(ip)
            }
        }
        return false
    }

    private static func isPrivateIPv4(_ ip: UInt32) -> Bool {
        let a = (ip >> 24) & 0xFF
        let b = (ip >> 16) & 0xFF
        if a == 0 { return true }                       // 0.0.0.0/8
        if a == 10 { return true }                      // 10.0.0.0/8
        if a == 100 && (b >= 64 && b <= 127) { return true } // 100.64.0.0/10 (CGNAT)
        if a == 127 { return true }                     // 127.0.0.0/8 (loopback)
        if a == 169 && b == 254 { return true }         // 169.254.0.0/16 (link-local / metadata)
        if a == 172 && (b >= 16 && b <= 31) { return true }  // 172.16.0.0/12
        if a == 192 && b == 168 { return true }         // 192.168.0.0/16
        return false
    }

    static func sanitizeRedirectRequest(original: URLRequest?, target: URLRequest, allowedLocalHost: String? = nil) -> URLRequest? {
        guard let nextURL = target.url else { return nil }
        let permitHost = allowedLocalHost ?? original?.url?.host
        guard isSafeFetchTarget(nextURL, activeHost: permitHost) else {
            return nil
        }
        var sanitized = target
        let origHost = original?.url?.host?.lowercased() ?? ""
        let destHost = nextURL.host?.lowercased() ?? ""
        if origHost != destHost {
            sanitized.setValue(nil, forHTTPHeaderField: "Cookie")
            sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
            sanitized.setValue(nil, forHTTPHeaderField: "Referer")
        }
        return sanitized
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(
            Self.sanitizeRedirectRequest(
                original: task.originalRequest,
                target: request,
                allowedLocalHost: allowedLocalHost
            )
        )
    }
}

