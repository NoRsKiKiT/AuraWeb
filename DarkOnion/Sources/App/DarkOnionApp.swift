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

    private static let bootCrashKey = "AuraWeb.BootCrashStreak"
    private let recoveredFromCrashLoop: Bool

    init() {
        let defaults = UserDefaults.standard
        let priorStreak = defaults.integer(forKey: Self.bootCrashKey)
        defaults.set(priorStreak + 1, forKey: Self.bootCrashKey)
        // Flush immediately so a SIGABRT during _firstCommitBlock (e.g. 0.2s after launch) persists the streak
        defaults.synchronize()

        let recovered = (priorStreak >= 2)
        self.recoveredFromCrashLoop = recovered
        if recovered {
            TorManager.shared.recoverCorruptStateForSafeBoot()
            BrowserStore.shared.recoverToSafeStartTab()
        }
        configureAudioSession(allowAirPlay: !(AppSettings.shared.blockAirPlayInTor && TorManager.shared.torSessionWanted))
    }

    private func configureAudioSession(allowAirPlay: Bool) {
        do {
            let options: AVAudioSession.CategoryOptions = allowAirPlay ? [.allowAirPlay] : []
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: options)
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
            .onChange(of: tor.torSessionWanted) { _, wanted in
                configureAudioSession(allowAirPlay: !(settings.blockAirPlayInTor && wanted))
            }
            .onChange(of: settings.blockAirPlayInTor) { _, block in
                configureAudioSession(allowAirPlay: !(block && tor.torSessionWanted))
            }
            .task {
                if recoveredFromCrashLoop {
                    browser.showToast(
                        L10n.t("Восстановление после сбоя (защита активна)", "Recovered safely (protection active)"),
                        symbol: "checkmark.shield.fill",
                        style: .warning
                    )
                }

                // Pre-compile all Aura Block rule lists once on launch (deduplicated & timeout-guarded)
                _ = await ContentBlockerService.shared.loadRuleList(mode: .standard)
                _ = await ContentBlockerService.shared.loadRuleList(mode: .premium)
                _ = await ContentBlockerService.shared.loadMinerRuleList()
                _ = await ContentBlockerService.shared.loadSocialRuleList()
                _ = await ContentBlockerService.shared.loadMalwareRuleList()
                _ = await ContentBlockerService.shared.reloadUserBlocklist(domains: settings.customBlockedDomains)

                // Never emit unrequested third-party bridge refresh traffic before Tor is connected;
                // auto-refresh silently only over a live Tor proxy.
                if settings.autoUpdateBridges && tor.hasLiveProxy {
                    let stale = bridgeStore.lastUpdatedAt.map { Date().timeIntervalSince($0) > 6 * 3600 } ?? true
                    if stale {
                        Task { await bridgeStore.updateFromNetwork(silent: true) }
                    }
                }
                if !recoveredFromCrashLoop && settings.hasCompletedOnboarding && settings.autoConnectTor && tor.phase == .disconnected {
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
                // Clear crash-loop streak after surviving 4s stably
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    UserDefaults.standard.set(0, forKey: Self.bootCrashKey)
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
                    if !(settings.blockAirPlayInTor && tor.torSessionWanted) {
                        browser.autoEnterPiPIfPlayingCommand?()
                    }
                } else if newPhase == .active {
                    tor.refreshVPNStatus()
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 700_000_000)
                        tor.refreshVPNStatus()
                    }
                } else if newPhase == .background {
                    try? AVAudioSession.sharedInstance().setActive(true)
                    if !(settings.blockAirPlayInTor && tor.torSessionWanted) {
                        browser.autoEnterPiPIfPlayingCommand?()
                    }
                    browser.flushPendingSaves()
                    PasswordManagerService.shared.lock()
                    if settings.clearDataOnExit {
                        var bgTask: UIBackgroundTaskIdentifier = .invalid
                        bgTask = UIApplication.shared.beginBackgroundTask(withName: "AuraWebClearData") {
                            if bgTask != .invalid {
                                UIApplication.shared.endBackgroundTask(bgTask)
                                bgTask = .invalid
                            }
                        }
                        Task { @MainActor in
                            await browser.wipeAllBrowsingData(includeVault: false)
                            if bgTask != .invalid {
                                UIApplication.shared.endBackgroundTask(bgTask)
                                bgTask = .invalid
                            }
                        }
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
            case "tor-open":
                browser.showTorSheet = true
                return
            // tor-toggle, tor-connect, tor-new-circuit intentionally removed: Tor is controlled strictly from app UI.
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
