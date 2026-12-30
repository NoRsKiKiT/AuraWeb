import SwiftUI
import UIKit
import AVFoundation

// Shake-to-Panic notification bridge
extension Notification.Name {
    static let darkOnionDeviceDidShake = Notification.Name("darkOnionDeviceDidShake")
}

extension UIWindow {
    open override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        if motion == .motionShake {
            NotificationCenter.default.post(name: .darkOnionDeviceDidShake, object: nil)
        }
    }
}

@main
struct DarkOnionApp: App {
    @StateObject private var settings = AppSettings.shared
    @StateObject private var tor = TorManager.shared
    @StateObject private var bridgeStore = BridgeStore.shared
    @StateObject private var browser = BrowserStore.shared
    @StateObject private var vaultAuth = VaultAuthManager.shared
    @StateObject private var wpTheme = WallpaperThemeEngine.shared
    @Environment(\.scenePhase) private var scenePhase

    init() {
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            // Audio session best-effort for background Picture-in-Picture
        }
    }

    var body: some Scene {
        WindowGroup {
            RootBrowserView(
                store: browser,
                tor: tor,
                bridgeStore: bridgeStore,
                settings: settings,
                vaultAuth: vaultAuth
            )
            .tint(wpTheme.activeAccent)
            .onAppear {
                wpTheme.refresh(for: settings.wallpaper, customPath: settings.customWallpaperPath, fallbackAccent: settings.accentPalette, useWallpaperHue: settings.autoAccentFromWallpaper)
            }
            .onChange(of: settings.wallpaper) { _, wp in
                wpTheme.refresh(for: wp, customPath: settings.customWallpaperPath, fallbackAccent: settings.accentPalette, useWallpaperHue: settings.autoAccentFromWallpaper)
            }
            .onChange(of: settings.customWallpaperPath) { _, p in
                wpTheme.refresh(for: settings.wallpaper, customPath: p, fallbackAccent: settings.accentPalette, useWallpaperHue: settings.autoAccentFromWallpaper)
            }
            .onChange(of: settings.accentPalette) { _, acc in
                wpTheme.refresh(for: settings.wallpaper, customPath: settings.customWallpaperPath, fallbackAccent: acc, useWallpaperHue: settings.autoAccentFromWallpaper)
            }
            .onChange(of: settings.autoAccentFromWallpaper) { _, autoHue in
                wpTheme.refresh(for: settings.wallpaper, customPath: settings.customWallpaperPath, fallbackAccent: settings.accentPalette, useWallpaperHue: autoHue)
            }
            .task {
                // Pre-compile all Aura Block rule lists once on launch
                _ = await ContentBlockerService.shared.loadRuleList(mode: .standard)
                _ = await ContentBlockerService.shared.loadRuleList(mode: .premium)
                _ = await ContentBlockerService.shared.loadMinerRuleList()
                _ = await ContentBlockerService.shared.loadSocialRuleList()
                _ = await ContentBlockerService.shared.loadMalwareRuleList()
                _ = await ContentBlockerService.shared.reloadUserBlocklist(domains: settings.customBlockedDomains)

                // Refresh RU bridges in background if stale
                if settings.autoUpdateBridges {
                    let stale = bridgeStore.lastUpdatedAt.map { Date().timeIntervalSince($0) > 6 * 3600 } ?? true
                    if stale {
                        Task { await bridgeStore.updateFromNetwork(silent: true) }
                    }
                }
                if settings.hasCompletedOnboarding && settings.autoConnectTor && tor.phase == .disconnected {
                    tor.connect()
                }
                // Pre-warm lightweight stores & icon asset after first frame so tapping Settings opens instantaneously
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    _ = OfflineArchiveManager.shared
                    _ = VaultMediaStore.shared
                    _ = UpdateCheckerService.shared
                    _ = UIImage(named: settings.selectedAppIcon.previewAsset)?.preparingForDisplay()
                }
            }
            .onOpenURL { url in
                guard settings.hasCompletedOnboarding else { return }
                handleIncomingURL(url)
            }
            .onReceive(NotificationCenter.default.publisher(for: .darkOnionDeviceDidShake)) { _ in
                guard settings.hasCompletedOnboarding, settings.panicShakeEnabled else { return }
                browser.triggerPanicAction()
            }
            .onChange(of: scenePhase) { _, newPhase in
                guard settings.hasCompletedOnboarding else { return }
                vaultAuth.handleScenePhaseChange(
                    isActive: newPhase == .active,
                    isBackground: newPhase == .background
                )
                if newPhase == .inactive {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    browser.autoEnterPiPIfPlayingCommand?()
                } else if newPhase == .active {
                    tor.refreshVPNStatus()
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 700_000_000)
                        tor.refreshVPNStatus()
                    }
                } else if newPhase == .background {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    browser.autoEnterPiPIfPlayingCommand?()
                    browser.flushPendingSaves()
                    PasswordManagerService.shared.lock()
                    if settings.clearDataOnExit {
                        Task { await browser.wipeAllBrowsingData(includeVault: false) }
                    }
                }
            }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard settings.hasCompletedOnboarding else { return }
        if url.scheme?.lowercased() == "darkonion" {
            switch url.host?.lowercased() {
            case "search":
                browser.addressInput = browser.activeTab?.urlString ?? ""
                browser.isEditingAddress = true
                Haptics.light()
                return
            case "voice":
                browser.voiceSearchRequested = true
                Haptics.light()
                return
            case "privacy":
                browser.showPrivacySheet = true
                Haptics.light()
                return
            case "tor-toggle":
                tor.toggleConnection()
                browser.showTorSheet = true
                return
            case "tor-connect":
                tor.connect()
                browser.showTorSheet = true
                return
            case "tor-new-circuit":
                tor.requestNewCircuit()
                browser.showToast(L10n.t("Новая цепочка Tor…", "New Tor circuit…"), symbol: "arrow.triangle.2.circlepath", style: .info)
                return
            case "tor-open":
                browser.showTorSheet = true
                return
            default:
                if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                   let target = comps.queryItems?.first(where: { $0.name == "url" })?.value,
                   let parsed = URL(string: target),
                   let scheme = parsed.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    browser.openInput(parsed.absoluteString, inNewTab: true)
                }
                return
            }
        }
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            browser.openInput(url.absoluteString, inNewTab: true)
        }
    }
}
