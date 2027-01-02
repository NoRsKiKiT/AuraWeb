import SwiftUI
import WebKit
import UIKit

// MARK: - RAM-Only LRU WKWebView Pool (Instant Safari-style tab switching, zero disk cache)

@MainActor
final class WebViewPool {
    static let shared = WebViewPool()

    final class Entry {
        let tabID: UUID
        let scope: TabScope
        let securitySignature: String
        let webView: WKWebView
        let coordinator: WebViewContainer.TabCoordinator
        var lastUsedAt: Date = Date()

        init(tabID: UUID, scope: TabScope, securitySignature: String, webView: WKWebView, coordinator: WebViewContainer.TabCoordinator) {
            self.tabID = tabID
            self.scope = scope
            self.securitySignature = securitySignature
            self.webView = webView
            self.coordinator = coordinator
        }
    }

    private let maxEntries = 6
    private var entries: [UUID: Entry] = [:]
    private var lruOrder: [UUID] = []
    private var activeTabID: UUID?
    private var currentSecuritySignature: String = ""
    private nonisolated(unsafe) var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.trimForMemoryWarning()
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    func syncSecuritySignature(_ sig: String) {
        if !currentSecuritySignature.isEmpty && currentSecuritySignature != sig {
            purgeAll(reason: "security-change")
        }
        currentSecuritySignature = sig
    }

    func entry(for tabID: UUID) -> Entry? {
        entries[tabID]
    }

    func activate(tabID: UUID?) {
        if let prev = activeTabID, prev != tabID {
            entries[prev]?.coordinator.isActiveEntry = false
        }
        activeTabID = tabID
        if let tabID, let e = entries[tabID] {
            e.coordinator.isActiveEntry = true
            touch(tabID: tabID)
        }
    }

    func store(_ entry: Entry) {
        if let existing = entries[entry.tabID] {
            teardown(existing)
        }
        entries[entry.tabID] = entry
        touch(tabID: entry.tabID)
        evictOverflowIfNeeded()
    }

    func touch(tabID: UUID) {
        lruOrder.removeAll { $0 == tabID }
        lruOrder.append(tabID)
        entries[tabID]?.lastUsedAt = Date()
    }

    func evict(tabID: UUID) {
        lruOrder.removeAll { $0 == tabID }
        if activeTabID == tabID { activeTabID = nil }
        if let entry = entries.removeValue(forKey: tabID) {
            teardown(entry)
        }
    }

    func evictScope(_ scope: TabScope) {
        let targets = entries.values.filter { $0.scope == scope }.map(\.tabID)
        guard !targets.isEmpty else { return }
        for id in targets { evict(tabID: id) }
        TorManager.shared.appendLog("WebViewPool evictScope (count=\(targets.count))")
    }

    func purgeAll(reason: String) {
        let count = entries.count
        let all = Array(entries.values)
        entries.removeAll()
        lruOrder.removeAll()
        activeTabID = nil
        for entry in all {
            teardown(entry)
        }
        if count > 0 {
            TorManager.shared.appendLog("WebViewPool purgeAll (\(reason), count=\(count))")
        }
    }

    private func evictOverflowIfNeeded() {
        while lruOrder.count > maxEntries {
            guard let victimID = lruOrder.first(where: { $0 != activeTabID }) else { break }
            evict(tabID: victimID)
        }
    }

    private func trimForMemoryWarning() {
        let victims = lruOrder.filter { $0 != activeTabID }
        guard !victims.isEmpty else { return }
        for id in victims { evict(tabID: id) }
        TorManager.shared.appendLog("WebViewPool memoryWarning trimmed=\(victims.count)")
    }

    private func teardown(_ entry: Entry) {
        entry.coordinator.isActiveEntry = false
        entry.coordinator.invalidateObservers()
        let ucc = entry.webView.configuration.userContentController
        ucc.removeScriptMessageHandler(forName: "darkOnionStats", contentWorld: .page)
        ucc.removeScriptMessageHandler(forName: "darkOnionClient", contentWorld: .defaultClient)
        entry.webView.scrollView.delegate = nil
        entry.webView.navigationDelegate = nil
        entry.webView.uiDelegate = nil
        entry.webView.stopLoading()
        entry.webView.removeFromSuperview()
        if BrowserStore.shared.boundWebViewID == ObjectIdentifier(entry.webView) {
            BrowserStore.shared.boundWebViewID = nil
            BrowserStore.shared.passwordFieldFocused = false
        }
    }
}

final class WebViewPoolHostView: UIView {
    private weak var displayedWebView: WKWebView?

    func display(_ webView: WKWebView?) {
        if displayedWebView === webView {
            if let webView {
                if webView.superview !== self {
                    webView.frame = bounds
                    webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                    addSubview(webView)
                }
                webView.isHidden = false
                bringSubviewToFront(webView)
            }
            return
        }
        displayedWebView?.isHidden = true
        displayedWebView = webView
        guard let webView else { return }
        if webView.superview !== self {
            webView.frame = bounds
            webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(webView)
        }
        webView.isHidden = false
        bringSubviewToFront(webView)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        for sub in subviews {
            if sub.frame != bounds {
                sub.frame = bounds
            }
        }
    }
}

struct WebViewContainer: UIViewRepresentable {
    let activeTab: TabItem?
    let activeURL: URL?
    let bottomBarInset: CGFloat
    let proxyGeneration: UUID
    @ObservedObject var store: BrowserStore
    @ObservedObject var tor: TorManager
    @ObservedObject var settings: AppSettings

    func makeCoordinator() -> HostBridge { HostBridge() }
    final class HostBridge {}

    static func securitySignature(tor: TorManager, settings: AppSettings) -> String {
        "\(tor.socksPort)|\(tor.circuitResetEpoch)|\(tor.proxyGeneration.uuidString)|\(tor.hasLiveProxy ? 1 : 0)|\(tor.shouldBlockClearnetRequests ? 1 : 0)|\(tor.torSessionWanted ? 1 : 0)|\(settings.lockdownModeInTor ? 1 : 0)|\(settings.lockdownModeAlways ? 1 : 0)|\(settings.securityLevel.rawValue)"
    }

    static func isAllowedLocalFileURL(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        let allowedArchive = OfflineArchiveManager.shared.directory.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let allowedDownloads = DownloadsManager.shared.downloadsDirectory.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        return path.hasPrefix(allowedArchive) || path.hasPrefix(allowedDownloads)
    }

    static func isSafeFetchTarget(_ url: URL, activeHost: String?) -> Bool {
        SafeCrossHostRedirectDelegate.isSafeFetchTarget(url, activeHost: activeHost)
    }

    private static var lockdownModeDisabledByOSException = false
    private static var lockdownModeProbeCompleted = false

    @MainActor
    static func applyLockdownModeSafely(to preferences: WKWebpagePreferences, enabled: Bool) {
        // iOS 27.3 raises NSInternalInconsistencyException when setting lockdownModeEnabled = false
        // without com.apple.developer.web-browser entitlement. Only ever pass true when Tor/Lockdown is requested.
        guard enabled, !lockdownModeDisabledByOSException else { return }
        if !lockdownModeProbeCompleted {
            lockdownModeProbeCompleted = true
            let probe = WKWebpagePreferences()
            if let probeErr = DarkOnionSafeSetLockdownMode(probe, true) {
                lockdownModeDisabledByOSException = true
                TorManager.shared.appendLog("LockdownMode NSException (\(probeErr)) — защита Tor активна через JS/RuleList/Kill-Switch")
                return
            }
            TorManager.shared.appendLog("LockdownMode probe OK (true)")
        }
        if let err = DarkOnionSafeSetLockdownMode(preferences, true) {
            lockdownModeDisabledByOSException = true
            TorManager.shared.appendLog("LockdownMode NSException (\(err)) — защита Tor активна через JS/RuleList/Kill-Switch")
        }
    }

    private static func themeHostBackground(settings: AppSettings) -> UIColor {
        ThemePalette.isLight
            ? UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)
            : (settings.pureOLEDBlack ? .black : UIColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1))
    }

    func makeUIView(context: Context) -> WebViewPoolHostView {
        let host = WebViewPoolHostView()
        host.backgroundColor = Self.themeHostBackground(settings: settings)
        host.isOpaque = true
        return host
    }

    func updateUIView(_ host: WebViewPoolHostView, context: Context) {
        host.backgroundColor = Self.themeHostBackground(settings: settings)
        let secSig = Self.securitySignature(tor: tor, settings: settings)
        WebViewPool.shared.syncSecuritySignature(secSig)

        guard let tab = activeTab, let url = activeURL else {
            WebViewPool.shared.activate(tabID: nil)
            host.display(nil)
            return
        }

        if tor.shouldBlockClearnetRequests || (tab.isOnion && !tor.hasLiveProxy) {
            WebViewPool.shared.activate(tabID: nil)
            host.display(nil)
            return
        }

        let targetBottomInset = max(72, bottomBarInset)

        if let existing = WebViewPool.shared.entry(for: tab.id),
           existing.scope == tab.scope,
           existing.securitySignature == secSig {
            let coord = existing.coordinator
            let wv = existing.webView
            let wasAlreadyActive = coord.isActiveEntry
            coord.parent = self
            coord.tabSnapshot = tab
            coord.currentTabURL = url
            let bg = Self.themeHostBackground(settings: settings)
            wv.backgroundColor = bg
            wv.scrollView.backgroundColor = bg
            wv.scrollView.indicatorStyle = ThemePalette.isLight ? .black : .white
            if abs(wv.scrollView.contentInset.bottom - targetBottomInset) > 1 {
                wv.scrollView.contentInset.bottom = targetBottomInset
                wv.scrollView.verticalScrollIndicatorInsets.bottom = targetBottomInset
            }
            wv.scrollView.refreshControl?.isEnabled = settings.pullToRefreshEnabled

            WebViewPool.shared.activate(tabID: tab.id)
            host.display(wv)

            if !wasAlreadyActive || store.boundWebViewID != ObjectIdentifier(wv) {
                coord.attachHandlers(to: wv)
                syncStoreState(from: existing)
            }

            if coord.lastRequestedURLString != url.absoluteString {
                coord.lastRequestedURLString = url.absoluteString
                if wv.url?.absoluteString != url.absoluteString {
                    if url.isFileURL {
                        if Self.isAllowedLocalFileURL(url) {
                            wv.configuration.defaultWebpagePreferences.allowsContentJavaScript = false
                            wv.loadFileURL(url, allowingReadAccessTo: url)
                        }
                    } else if !tor.shouldBlockClearnetRequests {
                        TorManager.shared.appendLog("WKWebView navigate existing (port=\(tor.socksPort))")
                        wv.load(URLRequest(url: url))
                    }
                }
            }

            let pref = settings.preference(for: wv.url?.host ?? url.host)
            let desktop = pref.desktopMode ?? tab.desktopMode
            let mobileAdapt = !desktop
            if coord.lastDesktopState != desktop {
                coord.lastDesktopState = desktop
                coord.lastMobileAdaptState = mobileAdapt
                wv.customUserAgent = Self.userAgent(desktop: desktop, randomize: settings.randomizeUserAgent)
                wv.configuration.defaultWebpagePreferences.preferredContentMode = desktop ? .desktop : .mobile
                wv.reload()
            } else if coord.lastMobileAdaptState != mobileAdapt {
                coord.lastMobileAdaptState = mobileAdapt
                wv.evaluateJavaScript(ContentBlockerService.mobileViewportAdaptScriptSource(enabled: mobileAdapt), in: nil, in: .defaultClient, completionHandler: nil)
            }
            return
        }

        // Pool miss (or stale scope/securitySignature): build a fresh isolated WKWebView
        let coord = TabCoordinator(self, tab: tab, url: url)
        let (webView, pendingRules) = buildWebView(tab: tab, url: url, coordinator: coord)
        webView.scrollView.contentInset.bottom = targetBottomInset
        webView.scrollView.verticalScrollIndicatorInsets.bottom = targetBottomInset
        let initPref = settings.preference(for: url.host)
        coord.currentTabID = tab.id
        coord.lastRequestedURLString = url.absoluteString
        coord.lastCircuitResetEpoch = tor.circuitResetEpoch
        coord.lastSocksPort = tor.socksPort
        coord.lastDesktopState = initPref.desktopMode ?? tab.desktopMode
        coord.lastMobileAdaptState = !(initPref.desktopMode ?? tab.desktopMode)

        let entry = WebViewPool.Entry(
            tabID: tab.id,
            scope: tab.scope,
            securitySignature: secSig,
            webView: webView,
            coordinator: coord
        )
        WebViewPool.shared.store(entry)
        WebViewPool.shared.activate(tabID: tab.id)
        host.display(webView)
        coord.attachHandlers(to: webView)
        syncStoreState(from: entry)

        let targetURL = url
        let loadTarget: @MainActor (WKWebView) -> Void = { wv in
            if targetURL.isFileURL {
                guard Self.isAllowedLocalFileURL(targetURL) else { return }
                wv.configuration.defaultWebpagePreferences.allowsContentJavaScript = false
                wv.loadFileURL(targetURL, allowingReadAccessTo: targetURL)
            } else {
                let blocked = coord.parent.tor.shouldBlockClearnetRequests
                guard !blocked else {
                    TorManager.shared.appendLog("WKWebView loadTarget skipped (kill-switch)")
                    return
                }
                TorManager.shared.appendLog("WKWebView loadTarget issued (port=\(coord.parent.tor.socksPort))")
                wv.load(URLRequest(url: targetURL))
            }
        }
        if pendingRules.isEmpty {
            loadTarget(webView)
        } else {
            let ucc = webView.configuration.userContentController
            let expectedTabID = tab.id
            let totalRules = pendingRules.count
            let startAt = CFAbsoluteTimeGetCurrent()
            Task { @MainActor [weak webView, weak ucc, weak coord] in
                guard let webView, let ucc, let coord else { return }
                var attached = 0
                await withTaskGroup(of: WKContentRuleList?.self) { group in
                    for loader in pendingRules {
                        group.addTask { await loader() }
                    }
                    for await list in group {
                        if let list {
                            ucc.add(list)
                            attached += 1
                        }
                    }
                }
                let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - startAt) * 1000.0).rounded())
                TorManager.shared.appendLog("pendingRules done (attached=\(attached)/\(totalRules), \(elapsedMs)ms)")
                if webView.navigationDelegate != nil && coord.currentTabID == expectedTabID {
                    loadTarget(webView)
                }
            }
        }
    }

    private func syncStoreState(from entry: WebViewPool.Entry) {
        let storeRef = store
        Task { @MainActor [weak entry] in
            guard let entry, entry.coordinator.isActiveEntry else { return }
            let wv = entry.webView
            let scheme = wv.url?.scheme?.lowercased() ?? ""
            storeRef.isLoading = wv.isLoading
            storeRef.loadProgress = wv.isLoading ? wv.estimatedProgress : 0
            storeRef.canGoBack = wv.canGoBack
            storeRef.canGoForward = wv.canGoForward
            storeRef.isPageTranslated = entry.coordinator.lastKnownTranslatedState
            if scheme == "http" || scheme == "https" {
                storeRef.activePageHasOnlySecureContent = wv.hasOnlySecureContent && scheme == "https"
            } else {
                storeRef.activePageHasOnlySecureContent = true
            }
        }
    }

    static func dismantleUIView(_ host: WebViewPoolHostView, coordinator: HostBridge) {
        // Pool entries stay alive in RAM across temporary view updates and are purged explicitly on tab close, lock, memory warning, or Tor/security change.
        host.display(nil)
    }

    private func buildWebView(tab: TabItem, url: URL, coordinator: TabCoordinator) -> (WKWebView, [() async -> WKContentRuleList?]) {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.dataDetectorTypes = settings.dataDetectorsEnabled ? [.phoneNumber, .link, .calendarEvent] : []

        let dataStore: WKWebsiteDataStore
        let proxyCfg = tor.activeProxyConfiguration
        if let proxyCfg {
            // Never mutate WKWebsiteDataStore.default().proxyConfigurations:
            // WebKit ignores updated proxies on pooled clearnet connections.
            dataStore = WKWebsiteDataStore.nonPersistent()
            dataStore.proxyConfigurations = [proxyCfg]
        } else {
            switch tab.scope {
            case .incognito: dataStore = WKWebsiteDataStore.nonPersistent()
            case .vault:
                dataStore = settings.vaultPersistCookies
                    ? WKWebsiteDataStore(forIdentifier: store.vaultDataStoreUUID)
                    : WKWebsiteDataStore.nonPersistent()
            case .regular: dataStore = WKWebsiteDataStore.default()
            }
        }
        config.websiteDataStore = dataStore
        let proxyLabel: String = tor.hasLiveProxy
            ? "\(tor.socksPort)"
            : (proxyCfg != nil ? "9(fail-closed)" : "none")
        TorManager.shared.appendLog("WKWebView proxyPort=\(proxyLabel) nonPersistent=\(!dataStore.isPersistent) blockClearnet=\(tor.shouldBlockClearnetRequests)")

        let torProtected = tor.torSessionWanted
            || tor.phase.isConnected
            || proxyCfg != nil
            || (url.host?.lowercased().hasSuffix(".onion") == true)
        let blockMediaCasting = settings.blockAirPlayInTor && (tor.torSessionWanted || tor.phase.isConnected)
        config.allowsAirPlayForMediaPlayback = !blockMediaCasting
        config.allowsPictureInPictureMediaPlayback = !blockMediaCasting

        let pref = settings.preference(for: url.host)
        let desktop = pref.desktopMode ?? tab.desktopMode
        let mobileAdapt = !desktop
        let allowJS = !url.isFileURL && (settings.securityLevel != .paranoid) && pref.allowJavaScript
        let effectiveAdBlock = settings.effectiveAdBlockMode(for: url.host)
        let effectiveCookie = pref.cookieModeOverride ?? settings.cookieBannerMode
        let effectiveAutoplayBlock = pref.blockAutoplay ?? settings.blockAutoplay
        let effectiveZoom = pref.pageZoom ?? settings.defaultPageZoom
        config.mediaTypesRequiringUserActionForPlayback = effectiveAutoplayBlock ? .all : []

        let pagePrefs = WKWebpagePreferences()
        pagePrefs.allowsContentJavaScript = allowJS
        pagePrefs.preferredContentMode = desktop ? .desktop : .mobile
        config.upgradeKnownHostsToHTTPS = true
        config.defaultWebpagePreferences = pagePrefs
        config.preferences.isFraudulentWebsiteWarningEnabled = true
        config.preferences.javaScriptCanOpenWindowsAutomatically = false

        let ucc = WKUserContentController()
        let weakHandler = WeakScriptMessageHandler(coordinator)
        // Unprivileged page-world stats & nonce button channel
        ucc.add(weakHandler, contentWorld: .page, name: "darkOnionStats")
        // Privileged isolated-world channel (unreachable by site scripts)
        ucc.add(weakHandler, contentWorld: .defaultClient, name: "darkOnionClient")

        // --- Isolated .defaultClient scripts ---
        ucc.addUserScript(WKUserScript(source: ContentBlockerService.dnsPrefetchBlockScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        ucc.addUserScript(WKUserScript(source: ContentBlockerService.imageContextScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
        ucc.addUserScript(WKUserScript(source: ContentBlockerService.mobileViewportAdaptScriptSource(enabled: mobileAdapt), injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        if effectiveCookie != .off {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.cookieBannerScriptSource(mode: effectiveCookie), injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        }
        if settings.blockAnnoyances && effectiveAdBlock != .off {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.annoyanceBlockerScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient))
        }
        if settings.cosmeticFilteringEnabled && effectiveAdBlock != .off {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.cosmeticFilteringScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
        }
        if settings.videoHUDEnabled {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.videoEnhancerScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .defaultClient))
        }
        if settings.offerSavePasswords && tab.scope != .incognito {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.passwordFormScriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }

        // --- Page-world .page scripts (strictly API patches & unprivileged counters) ---
        if effectiveAdBlock != .off {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.trackerCounterScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if settings.blockWebRTC || torProtected {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.blockWebRTCScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if torProtected {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.torHardeningPageScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if settings.antiRedirectEnabled && pref.antiRedirectEnabled {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.antiRedirectScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if settings.blockVideoAds && effectiveAdBlock != .off {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.videoAdShieldScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if settings.blockAntiAdblockWalls && effectiveAdBlock != .off {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.antiAdblockBypassScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        if settings.blockPushPrompts && effectiveAdBlock != .off {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.pushPromptBlockerScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        if settings.blockFingerprinting {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.antiFingerprintingScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if settings.sendGPCAndDNT {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.gpcAndDNTScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if settings.videoHUDEnabled {
            ucc.addUserScript(WKUserScript(source: ContentBlockerService.streamUrlProbePageScriptSource, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }

        // --- Native WKContentRuleList (including WebSocket ws/wss blocking) ---
        var pendingRules: [() async -> WKContentRuleList?] = []
        if effectiveAdBlock != .off {
            if let cached = ContentBlockerService.shared.cachedRuleList(mode: effectiveAdBlock) {
                ucc.add(cached)
            } else {
                let mode = effectiveAdBlock
                pendingRules.append { await ContentBlockerService.shared.loadRuleList(mode: mode) }
            }
            if !settings.customBlockedDomains.isEmpty {
                if let userList = ContentBlockerService.shared.cachedUserBlocklist() {
                    ucc.add(userList)
                } else {
                    let domains = settings.customBlockedDomains
                    pendingRules.append { await ContentBlockerService.shared.reloadUserBlocklist(domains: domains) }
                }
            }
            if settings.blockSocialTrackers {
                if let social = ContentBlockerService.shared.cachedSocialRuleList() {
                    ucc.add(social)
                } else {
                    pendingRules.append { await ContentBlockerService.shared.loadSocialRuleList() }
                }
            }
        }
        if settings.blockCryptoMiners {
            if let miners = ContentBlockerService.shared.cachedMinerRuleList() {
                ucc.add(miners)
            } else {
                pendingRules.append { await ContentBlockerService.shared.loadMinerRuleList() }
            }
        }
        if settings.blockMalwareDomains {
            if let malware = ContentBlockerService.shared.cachedMalwareRuleList() {
                ucc.add(malware)
            } else {
                pendingRules.append { await ContentBlockerService.shared.loadMalwareRuleList() }
            }
        }
        config.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: config)
        #if DEBUG
        if #available(iOS 16.4, *) { webView.isInspectable = true }
        #else
        if #available(iOS 16.4, *) { webView.isInspectable = false }
        #endif
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        webView.allowsBackForwardNavigationGestures = settings.edgeSwipeNavigation
        webView.allowsLinkPreview = settings.linkPreviewsEnabled
        webView.pageZoom = CGFloat(max(0.85, min(1.50, effectiveZoom)))
        webView.isOpaque = false
        let bg = ThemePalette.isLight ? UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1) : (settings.pureOLEDBlack ? .black : UIColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1))
        webView.backgroundColor = bg
        webView.scrollView.backgroundColor = bg
        webView.scrollView.indicatorStyle = ThemePalette.isLight ? .black : .white
        webView.scrollView.delegate = coordinator
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        webView.scrollView.contentInset.bottom = 90
        webView.scrollView.verticalScrollIndicatorInsets.bottom = 90
        webView.customUserAgent = Self.userAgent(desktop: desktop, randomize: settings.randomizeUserAgent)

        let imgPress = UILongPressGestureRecognizer(target: coordinator, action: #selector(TabCoordinator.handleImageLongPress(_:)))
        imgPress.minimumPressDuration = 0.45
        imgPress.delegate = coordinator
        webView.addGestureRecognizer(imgPress)

        let refresh = UIRefreshControl()
        refresh.tintColor = ThemePalette.isLight ? .darkGray : UIColor.white.withAlphaComponent(0.8)
        refresh.addTarget(coordinator, action: #selector(TabCoordinator.handlePullToRefresh(_:)), for: .valueChanged)
        refresh.isEnabled = settings.pullToRefreshEnabled
        webView.scrollView.refreshControl = refresh

        coordinator.observe(webView)
        return (webView, pendingRules)
    }

    static func userAgent(desktop: Bool, randomize: Bool) -> String {
        if desktop { return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Safari/605.1.15" }
        if randomize { return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Mobile/15E148 Safari/604.1" }
        return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
    }

    final class TabCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: WebViewContainer
        var tabSnapshot: TabItem
        var currentTabURL: URL
        var isActiveEntry: Bool = false
        var lastKnownTranslatedState: Bool = false
        var currentTabID: UUID?
        var lastRequestedURLString: String?
        var lastCircuitResetEpoch: Int = 0
        var lastSocksPort: UInt16 = 0
        var lastDesktopState = false
        var lastMobileAdaptState = true
        private var progressObs: NSKeyValueObservation?
        private var titleObs: NSKeyValueObservation?
        private var urlObs: NSKeyValueObservation?
        private var backObs: NSKeyValueObservation?
        private var forwardObs: NSKeyValueObservation?
        private var loadingObs: NSKeyValueObservation?
        private var secureContentObs: NSKeyValueObservation?
        private var lastScrollOffsetY: CGFloat = 0
        private var activeDownloads: [ObjectIdentifier: UUID] = [:]
        private var lastTouchedImageURL: URL?
        private var lastTouchedImageAt: Date = .distantPast
        private var lastContextMenuAt: Date = .distantPast
        private var lastCrossOriginPopupAt: Date = .distantPast
        private var lastEmittedProgress: Double = -1
        private var lastStatsWindowStart: Date = .distantPast
        private var statsEventsInWindow: Int = 0
        private var comicScrollObserver: NSObjectProtocol?
        private var retriedOnionURLs: Set<String> = []
        private var upgradedHTTPURLs: Set<String> = []
        private var errorPageNonce: String?
        private var errorPageFailingURL: URL?
        private var isLoadingErrorPage = false

        init(_ parent: WebViewContainer, tab: TabItem, url: URL) {
            self.parent = parent
            self.tabSnapshot = tab
            self.currentTabURL = url
        }

        func invalidateObservers() {
            progressObs?.invalidate(); progressObs = nil
            loadingObs?.invalidate(); loadingObs = nil
            backObs?.invalidate(); backObs = nil
            forwardObs?.invalidate(); forwardObs = nil
            titleObs?.invalidate(); titleObs = nil
            urlObs?.invalidate(); urlObs = nil
            secureContentObs?.invalidate(); secureContentObs = nil
            if let obs = comicScrollObserver {
                NotificationCenter.default.removeObserver(obs)
                comicScrollObserver = nil
            }
        }

        func observe(_ webView: WKWebView) {
            progressObs = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                let p = wv.estimatedProgress
                guard let self else { return }
                if abs(p - self.lastEmittedProgress) >= 0.015 || p == 0 || p >= 1.0 {
                    self.lastEmittedProgress = p
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.isActiveEntry else { return }
                        withAnimation(Motion.progress(reduced: self.parent.settings.reducedMotionOverride)) {
                            self.parent.store.loadProgress = p
                        }
                    }
                }
            }
            loadingObs = webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                let loading = wv.isLoading
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isActiveEntry, self.parent.store.isLoading != loading else { return }
                    self.parent.store.isLoading = loading
                }
            }
            backObs = webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                let can = wv.canGoBack
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isActiveEntry else { return }
                    self.parent.store.canGoBack = can
                }
            }
            forwardObs = webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                let can = wv.canGoForward
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isActiveEntry else { return }
                    self.parent.store.canGoForward = can
                }
            }
            titleObs = webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                let u = wv.url
                let t = wv.title
                DispatchQueue.main.async { [weak self] in
                    guard let self, let tabID = self.currentTabID else { return }
                    let scheme = u?.scheme?.lowercased() ?? ""
                    guard scheme == "http" || scheme == "https" else { return }
                    if self.errorPageFailingURL != nil { return }
                    self.parent.store.updateTabMeta(tabID: tabID, url: u, title: t)
                }
            }
            urlObs = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                let u = wv.url
                let t = wv.title
                DispatchQueue.main.async { [weak self] in
                    guard let self, let tabID = self.currentTabID, let u else { return }
                    let scheme = u.scheme?.lowercased() ?? ""
                    guard scheme == "http" || scheme == "https" else { return }
                    if self.errorPageFailingURL != nil { return }
                    self.parent.store.updateTabMeta(tabID: tabID, url: u, title: t)
                    wv.evaluateJavaScript("window.__doOnRouteChange && window.__doOnRouteChange();", in: nil, in: .defaultClient, completionHandler: nil)
                }
            }
            secureContentObs = webView.observe(\.hasOnlySecureContent, options: [.new]) { [weak self] wv, _ in
                let secure = wv.hasOnlySecureContent
                let scheme = wv.url?.scheme?.lowercased() ?? ""
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isActiveEntry else { return }
                    if scheme == "http" || scheme == "https" {
                        self.parent.store.activePageHasOnlySecureContent = secure && scheme == "https"
                    } else {
                        self.parent.store.activePageHasOnlySecureContent = true
                    }
                }
            }
            if let old = comicScrollObserver {
                NotificationCenter.default.removeObserver(old)
            }
            comicScrollObserver = NotificationCenter.default.addObserver(forName: .darkOnionComicScroll, object: nil, queue: .main) { [weak self, weak webView] note in
                guard let self, self.isActiveEntry, let webView, let dir = note.object as? Int else { return }
                let sv = webView.scrollView
                let step = sv.bounds.height * 0.86
                let minY = -sv.adjustedContentInset.top
                let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
                let targetY = max(minY, min(maxY, sv.contentOffset.y + CGFloat(dir) * step))
                sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: targetY), animated: true)
            }
        }

        private static func cookieHeader(from cookies: [HTTPCookie], for targetURL: URL) -> String? {
            let host = targetURL.host?.lowercased() ?? ""
            let scheme = targetURL.scheme?.lowercased() ?? ""
            let targetPath = targetURL.path.isEmpty ? "/" : targetURL.path
            let now = Date()
            let matched = cookies.filter { c in
                let dom = c.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                guard !dom.isEmpty && (host == dom || host.hasSuffix("." + dom)) else { return false }
                if c.isSecure && scheme != "https" { return false }
                if let exp = c.expiresDate, exp <= now { return false }
                let cPath = c.path.isEmpty ? "/" : c.path
                if cPath == "/" || targetPath == cPath { return true }
                let prefix = cPath.hasSuffix("/") ? cPath : cPath + "/"
                return targetPath.hasPrefix(prefix)
            }
            let header = matched.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            return header.isEmpty ? nil : header
        }

        func attachHandlers(to webView: WKWebView) {
            let store = parent.store
            store.boundWebViewID = ObjectIdentifier(webView)
            store.reloadCommand = { [weak self, weak webView] in
                guard let webView else { return }
                if let retryURL = self?.errorPageFailingURL {
                    self?.errorPageFailingURL = nil
                    self?.errorPageNonce = nil
                    webView.load(URLRequest(url: retryURL))
                } else {
                    webView.reload()
                }
            }
            store.stopCommand = { [weak webView] in webView?.stopLoading() }
            store.goBackCommand = { [weak webView] in webView?.goBack() }
            store.goForwardCommand = { [weak webView] in webView?.goForward() }
            store.navigateCommand = { [weak webView] url in webView?.load(URLRequest(url: url)) }
            store.applyPageZoomCommand = { [weak webView] zoom in
                webView?.pageZoom = CGFloat(max(0.85, min(1.50, zoom)))
            }
            store.setMobileAdaptCommand = { [weak webView] enabled in
                webView?.evaluateJavaScript(ContentBlockerService.mobileViewportAdaptScriptSource(enabled: enabled), in: nil, in: .defaultClient, completionHandler: nil)
            }
            store.listAllVideosCommand = { [weak webView] in
                webView?.evaluateJavaScript("window.__darkOnionListAllVideos && window.__darkOnionListAllVideos();", in: nil, in: .defaultClient, completionHandler: nil)
            }
            store.clearCacheCommand = { [weak webView] in
                guard let webView else { return }
                let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeOfflineWebApplicationCache]
                webView.configuration.websiteDataStore.removeData(ofTypes: types, modifiedSince: .distantPast) {}
            }
            store.exportFullPagePDFCommand = { [weak webView] completion in
                guard let webView else { completion(nil); return }
                let config = WKPDFConfiguration()
                let host = (webView.url?.host ?? "page").replacingOccurrences(of: "[^a-zA-Z0-9._-]", with: "_", options: .regularExpression)
                let df = DateFormatter(); df.dateFormat = "yyyyMMdd_HHmmss"
                let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("AuraWeb_\(host)_\(df.string(from: Date())).pdf")
                webView.createPDF(configuration: config) { result in
                    switch result {
                    case .success(let data):
                        do {
                            try data.write(to: outURL, options: [.atomic, .completeFileProtection])
                            Task { @MainActor in completion(outURL) }
                        } catch {
                            Task { @MainActor in completion(nil) }
                        }
                    case .failure:
                        Task { @MainActor in completion(nil) }
                    }
                }
            }
            store.clearSiteDataCommand = { [weak webView] rawHost in
                guard let webView else { return }
                let targetHost = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    .replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
                guard !targetHost.isEmpty else { return }
                let ds = webView.configuration.websiteDataStore
                let types = WKWebsiteDataStore.allWebsiteDataTypes()
                ds.fetchDataRecords(ofTypes: types) { records in
                    let matched = records.filter { r in
                        let name = r.displayName.lowercased()
                        return name == targetHost || name.hasSuffix("." + targetHost) || targetHost.hasSuffix("." + name)
                    }
                    if !matched.isEmpty {
                        ds.removeData(ofTypes: types, for: matched) {}
                    }
                }
            }
            store.videoSeekCommand = { [weak webView] delta in webView?.evaluateJavaScript("window.__darkOnionSeek && window.__darkOnionSeek(\(delta));", in: nil, in: .defaultClient, completionHandler: nil) }
            store.videoSpeedCommand = { [weak webView] rate in webView?.evaluateJavaScript("window.__darkOnionSetSpeed && window.__darkOnionSetSpeed(\(rate));", in: nil, in: .defaultClient, completionHandler: nil) }
            store.videoPiPCommand = { [weak webView] in webView?.evaluateJavaScript("window.__darkOnionTogglePiP && window.__darkOnionTogglePiP();", in: nil, in: .defaultClient, completionHandler: nil) }
            store.mediaPlayCommand = { [weak webView] in webView?.evaluateJavaScript("window.__darkOnionMediaPlay && window.__darkOnionMediaPlay();", in: nil, in: .defaultClient, completionHandler: nil) }
            store.mediaPauseCommand = { [weak webView] in webView?.evaluateJavaScript("window.__darkOnionMediaPause && window.__darkOnionMediaPause();", in: nil, in: .defaultClient, completionHandler: nil) }
            store.mediaTogglePlayCommand = { [weak webView] in webView?.evaluateJavaScript("window.__darkOnionMediaToggle && window.__darkOnionMediaToggle();", in: nil, in: .defaultClient, completionHandler: nil) }
            store.mediaSeekToCommand = { [weak webView] sec in webView?.evaluateJavaScript("window.__darkOnionMediaSeekTo && window.__darkOnionMediaSeekTo(\(sec));", in: nil, in: .defaultClient, completionHandler: nil) }
            store.autoEnterPiPIfPlayingCommand = { [weak webView] in
                webView?.evaluateJavaScript("window.__darkOnionEnterPiPIfPlaying && window.__darkOnionEnterPiPIfPlaying();", in: nil, in: .defaultClient, completionHandler: nil)
            }
            store.translatePageCommand = { [weak webView, weak self] lang in
                guard let webView else { return }
                self?.parent.store.activeTranslatedLanguage = lang
                let translateImgs = self?.parent.settings.translateImagesOnPage ?? true
                webView.evaluateJavaScript(PageTranslationScript.livePageTranslateScriptSource(target: lang, translateImages: translateImgs), in: nil, in: .defaultClient, completionHandler: nil)
            }
            store.retranslateActivePageCommand = { [weak webView, weak self] lang in
                guard let webView, let self else { return }
                self.parent.store.activeTranslatedLanguage = lang
                let translateImgs = self.parent.settings.translateImagesOnPage
                webView.evaluateJavaScript("if (window.__doRestoreOriginal) { window.__doRestoreOriginal(false); } window.__doTranslateActive = false; window.__doTranslateLang = '';", in: nil, in: .defaultClient) { [weak webView] _ in
                    webView?.evaluateJavaScript(PageTranslationScript.livePageTranslateScriptSource(target: lang, translateImages: translateImgs), in: nil, in: .defaultClient, completionHandler: nil)
                }
            }
            store.setTranslateImagesCommand = { [weak webView] enabled in
                webView?.evaluateJavaScript("window.__doSetTranslateImages && window.__doSetTranslateImages(\(enabled ? "true" : "false"));", in: nil, in: .defaultClient, completionHandler: nil)
            }
            store.captureActiveSnapshotCommand = { [weak webView, weak self] in
                guard let webView, let self, let tabID = self.currentTabID else { return }
                if self.tabSnapshot.scope == .vault && self.parent.settings.vaultBlurPreviews { return }
                guard self.tabSnapshot.url != nil else { return }
                let snapCfg = WKSnapshotConfiguration()
                snapCfg.snapshotWidth = 360
                webView.takeSnapshot(with: snapCfg) { img, _ in
                    guard let img else { return }
                    Task { @MainActor in
                        self.parent.store.storeTabSnapshot(img, for: tabID, maxPixelWidth: 420)
                    }
                }
            }
            store.detectPageLanguageCommand = { [weak webView] completion in
                guard let webView else { completion("en"); return }
                let probeJS = "(function(){ var h=(document.documentElement.lang||'').toLowerCase(); var t=((document.body&&document.body.innerText)||'').replace(/\\s+/g,' ').slice(0,420); return JSON.stringify({h:h,t:t}); })();"
                webView.evaluateJavaScript(probeJS, in: nil, in: .defaultClient) { res in
                    var detected = "en"
                    if case .success(let value) = res,
                       let raw = value as? String,
                       let data = raw.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String] {
                        let htmlLang = (obj["h"] ?? "").prefix(2).lowercased()
                        let sample = obj["t"] ?? ""
                        if sample.count >= 16 {
                            let nl = AppleTranslationBridge.detectDominantLanguage(in: [sample])
                            detected = nl.isEmpty ? (htmlLang.isEmpty ? "en" : String(htmlLang)) : nl
                        } else if !htmlLang.isEmpty {
                            detected = String(htmlLang)
                        }
                    }
                    Task { @MainActor in
                        completion(detected)
                    }
                }
            }
            store.setHideElementModeCommand = { [weak webView] enabled in
                let action = enabled ? "start" : "commit"
                let label = L10n.t("Скрыть", "Hide")
                let hex = WallpaperThemeEngine.shared.activeAccentHex
                webView?.evaluateJavaScript(ContentBlockerService.hideElementPickerScriptSource(action: action, hideLabel: label, accentHex: hex), in: nil, in: .defaultClient, completionHandler: nil)
            }
            store.finishHideElementsCommand = { [weak webView] commit in
                let action = commit ? "commit" : "cancel"
                let label = L10n.t("Скрыть", "Hide")
                let hex = WallpaperThemeEngine.shared.activeAccentHex
                webView?.evaluateJavaScript(ContentBlockerService.hideElementPickerScriptSource(action: action, hideLabel: label, accentHex: hex), in: nil, in: .defaultClient, completionHandler: nil)
            }
            store.fillLoginCommand = { [weak self, weak webView] user, pass, expectedHost, completion in
                guard let self, let webView, let activeURL = webView.url else { completion(false); return }
                let s = activeURL.scheme?.lowercased() ?? ""
                let h = activeURL.host?.lowercased() ?? ""
                let normExp = (expectedHost ?? "").lowercased().replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
                let normAct = h.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
                guard (s == "https" && webView.hasOnlySecureContent) || ((s == "http" || s == "https") && h.hasSuffix(".onion")) else {
                    completion(false); return
                }
                guard normExp.isEmpty || normAct == normExp else {
                    completion(false); return
                }
                guard let data = try? JSONSerialization.data(withJSONObject: [user, pass], options: []),
                      let json = String(data: data, encoding: .utf8) else { completion(false); return }
                let js = "var a=\(json); Boolean(window.__darkOnionFillLogin && window.__darkOnionFillLogin(a[0], a[1]));"
                webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { result in
                    Task { @MainActor in
                        _ = self.parent.store
                        if case .success(let val) = result {
                            completion((val as? Bool) == true)
                        } else {
                            completion(false)
                        }
                    }
                }
            }
            store.fillGeneratedPasswordCommand = { [weak webView] pass, expectedHost, completion in
                guard let webView, let activeURL = webView.url else { completion(false); return }
                let s = activeURL.scheme?.lowercased() ?? ""
                let h = activeURL.host?.lowercased() ?? ""
                let normExp = (expectedHost ?? "").lowercased().replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
                let normAct = h.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
                guard (s == "https" && webView.hasOnlySecureContent) || ((s == "http" || s == "https") && h.hasSuffix(".onion")) else {
                    completion(false); return
                }
                guard normExp.isEmpty || normAct == normExp else {
                    completion(false); return
                }
                guard let data = try? JSONSerialization.data(withJSONObject: [pass], options: []),
                      let json = String(data: data, encoding: .utf8) else { completion(false); return }
                let js = "var a=\(json); Boolean(window.__darkOnionFillPassword && window.__darkOnionFillPassword(a[0]));"
                webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { result in
                    Task { @MainActor in
                        if case .success(let val) = result {
                            completion((val as? Bool) == true)
                        } else {
                            completion(false)
                        }
                    }
                }
            }
            store.scrollToEdgeCommand = { [weak webView] toTop in
                guard let webView else { return }
                let sv = webView.scrollView
                let inset = sv.adjustedContentInset
                let minY = -inset.top
                let maxY = max(minY, sv.contentSize.height - sv.bounds.height + inset.bottom)
                let targetY = toTop ? minY : maxY
                sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: targetY), animated: true)
            }
            store.saveOfflineArchiveCommand = { [weak webView, weak store] in
                guard let webView, let store else { return }
                let pageTitle = webView.title ?? "Страница"
                let srcURL = webView.url?.absoluteString ?? ""
                webView.createWebArchiveData { result in
                    Task { @MainActor in
                        switch result {
                        case .success(let data):
                            OfflineArchiveManager.shared.saveWebArchive(data: data, title: pageTitle, sourceURL: srcURL)
                            store.showToast(L10n.t("Сохранено оффлайн", "Saved offline"), symbol: "arrow.down.doc.fill", style: .success)
                        case .failure:
                            store.showToast(L10n.t("Не удалось сохранить страницу", "Failed to save page"), symbol: "exclamationmark.triangle", style: .warning)
                        }
                    }
                }
            }
            store.fetchCookiesForURLCommand = { [weak webView] targetURL, callback in
                guard let webView else { callback(nil, nil, nil); return }
                let referer = webView.url?.absoluteString
                let ua = webView.customUserAgent
                webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                    let header = Self.cookieHeader(from: cookies, for: targetURL)
                    Task { @MainActor in
                        callback(header, referer, ua)
                    }
                }
            }
            store.findCommand = { [weak webView, weak store] query, forward in
                guard let webView, !query.isEmpty else { return }
                let cfg = WKFindConfiguration(); cfg.caseSensitive = false; cfg.backwards = !forward; cfg.wraps = true
                webView.find(query, configuration: cfg) { result in
                    Task { @MainActor in store?.findStatusText = result.matchFound ? L10n.t("Найдено", "Found") : L10n.t("Нет", "None") }
                }
            }
            store.clearFindCommand = { [weak store] in store?.findStatusText = "" }
            store.rescanVideosCommand = { [weak webView] in
                webView?.evaluateJavaScript("window.__darkOnionScanVideos && window.__darkOnionScanVideos();", in: nil, in: .defaultClient, completionHandler: nil)
            }
            store.pickActiveVideoCommand = { [weak webView, weak store] in
                guard let webView else {
                    store?.showVideoDownloader = true
                    return
                }
                webView.evaluateJavaScript("window.__darkOnionPickActiveVideo && window.__darkOnionPickActiveVideo();", in: nil, in: .defaultClient) { res in
                    if case .failure = res {
                        Task { @MainActor in store?.showVideoDownloader = true }
                    }
                }
            }
            store.extractReaderCommand = { [weak webView] callback in
                webView?.evaluateJavaScript(ContentBlockerService.readerModeExtractScript, in: nil, in: .defaultClient) { res in
                    guard case .success(let raw) = res,
                          let jsonStr = raw as? String, let data = jsonStr.data(using: .utf8),
                          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                        callback("Чтение", ["Не удалось извлечь текст."]); return
                    }
                    callback((obj["title"] as? String) ?? "Статья", (obj["blocks"] as? [String]) ?? [])
                }
            }
        }

        @objc func handlePullToRefresh(_ sender: UIRefreshControl) {
            Task { @MainActor in Haptics.light() }
            parent.store.reloadCommand?()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { sender.endRefreshing() }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handleImageLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let webView = gesture.view as? WKWebView else { return }
            let pt = gesture.location(in: webView)
            let js = "window.__darkOnionImageAt ? window.__darkOnionImageAt(\(Int(pt.x)), \(Int(pt.y))) : null;"
            webView.evaluateJavaScript(js, in: nil, in: .defaultClient) { [weak self, weak webView] res in
                guard let self, let webView else { return }
                guard case .success(let raw) = res,
                      let str = raw as? String, !str.isEmpty, let imgURL = URL(string: str),
                      ["http", "https"].contains(imgURL.scheme?.lowercased() ?? "") else {
                    self.lastTouchedImageURL = nil
                    return
                }
                // Minimal dedupe window so native link menu still wins without perceptible delay
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) {
                    guard Date().timeIntervalSince(self.lastContextMenuAt) > 0.6 else { return }
                    self.presentImageActionSheet(for: imgURL, in: webView, at: pt)
                }
            }
        }

        private func presentImageActionSheet(for imageURL: URL, in webView: WKWebView, at point: CGPoint) {
            guard let root = webView.window?.rootViewController else { return }
            var top = root
            while let presented = top.presentedViewController { top = presented }
            guard !(top is UIAlertController) else { return }
            Task { @MainActor in Haptics.medium() }

            let sheet = UIAlertController(title: imageURL.host, message: L10n.t("Изображение в оригинальном качестве", "Original quality image"), preferredStyle: .actionSheet)
            sheet.addAction(UIAlertAction(title: L10n.t("Сохранить в галерею", "Save to Photos"), style: .default) { [weak self, weak webView] _ in
                guard let self, let webView else { return }
                self.saveImageToGallery(imageURL, from: webView)
            })
            sheet.addAction(UIAlertAction(title: L10n.t("В приватное хранилище", "Save to Private Vault"), style: .default) { [weak self, weak webView] _ in
                guard let self, let webView else { return }
                self.saveImageToVault(imageURL, from: webView)
            })
            sheet.addAction(UIAlertAction(title: L10n.t("Сохранить в Файлы", "Save to Files"), style: .default) { [weak self, weak webView] _ in
                guard let self, let webView else { return }
                self.saveImageToFiles(imageURL, from: webView)
            })
            sheet.addAction(UIAlertAction(title: L10n.t("Открыть в новой вкладке", "Open in New Tab"), style: .default) { [weak self] _ in
                guard let self else { return }
                Task { @MainActor in self.parent.store.newTab(scope: self.tabSnapshot.scope, groupID: self.tabSnapshot.groupID, url: imageURL, makeActive: true) }
            })
            sheet.addAction(UIAlertAction(title: L10n.t("Скопировать ссылку", "Copy Link"), style: .default) { _ in
                Task { @MainActor in
                    ClipboardGuard.copySensitive(imageURL.absoluteString, expiresIn: 60)
                    Haptics.light()
                }
            })
            sheet.addAction(UIAlertAction(title: L10n.t("Отмена", "Cancel"), style: .cancel))
            if let pop = sheet.popoverPresentationController {
                pop.sourceView = webView
                pop.sourceRect = CGRect(x: point.x, y: point.y, width: 1, height: 1)
            }
            top.present(sheet, animated: true)
        }

        private func fetchRequestHeaders(for targetURL: URL, from webView: WKWebView, completion: @escaping @MainActor (String?, String?, String?) -> Void) {
            let referer = webView.url?.absoluteString
            let ua = webView.customUserAgent
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                let header = Self.cookieHeader(from: cookies, for: targetURL)
                Task { @MainActor in
                    completion(header, referer, ua)
                }
            }
        }

        private func saveImageToGallery(_ imageURL: URL, from webView: WKWebView) {
            fetchRequestHeaders(for: imageURL, from: webView) { [weak self] cookie, referer, ua in
                guard let self else { return }
                let useTor = self.parent.tor.hasLiveProxy || self.parent.tor.torSessionWanted
                Task {
                    if let (data, ext) = await ImageSaveService.downloadOriginalImageData(from: imageURL, usingTor: useTor, referer: referer, cookieHeader: cookie, userAgent: ua) {
                        let baseName = imageURL.deletingPathExtension().lastPathComponent
                        let safeBase = baseName.isEmpty ? "auraweb-photo" : baseName
                        let filename = "\(safeBase).\(ext)"
                        await MainActor.run {
                            ImageSaveService.saveOriginalImageToPhotos(data: data, filename: filename) { ok, msg in
                                self.parent.store.showToast(msg, symbol: ok ? "photo.fill" : "exclamationmark.triangle.fill", style: ok ? .success : .warning)
                            }
                        }
                    } else {
                        await MainActor.run {
                            self.parent.store.showToast(L10n.t("Не удалось скачать фото", "Failed to download photo"), symbol: "exclamationmark.triangle.fill", style: .warning)
                        }
                    }
                }
            }
        }

        private func saveImageToVault(_ imageURL: URL, from webView: WKWebView) {
            fetchRequestHeaders(for: imageURL, from: webView) { [weak self] cookie, referer, ua in
                guard let self else { return }
                let useTor = self.parent.tor.hasLiveProxy || self.parent.tor.torSessionWanted
                Task {
                    if let (data, ext) = await ImageSaveService.downloadOriginalImageData(from: imageURL, usingTor: useTor, referer: referer, cookieHeader: cookie, userAgent: ua) {
                        await MainActor.run {
                            let ok = VaultMediaStore.shared.saveRawMedia(data: data, ext: ext, kind: .photo) != nil
                            self.parent.store.showToast(
                                ok ? L10n.t("Сохранено в приватное хранилище", "Saved to Private Vault") : L10n.t("Ошибка сохранения", "Save failed"),
                                symbol: ok ? "lock.fill" : "exclamationmark.triangle.fill",
                                style: ok ? .success : .warning
                            )
                        }
                    } else {
                        await MainActor.run {
                            self.parent.store.showToast(L10n.t("Не удалось скачать фото", "Failed to download photo"), symbol: "exclamationmark.triangle.fill", style: .warning)
                        }
                    }
                }
            }
        }

        private func saveImageToFiles(_ imageURL: URL, from webView: WKWebView) {
            fetchRequestHeaders(for: imageURL, from: webView) { [weak self] cookie, referer, ua in
                guard let self else { return }
                let useTor = self.parent.tor.hasLiveProxy || self.parent.tor.torSessionWanted
                Task {
                    if let (data, ext) = await ImageSaveService.downloadOriginalImageData(from: imageURL, usingTor: useTor, referer: referer, cookieHeader: cookie, userAgent: ua) {
                        let baseName = imageURL.deletingPathExtension().lastPathComponent
                        let safeBase = baseName.isEmpty ? "auraweb-photo" : baseName
                        let filename = "\(safeBase).\(ext)"
                        await MainActor.run {
                            let ok = DownloadsManager.shared.saveImageData(data, suggestedName: filename, sourceURL: imageURL.absoluteString)
                            self.parent.store.showToast(
                                ok ? L10n.t("Сохранено в Файлы (оригинал)", "Saved to Files (original)") : L10n.t("Не удалось сохранить", "Failed to save"),
                                symbol: ok ? "folder.fill" : "exclamationmark.triangle.fill",
                                style: ok ? .success : .warning
                            )
                        }
                    } else {
                        await MainActor.run {
                            self.parent.store.showToast(L10n.t("Не удалось скачать фото", "Failed to download photo"), symbol: "exclamationmark.triangle.fill", style: .warning)
                        }
                    }
                }
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard isActiveEntry else { return }
            let inset = scrollView.adjustedContentInset
            let scrollable = scrollView.contentSize.height - scrollView.bounds.height + inset.top + inset.bottom
            let minY = -inset.top
            let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + inset.bottom)
            let clampedY = max(minY, min(maxY, scrollView.contentOffset.y))
            if !parent.store.isEditingAddress,
               let tabID = currentTabID,
               tabID == parent.store.activeTabID {
                let shouldShowEdge = scrollable > scrollView.bounds.height * 1.4 && (clampedY > 180 || (scrollView.isDragging || scrollView.isDecelerating))
                let nearBottom = clampedY >= maxY - 220
                if parent.store.showScrollEdgeButton != shouldShowEdge {
                    withAnimation(Motion.snappy(reduced: parent.settings.reducedMotionOverride)) {
                        parent.store.showScrollEdgeButton = shouldShowEdge
                    }
                }
                if parent.store.isNearPageBottom != nearBottom {
                    parent.store.isNearPageBottom = nearBottom
                }
            }
            if !parent.store.isEditingAddress,
               (scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating),
               let tabID = currentTabID,
               tabID == parent.store.activeTabID,
               scrollable > 40 {
                let progress = Double((scrollView.contentOffset.y + inset.top) / scrollable)
                parent.store.updateActiveTabScrollProgress(progress)
            }
            guard isActiveEntry else { return }
            if !parent.settings.autoHideBarOnScroll {
                if parent.store.isBarCollapsed {
                    withAnimation(Motion.switcher(reduced: parent.settings.reducedMotionOverride)) { parent.store.isBarCollapsed = false }
                }
                lastScrollOffsetY = clampedY
                return
            }
            guard !parent.store.isEditingAddress else { return }
            let delta = clampedY - lastScrollOffsetY
            if clampedY < 32 {
                lastScrollOffsetY = clampedY
                if parent.store.isBarCollapsed {
                    withAnimation(Motion.switcher(reduced: parent.settings.reducedMotionOverride)) { parent.store.isBarCollapsed = false }
                }
                return
            }
            // Safari behavior: expand bar when reaching the bottom of the page so footer controls stay accessible
            if maxY > 40 && clampedY >= maxY - 24 {
                lastScrollOffsetY = clampedY
                if parent.store.isBarCollapsed {
                    withAnimation(Motion.switcher(reduced: parent.settings.reducedMotionOverride)) { parent.store.isBarCollapsed = false }
                }
                return
            }
            if delta > 18 {
                lastScrollOffsetY = clampedY
                if !parent.store.isBarCollapsed {
                    withAnimation(Motion.switcher(reduced: parent.settings.reducedMotionOverride)) { parent.store.isBarCollapsed = true }
                }
            } else if delta < -12 {
                lastScrollOffsetY = clampedY
                if parent.store.isBarCollapsed {
                    withAnimation(Motion.switcher(reduced: parent.settings.reducedMotionOverride)) { parent.store.isBarCollapsed = false }
                }
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                parent.store.commitPendingScrollProgress()
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            parent.store.commitPendingScrollProgress()
        }

        func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
            if parent.store.isBarCollapsed {
                withAnimation(Motion.spring(reduced: parent.settings.reducedMotionOverride)) {
                    parent.store.isBarCollapsed = false
                }
            }
            return true
        }

        private func allowStatsEvent() -> Bool {
            let now = Date()
            if now.timeIntervalSince(lastStatsWindowStart) >= 1.0 {
                lastStatsWindowStart = now
                statsEventsInWindow = 0
            }
            guard statsEventsInWindow < 20 else { return false }
            statsEventsInWindow += 1
            return true
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let dict = message.body as? [String: Any] else { return }
            let isMainFrame = message.frameInfo.isMainFrame
            let originHost = message.frameInfo.securityOrigin.host.lowercased()
            let originProtocol = message.frameInfo.securityOrigin.protocol.lowercased()
            let currentHost = message.webView?.url?.host?.lowercased()
            let currentScheme = message.webView?.url?.scheme?.lowercased() ?? ""

            // Unprivileged page-world channel: ONLY rate-limited counters and nonce-verified error-page button
            if message.name == "darkOnionStats" {
                Task { @MainActor in
                    if isMainFrame,
                       originHost.isEmpty,
                       (dict["errorPageNewCircuit"] as? Bool) == true,
                       let token = dict["token"] as? String,
                       let expected = self.errorPageNonce,
                       !expected.isEmpty,
                       token == expected,
                       let targetURL = self.errorPageFailingURL,
                       let wv = message.webView {
                        self.errorPageNonce = nil
                        self.parent.store.showToast(L10n.t("Меняем цепочку Tor…", "Rotating Tor circuit…"), symbol: "arrow.triangle.2.circlepath", style: .info)
                        self.parent.tor.requestNewCircuit { _ in
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 1_200_000_000)
                                wv.load(URLRequest(url: targetURL))
                            }
                        }
                        return
                    }
                    if let b = dict["blocked"] as? Int, b > 0, self.allowStatsEvent() {
                        let clamped = min(50, b)
                        self.parent.settings.totalBlockedTrackers += clamped
                        self.parent.settings.recordBlockedEvent(clamped)
                        self.parent.store.shieldPulseSeq += 1
                    }
                    if let r = dict["redirect"] as? Int, r > 0, self.allowStatsEvent() {
                        let clamped = min(50, r)
                        self.parent.settings.totalBlockedRedirects += clamped
                        self.parent.settings.recordBlockedEvent(clamped)
                        self.parent.store.shieldPulseSeq += 1
                        Haptics.soft()
                    }
                }
                return
            }

            // Privileged isolated-world channel (.defaultClient only — unreachable by site JS)
            guard message.name == "darkOnionClient" else { return }
            let mainOriginMatches = isMainFrame
                && ((currentHost ?? "").isEmpty || (originHost == currentHost && originProtocol == currentScheme))
            let allowedTranslateTargets: Set<String> = ["ru", "en", "uk", "de", "fr", "es", "it", "pt", "ja", "ko", "zh-Hans", "zh-Hant", "tr", "pl", "ar"]
            Task { @MainActor in
                if mainOriginMatches, let hc = dict["hideElementsCount"] as? Int {
                    self.parent.store.hideElementsHiddenCount = max(0, hc)
                }
                if isMainFrame, let mp = dict["mediaPlaybackState"] as? [String: Any] {
                    MediaNowPlayingService.shared.update(
                        title: String(((mp["title"] as? String) ?? "").prefix(180)),
                        host: String(((mp["host"] as? String) ?? "").prefix(120)),
                        duration: max(0, (mp["duration"] as? Double) ?? 0),
                        currentTime: max(0, (mp["currentTime"] as? Double) ?? 0),
                        isPlaying: (mp["playing"] as? Bool) ?? false
                    )
                }
                if (dict["openVideoDownloader"] as? Bool) == true {
                    self.parent.store.cancelVideoHUDAutoHide()
                    self.parent.store.applySelectedVideo(dict: dict["selectedVideo"] as? [String: Any])
                    self.parent.store.showVideoDownloader = true
                }
                if let rawAll = dict["allVideoStreams"] as? [[String: Any]] {
                    var list: [DetectedVideoItem] = []
                    for entry in rawAll.prefix(40) {
                        guard let u = entry["url"] as? String, !u.isEmpty,
                              let parsed = URL(string: u),
                              ["http", "https"].contains(parsed.scheme?.lowercased() ?? "") else { continue }
                        let lower = u.lowercased()
                        let fmt: VideoStreamFormat = lower.contains(".m3u8") ? .hls : (lower.contains(".webm") ? .webm : (lower.contains(".mov") ? .mov : (lower.contains(".m4v") ? .m4v : .mp4)))
                        let title = String(((entry["title"] as? String) ?? "Video").trimmingCharacters(in: .whitespacesAndNewlines).prefix(160))
                        let host = String(((entry["host"] as? String) ?? "").replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression).prefix(120))
                        let hint = String(((entry["hint"] as? String) ?? "").prefix(40))
                        list.append(DetectedVideoItem(id: u, urlString: u, title: title.isEmpty ? "Video" : title, format: fmt, qualityHint: hint, pageHost: host))
                    }
                    self.parent.store.fallbackVideoStreams = list
                    if list.isEmpty {
                        self.parent.store.showToast(L10n.t("Потоки не найдены — попробуйте запустить видео", "No streams found — play the video first"), symbol: "film", style: .info)
                    }
                }
                if let imgStr = dict["touchedImage"] as? String {
                    if imgStr.isEmpty {
                        self.lastTouchedImageURL = nil
                        self.lastTouchedImageAt = .distantPast
                    } else if let imgURL = URL(string: imgStr), ["http", "https"].contains(imgURL.scheme?.lowercased() ?? "") {
                        self.lastTouchedImageURL = imgURL
                        self.lastTouchedImageAt = Date()
                    }
                }
                if let v = dict["detectedVideo"] as? [String: Any],
                   let vURL = v["url"] as? String,
                   let parsed = URL(string: vURL),
                   ["http", "https"].contains(parsed.scheme?.lowercased() ?? "") {
                    self.parent.store.registerDetectedVideo(
                        urlString: vURL,
                        title: String(((v["title"] as? String) ?? "Video").prefix(160)),
                        host: String(((v["host"] as? String) ?? "").prefix(120)),
                        hint: String(((v["hint"] as? String) ?? "").prefix(40))
                    )
                }
                let isSecureOrigin = (currentScheme == "https" && self.parent.store.activePageHasOnlySecureContent)
                    || ((currentScheme == "http" || currentScheme == "https") && currentHost?.hasSuffix(".onion") == true)
                if mainOriginMatches && isSecureOrigin && self.parent.settings.offerSavePasswords && self.tabSnapshot.scope != .incognito {
                    if let focused = dict["passwordFieldFocused"] as? Bool {
                        if self.isActiveEntry && self.parent.store.passwordFieldFocused != focused {
                            withAnimation(Motion.snappy(reduced: self.parent.settings.reducedMotionOverride)) {
                                self.parent.store.passwordFieldFocused = focused
                            }
                        }
                    }
                    if isSecureOrigin,
                       let pwd = dict["passwordSubmitted"] as? [String: Any],
                       let host = pwd["host"] as? String,
                       let pass = pwd["password"] as? String,
                       let currentHost, !currentHost.isEmpty,
                       host.lowercased() == currentHost {
                        let user = (pwd["username"] as? String) ?? ""
                        withAnimation(Motion.snappy(reduced: self.parent.settings.reducedMotionOverride)) {
                            PasswordManagerService.shared.offerToSave(domain: currentHost, username: user, password: pass)
                        }
                    }
                }
                if mainOriginMatches, let state = dict["pageTranslateState"] as? Bool {
                    self.lastKnownTranslatedState = state
                    if self.isActiveEntry {
                        self.parent.store.isPageTranslated = state
                    }
                    if (dict["userToggled"] as? Bool) == true {
                        self.parent.store.setLiveTranslate(state, for: message.webView?.url)
                    }
                }
                if mainOriginMatches,
                   let batch = dict["translatePageBatch"] as? [String: Any],
                   let batchId = batch["id"] as? Int,
                   let texts = batch["texts"] as? [String],
                   !texts.isEmpty,
                   let target = batch["target"] as? String,
                   allowedTranslateTargets.contains(target),
                   let wv = message.webView {
                    let useTor = self.parent.tor.hasLiveProxy || self.parent.tor.torSessionWanted
                    let useAccurate = true
                    let sourceHint = (batch["sourceLang"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let safeTexts = Array(texts.prefix(200))
                    Task { [weak wv] in
                        let translated = await LiveTranslationService.shared.translateBatch(safeTexts, target: target, sourceHint: sourceHint, useTor: useTor, accurate: useAccurate)
                        guard let jsonData = try? JSONSerialization.data(withJSONObject: translated, options: []),
                              let jsonStr = String(data: jsonData, encoding: .utf8) else { return }
                        await MainActor.run {
                            wv?.evaluateJavaScript("window.__doApplyTextBatch && window.__doApplyTextBatch(\(batchId), \(jsonStr));", in: nil, in: .defaultClient, completionHandler: nil)
                        }
                    }
                }
                if mainOriginMatches,
                   let imgReq = dict["translateImageURL"] as? [String: Any],
                   let urlStr = imgReq["url"] as? String,
                   let imgURL = URL(string: urlStr),
                   ["http", "https"].contains(imgURL.scheme?.lowercased() ?? ""),
                   let target = imgReq["target"] as? String,
                   allowedTranslateTargets.contains(target),
                   let wv = message.webView {
                    let inlineDataURL = (imgReq["dataURL"] as? String) ?? ""
                    let useTor = self.parent.tor.hasLiveProxy || self.parent.tor.torSessionWanted
                    let useAccurate = true
                    let modeTag = useAccurate ? "acc" : "fast"

                    let cacheKey = "v2|\(target)|\(modeTag)|\(urlStr)"
                    let sendOverlay: ([OCRTextBlock]) -> Void = { [weak wv] blocks in
                        guard !blocks.isEmpty else { return }
                        var payload: [[String: Any]] = []
                        for b in blocks {
                            let t = (b.translatedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !t.isEmpty else { continue }
                            let bb = b.boundingBox
                            let linesPayload: [[String: Double]] = b.lineBoxes.map { r in
                                [
                                    "x": Double(r.minX),
                                    "y": Double(1.0 - r.maxY),
                                    "w": Double(r.width),
                                    "h": Double(r.height)
                                ]
                            }
                            payload.append([
                                "x": Double(bb.minX),
                                "y": Double(1.0 - bb.maxY),
                                "w": Double(bb.width),
                                "h": Double(bb.height),
                                "lh": Double(b.avgLineHeight),
                                "lc": b.lineCount,
                                "t": t,
                                "bg": b.bgHex,
                                "fg": b.fgHex,
                                "fl": b.isFloatingText,
                                "lines": linesPayload
                            ])
                        }
                        guard !payload.isEmpty,
                              let urlData = try? JSONSerialization.data(withJSONObject: [urlStr], options: []),
                              let urlJson = String(data: urlData, encoding: .utf8),
                              let pData = try? JSONSerialization.data(withJSONObject: payload, options: []),
                              let pJson = String(data: pData, encoding: .utf8) else { return }
                        Task { @MainActor in
                            wv?.evaluateJavaScript("window.__doApplyImageOverlay && window.__doApplyImageOverlay(\(urlJson)[0], \(pJson));", in: nil, in: .defaultClient, completionHandler: nil)
                        }
                    }

                    if let cached = ImageOCRService.cachedBlocks(forKey: cacheKey) {
                        sendOverlay(cached)
                        return
                    }

                    let ocrLang = self.parent.settings.ocrSourceLanguage.rawValue
                    let processImage: (UIImage) -> Void = { [weak wv] image in
                        guard wv != nil else { return }
                        Task {
                            var blocks = await ImageOCRService.recognizeBlocks(from: image, sourceLanguageRaw: ocrLang, targetLanguageRaw: target, accurate: useAccurate)
                            guard !blocks.isEmpty else { return }
                            let strictRes = await LiveTranslationService.shared.translateBatchStrict(blocks.map(\.text), target: target, useTor: useTor, accurate: useAccurate)
                            var readyBlocks: [OCRTextBlock] = []
                            for i in 0..<min(blocks.count, strictRes.texts.count, strictRes.translatedFlags.count) {
                                guard strictRes.translatedFlags[i] else { continue }
                                let cand = strictRes.texts[i].trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !cand.isEmpty else { continue }
                                blocks[i].translatedText = cand
                                readyBlocks.append(blocks[i])
                            }
                            guard !readyBlocks.isEmpty else { return }
                            ImageOCRService.storeCachedBlocks(readyBlocks, forKey: cacheKey)
                            sendOverlay(readyBlocks)
                        }
                    }

                    if inlineDataURL.count <= 3_500_000,
                       let commaIdx = inlineDataURL.firstIndex(of: ","),
                       inlineDataURL.hasPrefix("data:image/"),
                       let rawData = Data(base64Encoded: String(inlineDataURL[inlineDataURL.index(after: commaIdx)...])),
                       let image = UIImage(data: rawData) {
                        processImage(image)
                    } else if WebViewContainer.isSafeFetchTarget(imgURL, activeHost: currentHost) {
                        self.fetchRequestHeaders(for: imgURL, from: wv) { [weak wv] cookie, referer, ua in
                            guard wv != nil else { return }
                            Task {
                                guard let data = await ImageOCRService.downloadImageData(from: imgURL, usingTor: useTor, referer: referer, cookieHeader: cookie, userAgent: ua, allowedLocalHost: currentHost ?? ""),
                                      let image = UIImage(data: data) else {
                                    if let urlData = try? JSONSerialization.data(withJSONObject: [urlStr], options: []),
                                       let urlJson = String(data: urlData, encoding: .utf8) {
                                        await MainActor.run {
                                            wv?.evaluateJavaScript("window.__doMarkImageFailed && window.__doMarkImageFailed(\(urlJson)[0]);", in: nil, in: .defaultClient, completionHandler: nil)
                                        }
                                    }
                                    return
                                }
                                processImage(image)
                            }
                        }
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            let pref = parent.settings.preference(for: origin.host)
            let policy: SitePermissionPolicy
            switch type {
            case .camera:
                policy = pref.cameraPermission
            case .microphone:
                policy = pref.microphonePermission
            case .cameraAndMicrophone:
                if pref.cameraPermission == .deny || pref.microphonePermission == .deny {
                    policy = .deny
                } else if pref.cameraPermission == .allow && pref.microphonePermission == .allow {
                    policy = .allow
                } else {
                    policy = .ask
                }
            @unknown default:
                policy = .ask
            }
            switch policy {
            case .allow: decisionHandler(.grant)
            case .deny: decisionHandler(.deny)
            case .ask: decisionHandler(.prompt)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences, decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
            let targetURL = navigationAction.request.url
            let targetScheme = targetURL?.scheme?.lowercased() ?? ""
            let targetHost = targetURL?.host ?? webView.url?.host
            let pref = parent.settings.preference(for: targetHost)
            let desktop = pref.desktopMode ?? tabSnapshot.desktopMode
            let torProtected = parent.tor.torSessionWanted
                || parent.tor.phase.isConnected
                || parent.tor.activeProxyConfiguration != nil
                || (targetHost?.lowercased().hasSuffix(".onion") == true)
            preferences.preferredContentMode = desktop ? .desktop : .mobile
            preferences.allowsContentJavaScript = (targetScheme != "file") && (parent.settings.securityLevel != .paranoid) && pref.allowJavaScript
            WebViewContainer.applyLockdownModeSafely(
                to: preferences,
                enabled: parent.settings.effectiveLockdownMode(for: targetHost, usingTor: torProtected)
            )
            self.webView(webView, decidePolicyFor: navigationAction) { policy in
                decisionHandler(policy, preferences)
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                TorManager.shared.appendLog("decidePolicy -> allow (nil-url)")
                decisionHandler(.allow)
                return
            }
            let scheme = url.scheme?.lowercased() ?? ""
            let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
            // Hard block dangerous script schemes and app-internal control scheme from web content
            if ["javascript", "vbscript", "darkonion"].contains(scheme) {
                TorManager.shared.appendLog("decidePolicy -> cancel (blocked-scheme:\(scheme))")
                decisionHandler(.cancel)
                return
            }
            // Block top-level data:/blob: navigations (phishing / HTML-SVG XSS vector)
            if (scheme == "data" || scheme == "blob") && isMainFrame {
                TorManager.shared.appendLog("decidePolicy -> cancel (top-level-\(scheme))")
                decisionHandler(.cancel)
                return
            }
            // Restrict file: URLs strictly to app's OfflineArchive and Downloads directories
            if scheme == "file" {
                let ok = WebViewContainer.isAllowedLocalFileURL(url)
                TorManager.shared.appendLog("decidePolicy -> \(ok ? "allow" : "cancel") (file)")
                decisionHandler(ok ? .allow : .cancel)
                return
            }
            if ["http", "https", "about", "blob", "data"].contains(scheme) {
                // Defense-in-depth fail-closed Kill-Switch enforcement
                if (scheme == "http" || scheme == "https"), parent.tor.shouldBlockClearnetRequests {
                    TorManager.shared.appendLog("decidePolicy -> cancel (kill-switch)")
                    decisionHandler(.cancel)
                    return
                }
                // Optional HTTPS-Only upgrade for clearnet main-frame navigations (never breaks http://*.onion or LAN!)
                if parent.settings.httpsOnlyClearnet,
                   scheme == "http",
                   isMainFrame,
                   let rawHost = url.host?.lowercased(),
                   let host = Optional(rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))),
                   !host.hasSuffix(".onion"),
                   !SafeCrossHostRedirectDelegate.isPrivateOrLoopbackHost(host),
                   !upgradedHTTPURLs.contains(url.absoluteString),
                   var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                    comps.scheme = "https"
                    if let upgraded = comps.url {
                        upgradedHTTPURLs.insert(url.absoluteString)
                        TorManager.shared.appendLog("decidePolicy -> cancel (https-upgrade)")
                        decisionHandler(.cancel)
                        webView.load(URLRequest(url: upgraded))
                        return
                    }
                }
                // Block known ad/popunder navigation redirects (Aura Block v3)
                if parent.settings.effectiveAdBlockMode(for: webView.url?.host) == .premium,
                   ContentBlockerService.isSuspiciousAdURL(url) {
                    Task { @MainActor in
                        self.parent.settings.totalBlockedRedirects += 1
                        self.parent.settings.recordBlockedEvent(1)
                        self.parent.store.shieldPulseSeq += 1
                        Haptics.soft()
                    }
                    TorManager.shared.appendLog("decidePolicy -> cancel (adblock)")
                    decisionHandler(.cancel)
                    return
                }
                if isMainFrame {
                    TorManager.shared.appendLog("decidePolicy -> allow (\(scheme), main)")
                }
                decisionHandler(.allow)
                return
            }
            let pref = parent.settings.preference(for: webView.url?.host)
            if pref.externalAppsPolicy == .deny {
                TorManager.shared.appendLog("decidePolicy -> cancel (ext-denied)")
                decisionHandler(.cancel)
                return
            }
            // Always require explicit user confirmation before handing off tel/sms/facetime/mailto/maps/itms-apps/custom schemes
            if !scheme.isEmpty {
                Task { @MainActor in self.parent.store.pendingExternalURL = url }
            }
            TorManager.shared.appendLog("decidePolicy -> cancel (ext-prompt)")
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            if isLoadingErrorPage {
                isLoadingErrorPage = false
                return
            }
            TorManager.shared.appendLog("didStartProvisional (port=\(parent.tor.socksPort))")
            errorPageNonce = nil
            errorPageFailingURL = nil
            if parent.store.showScrollEdgeButton { parent.store.showScrollEdgeButton = false }
            if parent.store.isNearPageBottom { parent.store.isNearPageBottom = false }
            if parent.store.passwordFieldFocused { parent.store.passwordFieldFocused = false }
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            if !isLoadingErrorPage {
                TorManager.shared.appendLog("didCommit")
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            if let respURL = navigationResponse.response.url,
               let scheme = respURL.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                if parent.tor.shouldBlockClearnetRequests {
                    TorManager.shared.appendLog("decideResponse -> cancel (kill-switch)")
                    decisionHandler(.cancel)
                    return
                }
                let ext = respURL.pathExtension.lowercased()
                let mime = (navigationResponse.response.mimeType ?? "").lowercased()
                if ext == "mobileconfig" || mime == "application/x-apple-aspen-config" {
                    Task { @MainActor in
                        self.parent.store.showToast(
                            L10n.t("Заблокирована загрузка профиля конфигурации", "Configuration profile download blocked"),
                            symbol: "shield.slash.fill",
                            style: .warning
                        )
                    }
                    decisionHandler(.cancel)
                    return
                }
            }
            let pref = parent.settings.preference(for: webView.url?.host)
            if let http = navigationResponse.response as? HTTPURLResponse,
               let disp = http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased(),
               disp.contains("attachment") {
                decisionHandler(pref.downloadsPolicy == .deny ? .cancel : .download)
                return
            }
            if navigationResponse.canShowMIMEType {
                decisionHandler(.allow)
            } else {
                decisionHandler(pref.downloadsPolicy == .deny ? .cancel : .download)
            }
        }

        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            Task { @MainActor in
                let finishedScheme = webView.url?.scheme?.lowercased() ?? ""
                if self.errorPageFailingURL != nil || (finishedScheme != "http" && finishedScheme != "https") {
                    if self.isActiveEntry { self.parent.store.activePageHasOnlySecureContent = true }
                    return
                }
                TorManager.shared.appendLog("didFinish (\(finishedScheme), secure=\(webView.hasOnlySecureContent))")
                if self.isActiveEntry {
                    self.parent.store.activePageHasOnlySecureContent = webView.hasOnlySecureContent && finishedScheme == "https"
                    self.parent.store.isHideElementMode = false
                }
                if let urlStr = webView.url?.absoluteString {
                    self.retriedOnionURLs.remove(urlStr)
                }
                let shouldLiveTranslate = self.parent.store.isLiveTranslateEnabled(for: webView.url)
                self.lastKnownTranslatedState = shouldLiveTranslate
                if self.isActiveEntry {
                    self.parent.store.isPageTranslated = shouldLiveTranslate
                }
                if let tabID = self.currentTabID {
                    self.parent.store.updateTabMeta(tabID: tabID, url: webView.url, title: webView.title)
                }
                let pref = self.parent.settings.preference(for: webView.url?.host)
                let desktop = pref.desktopMode ?? self.tabSnapshot.desktopMode
                let mobileAdapt = !desktop
                webView.evaluateJavaScript(ContentBlockerService.mobileViewportAdaptScriptSource(enabled: mobileAdapt), in: nil, in: .defaultClient, completionHandler: nil)

                if pref.autoTranslateRU || shouldLiveTranslate {
                    let lang = self.parent.settings.translationTarget.rawValue
                    let translateImgs = self.parent.settings.translateImagesOnPage
                    webView.evaluateJavaScript("Boolean(window.__doTranslateActive && window.__doTranslateLang === '\(lang)')", in: nil, in: .defaultClient) { [weak webView] res in
                        if case .success(let val) = res, (val as? Bool) == true { return }
                        webView?.evaluateJavaScript(PageTranslationScript.livePageTranslateScriptSource(target: lang, translateImages: translateImgs), in: nil, in: .defaultClient, completionHandler: nil)
                    }
                } else if pref.autoReaderMode && self.isActiveEntry {
                    self.parent.store.extractReaderCommand? { title, blocks in
                        Task { @MainActor in
                            guard blocks.count >= 2 else { return }
                            self.parent.store.readerTitle = title
                            self.parent.store.readerBlocks = blocks
                            self.parent.store.showReaderMode = true
                        }
                    }
                }
                // Restore scroll position once for session-restored or Read Later tabs only
                if self.parent.settings.restoreScrollPosition,
                   let tabID = self.currentTabID,
                   let clamped = self.parent.store.consumePendingScrollRestore(tabID: tabID, url: webView.url) {
                    let js = "setTimeout(function(){ if (!location.hash && window.scrollY < 40) { var maxY = Math.max(0, document.documentElement.scrollHeight - window.innerHeight); if (maxY > 80) window.scrollTo(0, maxY * \(clamped)); } }, 250);"
                    webView.evaluateJavaScript(js, in: nil, in: .defaultClient, completionHandler: nil)
                }
                if let tabID = self.currentTabID, !(self.tabSnapshot.scope == .vault && self.parent.settings.vaultBlurPreviews) {
                    let snapCfg = WKSnapshotConfiguration(); snapCfg.snapshotWidth = 320
                    webView.takeSnapshot(with: snapCfg) { img, _ in
                        if let img { Task { @MainActor in self.parent.store.storeTabSnapshot(img, for: tabID, maxPixelWidth: 420) } }
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            TorManager.shared.appendLog("didFailProvisional (domain=\(nsErr.domain), code=\(nsErr.code))")
            renderErrorPage(in: webView, error: error)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            let nsErr = error as NSError
            TorManager.shared.appendLog("didFail (domain=\(nsErr.domain), code=\(nsErr.code))")
            renderErrorPage(in: webView, error: error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            TorManager.shared.appendLog("webContentProcessDidTerminate")
            if !parent.tor.shouldBlockClearnetRequests, !currentTabURL.isFileURL {
                webView.reload()
            }
        }

        private func renderErrorPage(in webView: WKWebView, error: Error) {
            let nsErr = error as NSError
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isActiveEntry else { return }
                self.parent.store.isLoading = false
                self.parent.store.loadProgress = 0
            }
            if nsErr.code == NSURLErrorCancelled { return }
            if nsErr.domain == "WebKitErrorDomain" && (nsErr.code == 102 || nsErr.code == 204) { return }
            let rawURL = (nsErr.userInfo[NSURLErrorFailingURLStringErrorKey] as? String)
                ?? (nsErr.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.absoluteString
                ?? webView.url?.absoluteString
                ?? currentTabURL.absoluteString
            guard let failingURL = URL(string: rawURL),
                  let scheme = failingURL.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" else { return }

            let host = failingURL.host ?? rawURL
            let isOnion = host.lowercased().hasSuffix(".onion")
            let transientOnionCodes: Set<Int> = [NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut, NSURLErrorCannotConnectToHost]
            // Auto-retry transient .onion stream drops (e.g. -1005 while v3 rendezvous circuit settles) once silently
            if isOnion && parent.tor.phase.isConnected && transientOnionCodes.contains(nsErr.code) {
                let retryKey = failingURL.absoluteString
                if !retriedOnionURLs.contains(retryKey) {
                    retriedOnionURLs.insert(retryKey)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak webView] in
                        webView?.load(URLRequest(url: failingURL))
                    }
                    return
                }
            }

            let isLight = ThemePalette.isLight
            let bg = isLight ? "#F5F5F7" : (parent.settings.pureOLEDBlack ? "#000000" : "#111114")
            let cardBg = isLight ? "#FFFFFF" : (parent.settings.pureOLEDBlack ? "#0E0E10" : "#1C1C1F")
            let fg = isLight ? "#111114" : "#F5F5F7"
            let muted = isLight ? "#6E6E73" : "#98989D"
            let border = isLight ? "rgba(0,0,0,0.08)" : "rgba(255,255,255,0.10)"
            let accent = "#\(WallpaperThemeEngine.shared.activeAccentHex)"

            let esc: (String) -> String = { s in
                s.replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
                    .replacingOccurrences(of: "\"", with: "&quot;")
                    .replacingOccurrences(of: "'", with: "&#39;")
            }

            let titleText = isOnion
                ? L10n.t("Не удалось открыть .onion", "Could not open .onion")
                : L10n.t("Страница не загрузилась", "Page failed to load")

            let hintText: String
            if isOnion && !parent.tor.phase.isConnected {
                hintText = L10n.t(
                    "Чтобы открыть .onion-сайт, включите Tor через значок щита снизу.",
                    "Turn on Tor via the shield icon below to open .onion sites."
                )
            } else if isOnion {
                hintText = L10n.t(
                    "Onion-сервис сейчас медлит или сбросил соединение. Попробуйте сменить цепочку или повторить.",
                    "The onion service timed out or dropped the stream. Rotate the circuit or try again."
                )
            } else if parent.tor.phase.isConnected {
                hintText = L10n.t(
                    "Канал Tor мог застрять. Попробуйте повторить или сменить цепочку.",
                    "The Tor circuit may have stalled. Try again or rotate the circuit."
                )
            } else {
                hintText = L10n.t(
                    "Проверьте соединение или адрес сайта и попробуйте ещё раз.",
                    "Check your connection or the address and try again."
                )
            }

            let nonce = UUID().uuidString
            errorPageNonce = nonce
            errorPageFailingURL = failingURL
            let rotateButtonHTML: String
            if parent.tor.phase.isConnected {
                let rotateLabel = L10n.t("Сменить цепочку и повторить", "New Circuit & Retry")
                rotateButtonHTML = "<button class=\"btn secondary\" type=\"button\" onclick=\"try{window.webkit.messageHandlers.darkOnionStats.postMessage({errorPageNewCircuit:true,token:'\(nonce)'});}catch(e){}\">\(esc(rotateLabel))</button>"
            } else {
                rotateButtonHTML = ""
            }

            let retryLabel = L10n.t("Повторить", "Try Again")
            let html = """
            <!doctype html>
            <html lang="ru">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
            <title>\(esc(host))</title>
            <style>
              * { box-sizing: border-box; }
              body {
                margin: 0; min-height: 100vh; display: flex; align-items: center; justify-content: center;
                padding: 24px 20px 110px; background: \(bg); color: \(fg);
                font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
              }
              .card {
                width: 100%; max-width: 380px; background: \(cardBg); border: 1px solid \(border);
                border-radius: 22px; padding: 24px 22px; text-align: center;
              }
              .badge {
                width: 48px; height: 48px; border-radius: 14px; margin: 0 auto 14px;
                display: flex; align-items: center; justify-content: center;
                background: \(isOnion ? "rgba(124,92,255,0.16)" : "rgba(255,69,58,0.14)");
                color: \(isOnion ? "#8B70FF" : "#FF453A"); font-size: 22px; font-weight: 700;
              }
              h1 { margin: 0 0 6px; font-size: 19px; font-weight: 700; letter-spacing: -0.3px; }
              .host {
                margin: 0 0 12px; font-size: 13px; color: \(muted);
                word-break: break-all; font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
              }
              .hint { margin: 0 0 12px; font-size: 14.5px; line-height: 1.42; color: \(fg); opacity: 0.9; }
              .err {
                margin: 0 0 18px; font-size: 12px; line-height: 1.35; color: \(muted);
                padding: 9px 11px; border-radius: 12px; background: \(isLight ? "rgba(0,0,0,0.04)" : "rgba(255,255,255,0.05)");
              }
              a.btn, button.btn {
                display: block; width: 100%; padding: 13px 16px; border-radius: 14px; border: none;
                background: \(accent); color: #fff; text-decoration: none;
                font-size: 15.5px; font-weight: 600; cursor: pointer; font-family: inherit;
              }
              button.secondary {
                margin-top: 10px;
                background: \(isLight ? "rgba(0,0,0,0.06)" : "rgba(255,255,255,0.09)");
                color: \(fg);
              }
            </style>
            </head>
            <body>
              <div class="card">
                <div class="badge">\(isOnion ? "🧅" : "!")</div>
                <h1>\(esc(titleText))</h1>
                <div class="host">\(esc(host))</div>
                <p class="hint">\(esc(hintText))</p>
                <div class="err">\(esc(nsErr.localizedDescription)) (\(nsErr.code))</div>
                <a class="btn" href="\(esc(failingURL.absoluteString))">\(esc(retryLabel))</a>
                \(rotateButtonHTML)
              </div>
            </body>
            </html>
            """
            isLoadingErrorPage = true
            webView.loadHTMLString(html, baseURL: nil)
        }

        // Aura Block v3 Anti-Redirect on popup windows: block suspicious ad URLs even on taps, block script popups & burst redirects
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard navigationAction.targetFrame == nil, let url = navigationAction.request.url else { return nil }
            let scheme = url.scheme?.lowercased() ?? ""
            guard scheme == "http" || scheme == "https" else { return nil }
            guard !parent.tor.shouldBlockClearnetRequests else { return nil }
            let sourceHost = webView.url?.host?.lowercased() ?? ""
            let pref = parent.settings.preference(for: sourceHost.isEmpty ? nil : sourceHost)
            let effectiveAdBlock = parent.settings.effectiveAdBlockMode(for: sourceHost.isEmpty ? nil : sourceHost)
            let destHost = url.host?.lowercased() ?? ""
            let isSuspiciousAd = ContentBlockerService.isSuspiciousAdURL(url)
            let isUserLinkTap = navigationAction.navigationType == .linkActivated
            let isCrossHost: Bool = {
                guard !sourceHost.isEmpty, !destHost.isEmpty else { return false }
                return destHost != sourceHost && !destHost.hasSuffix("." + sourceHost) && !sourceHost.hasSuffix("." + destHost)
            }()
            let shouldFilter = (effectiveAdBlock == .premium) || parent.settings.blockPopups || (parent.settings.antiRedirectEnabled && pref.antiRedirectEnabled)
            if shouldFilter {
                let now = Date()
                let isBurstCrossOriginPopup = isCrossHost && now.timeIntervalSince(lastCrossOriginPopupAt) < 2.5
                if isSuspiciousAd || !isUserLinkTap || isBurstCrossOriginPopup {
                    Task { @MainActor in
                        self.parent.settings.totalBlockedRedirects += 1
                        self.parent.settings.recordBlockedEvent(1)
                        self.parent.store.shieldPulseSeq += 1
                        Haptics.soft()
                    }
                    return nil
                }
                if isCrossHost {
                    lastCrossOriginPopupAt = now
                }
            }
            let makeActive = !parent.settings.openLinksInBackground
            Task { @MainActor in self.parent.store.newTab(scope: self.tabSnapshot.scope, groupID: self.tabSnapshot.groupID, url: url, makeActive: makeActive) }
            return nil
        }

        func webView(_ webView: WKWebView, contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo, completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
            guard let linkURL = elementInfo.linkURL else { completionHandler(nil); return }
            lastContextMenuAt = Date()
            let linkIsImage = ["jpg", "jpeg", "png", "webp", "gif", "avif", "heic", "bmp"].contains(linkURL.pathExtension.lowercased())
            let freshTouched = (Date().timeIntervalSince(lastTouchedImageAt) < 1.5) ? lastTouchedImageURL : nil
            let imageURL: URL? = linkIsImage ? linkURL : freshTouched
            let cfg = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self, weak webView] _ in
                var items: [UIMenuElement] = []
                if let imgURL = imageURL {
                    items.append(UIAction(title: L10n.t("Сохранить в галерею", "Save to Photos"), image: UIImage(systemName: "square.and.arrow.down.on.square")) { _ in
                        guard let self, let webView else { return }
                        self.saveImageToGallery(imgURL, from: webView)
                    })
                }
                items.append(UIAction(title: L10n.t("В новой вкладке", "Open in New Tab"), image: UIImage(systemName: "plus.square.on.square")) { _ in
                    guard let self else { return }
                    Task { @MainActor in self.parent.store.newTab(scope: self.tabSnapshot.scope, groupID: self.tabSnapshot.groupID, url: linkURL, makeActive: true) }
                })
                items.append(UIAction(title: L10n.t("В приватную папку", "Send to Private Folder"), image: UIImage(systemName: "lock.fill")) { _ in
                    guard let self else { return }
                    Task { @MainActor in self.parent.store.moveTabToVault(linkURL) }
                })
                items.append(UIAction(title: L10n.t("Скопировать ссылку", "Copy Link"), image: UIImage(systemName: "doc.on.doc")) { _ in
                    guard let self else { return }
                    let clean = self.parent.settings.stripTrackingParams ? URLSanitizer.stripTrackingParameters(from: linkURL) : linkURL
                    Task { @MainActor in
                        ClipboardGuard.copySensitive(clean.absoluteString, expiresIn: 60)
                        Haptics.light()
                    }
                })
                if let imgURL = imageURL {
                    items.append(UIAction(title: L10n.t("Сохранить в Файлы", "Save to Files"), image: UIImage(systemName: "folder")) { _ in
                        guard let self, let webView else { return }
                        self.saveImageToFiles(imgURL, from: webView)
                    })
                }
                return UIMenu(title: linkURL.host ?? "Ссылка", children: items)
            }
            completionHandler(cfg)
        }

        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            if parent.tor.shouldBlockClearnetRequests {
                completionHandler(nil)
                return
            }
            let unique = DownloadsManager.shared.uniqueFilename(preferred: suggestedFilename)
            let dest = DownloadsManager.shared.downloadsDirectory.appendingPathComponent(unique)
            let id = DownloadsManager.shared.registerInProgress(filename: unique, sourceURL: response.url?.absoluteString ?? "")
            activeDownloads[ObjectIdentifier(download)] = id
            completionHandler(dest)
        }

        func downloadDidFinish(_ download: WKDownload) {
            guard let id = activeDownloads.removeValue(forKey: ObjectIdentifier(download)),
                  let item = DownloadsManager.shared.items.first(where: { $0.id == id }) else { return }
            let destURL = DownloadsManager.shared.fileURL(for: item)
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destURL.path)
            let size = (try? FileManager.default.attributesOfItem(atPath: destURL.path)[.size] as? Int64) ?? 0
            DownloadsManager.shared.markDone(id: id, size: size)
            Task { @MainActor in self.parent.store.showToast("Загружено: \(item.filename)", symbol: "arrow.down.circle.fill", style: .success) }
        }

        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            guard let id = activeDownloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
            DownloadsManager.shared.markFailed(id: id, message: error.localizedDescription)
        }

        deinit {
            progressObs?.invalidate(); titleObs?.invalidate(); urlObs?.invalidate(); backObs?.invalidate(); forwardObs?.invalidate(); loadingObs?.invalidate(); secureContentObs?.invalidate()
            if let obs = comicScrollObserver {
                NotificationCenter.default.removeObserver(obs)
            }
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(_ delegate: WKScriptMessageHandler) { self.delegate = delegate }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
