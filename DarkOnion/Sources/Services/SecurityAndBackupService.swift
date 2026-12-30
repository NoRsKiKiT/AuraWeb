import Foundation
import CryptoKit
import CommonCrypto
import WebKit
import UIKit

// MARK: - Tracking Parameter Stripper (Clean Privacy URLs)

enum URLSanitizer {
    private static let exactTrackingKeys: Set<String> = [
        "fbclid", "gclid", "dclid", "yclid", "msclkid", "twclid", "ttclid",
        "igshid", "igsh", "si", "srsltid", "mc_cid", "mc_eid", "ref_src", "ref_url", "spm",
        "_hsenc", "_hsmi", "mkt_tok", "vero_id", "oly_anon_id", "oly_enc_id",
        "rb_clickid", "s_kwcid", "wickedid", "ns_mchannel", "ns_source",
        "ns_campaign", "ns_linkname", "ns_fee", "_ga", "_gl", "ved", "ei",
        "fb_action_ids", "fb_action_types", "fb_ref", "fb_source", "wbraid", "gbraid"
    ]

    static func stripTrackingParameters(from url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = comps.queryItems,
              !items.isEmpty else {
            return url
        }
        let filtered = items.filter { item in
            let k = item.name.lowercased()
            if k.hasPrefix("utm_") { return false }
            if exactTrackingKeys.contains(k) { return false }
            return true
        }
        guard filtered.count != items.count else { return url }
        comps.queryItems = filtered.isEmpty ? nil : filtered
        return comps.url ?? url
    }
}

// MARK: - WebKit & App Cache Size Inspector + Selective Clear

enum WebCacheService {
    static func calculateCacheSizeBytes() async -> Int64 {
        await Task.detached(priority: .utility) {
            let fm = FileManager.default
            var total: Int64 = 0
            // .cachesDirectory already includes URLCache's disk cache — don't double count it
            if let cachesURL = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
                total += directorySize(at: cachesURL, fm: fm)
            }
            if let lib = fm.urls(for: .libraryDirectory, in: .userDomainMask).first {
                let wkCache = lib.appendingPathComponent("WebKit/WebsiteData/Default", isDirectory: true)
                total += directorySize(at: wkCache, fm: fm)
            }
            return total
        }.value
    }

    private static func directorySize(at url: URL, fm: FileManager) -> Int64 {
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var sum: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]),
               vals.isRegularFile == true {
                sum += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
            }
        }
        return sum
    }

    static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }

    @MainActor
    static func clearWebCachesOnly() async {
        URLCache.shared.removeAllCachedResponses()
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeFetchCache,
            WKWebsiteDataTypeOfflineWebApplicationCache
        ]
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            WKWebsiteDataStore(forIdentifier: BrowserStore.shared.vaultDataStoreUUID).removeData(ofTypes: types, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
        BrowserStore.shared.clearCacheCommand?()
        if let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first {
            let contents = (try? FileManager.default.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? []
            for item in contents where !item.lastPathComponent.hasPrefix("Tor") {
                try? FileManager.default.removeItem(at: item)
            }
        }
    }
}

// MARK: - Portable Encrypted Backup Export / Import (AES-256-GCM + PBKDF2-SHA256)

struct AuraBackupEnvelope: Codable {
    var formatVersion: Int = 2
    var appName: String = "Aura Web"
    var createdAt: Date = Date()
    var encrypted: Bool
    var saltBase64: String?
    var payloadBase64: String
}

struct AuraBackupPayload: Codable {
    var favorites: [FavoriteItem]
    var readingList: [ReadingListItem]
    var customBridges: [TorBridge]
    var sitePreferences: [String: SitePreference]
    var defaultSearchEngine: String
    var themeMode: String
    var wallpaper: String
    var accentPalette: String
    var adBlockMode: String
    var cookieBannerMode: String
    var torMode: String
    var translationTarget: String
    var ocrSourceLanguage: String
    var bottomBarSize: String
    var favoriteColumns: Int
    var glassOpacity: Double
    var wallpaperBlur: Double
    var wallpaperOpacity: Double
    var stripTrackingParams: Bool
    var comicBrightnessDimmer: Double
    var comicTapTurnPages: Bool
    var hapticsStrength: String
    var uiSoundEnabled: Bool
    var reducedMotionOverride: Bool
    var uiFontWeightLevel: Int
    var uiFontScale: Double
}

@MainActor
enum AuraBackupService {
    private static let infoTag = Data("AuraWeb.Backup.v1".utf8)
    private static let pbkdf2Iterations: UInt32 = 310_000

    private static func deriveKeyLegacyHKDF(passphrase: String, salt: Data) -> SymmetricKey {
        let inputKey = SymmetricKey(data: Data(passphrase.utf8))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: inputKey,
            salt: salt,
            info: infoTag,
            outputByteCount: 32
        )
    }

    private static func deriveKeyPBKDF2(passphrase: String, salt: Data) throws -> SymmetricKey {
        let passData = Data(passphrase.utf8)
        var derived = [UInt8](repeating: 0, count: 32)
        let status: Int32 = passData.withUnsafeBytes { passBuf in
            salt.withUnsafeBytes { saltBuf in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passBuf.bindMemory(to: Int8.self).baseAddress,
                    passData.count,
                    saltBuf.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    pbkdf2Iterations,
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw NSError(domain: "AuraBackup", code: 5, userInfo: [NSLocalizedDescriptionKey: "Key derivation failed"])
        }
        return SymmetricKey(data: Data(derived))
    }

    static func exportBackupFile(passphrase: String) throws -> URL {
        let settings = AppSettings.shared
        let store = BrowserStore.shared
        let customBridges = BridgeStore.shared.bridges.filter(\.isCustom)

        let payload = AuraBackupPayload(
            favorites: store.favorites,
            readingList: store.readingList,
            customBridges: customBridges,
            sitePreferences: settings.sitePreferences,
            defaultSearchEngine: settings.defaultSearchEngine.rawValue,
            themeMode: settings.themeMode.rawValue,
            wallpaper: settings.wallpaper.rawValue,
            accentPalette: settings.accentPalette.rawValue,
            adBlockMode: settings.adBlockMode.rawValue,
            cookieBannerMode: settings.cookieBannerMode.rawValue,
            torMode: settings.torMode.rawValue,
            translationTarget: settings.translationTarget.rawValue,
            ocrSourceLanguage: settings.ocrSourceLanguage.rawValue,
            bottomBarSize: settings.bottomBarSize.rawValue,
            favoriteColumns: settings.favoriteColumns,
            glassOpacity: settings.glassOpacity,
            wallpaperBlur: settings.wallpaperBlur,
            wallpaperOpacity: settings.wallpaperOpacity,
            stripTrackingParams: settings.stripTrackingParams,
            comicBrightnessDimmer: settings.comicBrightnessDimmer,
            comicTapTurnPages: settings.comicTapTurnPages,
            hapticsStrength: settings.hapticsStrength.rawValue,
            uiSoundEnabled: settings.uiSoundEnabled,
            reducedMotionOverride: settings.reducedMotionOverride,
            uiFontWeightLevel: settings.uiFontWeightLevel,
            uiFontScale: settings.uiFontScale
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let plainData = try encoder.encode(payload)

        let cleanPass = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let envelope: AuraBackupEnvelope
        if cleanPass.isEmpty {
            envelope = AuraBackupEnvelope(
                formatVersion: 2,
                encrypted: false,
                saltBase64: nil,
                payloadBase64: plainData.base64EncodedString()
            )
        } else {
            var saltBytes = [UInt8](repeating: 0, count: 16)
            guard SecRandomCopyBytes(kSecRandomDefault, saltBytes.count, &saltBytes) == errSecSuccess else {
                throw NSError(domain: "AuraBackup", code: 6, userInfo: [NSLocalizedDescriptionKey: "Secure random generation failed"])
            }
            let salt = Data(saltBytes)
            let key = try deriveKeyPBKDF2(passphrase: cleanPass, salt: salt)
            let sealed = try AES.GCM.seal(plainData, using: key)
            guard let combined = sealed.combined else {
                throw NSError(domain: "AuraBackup", code: 1, userInfo: [NSLocalizedDescriptionKey: "Encryption failed"])
            }
            envelope = AuraBackupEnvelope(
                formatVersion: 2,
                encrypted: true,
                saltBase64: salt.base64EncodedString(),
                payloadBase64: combined.base64EncodedString()
            )
        }

        let envData = try encoder.encode(envelope)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd_HHmm"
        let filename = "AuraWeb_\(df.string(from: Date())).aurabackup"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try envData.write(to: outURL, options: [.atomic, .completeFileProtection])
        return outURL
    }

    static func peekIsEncrypted(url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let fileSize = attrs?[.size] as? Int64, fileSize > 10 * 1024 * 1024 { return false }
        guard let data = try? Data(contentsOf: url), data.count <= 10 * 1024 * 1024 else { return false }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(AuraBackupEnvelope.self, from: data))?.encrypted ?? false
    }

    static func importBackupFile(url: URL, passphrase: String) throws -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        if let fileSize = attrs?[.size] as? Int64, fileSize > 10 * 1024 * 1024 {
            throw NSError(domain: "AuraBackup", code: 4, userInfo: [NSLocalizedDescriptionKey: L10n.t("Файл резервной копии слишком большой (>10 МБ)", "Backup file exceeds 10 MB limit")])
        }
        let data = try Data(contentsOf: url)
        guard data.count <= 10 * 1024 * 1024 else {
            throw NSError(domain: "AuraBackup", code: 4, userInfo: [NSLocalizedDescriptionKey: L10n.t("Файл резервной копии слишком большой (>10 МБ)", "Backup file exceeds 10 MB limit")])
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let envelope = try dec.decode(AuraBackupEnvelope.self, from: data)
        guard let rawPayload = Data(base64Encoded: envelope.payloadBase64) else {
            throw NSError(domain: "AuraBackup", code: 2, userInfo: [NSLocalizedDescriptionKey: L10n.t("Повреждённый файл копии", "Corrupted backup file")])
        }

        let plainData: Data
        if envelope.encrypted {
            let cleanPass = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let saltB64 = envelope.saltBase64,
                  let salt = Data(base64Encoded: saltB64),
                  salt.count >= 16,
                  !cleanPass.isEmpty else {
                throw NSError(domain: "AuraBackup", code: 3, userInfo: [NSLocalizedDescriptionKey: L10n.t("Введите пароль расшифровки", "Enter decryption password")])
            }
            let key: SymmetricKey = envelope.formatVersion >= 2
                ? try deriveKeyPBKDF2(passphrase: cleanPass, salt: salt)
                : deriveKeyLegacyHKDF(passphrase: cleanPass, salt: salt)
            let box = try AES.GCM.SealedBox(combined: rawPayload)
            plainData = try AES.GCM.open(box, using: key)
        } else {
            plainData = rawPayload
        }

        let payload = try dec.decode(AuraBackupPayload.self, from: plainData)
        let settings = AppSettings.shared
        let store = BrowserStore.shared

        let safeFavorites = payload.favorites.filter { item in
            guard let u = URL(string: item.urlString), let scheme = u.scheme?.lowercased() else { return false }
            return scheme == "http" || scheme == "https"
        }
        store.favorites = safeFavorites
        store.saveFavorites()
        store.readingList = payload.readingList.filter { item in
            guard let u = URL(string: item.urlString), let scheme = u.scheme?.lowercased() else { return false }
            return scheme == "http" || scheme == "https"
        }
        store.saveReadingList()

        var cleanPrefs: [String: SitePreference] = [:]
        for (k, var pref) in payload.sitePreferences {
            let host = k.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !host.isEmpty else { continue }
            if let zoom = pref.pageZoom {
                pref.pageZoom = min(2.0, max(0.5, zoom))
            }
            cleanPrefs[host] = pref
        }
        settings.sitePreferences = cleanPrefs

        var addedBridges = 0
        if !payload.customBridges.isEmpty {
            let lines = payload.customBridges.prefix(100).map(\.rawLine).joined(separator: "\n")
            addedBridges = BridgeStore.shared.addCustomBridges(text: lines)
        }
        if let eng = SearchEngine(rawValue: payload.defaultSearchEngine) { settings.defaultSearchEngine = eng }
        if let tm = AppThemeMode(rawValue: payload.themeMode) { settings.themeMode = tm }
        if let wp = WallpaperOption(rawValue: payload.wallpaper) { settings.wallpaper = wp }
        if let acc = AppAccentPalette(rawValue: payload.accentPalette) { settings.accentPalette = acc }
        if let ab = AdBlockMode(rawValue: payload.adBlockMode) { settings.adBlockMode = ab }
        if let cb = CookieBannerMode(rawValue: payload.cookieBannerMode) { settings.cookieBannerMode = cb }
        if let tm = TorMode(rawValue: payload.torMode) { settings.torMode = tm }
        if let tl = TranslationLanguage(rawValue: payload.translationTarget) { settings.translationTarget = tl }
        if let ol = OCRSourceLanguage(rawValue: payload.ocrSourceLanguage) { settings.ocrSourceLanguage = ol }
        if let bs = BottomBarSize(rawValue: payload.bottomBarSize) { settings.bottomBarSize = bs }
        settings.favoriteColumns = payload.favoriteColumns == 3 ? 3 : 4
        settings.glassOpacity = min(1.0, max(0.05, payload.glassOpacity))
        settings.wallpaperBlur = min(40.0, max(0.0, payload.wallpaperBlur))
        settings.wallpaperOpacity = min(1.0, max(0.0, payload.wallpaperOpacity))
        settings.stripTrackingParams = payload.stripTrackingParams
        settings.comicBrightnessDimmer = min(0.85, max(0.0, payload.comicBrightnessDimmer))
        settings.comicTapTurnPages = payload.comicTapTurnPages
        if let hs = HapticsStrength(rawValue: payload.hapticsStrength) { settings.hapticsStrength = hs }
        settings.uiSoundEnabled = payload.uiSoundEnabled
        settings.reducedMotionOverride = payload.reducedMotionOverride
        settings.uiFontWeightLevel = min(3, max(0, payload.uiFontWeightLevel))
        settings.uiFontScale = min(1.35, max(0.85, payload.uiFontScale))

        return L10n.t(
            "Восстановлено: закладок \(safeFavorites.count), правил \(cleanPrefs.count), новых мостов \(addedBridges)",
            "Restored \(safeFavorites.count) favorites, \(cleanPrefs.count) rules, \(addedBridges) new bridges"
        )
    }
}
