import Foundation
import LocalAuthentication
import Combine

extension Notification.Name {
    static let darkOnionLockLocalStorage = Notification.Name("darkOnionLockLocalStorage")
}

@MainActor
final class VaultAuthManager: ObservableObject {
    static let shared = VaultAuthManager()

    @Published private(set) var isUnlocked: Bool = false
    @Published private(set) var isIncognitoUnlocked: Bool = false
    @Published var lastError: String?
    @Published var showPrivacyShield: Bool = false

    private var backgroundedAt: Date?

    private init() {}

    func lock() {
        isUnlocked = false
        isIncognitoUnlocked = false
        lastError = nil
        BrowserStore.shared.purgeSensitiveSnapshots(scopes: [.incognito, .vault])
        WebViewPool.shared.evictScope(.incognito)
        WebViewPool.shared.evictScope(.vault)
        NotificationCenter.default.post(name: .darkOnionLockLocalStorage, object: nil)
    }

    func lockVaultOnly() {
        isUnlocked = false
        lastError = nil
        BrowserStore.shared.purgeSensitiveSnapshots(scopes: [.vault])
        WebViewPool.shared.evictScope(.vault)
    }

    func lockIncognitoOnly() {
        isIncognitoUnlocked = false
        lastError = nil
        BrowserStore.shared.purgeSensitiveSnapshots(scopes: [.incognito])
        WebViewPool.shared.evictScope(.incognito)
    }

    func unlockIncognitoFromAuthorizedVault() {
        guard isUnlocked else { return }
        isIncognitoUnlocked = true
        lastError = nil
    }

    private var isAuthenticating = false

    func handleScenePhaseChange(isActive: Bool, isBackground: Bool) {
        let settings = AppSettings.shared
        if isBackground {
            backgroundedAt = Date()
            if settings.appSwitcherPrivacyBlur {
                showPrivacyShield = true
            }
            if settings.vaultAutoLockTimeout == .immediate {
                lock()
            }
        } else if !isActive {
            // Avoid locking local storage or flashing the disguise sheet during Face ID / PhotosPicker / Control Center
            if settings.appSwitcherPrivacyBlur && !isAuthenticating {
                showPrivacyShield = true
            }
        } else {
            showPrivacyShield = false
            if let bgDate = backgroundedAt, settings.vaultFaceIDEnabled {
                let elapsed = Date().timeIntervalSince(bgDate)
                if elapsed >= Double(settings.vaultAutoLockTimeout.rawValue) {
                    lock()
                }
            }
            backgroundedAt = nil
        }
    }

    var biometryLabel: String {
        let ctx = LAContext()
        var err: NSError?
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Код-пароль"
        }
    }

    func authenticate(reason: String? = nil) async -> Bool {
        let ok = await evaluateBiometry(reason: reason ?? L10n.t("Откройте приватную папку", "Unlock Private Folder"))
        if ok {
            isUnlocked = true
        }
        return ok
    }

    func authenticateIncognito() async -> Bool {
        let ok = await evaluateBiometry(reason: L10n.t("Доступ к частным вкладкам", "Unlock Private Browsing"))
        if ok {
            isIncognitoUnlocked = true
        }
        return ok
    }

    func authenticateLocalStorage() async -> Bool {
        let ok = await evaluateBiometry(reason: L10n.t("Доступ к локальному хранилищу", "Unlock local storage"))
        if ok {
            isUnlocked = true
        }
        return ok
    }

    private func evaluateBiometry(reason: String) async -> Bool {
        let settings = AppSettings.shared
        if !settings.vaultFaceIDEnabled {
            return true
        }
        guard !isAuthenticating else { return false }
        isAuthenticating = true
        defer { isAuthenticating = false }

        let context = LAContext()
        context.localizedCancelTitle = "Отмена"
        context.localizedFallbackTitle = "Код-пароль"
        var error: NSError?

        let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
            ? .deviceOwnerAuthentication
            : .deviceOwnerAuthenticationWithBiometrics

        guard context.canEvaluatePolicy(policy, error: &error) else {
            lastError = "На устройстве не настроен Face ID или код-пароль."
            return false
        }

        do {
            let success = try await context.evaluatePolicy(policy, localizedReason: reason)
            if success {
                lastError = nil
                Haptics.success()
            }
            return success
        } catch let laError as LAError {
            if laError.code != .userCancel && laError.code != .appCancel {
                lastError = laError.localizedDescription
                Haptics.error()
            }
            return false
        } catch {
            lastError = error.localizedDescription
            Haptics.error()
            return false
        }
    }
}
