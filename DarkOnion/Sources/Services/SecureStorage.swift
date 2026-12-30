import Foundation
import Security
import CryptoKit
import UIKit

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

    static func loadDataWithStatus(account: String) -> (data: Data?, status: OSStatus) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return (nil, status) }
        return (result as? Data, status)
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
