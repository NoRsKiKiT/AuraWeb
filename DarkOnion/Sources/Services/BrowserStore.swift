import Foundation
import Combine
import SwiftUI
import WebKit

@MainActor
final class BrowserStore: ObservableObject {
    static let shared = BrowserStore()

    @Published var tabs: [TabItem] = []
    @Published var activeTabID: UUID?
    @Published var activeScope: TabScope = .regular
    @Published var favorites: [FavoriteItem] = []
    @Published var history: [HistoryEntry] = []
    @Published var vaultCollections: [VaultCollection] = []
    @Published var vaultTags: [VaultTag] = []
    @Published var readingList: [ReadingListItem] = []

    // Live UI state for active web page
    @Published var isLoading: Bool = false
    @Published var loadProgress: Double = 0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var isBarCollapsed: Bool = false
    @Published var addressInput: String = ""
    @Published var isEditingAddress: Bool = false
    @Published var showFindInPage: Bool = false
    @Published var findQuery: String = ""
    @Published var findStatusText: String = ""
    @Published var showVideoHUD: Bool = false
    @Published var videoLocked: Bool = false
    @Published var videoBrightnessBoost: Bool = false
    @Published var videoSpeed: Double = 1.0
    @Published var detectedVideos: [DetectedVideoItem] = []
    @Published var selectedVideoForDownload: DetectedVideoItem?
    @Published var selectedVideoVariants: [DetectedVideoItem] = []
    @Published var fallbackVideoStreams: [DetectedVideoItem] = []

    // Modals & sheets
    @Published var showShieldMenu: Bool = false
    @Published var showTorSheet: Bool = false
    @Published var showBridgesSheet: Bool = false
    @Published var showTabsOverview: Bool = false
    @Published var showTabSearch: Bool = false
    @Published var showSettings: Bool = false
    @Published var showPrivacySheet: Bool = false
    @Published var voiceSearchRequested: Bool = false
    @Published var showBookmarksSheet: Bool = false
    @Published var showAddFavoriteSheet: Bool = false
    @Published var editingFavorite: FavoriteItem?
    @Published var showPerSiteSheet: Bool = false
    @Published var showSiteSecurity: Bool = false
    @Published var showReaderMode: Bool = false
    @Published var readerTitle: String = ""
    @Published var readerBlocks: [String] = []
    @Published var isHideElementMode: Bool = false
    @Published var hideElementsHiddenCount: Int = 0
    @Published var shieldPulseSeq: Int = 0
    @Published var showOfflineArchive: Bool = false
    @Published var showVideoDownloader: Bool = false
    @Published var showQRScanner: Bool = false
    @Published var showDownloadsSheet: Bool = false
    @Published var showHistorySheet: Bool = false
    @Published var showPasswordManager: Bool = false
    @Published var passwordFieldFocused: Bool = false
    @Published var pendingExternalURL: URL?
    @Published var pendingOnionURL: URL?

    // Toast feedback & Video HUD auto-hide timer
    @Published var toast: ToastMessage?
    private var toastTask: Task<Void, Never>?
    private var videoHUDHideTask: Task<Void, Never>?
    private var debouncedTabsSaveTask: Task<Void, Never>?
    private var debouncedHistorySaveTask: Task<Void, Never>?
    var boundWebViewID: ObjectIdentifier?

    // Snapshots cache for tab switcher (in-memory only)
    @Published var tabSnapshots: [UUID: UIImage] = [:]

    // Weak command hooks to active WebView
    var reloadCommand: (() -> Void)?
    var stopCommand: (() -> Void)?
    var goBackCommand: (() -> Void)?
    var goForwardCommand: (() -> Void)?
    var navigateCommand: ((URL) -> Void)?
    var findCommand: ((String, Bool) -> Void)?
    var extractReaderCommand: ((@escaping (String, [String]) -> Void) -> Void)?
    var setHideElementModeCommand: ((Bool) -> Void)?
    var finishHideElementsCommand: ((Bool) -> Void)?
    var saveOfflineArchiveCommand: (() -> Void)?
    var fetchCookiesForURLCommand: ((URL, @escaping (String?, String?, String?) -> Void) -> Void)?
    var videoSeekCommand: ((Double) -> Void)?
    var videoSpeedCommand: ((Double) -> Void)?
    var videoPiPCommand: (() -> Void)?
    var mediaPlayCommand: (() -> Void)?
    var mediaPauseCommand: (() -> Void)?
    var mediaTogglePlayCommand: (() -> Void)?
    var mediaSeekToCommand: ((Double) -> Void)?
    var autoEnterPiPIfPlayingCommand: (() -> Void)?
    var translatePageCommand: ((String) -> Void)?
    var setTranslateImagesCommand: ((Bool) -> Void)?
    var captureActiveSnapshotCommand: (() -> Void)?
    var detectPageLanguageCommand: ((@escaping (String) -> Void) -> Void)?
    @Published var detectedPageLanguage: String = "en"
    @Published var activeTranslatedLanguage: String = ""
    var setMobileAdaptCommand: ((Bool) -> Void)?
    var clearSiteDataCommand: ((String) -> Void)?
    var applyPageZoomCommand: ((Double) -> Void)?
    var clearFindCommand: (() -> Void)?
    var rescanVideosCommand: (() -> Void)?
    var pickActiveVideoCommand: (() -> Void)?
    var listAllVideosCommand: (() -> Void)?
    var clearCacheCommand: (() -> Void)?
    var exportFullPagePDFCommand: ((@escaping (URL?) -> Void) -> Void)?
    @Published var isPageTranslated: Bool = false
    @Published var activePageHasOnlySecureContent: Bool = true
    @Published var isSpeakingPage: Bool = false
    @Published var showScrollEdgeButton: Bool = false
    @Published var isNearPageBottom: Bool = false
    @Published var activeLiveTranslateHosts: Set<String> = []
    private var pendingScrollProgress: [UUID: Double] = [:]
    private var tabsPendingScrollRestore: [UUID: String] = [:]
    var fillLoginCommand: ((String, String, String?, @escaping (Bool) -> Void) -> Void)?
    var fillGeneratedPasswordCommand: ((String, String?, @escaping (Bool) -> Void) -> Void)?
    var scrollToEdgeCommand: ((Bool) -> Void)?

    // Isolated persistent datastore ID for Vault (`porno`) so comics keep login/chapter while isolated from regular tabs
    let vaultDataStoreUUID = UUID(uuidString: "D48B0A10-1234-4B9E-8F55-2026DA091000") ?? UUID()

    private let tabsKey = "DarkOnion.Tabs.v1"
    private let legacyFavoritesKeyV1 = "DarkOnion.Favorites.v1"
    private let favoritesKey = "DarkOnion.Favorites.v2"
    private let historyKey = "DarkOnion.History.v1"
    private let collectionsKey = "DarkOnion.VaultCollections.v1"
    private let tagsKey = "DarkOnion.VaultTags.v1"
    private let readingListKey = "DarkOnion.ReadingList.v1"

    private init() {
        loadAll()
        let autoCloseDays = AppSettings.shared.autoCloseOldTabs.rawValue
        if autoCloseDays > 0 {
            let cutoff = Date().addingTimeInterval(-Double(autoCloseDays) * 86400)
            let before = tabs.count
            tabs.removeAll { !$0.isPinned && $0.scope == .regular && $0.url != nil && $0.lastAccessedAt < cutoff }
            if tabs.count != before { saveTabs() }
        }
        if favorites.isEmpty {
            seedDefaultFavorites()
            if let old = SecureCryptoBox.loadEncrypted([FavoriteItem].self, forKey: legacyFavoritesKeyV1) {
                let existingURLs = Set(favorites.map(\.urlString))
                let customs = old.filter { !$0.isSystemPinned && !existingURLs.contains($0.urlString) }
                if !customs.isEmpty {
                    favorites.append(contentsOf: customs)
                    saveFavorites()
                }
            }
        }
        if tabs(for: .regular).isEmpty {
            let startTab = TabItem(scope: .regular, title: "Aura Web", urlString: nil)
            tabs.append(startTab)
            activeTabID = startTab.id
        } else if activeTabID == nil || !tabs.contains(where: { $0.id == activeTabID }) {
            activeTabID = tabs(for: .regular).first?.id ?? tabs.first?.id
        }
        syncActiveAddress()
    }

    func normalizedTranslateHost(for url: URL?) -> String? {
        guard var host = url?.host?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }

    func isLiveTranslateEnabled(for url: URL?) -> Bool {
        guard let host = normalizedTranslateHost(for: url) else { return false }
        return activeLiveTranslateHosts.contains(host)
    }

    func setLiveTranslate(_ enabled: Bool, for url: URL?) {
        guard let host = normalizedTranslateHost(for: url) else { return }
        if enabled {
            activeLiveTranslateHosts.insert(host)
        } else {
            activeLiveTranslateHosts.remove(host)
        }
    }

    // MARK: - Computed Properties

    var activeTab: TabItem? {
        guard let activeTabID else { return tabs(for: activeScope).first }
        return tabs.first(where: { $0.id == activeTabID })
    }

    func tabs(for scope: TabScope) -> [TabItem] {
        tabs.filter { $0.scope == scope }
    }

    var regularTabCount: Int {
        tabs.filter { $0.scope == .regular }.count
    }

    var visibleBadgeCount: Int {
        switch activeScope {
        case .regular: return tabs(for: .regular).count
        case .incognito: return tabs(for: .incognito).count
        case .vault: return tabs(for: .vault).count
        }
    }

    // MARK: - Default Favorites (Approved 6 Tor Search Engines)

    private func seedDefaultFavorites() {
        favorites = SearchEngine.startPageDefaults.map { engine in
            FavoriteItem(
                title: engine.title,
                urlString: engine.homeURL.absoluteString,
                engineKey: engine.rawValue,
                iconSymbol: "globe",
                accentHex: "6B7280",
                isSystemPinned: true
            )
        }
        saveFavorites()
    }

    func addFavorite(title: String, urlString: String, symbol: String = "globe", accentHex: String = "6B7280") {
        let normalized = Self.normalizeURLString(urlString)
        guard !normalized.isEmpty else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (URL(string: normalized)?.host ?? normalized)
            : title.trimmingCharacters(in: .whitespacesAndNewlines)
        favorites.append(FavoriteItem(title: name, urlString: normalized, iconSymbol: symbol, accentHex: accentHex))
        saveFavorites()
        showToast("Добавлено в Избранное", symbol: "star.fill", style: .success)
    }

    func updateFavorite(_ item: FavoriteItem) {
        guard let idx = favorites.firstIndex(where: { $0.id == item.id }) else { return }
        favorites[idx] = item
        saveFavorites()
        showToast("Сохранено", symbol: "checkmark.circle.fill", style: .success)
    }

    func deleteFavorite(_ item: FavoriteItem) {
        favorites.removeAll { $0.id == item.id }
        saveFavorites()
        showToast("Удалено из Избранного", symbol: "trash.fill", style: .info)
    }

    func moveFavorite(fromOffsets source: IndexSet, toOffset destination: Int) {
        var reordered = favorites
        let moving = source.sorted().map { reordered[$0] }
        for index in source.sorted(by: >) {
            reordered.remove(at: index)
        }
        let adjustedDest = destination - source.filter { $0 < destination }.count
        let clampedDest = max(0, min(reordered.count, adjustedDest))
        reordered.insert(contentsOf: moving, at: clampedDest)
        favorites = reordered
        saveFavorites()
    }

    func resetDefaultFavorites() {
        seedDefaultFavorites()
        showToast("Поисковики Tor восстановлены", symbol: "arrow.counterclockwise", style: .success)
    }

    // MARK: - Tab Lifecycle

    @discardableResult
    func newTab(scope: TabScope? = nil, url: URL? = nil, makeActive: Bool = true, collectionID: UUID? = nil, mediaType: VaultMediaType = .auto) -> TabItem {
        let targetScope = scope ?? activeScope
        let tab = TabItem(
            scope: targetScope,
            title: url?.host ?? "Aura Web",
            urlString: url?.absoluteString,
            desktopMode: AppSettings.shared.defaultDesktopMode,
            mediaType: mediaType,
            collectionID: collectionID
        )
        if AppSettings.shared.openNewTabNextToCurrent,
           let curID = activeTabID,
           let curIdx = tabs.firstIndex(where: { $0.id == curID && $0.scope == targetScope }) {
            tabs.insert(tab, at: min(curIdx + 1, tabs.count))
        } else {
            tabs.insert(tab, at: 0)
        }
        if makeActive {
            activeScope = targetScope
            activeTabID = tab.id
            isBarCollapsed = false
            isLoading = false
            loadProgress = 0
            syncActiveAddress()
        }
        saveTabs()
        Haptics.light()
        return tab
    }

    func selectTab(_ tab: TabItem) {
        if activeTabID != tab.id {
            MediaNowPlayingService.shared.clear()
        }
        activeScope = tab.scope
        activeTabID = tab.id
        if let idx = tabs.firstIndex(where: { $0.id == tab.id }) {
            tabs[idx].lastAccessedAt = Date()
        }
        detectedVideos.removeAll()
        selectedVideoForDownload = nil
        selectedVideoVariants = []
        isBarCollapsed = false
        isLoading = false
        loadProgress = 0
        isPageTranslated = false
        activePageHasOnlySecureContent = true
        isHideElementMode = false
        passwordFieldFocused = false
        showScrollEdgeButton = false
        isNearPageBottom = false
        showTabsOverview = false
        syncActiveAddress()
        saveTabs()
        Haptics.selection()
    }

    func applySelectedVideo(dict: [String: Any]?) {
        guard let dict, let primaryURL = dict["url"] as? String, !primaryURL.isEmpty else {
            selectedVideoForDownload = nil
            selectedVideoVariants = []
            return
        }
        let host = ((dict["host"] as? String) ?? "").replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        let titleRaw = ((dict["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title = titleRaw.isEmpty ? "Video" : titleRaw
        let hint = (dict["hint"] as? String) ?? ""

        let primaryItem = Self.makeDetectedVideoItem(urlString: primaryURL, title: title, host: host, hint: hint)
        var parsedVariants: [DetectedVideoItem] = []
        if let rawVars = dict["variants"] as? [[String: Any]] {
            var seen = Set<String>()
            for v in rawVars {
                guard let u = v["url"] as? String, !u.isEmpty, !seen.contains(u) else { continue }
                seen.insert(u)
                let vh = (v["hint"] as? String) ?? ""
                parsedVariants.append(Self.makeDetectedVideoItem(urlString: u, title: title, host: host, hint: vh))
            }
        }
        if parsedVariants.isEmpty {
            parsedVariants = [primaryItem]
        }
        selectedVideoForDownload = primaryItem
        selectedVideoVariants = parsedVariants
    }

    private static func makeDetectedVideoItem(urlString: String, title: String, host: String, hint: String) -> DetectedVideoItem {
        let lower = urlString.lowercased()
        let fmt: VideoStreamFormat
        if lower.contains(".m3u8") { fmt = .hls }
        else if lower.contains(".webm") { fmt = .webm }
        else if lower.contains(".mov") { fmt = .mov }
        else if lower.contains(".m4v") { fmt = .m4v }
        else { fmt = .mp4 }
        return DetectedVideoItem(
            id: urlString,
            urlString: urlString,
            title: title,
            format: fmt,
            qualityHint: hint,
            pageHost: host
        )
    }

    func registerDetectedVideo(urlString: String, title: String, host: String, hint: String) {
        let cleanHost = host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        guard !detectedVideos.contains(where: { $0.id == urlString }) else { return }
        detectedVideos.insert(
            Self.makeDetectedVideoItem(urlString: urlString, title: title.isEmpty ? "Video" : title, host: cleanHost, hint: hint),
            at: 0
        )
        if detectedVideos.count > 24 {
            detectedVideos.removeLast()
        }
    }

    func closeTab(_ tab: TabItem) {
        let wasActive = (tab.id == activeTabID)
        let tabScope = tab.scope
        tabSnapshots.removeValue(forKey: tab.id)
        pendingScrollProgress.removeValue(forKey: tab.id)
        tabsPendingScrollRestore.removeValue(forKey: tab.id)
        tabs.removeAll { $0.id == tab.id }

        let remainingInScope = tabs.filter { $0.scope == tabScope }
        let remainingRealInScope = remainingInScope.filter { $0.url != nil }

        if wasActive {
            MediaNowPlayingService.shared.clear()
            detectedVideos.removeAll()
            selectedVideoForDownload = nil
            selectedVideoVariants = []
            isLoading = false
            loadProgress = 0
            isPageTranslated = false
            activePageHasOnlySecureContent = true
            isHideElementMode = false
            passwordFieldFocused = false
            showScrollEdgeButton = false
            isNearPageBottom = false
            if let next = remainingRealInScope.first ?? remainingInScope.first {
                activeScope = tabScope
                activeTabID = next.id
                if remainingRealInScope.isEmpty {
                    showTabsOverview = false
                }
            } else {
                let replacement = TabItem(scope: tabScope, title: "Aura Web", urlString: nil)
                tabs.append(replacement)
                activeScope = tabScope
                activeTabID = replacement.id
                showTabsOverview = false
            }
            syncActiveAddress()
        } else if remainingRealInScope.isEmpty {
            let targetTab: TabItem
            if let existingEmpty = remainingInScope.first {
                targetTab = existingEmpty
            } else {
                let replacement = TabItem(scope: tabScope, title: "Aura Web", urlString: nil)
                tabs.append(replacement)
                targetTab = replacement
            }
            if activeScope == tabScope || tabs.filter({ $0.url != nil }).isEmpty {
                activeScope = tabScope
                activeTabID = targetTab.id
                isLoading = false
                loadProgress = 0
                isPageTranslated = false
                showTabsOverview = false
                syncActiveAddress()
            }
        }
        saveTabs()
        Haptics.soft()
    }

    func closeAllTabs(in scope: TabScope) {
        let ids = Set(tabs.filter { $0.scope == scope }.map(\.id))
        for id in ids {
            tabSnapshots.removeValue(forKey: id)
            pendingScrollProgress.removeValue(forKey: id)
            tabsPendingScrollRestore.removeValue(forKey: id)
        }
        tabs.removeAll { $0.scope == scope }
        MediaNowPlayingService.shared.clear()
        isLoading = false
        loadProgress = 0
        isPageTranslated = false
        activePageHasOnlySecureContent = true
        isHideElementMode = false
        passwordFieldFocused = false
        showScrollEdgeButton = false
        isNearPageBottom = false

        let fresh = TabItem(scope: scope, title: "Aura Web", urlString: nil)
        tabs.append(fresh)
        activeScope = scope
        activeTabID = fresh.id
        showTabsOverview = false

        syncActiveAddress()
        saveTabs()
        showToast(L10n.t("Вкладки очищены", "Tabs cleared"), symbol: "trash.fill", style: .info)
    }

    func duplicateTab(_ tab: TabItem) {
        guard let url = tab.url else { return }
        newTab(scope: tab.scope, url: url, makeActive: false)
        showToast(L10n.t("Вкладка продублирована", "Tab duplicated"), symbol: "plus.square.on.square", style: .success)
    }

    func moveTabToScope(_ tab: TabItem, targetScope: TabScope) {
        guard tab.scope != targetScope, let idx = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs[idx].scope = targetScope
        tabs[idx].lastAccessedAt = Date()
        if activeTabID == tab.id {
            activeScope = targetScope
        }
        saveTabs()
        Haptics.success()
        showToast(
            targetScope == .incognito
                ? L10n.t("Перемещено в Частный доступ", "Moved to Private")
                : L10n.t("Перемещено в Вкладки", "Moved to Tabs"),
            symbol: "arrow.right.circle.fill",
            style: .success
        )
    }

    func closeOtherTabs(except keepTab: TabItem, in scope: TabScope) {
        let doomed = tabs.filter { $0.scope == scope && $0.id != keepTab.id && !$0.isPinned && $0.url != nil }
        guard !doomed.isEmpty else { return }
        closeTabs(ids: Set(doomed.map(\.id)))
    }

    func closeTabs(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let closableIDs = Set(tabs.filter { ids.contains($0.id) && !$0.isPinned }.map(\.id))
        guard !closableIDs.isEmpty else { return }
        let removedActive = activeTabID.map { closableIDs.contains($0) } ?? false
        let prevScope = activeScope
        for id in closableIDs {
            tabSnapshots.removeValue(forKey: id)
            pendingScrollProgress.removeValue(forKey: id)
            tabsPendingScrollRestore.removeValue(forKey: id)
        }
        tabs.removeAll { closableIDs.contains($0.id) }
        if removedActive {
            MediaNowPlayingService.shared.clear()
            isLoading = false
            loadProgress = 0
            isPageTranslated = false
            isHideElementMode = false
            passwordFieldFocused = false
            showScrollEdgeButton = false
            isNearPageBottom = false
        }
        let remainingInScope = tabs(for: prevScope)
        let remainingRealInScope = remainingInScope.filter { $0.url != nil }
        if remainingInScope.isEmpty {
            let fresh = TabItem(scope: prevScope, title: "Aura Web", urlString: nil)
            tabs.append(fresh)
            activeScope = prevScope
            activeTabID = fresh.id
            showTabsOverview = false
        } else if removedActive || remainingRealInScope.isEmpty {
            if let next = remainingRealInScope.first ?? remainingInScope.first {
                activeScope = prevScope
                activeTabID = next.id
            }
            if remainingRealInScope.isEmpty {
                showTabsOverview = false
            }
        }
        syncActiveAddress()
        saveTabs()
        Haptics.soft()
        showToast(L10n.t("Закрыто вкладок: \(closableIDs.count)", "Closed \(closableIDs.count) tabs"), symbol: "trash.fill", style: .info)
    }

    func canSwitchTabByOffset(_ offset: Int) -> Bool {
        let list = tabs(for: activeScope)
        guard list.count > 1, let id = activeTabID, let idx = list.firstIndex(where: { $0.id == id }) else { return false }
        let target = idx + offset
        return target >= 0 && target < list.count
    }

    func switchTabByOffset(_ offset: Int) {
        let list = tabs(for: activeScope)
        guard list.count > 1, let id = activeTabID, let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let target = idx + offset
        guard target >= 0 && target < list.count else { return }
        selectTab(list[target])
    }

    // MARK: - Navigation & URL Resolution

    func openInput(_ rawInput: String, inNewTab: Bool = false) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let targetURL = Self.resolveInputToURL(trimmed, defaultEngine: AppSettings.shared.defaultSearchEngine)
        isEditingAddress = false
        isBarCollapsed = false

        // Prompt user to connect Tor if opening a .onion URL without a live proxy
        let isOnionTarget = targetURL.host?.lowercased().hasSuffix(".onion") == true
        if isOnionTarget && !TorManager.shared.hasLiveProxy {
            pendingOnionURL = targetURL
            Haptics.warning()
            return
        }

        openResolvedURL(targetURL, rawTitle: trimmed, inNewTab: inNewTab)
    }

    static func normalizedPageKey(_ url: URL?) -> String {
        guard let url else { return "" }
        guard var host = url.host?.lowercased(), !host.isEmpty else {
            return url.standardizedFileURL.path.lowercased()
        }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var path = url.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        let query = url.query.map { "?\($0)" } ?? ""
        return "\(host)\(path)\(query)"
    }

    func consumePendingScrollRestore(tabID: UUID, url: URL?) -> Double? {
        guard let expectedKey = tabsPendingScrollRestore[tabID] else { return nil }
        let currentKey = Self.normalizedPageKey(url)
        guard !currentKey.isEmpty, expectedKey == currentKey else {
            tabsPendingScrollRestore.removeValue(forKey: tabID)
            return nil
        }
        tabsPendingScrollRestore.removeValue(forKey: tabID)
        guard let tab = tabs.first(where: { $0.id == tabID }),
              tab.scrollProgress.isFinite,
              tab.scrollProgress > 0.02 else {
            return nil
        }
        return max(0.0, min(1.0, tab.scrollProgress))
    }

    func openResolvedURL(_ targetURL: URL, rawTitle: String? = nil, inNewTab: Bool = false) {
        let cleanURL = AppSettings.shared.stripTrackingParams
            ? URLSanitizer.stripTrackingParameters(from: targetURL)
            : targetURL
        isEditingAddress = false
        isBarCollapsed = false
        isLoading = true
        loadProgress = 0.08

        if inNewTab || activeTab == nil {
            newTab(scope: activeScope, url: cleanURL, makeActive: true)
        } else if let idx = tabs.firstIndex(where: { $0.id == activeTabID }) {
            let tabID = tabs[idx].id
            let oldKey = Self.normalizedPageKey(tabs[idx].url)
            let newKey = Self.normalizedPageKey(cleanURL)
            let hadURL = tabs[idx].urlString != nil
            tabs[idx].urlString = cleanURL.absoluteString
            tabs[idx].title = cleanURL.host ?? rawTitle ?? "Aura Web"
            tabs[idx].lastAccessedAt = Date()
            if oldKey != newKey {
                tabs[idx].scrollProgress = 0
                pendingScrollProgress.removeValue(forKey: tabID)
                tabsPendingScrollRestore.removeValue(forKey: tabID)
            }
            addressInput = cleanURL.absoluteString
            saveTabs()
            if hadURL {
                navigateCommand?(cleanURL)
            }
        }
        Haptics.light()
    }

    func openHomePage() {
        guard let idx = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        let tabID = tabs[idx].id
        tabs[idx].urlString = nil
        tabs[idx].title = "Aura Web"
        tabs[idx].scrollProgress = 0
        pendingScrollProgress.removeValue(forKey: tabID)
        tabsPendingScrollRestore.removeValue(forKey: tabID)
        MediaNowPlayingService.shared.clear()
        detectedVideos.removeAll()
        selectedVideoForDownload = nil
        selectedVideoVariants = []
        canGoBack = false
        canGoForward = false
        isLoading = false
        loadProgress = 0
        isPageTranslated = false
        activePageHasOnlySecureContent = true
        isHideElementMode = false
        passwordFieldFocused = false
        showScrollEdgeButton = false
        isNearPageBottom = false
        addressInput = ""
        isBarCollapsed = false
        saveTabs()
    }

    func updateTabMeta(tabID: UUID, url: URL?, title: String?) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        var changed = false
        if let url {
            let newURL = url.absoluteString
            let oldKey = Self.normalizedPageKey(tabs[idx].url)
            let newKey = Self.normalizedPageKey(url)
            if tabs[idx].urlString != newURL {
                tabs[idx].urlString = newURL
                changed = true
            }
            if !oldKey.isEmpty && oldKey != newKey {
                if tabs[idx].scrollProgress != 0 {
                    tabs[idx].scrollProgress = 0
                    changed = true
                }
                pendingScrollProgress.removeValue(forKey: tabID)
                if tabsPendingScrollRestore[tabID] != newKey {
                    tabsPendingScrollRestore.removeValue(forKey: tabID)
                }
            }
            if tabID == activeTabID && !isEditingAddress && addressInput != newURL {
                addressInput = newURL
            }
        }
        if let title {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && tabs[idx].title != trimmed {
                tabs[idx].title = trimmed
                changed = true
            }
        }
        guard changed else { return }
        tabs[idx].lastAccessedAt = Date()
        scheduleTabsSave()

        if let url, tabs[idx].scope == .regular, AppSettings.shared.saveHistory {
            recordHistory(title: tabs[idx].title, url: url)
        }
    }

    func updateActiveTabMeta(url: URL?, title: String?) {
        guard let id = activeTabID else { return }
        updateTabMeta(tabID: id, url: url, title: title)
    }

    func moveTab(fromID: UUID, toID: UUID, in scope: TabScope) {
        guard fromID != toID else { return }
        var scopeItems = tabs.filter { $0.scope == scope }
        guard let fromIdx = scopeItems.firstIndex(where: { $0.id == fromID }),
              let toIdx = scopeItems.firstIndex(where: { $0.id == toID }) else { return }
        let moving = scopeItems.remove(at: fromIdx)
        scopeItems.insert(moving, at: toIdx)

        var rebuilt: [TabItem] = []
        var scopeCursor = 0
        for item in tabs {
            if item.scope == scope {
                rebuilt.append(scopeItems[scopeCursor])
                scopeCursor += 1
            } else {
                rebuilt.append(item)
            }
        }
        tabs = rebuilt
        saveTabs()
        Haptics.selection()
    }

    func revealVideoHUD(autoHide: Bool = true) {
        guard AppSettings.shared.videoHUDEnabled else { return }
        withAnimation(Motion.snappy(reduced: AppSettings.shared.reducedMotionOverride)) {
            showVideoHUD = true
        }
        if autoHide && !videoLocked {
            bumpVideoHUDTimer()
        } else {
            cancelVideoHUDAutoHide()
        }
    }

    func bumpVideoHUDTimer() {
        cancelVideoHUDAutoHide()
        guard !videoLocked else { return }
        videoHUDHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, !self.videoLocked else { return }
                withAnimation(Motion.snappy(reduced: AppSettings.shared.reducedMotionOverride)) {
                    self.showVideoHUD = false
                }
            }
        }
    }

    func cancelVideoHUDAutoHide() {
        videoHUDHideTask?.cancel()
        videoHUDHideTask = nil
    }

    func toggleDesktopModeForActiveTab() {
        guard let idx = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        tabs[idx].desktopMode.toggle()
        let enabled = tabs[idx].desktopMode
        saveTabs()
        showToast(enabled ? "Версия для ПК включена" : "Мобильная версия", symbol: enabled ? "desktopcomputer" : "iphone", style: .info)
    }

    func sendActiveTabToVault(collectionID: UUID? = nil, mediaType: VaultMediaType = .auto) {
        guard let current = activeTab, let url = current.url else {
            Haptics.error()
            showToast(L10n.t("Нет активного сайта для сохранения", "No active site to save"), symbol: "exclamationmark.triangle.fill", style: .warning)
            return
        }
        if let res = VaultMediaStore.shared.saveWebsite(title: current.title, urlString: url.absoluteString) {
            showToast(
                res.created
                    ? L10n.t("Добавлено в приватную папку", "Added to Private Folder")
                    : L10n.t("Обновлено в приватной папке", "Updated in Private Folder"),
                symbol: "lock.fill",
                style: .success
            )
        } else {
            Haptics.error()
            showToast(
                VaultMediaStore.shared.lastSaveError ?? L10n.t("Не удалось сохранить в приватную папку", "Could not save to Private Folder"),
                symbol: "exclamationmark.triangle.fill",
                style: .warning
            )
        }
    }

    func moveTabToVault(_ url: URL, title: String? = nil) {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let label = !trimmed.isEmpty ? trimmed : (url.host ?? url.absoluteString)
        if let res = VaultMediaStore.shared.saveWebsite(title: label, urlString: url.absoluteString) {
            showToast(
                res.created
                    ? L10n.t("Добавлено в приватную папку", "Added to Private Folder")
                    : L10n.t("Уже в приватной папке", "Already in Private Folder"),
                symbol: "lock.shield.fill",
                style: .success
            )
        } else {
            Haptics.error()
            showToast(
                VaultMediaStore.shared.lastSaveError ?? L10n.t("Не удалось сохранить в приватную папку", "Could not save to Private Folder"),
                symbol: "exclamationmark.triangle.fill",
                style: .warning
            )
        }
    }

    func syncActiveAddress() {
        addressInput = activeTab?.urlString ?? ""
    }

    // MARK: - Vault Organizer Helpers (porno)

    func updateTab(_ tab: TabItem) {
        guard let idx = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs[idx] = tab
        saveTabs()
    }

    func addVaultCollection(name: String, icon: String = "folder.fill", colorHex: String = "6B7280") {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        vaultCollections.append(VaultCollection(name: trimmed, icon: icon, colorHex: colorHex))
        saveCollections()
        Haptics.success()
    }

    func deleteVaultCollection(_ col: VaultCollection) {
        vaultCollections.removeAll { $0.id == col.id }
        for idx in tabs.indices where tabs[idx].collectionID == col.id {
            tabs[idx].collectionID = nil
        }
        saveCollections()
        saveTabs()
    }

    @discardableResult
    func removeDuplicateVaultTabs() -> Int {
        var seen = Set<String>()
        var removed = 0
        var removedActive = false
        tabs.removeAll { tab in
            guard tab.scope == .vault, let key = tab.urlString?.lowercased(), !key.isEmpty else { return false }
            if seen.contains(key) {
                tabSnapshots.removeValue(forKey: tab.id)
                pendingScrollProgress.removeValue(forKey: tab.id)
                tabsPendingScrollRestore.removeValue(forKey: tab.id)
                if tab.id == activeTabID { removedActive = true }
                removed += 1
                return true
            }
            seen.insert(key)
            return false
        }
        if removedActive {
            if let fallback = tabs.first(where: { $0.scope == .vault }) ?? tabs.first(where: { $0.scope == .regular }) {
                activeScope = fallback.scope
                activeTabID = fallback.id
            } else {
                let fresh = TabItem(scope: .regular, title: "Aura Web", urlString: nil)
                tabs.append(fresh)
                activeScope = .regular
                activeTabID = fresh.id
            }
            syncActiveAddress()
        }
        if removed > 0 {
            saveTabs()
            showToast("Удалено дубликатов: \(removed)", symbol: "sparkles", style: .success)
        } else {
            showToast("Дубликатов не найдено", symbol: "checkmark.circle", style: .info)
        }
        return removed
    }

    func filteredVaultTabs(
        filter: VaultFilter,
        collectionID: UUID?,
        sort: VaultSortOrder,
        query: String
    ) -> [TabItem] {
        var list = tabs.filter { $0.scope == .vault }

        if let collectionID {
            list = list.filter { $0.collectionID == collectionID }
        }
        switch filter {
        case .all: break
        case .comics: list = list.filter { $0.resolvedMediaType == .comic }
        case .videos: list = list.filter { $0.resolvedMediaType == .video }
        case .favorites: list = list.filter { $0.isFavoriteInVault }
        }

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            list = list.filter {
                $0.title.lowercased().contains(q) ||
                ($0.urlString?.lowercased().contains(q) ?? false) ||
                $0.note.lowercased().contains(q)
            }
        }

        switch sort {
        case .recent:
            list.sort { ($0.isPinned ? 0 : 1, -$0.lastAccessedAt.timeIntervalSince1970) < ($1.isPinned ? 0 : 1, -$1.lastAccessedAt.timeIntervalSince1970) }
        case .title:
            list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .domain:
            list.sort { $0.hostDisplay.localizedCaseInsensitiveCompare($1.hostDisplay) == .orderedAscending }
        case .pinnedFirst:
            list.sort {
                if $0.isPinned != $1.isPinned { return $0.isPinned }
                return $0.lastAccessedAt > $1.lastAccessedAt
            }
        }
        return list
    }

    // MARK: - History & Privacy Wipe

    private func recordHistory(title: String, url: URL) {
        if AppSettings.shared.skipHistoryForOnion && (url.host?.lowercased().hasSuffix(".onion") == true) { return }
        let str = url.absoluteString
        if history.first?.urlString == str { return }
        history.insert(HistoryEntry(title: title, urlString: str), at: 0)
        if history.count > 250 {
            history.removeLast(history.count - 250)
        }
        scheduleHistorySave()
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
        showToast("История очищена", symbol: "clock.arrow.circlepath", style: .success)
    }

    func clearHistory(since cutoff: Date, label: String) {
        let before = history.count
        history.removeAll { $0.visitedAt >= cutoff }
        if history.count != before {
            saveHistory()
        }
        showToast(label, symbol: "clock.arrow.circlepath", style: .success)
    }

    func wipeAllBrowsingData(includeVault: Bool = false) async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast)
        URLCache.shared.removeAllCachedResponses()
        ImageOCRService.clearCache()
        await LiveTranslationService.shared.clearCache()
        if includeVault {
            let store = WKWebsiteDataStore(forIdentifier: vaultDataStoreUUID)
            await store.removeData(ofTypes: types, modifiedSince: .distantPast)
            closeAllTabs(in: .vault)
            VaultMediaStore.shared.wipeAll()
        }
        closeAllTabs(in: .incognito)
        closeAllTabs(in: .regular)
        tabSnapshots.removeAll()
        TorManager.shared.clearLogs()
        history.removeAll()
        saveHistory()
        activePageHasOnlySecureContent = true
        AppSettings.shared.totalBlockedTrackers = 0
        AppSettings.shared.totalBlockedRedirects = 0
        AppSettings.shared.dailyBlockedStats = [:]
        showToast(includeVault ? "Все данные полностью удалены" : "Кэш, cookies и история очищены", symbol: "shield.slash.fill", style: .success)
    }

    func wipeVaultCookiesOnly() async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let store = WKWebsiteDataStore(forIdentifier: vaultDataStoreUUID)
        await store.removeData(ofTypes: types, modifiedSince: .distantPast)
        showToast("Cookies папки очищены", symbol: "sparkles", style: .success)
    }

    // MARK: - Toast Helper

    func showToast(_ text: String, symbol: String = "info.circle.fill", style: ToastStyle = .info) {
        toastTask?.cancel()
        withAnimation(Motion.snappy(reduced: AppSettings.shared.reducedMotionOverride)) {
            toast = ToastMessage(text: text, systemImage: symbol, style: style)
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_300_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(Motion.snappy(reduced: AppSettings.shared.reducedMotionOverride)) {
                self?.toast = nil
            }
        }
    }

    // MARK: - URL Parsing

    static func resolveInputToURL(_ raw: String, defaultEngine: SearchEngine) -> URL {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = URL(string: s), let scheme = direct.scheme?.lowercased(), ["http", "https"].contains(scheme), direct.host != nil {
            return direct
        }
        if s.contains(" ") || !s.contains(".") {
            return defaultEngine.searchURL(for: s)
        }
        let lower = s.lowercased()
        let prefix = lower.contains(".onion") ? "http://" : "https://"
        if let url = URL(string: prefix + s), url.host != nil {
            return url
        }
        return defaultEngine.searchURL(for: s)
    }

    static func normalizeURLString(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }
        if s.lowercased().hasPrefix("http://") || s.lowercased().hasPrefix("https://") {
            return s
        }
        return (s.lowercased().contains(".onion") ? "http://" : "https://") + s
    }

    // MARK: - Multi-Tags & Panic Gesture

    func addVaultTag(name: String, colorHex: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        vaultTags.append(VaultTag(name: trimmed, colorHex: colorHex))
        saveTags()
        Haptics.success()
    }

    func deleteVaultTag(_ tag: VaultTag) {
        vaultTags.removeAll { $0.id == tag.id }
        for idx in tabs.indices {
            tabs[idx].tagIDs.removeAll { $0 == tag.id }
        }
        saveTags()
        saveTabs()
    }

    func toggleTag(_ tagID: UUID, on tabID: UUID) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if tabs[idx].tagIDs.contains(tagID) {
            tabs[idx].tagIDs.removeAll { $0 == tagID }
        } else {
            tabs[idx].tagIDs.append(tagID)
        }
        saveTabs()
        Haptics.selection()
    }

    func triggerPanicAction() {
        VaultAuthManager.shared.lock()
        PasswordManagerService.shared.lock()
        PageSpeechService.shared.stop()
        MediaNowPlayingService.shared.clear()
        NotificationCenter.default.post(name: .darkOnionLockLocalStorage, object: nil)
        showTabsOverview = false
        showSettings = false
        showTorSheet = false
        showPasswordManager = false
        showShieldMenu = false
        showBridgesSheet = false
        showDownloadsSheet = false
        showHistorySheet = false
        showBookmarksSheet = false
        showOfflineArchive = false
        showVideoDownloader = false
        isEditingAddress = false
        activeScope = .regular
        if let clean = tabs(for: .regular).first(where: { $0.urlString == nil }) {
            activeTabID = clean.id
        } else {
            let fresh = TabItem(scope: .regular, title: "Aura Web", urlString: nil)
            tabs.insert(fresh, at: 0)
            activeTabID = fresh.id
        }
        syncActiveAddress()
        saveTabs()
        if TorManager.shared.phase.isConnected {
            TorManager.shared.requestNewCircuit()
        }
        Haptics.warning()
        showToast(L10n.t("Защита активирована", "Panic shield activated"), symbol: "shield.slash.fill", style: .warning)
    }

    func purgeSensitiveSnapshots(scopes: Set<TabScope>) {
        let sensitiveIDs = tabs.filter { scopes.contains($0.scope) }.map(\.id)
        for id in sensitiveIDs {
            tabSnapshots.removeValue(forKey: id)
        }
    }

    func recoverToSafeStartTab() {
        showTabsOverview = false
        showSettings = false
        showTorSheet = false
        showBridgesSheet = false
        showPasswordManager = false
        showShieldMenu = false
        isEditingAddress = false
        activeScope = .regular
        if let clean = tabs(for: .regular).first(where: { $0.urlString == nil }) {
            activeTabID = clean.id
        } else {
            let fresh = TabItem(scope: .regular, title: "Aura Web", urlString: nil)
            tabs.insert(fresh, at: 0)
            activeTabID = fresh.id
        }
        syncActiveAddress()
        saveTabs()
    }

    // MARK: - Persistence

    private func loadAll() {
        if let decoded = SecureCryptoBox.loadEncrypted([TabItem].self, forKey: tabsKey) {
            if AppSettings.shared.restoreLastSession {
                tabs = decoded.filter { $0.scope != .incognito }
            } else {
                tabs = decoded.filter { $0.scope == .vault }
            }
            tabsPendingScrollRestore.removeAll()
            for tab in tabs where tab.url != nil && tab.scrollProgress.isFinite && tab.scrollProgress > 0.02 {
                let key = Self.normalizedPageKey(tab.url)
                if !key.isEmpty {
                    tabsPendingScrollRestore[tab.id] = key
                }
            }
        }
        if let decoded = SecureCryptoBox.loadEncrypted([FavoriteItem].self, forKey: favoritesKey) {
            favorites = decoded
        }
        if let decoded = SecureCryptoBox.loadEncrypted([HistoryEntry].self, forKey: historyKey) {
            history = decoded
        }
        if let decoded = SecureCryptoBox.loadEncrypted([VaultCollection].self, forKey: collectionsKey) {
            vaultCollections = decoded
        }
        if let decoded = SecureCryptoBox.loadEncrypted([VaultTag].self, forKey: tagsKey) {
            vaultTags = decoded
        }
        if let decoded = SecureCryptoBox.loadEncrypted([ReadingListItem].self, forKey: readingListKey) {
            readingList = decoded
        }
    }

    var isCurrentPageInReadingList: Bool {
        guard let urlStr = activeTab?.urlString, !urlStr.isEmpty else { return false }
        return readingList.contains { $0.urlString == urlStr }
    }

    func toggleCurrentPageInReadingList() {
        guard let tab = activeTab, let urlStr = tab.urlString, !urlStr.isEmpty else { return }
        if let idx = readingList.firstIndex(where: { $0.urlString == urlStr }) {
            readingList.remove(at: idx)
            saveReadingList()
            showToast(L10n.t("Убрано из «Дочитать»", "Removed from Read Later"), symbol: "bookmark.slash", style: .info)
        } else {
            let item = ReadingListItem(
                title: tab.title.isEmpty ? (tab.url?.host ?? urlStr) : tab.title,
                urlString: urlStr,
                scrollProgress: tab.scrollProgress,
                savedAt: Date()
            )
            readingList.insert(item, at: 0)
            if readingList.count > 120 { readingList.removeLast(readingList.count - 120) }
            saveReadingList()
            Haptics.success()
            let pct = Int((tab.scrollProgress * 100).rounded())
            showToast(pct > 2 ? L10n.t("Сохранено (\(pct)%)", "Saved (\(pct)%)") : L10n.t("Добавлено в «Дочитать»", "Added to Read Later"), symbol: "bookmark.fill", style: .success)
        }
    }

    func openReadingItem(_ item: ReadingListItem) {
        guard let url = URL(string: item.urlString) else { return }
        let tab = newTab(scope: activeScope, url: url, makeActive: true)
        if let idx = tabs.firstIndex(where: { $0.id == tab.id }) {
            tabs[idx].scrollProgress = item.scrollProgress
            if item.scrollProgress.isFinite && item.scrollProgress > 0.02 {
                let key = Self.normalizedPageKey(url)
                if !key.isEmpty {
                    tabsPendingScrollRestore[tab.id] = key
                }
            }
            saveTabs()
        }
    }

    func removeReadingItem(_ item: ReadingListItem) {
        readingList.removeAll { $0.id == item.id }
        saveReadingList()
    }

    func updateActiveTabScrollProgress(_ progress: Double) {
        guard let id = activeTabID else { return }
        let clamped = max(0, min(1, progress))
        pendingScrollProgress[id] = clamped
    }

    func commitPendingScrollProgress() {
        guard !pendingScrollProgress.isEmpty else { return }
        var changed = false
        for (id, clamped) in pendingScrollProgress {
            if let idx = tabs.firstIndex(where: { $0.id == id }),
               abs(tabs[idx].scrollProgress - clamped) >= 0.015 {
                tabs[idx].scrollProgress = clamped
                changed = true
            }
        }
        pendingScrollProgress.removeAll(keepingCapacity: true)
        if changed { scheduleTabsSave() }
    }

    private func scheduleTabsSave() {
        debouncedTabsSaveTask?.cancel()
        debouncedTabsSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            self?.saveTabs()
            self?.debouncedTabsSaveTask = nil
        }
    }

    private func scheduleHistorySave() {
        debouncedHistorySaveTask?.cancel()
        debouncedHistorySaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            self?.saveHistory()
            self?.debouncedHistorySaveTask = nil
        }
    }

    func flushPendingSaves() {
        commitPendingScrollProgress()
        if debouncedTabsSaveTask != nil {
            debouncedTabsSaveTask?.cancel()
            debouncedTabsSaveTask = nil
            saveTabs()
        }
        if debouncedHistorySaveTask != nil {
            debouncedHistorySaveTask?.cancel()
            debouncedHistorySaveTask = nil
            saveHistory()
        }
    }

    private func saveTags() {
        SecureCryptoBox.saveEncrypted(vaultTags, forKey: tagsKey)
    }

    func saveTabs() {
        debouncedTabsSaveTask?.cancel()
        debouncedTabsSaveTask = nil
        let persistable = tabs.filter { $0.scope != .incognito }
        SecureCryptoBox.saveEncrypted(persistable, forKey: tabsKey)
    }

    func saveFavorites() {
        SecureCryptoBox.saveEncrypted(favorites, forKey: favoritesKey)
    }

    private func saveHistory() {
        debouncedHistorySaveTask?.cancel()
        debouncedHistorySaveTask = nil
        SecureCryptoBox.saveEncrypted(history, forKey: historyKey)
    }

    private func saveCollections() {
        SecureCryptoBox.saveEncrypted(vaultCollections, forKey: collectionsKey)
    }

    func saveReadingList() {
        SecureCryptoBox.saveEncrypted(readingList, forKey: readingListKey)
    }
}
