import SwiftUI

struct RootBrowserView: View {
    @ObservedObject var store: BrowserStore
    let tor: TorManager
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var vaultAuth: VaultAuthManager
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @ObservedObject private var passwordManager = PasswordManagerService.shared
    @ObservedObject private var translationBridge = AppleTranslationBridge.shared

    @StateObject private var voiceService = VoiceSearchService()
    @State private var showVoiceSheet = false
    @State private var shieldShareURL: URL?
    @State private var shieldPDFURL: URL?
    @State private var isExportingPDF = false
    @State private var switcherProgress: CGFloat = 0
    @State private var isDraggingSwitcher = false
    @State private var didCaptureDragSnapshot = false

    var body: some View {
        GeometryReader { geo in
            let metrics = DeviceMetrics(width: geo.size.width, height: geo.size.height)
            let p = max(0, min(1, switcherProgress))
            let browserOpacity = Double(max(0, 1.0 - max(0, p - 0.62) / 0.38))
            let barOpacity = Double(max(0, 1.0 - p * 1.45))

            ZStack {
                if !settings.hasCompletedOnboarding {
                    OnboardingView(settings: settings, tor: tor, browser: store)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
                        .transition(.opacity)
                        .zIndex(80)
                } else {
                    // Lightweight host: DO NOT render heavy TabsOverviewView card grid while completely hidden!
                    Group {
                        if store.showTabsOverview || p > 0.004 || isDraggingSwitcher {
                            TabsOverviewView(
                                store: store,
                                settings: settings,
                                vaultAuth: vaultAuth,
                                isPresented: store.showTabsOverview,
                                switcherProgress: p,
                                onDismiss: {
                                    withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                        store.showTabsOverview = false
                                        switcherProgress = 0
                                    }
                                }
                            )
                            .frame(width: geo.size.width, height: geo.size.height)
                            .scaleEffect(0.94 + 0.06 * p)
                            .opacity(Double(min(1, p * 1.15)))
                        } else {
                            Color.clear
                        }
                    }
                    .allowsHitTesting(store.showTabsOverview || p > 0.85)
                    .zIndex(store.showTabsOverview && p >= 0.99 ? 26 : 4)

                    // Active Tab Layer (GPU-only transform during swipe-up; Tor & barInset isolated inside leaf view!)
                    ActiveTabBrowserLayer(
                        metrics: metrics,
                        store: store,
                        tor: tor,
                        settings: settings,
                        onOpenTorSheet: { store.showTorSheet = true }
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipShape(RoundedRectangle(cornerRadius: 24 * p, style: .continuous))
                    .scaleEffect(1.0 - 0.16 * p)
                    .offset(y: -46 * p)
                    .opacity(browserOpacity)
                    .allowsHitTesting(!store.showTabsOverview && p < 0.05)
                    .zIndex(8)

                    // Floating Find-In-Page Bar
                    if store.showFindInPage && p < 0.05 {
                        VStack {
                            findInPageBar.padding(.horizontal, 16).padding(.top, 8)
                            Spacer()
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(11)
                    }

                    // Floating Three-Piece Liquid Glass Bottom Bar (pinned under keyboard, drives interactive swipe-up)
                    VStack {
                        Spacer()
                        BottomLiquidBar(
                            metrics: metrics,
                            store: store,
                            tor: tor,
                            settings: settings,
                            onVoiceTap: { startVoiceInput() },
                            onOpenTorSheet: { store.showTorSheet = true },
                            onSwitcherDragChanged: { progress in
                                if !isDraggingSwitcher {
                                    isDraggingSwitcher = true
                                    if !didCaptureDragSnapshot {
                                        didCaptureDragSnapshot = true
                                        store.captureActiveSnapshotCommand?()
                                    }
                                }
                                switcherProgress = progress
                            },
                            onSwitcherDragEnded: { progress, predictedProgress in
                                isDraggingSwitcher = false
                                didCaptureDragSnapshot = false
                                let shouldOpen = progress > 0.30 || predictedProgress > 0.48
                                if shouldOpen {
                                    Haptics.light()
                                    withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                        switcherProgress = 1.0
                                        store.showTabsOverview = true
                                    }
                                } else {
                                    withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                        switcherProgress = 0.0
                                        store.showTabsOverview = false
                                    }
                                }
                            },
                            onOpenTabsOverview: {
                                store.captureActiveSnapshotCommand?()
                                withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                    switcherProgress = 1.0
                                    store.showTabsOverview = true
                                }
                            }
                        )
                    }
                    .ignoresSafeArea(.keyboard, edges: .bottom)
                    .offset(y: 26 * p)
                    .scaleEffect(1.0 - 0.06 * p, anchor: .bottom)
                    .opacity(barOpacity)
                    .allowsHitTesting(!store.showTabsOverview && p < 0.75)
                    .zIndex(12)

                    // Keyboard-aware floating banners (password prompt, autofill pill, toast)
                    VStack {
                        Spacer()
                        if let pending = passwordManager.pendingSavePrompt {
                            passwordSaveBanner(pending)
                                .padding(.horizontal, 16)
                                .padding(.bottom, 8)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        } else if store.passwordFieldFocused && settings.offerSavePasswords && store.activeTab?.scope != .incognito && store.activeTab?.url != nil {
                            passwordAutofillPill
                                .padding(.bottom, 8)
                                .transition(.scale(scale: 0.92).combined(with: .opacity))
                        }
                        if let toast = store.toast {
                            ToastBanner(message: toast)
                                .padding(.bottom, 10)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .modifier(BarAwareBottomPadding(
                        metrics: metrics,
                        settings: settings,
                        store: store,
                        extra: 6,
                        collapsedHeight: 38
                    ))
                    .opacity(barOpacity)
                    .zIndex(13)

                    // Compact floating «Вверх / Вниз» pill on long pages (isolated telemetry observer!)
                    if store.activeTab?.url != nil,
                       !store.isEditingAddress,
                       !store.showShieldMenu,
                       !store.showTabsOverview,
                       p < 0.05,
                       !store.isHideElementMode,
                       !store.passwordFieldFocused {
                        ScrollEdgePillOverlay(
                            metrics: metrics,
                            store: store,
                            settings: settings
                        )
                        .zIndex(14)
                    }

                    // Optional comic reader edge tap zones (smooth page-down / page-up)
                    if settings.comicTapTurnPages && store.activeTab?.url != nil && !store.isEditingAddress && !store.showShieldMenu && p < 0.05 {
                        HStack(spacing: 0) {
                            Color.clear
                                .frame(width: 54)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Haptics.light()
                                    NotificationCenter.default.post(name: .darkOnionComicScroll, object: -1)
                                }
                            Spacer()
                            Color.clear
                                .frame(width: 54)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    Haptics.light()
                                    NotificationCenter.default.post(name: .darkOnionComicScroll, object: 1)
                                }
                        }
                        .padding(.top, 60)
                        .padding(.bottom, metrics.bottomBarCapsuleHeight + 28)
                        .zIndex(9)
                    }

                    // Floating iOS Liquid Glass Shield Menu (silky separated backdrop + spring popover)
                    if store.showShieldMenu {
                        Color.black.opacity(settings.themeMode.resolvedIsLight ? 0.16 : 0.36)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(Motion.popover(reduced: settings.reducedMotionOverride)) {
                                    store.showShieldMenu = false
                                }
                            }
                            .transition(.opacity)
                            .zIndex(21)

                        VStack {
                            Spacer()
                            HStack {
                                shieldGlassPopoverMenu(metrics: metrics)
                                Spacer(minLength: 0)
                            }
                        }
                        .padding(.leading, metrics.horizontalPadding + (metrics.isCompact ? 42 : 48))
                        .padding(.bottom, metrics.bottomBarCapsuleHeight + metrics.bottomBarPaddingBottom + 18)
                        .transition(
                            .asymmetric(
                                insertion: .scale(scale: 0.78, anchor: .bottomLeading)
                                    .combined(with: .opacity)
                                    .combined(with: .offset(y: 10)),
                                removal: .scale(scale: 0.86, anchor: .bottomLeading)
                                    .combined(with: .opacity)
                            )
                        )
                        .zIndex(22)
                    }

                    if store.isEditingAddress {
                        AddressEditorOverlay(store: store, settings: settings, onVoiceTap: { startVoiceInput() })
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                            .zIndex(20)
                    }

                    if showVoiceSheet {
                        voiceListeningOverlay
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                            .zIndex(25)
                    }
                } // end else (hasCompletedOnboarding)

                if vaultAuth.showPrivacyShield {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        VStack(spacing: 14) {
                            OnionShieldGlyph(statusColor: nil, size: 52)
                            Text(settings.effectiveDisguiseLabel)
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white.opacity(0.9))
                        }
                    }
                    .allowsHitTesting(false)
                    .transaction { $0.animation = nil }
                    .zIndex(100)
                }

                // Invisible iOS 18+/26+ Apple on-device Translation engine host
                AppleTranslationHostView()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                let needsWallpaper = (store.activeTab?.url == nil) || store.showTabsOverview || p > 0.01
                if needsWallpaper {
                    WallpaperBackdrop(settings: settings)
                } else {
                    ThemePalette.background(mode: settings.themeMode).ignoresSafeArea()
                }
            }
            .onChange(of: store.showTabsOverview) { _, showing in
                guard !isDraggingSwitcher else { return }
                if showing {
                    store.captureActiveSnapshotCommand?()
                }
                withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                    switcherProgress = showing ? 1.0 : 0.0
                }
            }
            .onAppear {
                switcherProgress = store.showTabsOverview ? 1.0 : 0.0
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
        .sheet(isPresented: $store.showTorSheet) { TorControlSheet(tor: tor, bridgeStore: bridgeStore, settings: settings, browser: store) }
        .sheet(isPresented: $store.showBridgesSheet) {
            BridgesView(bridgeStore: bridgeStore, tor: tor, settings: settings)
                .presentationDetents([.fraction(0.76), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        // TabsOverviewView stays mounted inside the root ZStack for continuous Safari swipe-up animation.
        .sheet(isPresented: $store.showTabSearch) { TabSearchOverlay(store: store, settings: settings, vaultAuth: vaultAuth) }
        .sheet(isPresented: $store.showSettings) { SettingsView(settings: settings, tor: tor, bridgeStore: bridgeStore, browser: store) }
        .sheet(isPresented: $store.showPrivacySheet) {
            NavigationStack {
                PrivacySettingsView(settings: settings, browser: store)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(L10n.t("Готово", "Done")) { store.showPrivacySheet = false }
                                .fontWeight(.semibold)
                        }
                    }
            }
            .preferredColorScheme(ThemePalette.colorScheme)
        }
        .onChange(of: store.voiceSearchRequested) { _, requested in
            if requested {
                store.voiceSearchRequested = false
                startVoiceInput()
            }
        }
        .onChange(of: store.activeTabID) { _, _ in
            store.showScrollEdgeButton = false
            store.isNearPageBottom = false
        }
        .onChange(of: settings.autoHideBarOnScroll) { _, enabled in
            if !enabled && store.isBarCollapsed {
                withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                    store.isBarCollapsed = false
                }
            }
        }
        .sheet(isPresented: $store.showAddFavoriteSheet) { AddFavoriteSheet(store: store, settings: settings) }
        .sheet(isPresented: $store.showBookmarksSheet) { BookmarksManagerView(store: store, settings: settings) }
        .sheet(isPresented: $store.showPerSiteSheet) {
            PerSiteSettingsSheet(host: store.activeTab?.url?.host ?? "", settings: settings, store: store)
        }
        .sheet(isPresented: $store.showSiteSecurity) { SiteSecuritySheet(store: store, tor: tor) }
        .sheet(isPresented: $store.showReaderMode) { ReaderModeView(title: store.readerTitle, blocks: store.readerBlocks) }
        .sheet(isPresented: $store.showOfflineArchive) { OfflineArchiveView(store: store, settings: settings) }
        .sheet(isPresented: $store.showVideoDownloader) { VideoDownloaderSheet(store: store, tor: tor, settings: settings) }
        .sheet(isPresented: $store.showQRScanner) {
            QRScannerSheet { scanned in
                if scanned.lowercased().hasPrefix("obfs4 ") || scanned.lowercased().hasPrefix("webtunnel ") || scanned.lowercased().hasPrefix("bridge ") {
                    let count = bridgeStore.addCustomBridges(text: scanned)
                    store.showToast(count > 0 ? "Добавлен мост Tor" : "Мост уже в списке", symbol: "point.3.connected.trianglepath.dotted", style: .success)
                } else { store.openInput(scanned) }
            }
        }
        .sheet(isPresented: $store.showDownloadsSheet) { DownloadsView(settings: settings) }
        .sheet(isPresented: $store.showHistorySheet) { HistoryView(store: store, settings: settings) }
        .sheet(isPresented: $store.showPasswordManager) { PasswordManagerView(settings: settings) }
        .sheet(isPresented: Binding(
            get: { shieldShareURL != nil },
            set: { if !$0 { shieldShareURL = nil } }
        )) {
            if let shareURL = shieldShareURL {
                ShareSheet(items: [shareURL])
            }
        }
        .sheet(isPresented: Binding(
            get: { shieldPDFURL != nil },
            set: { if !$0 {
                if let u = shieldPDFURL { try? FileManager.default.removeItem(at: u) }
                shieldPDFURL = nil
            } }
        ), onDismiss: {
            if let u = shieldPDFURL { try? FileManager.default.removeItem(at: u) }
            shieldPDFURL = nil
        }) {
            if let pdfURL = shieldPDFURL {
                ShareSheet(items: [pdfURL])
            }
        }
        .alert(L10n.t("Открыть внешнее приложение?", "Open external app?"), isPresented: Binding(
            get: { store.pendingExternalURL != nil },
            set: { if !$0 { store.pendingExternalURL = nil } }
        )) {
            Button(L10n.t("Открыть", "Open")) {
                if let url = store.pendingExternalURL {
                    let s = url.scheme?.lowercased() ?? ""
                    let forbidden: Set<String> = ["javascript", "vbscript", "file", "darkonion", "data", "blob"]
                    if !s.isEmpty && !forbidden.contains(s) {
                        UIApplication.shared.open(url)
                    }
                }
                store.pendingExternalURL = nil
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) { store.pendingExternalURL = nil }
        } message: { Text(store.pendingExternalURL?.absoluteString ?? "") }
        .alert(L10n.t("Для .onion нужен Tor", "Tor Required for .onion"), isPresented: Binding(
            get: { store.pendingOnionURL != nil },
            set: { if !$0 { store.pendingOnionURL = nil } }
        )) {
            Button(L10n.t("Подключить Tor", "Connect Tor")) {
                if let target = store.pendingOnionURL {
                    store.pendingOnionURL = nil
                    tor.connect()
                    store.openResolvedURL(target)
                }
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {
                store.pendingOnionURL = nil
            }
        } message: {
            Text(L10n.t(
                "Без подключения к сети Tor сайт .onion не откроется. Включить Tor сейчас?",
                "You cannot access .onion sites without Tor. Connect Tor now?"
            ))
        }
        .alert(L10n.t("Скачать пакет перевода?", "Download Language Pack?"), isPresented: Binding(
            get: { translationBridge.pendingPackDownloadPrompt != nil },
            set: { if !$0 { translationBridge.dismissPendingPackDownload() } }
        )) {
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {
                translationBridge.dismissPendingPackDownload()
            }
            Button(L10n.t("Скачать локально", "Download Locally")) {
                translationBridge.confirmPendingPackDownload()
            }
        } message: {
            Text(L10n.t(
                "Загрузка языкового пакета выполняется системной службой Apple вне Tor. Скачать локальный пакет?",
                "Downloading the language pack uses Apple's system service outside Tor. Download the local pack?"
            ))
        }
    }

    private func torWaitingInterstitial(url: URL) -> some View {
        VStack(spacing: 18) {
            Spacer()
            OnionShieldGlyph(statusColor: tor.phase.isConnecting ? ThemePalette.warning : ThemePalette.danger, size: 54, isLight: ThemePalette.isLight, pulsing: tor.phase.isConnecting)
            VStack(spacing: 6) {
                Text(tor.phase.isConnecting ? L10n.t("Подключаем Tor…", "Connecting Tor…") : L10n.t("Ожидание сети Tor", "Waiting for Tor"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(ThemePalette.primaryText(highContrast: true))
                Text(url.host ?? url.absoluteString)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(ThemePalette.secondaryText(highContrast: true))
                    .lineLimit(1).padding(.horizontal, 36)
            }
            if case .connecting(let p, let summary) = tor.phase {
                VStack(spacing: 8) {
                    ProgressView(value: Double(p) / 100.0).tint(ThemePalette.online).frame(maxWidth: 220)
                    Text("\(p)% • \(summary)").font(.system(size: 12.5)).foregroundStyle(ThemePalette.secondaryText(highContrast: true))
                }
            }
            HStack(spacing: 10) {
                Button { tor.connect() } label: {
                    Text(tor.phase.isConnecting ? L10n.t("Перезапуск", "Restart") : L10n.t("Подключить Tor", "Connect Tor"))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 20).padding(.vertical, 11).background(Capsule().fill(wpTheme.activeAccent))
                }
                .buttonStyle(LiquidPressStyle())
                Button { store.showTorSheet = true } label: {
                    Text(L10n.t("Настроить", "Configure"))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(ThemePalette.primaryText(highContrast: true))
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Capsule().fill(ThemePalette.surface(mode: settings.themeMode)).overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 1)))
                }
                .buttonStyle(LiquidPressStyle())
            }
            Spacer()
        }
        .padding(.bottom, 70)
    }

    private var findInPageBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(ThemePalette.secondaryText(highContrast: true))
            TextField(L10n.t("Найти на странице…", "Find on page…"), text: $store.findQuery)
                .foregroundStyle(ThemePalette.primaryText(highContrast: true))
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .onSubmit { store.findCommand?(store.findQuery, true) }
            if !store.findStatusText.isEmpty {
                Text(store.findStatusText).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Button { store.findCommand?(store.findQuery, false) } label: { Image(systemName: "chevron.up").foregroundStyle(ThemePalette.primaryText(highContrast: true)) }
            Button { store.findCommand?(store.findQuery, true) } label: { Image(systemName: "chevron.down").foregroundStyle(ThemePalette.primaryText(highContrast: true)) }
            Button { store.clearFindCommand?(); withAnimation(Motion.snappy()) { store.showFindInPage = false } } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background { LiquidGlassBackground(shape: Capsule(), tintOpacity: 0.85, interactive: false) }
    }

    private func startVoiceInput() {
        showVoiceSheet = true; voiceService.transcript = ""
        voiceService.start { text in store.addressInput = text }
    }

    private var voiceListeningOverlay: some View {
        ZStack {
            Color.black.opacity(0.80).ignoresSafeArea().onTapGesture { voiceService.stop(); showVoiceSheet = false }
            VStack(spacing: 18) {
                Circle().fill(ThemePalette.online.opacity(0.18)).frame(width: 96, height: 96)
                    .overlay(Image(systemName: "mic.fill").font(.system(size: 38)).foregroundStyle(voiceService.isListening ? ThemePalette.online : .white))
                Text(voiceService.errorText ?? (voiceService.transcript.isEmpty ? L10n.t("Слушаю…", "Listening…") : voiceService.transcript))
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(.center).padding(.horizontal, 32)
                HStack(spacing: 12) {
                    Button(L10n.t("Отмена", "Cancel")) { voiceService.stop(); showVoiceSheet = false }
                        .foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 18).padding(.vertical, 10).background(Capsule().fill(Color.white.opacity(0.12)))
                    Button(L10n.t("Найти", "Go")) {
                        let q = voiceService.transcript; voiceService.stop(); showVoiceSheet = false
                        if !q.isEmpty { store.openInput(q) }
                    }
                    .fontWeight(.semibold).foregroundStyle(.black).padding(.horizontal, 22).padding(.vertical, 10).background(Capsule().fill(Color.white))
                }
            }
        }
    }

    // MARK: - Chrome-style Password Save Prompt & Face ID Autofill Pill

    private func passwordSaveBanner(_ pending: PendingPasswordSave) -> some View {
        let isLight = settings.themeMode.resolvedIsLight
        let primary = ThemePalette.primaryText(highContrast: true)
        let secondary = ThemePalette.secondaryText(highContrast: true)
        return HStack(spacing: 10) {
            TelegramSquircleIcon(symbol: "key.fill", colors: [wpTheme.activeAccent], size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.t("Сохранить пароль?", "Save password?"))
                    .font(ThemePalette.uiFont(13.5, weight: .semibold))
                    .foregroundStyle(primary)
                Text(pending.username.isEmpty ? pending.domain : "\(pending.username) • \(pending.domain)")
                    .font(ThemePalette.uiFont(11.5))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Button(L10n.t("Нет", "No")) {
                withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                    passwordManager.dismissPendingSave()
                }
            }
            .font(ThemePalette.uiFont(12.5, weight: .medium))
            .foregroundStyle(secondary)
            .buttonStyle(.plain)

            Button {
                Task {
                    let ok = await passwordManager.confirmPendingSave()
                    if ok {
                        store.showToast(L10n.t("Пароль сохранён (AES-256)", "Password saved (AES-256)"), symbol: "key.fill", style: .success)
                    }
                }
            } label: {
                Text(L10n.t("Сохранить", "Save"))
                    .font(ThemePalette.uiFont(12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(wpTheme.activeAccent))
            }
            .buttonStyle(LiquidPressStyle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(ThemePalette.surface(mode: settings.themeMode))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.12), lineWidth: 0.7))
        )
        .shadow(color: .black.opacity(isLight ? 0.12 : 0.45), radius: 12, y: 6)
    }

    private var scrollEdgePill: some View {
        let isLight = settings.themeMode.resolvedIsLight
        let fg: Color = isLight ? Color(hex: "1C1C1E") : .white
        let divColor: Color = isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.14)
        return VStack(spacing: 0) {
            Button {
                Haptics.light()
                store.scrollToEdgeCommand?(true)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(fg.opacity(store.isNearPageBottom ? 1.0 : 0.78))
                    .frame(width: 38, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("Вверх", "Scroll to Top"))

            Rectangle()
                .fill(divColor)
                .frame(width: 20, height: 0.6)

            Button {
                Haptics.light()
                store.scrollToEdgeCommand?(false)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(fg.opacity(store.isNearPageBottom ? 0.35 : 0.92))
                    .frame(width: 38, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("Вниз", "Scroll to Bottom"))
        }
        .background {
            LiquidGlassBackground(shape: Capsule(), tintOpacity: max(0.76, settings.glassOpacity), interactive: true)
        }
        .shadow(color: .black.opacity(isLight ? 0.10 : 0.36), radius: 10, y: 4)
    }

    private var passwordAutofillPill: some View {
        let primary = ThemePalette.primaryText(highContrast: true)
        return HStack(spacing: 8) {
            Button {
                Haptics.light()
                Task {
                    let host = store.activeTab?.url?.host
                    let wasUnlocked = passwordManager.isUnlocked
                    var unlocked = wasUnlocked
                    if !unlocked {
                        unlocked = await passwordManager.unlock(reason: L10n.t("Заполнить пароль для \(host ?? "сайта")", "Fill password for \(host ?? "site")"))
                    }
                    guard unlocked else { return }
                    let matches = passwordManager.matchingCredentials(for: host)
                    if let first = matches.first, matches.count == 1 {
                        if let fillCmd = store.fillLoginCommand {
                            fillCmd(first.username, first.password, host) { ok in
                                if !wasUnlocked { passwordManager.lock() }
                                if ok {
                                    withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                                        store.passwordFieldFocused = false
                                    }
                                    Haptics.success()
                                    store.showToast(L10n.t("Данные подставлены", "Credentials filled"), symbol: "key.fill", style: .success)
                                } else {
                                    Haptics.warning()
                                    store.showToast(L10n.t("Не удалось заполнить поле (проверьте HTTPS/домен)", "Could not fill field (check HTTPS/domain)"), symbol: "exclamationmark.triangle.fill", style: .warning)
                                }
                            }
                        } else {
                            if !wasUnlocked { passwordManager.lock() }
                            store.showToast(L10n.t("Поле ввода недоступно", "Input field unavailable"), symbol: "exclamationmark.triangle.fill", style: .warning)
                        }
                    } else {
                        store.showPasswordManager = true
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(wpTheme.activeAccent)
                    Text(L10n.t("Заполнить (Face ID)", "Autofill (Face ID)"))
                        .font(ThemePalette.uiFont(12, weight: .semibold))
                        .foregroundStyle(primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .background {
                    LiquidGlassBackground(shape: Capsule(), tintOpacity: max(0.75, settings.glassOpacity), interactive: true)
                }
            }
            .buttonStyle(LiquidPressStyle())

            Button {
                let host = store.activeTab?.url?.host
                let pwd = PasswordManagerService.generateStrongPassword(length: 20, includeSymbols: true)
                if let genCmd = store.fillGeneratedPasswordCommand {
                    genCmd(pwd, host) { ok in
                        if ok {
                            ClipboardGuard.copySensitive(pwd, expiresIn: 30)
                            withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                                store.passwordFieldFocused = false
                            }
                            Haptics.success()
                            store.showToast(
                                L10n.t("Сложный пароль создан и скопирован (30с)", "Strong password filled & copied (30s)"),
                                symbol: "lock.rotation",
                                style: .success
                            )
                        } else {
                            Haptics.warning()
                            store.showToast(
                                L10n.t("Выберите поле пароля на HTTPS-сайте", "Focus a password field on an HTTPS site"),
                                symbol: "exclamationmark.triangle.fill",
                                style: .warning
                            )
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(wpTheme.activeAccent)
                    Text(L10n.t("Сгенерировать", "Generate"))
                        .font(ThemePalette.uiFont(12, weight: .semibold))
                        .foregroundStyle(primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background {
                    LiquidGlassBackground(shape: Capsule(), tintOpacity: max(0.75, settings.glassOpacity), interactive: true)
                }
            }
            .buttonStyle(LiquidPressStyle())
        }
    }

    // MARK: - Context-Aware Liquid Glass Shield Menu (Home: Tor-only | Website: Tor + Aura Block + Translate + Privacy)

    private func shieldGlassPopoverMenu(metrics: DeviceMetrics) -> some View {
        let isLight = settings.themeMode.resolvedIsLight
        let fg: Color = isLight ? Color(hex: "1C1C1E") : .white
        let subFg: Color = isLight ? Color.black.opacity(0.48) : Color.white.opacity(0.58)
        let divColor: Color = isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.11)
        let isTorWaiting = tor.shouldBlockClearnetRequests || (store.activeTab?.isOnion == true && !tor.hasLiveProxy)
        let hasWebPage = store.activeTab?.url != nil && !isTorWaiting
        let statusColor: Color = tor.phase.isConnected
            ? ThemePalette.online
            : (tor.phase.isConnecting ? ThemePalette.warning : (tor.phase.isErrorColor ? ThemePalette.danger : subFg))
        let statusText: String = {
            if tor.phase.isConnected {
                return tor.isUsingSnowflake ? "Snowflake" : L10n.t("Tor включён", "Tor On")
            }
            if case .connecting(let p, _) = tor.phase {
                return L10n.t("Подключение \(p)%", "Connecting \(p)%")
            }
            if case .error = tor.phase {
                return L10n.t("Ошибка Tor", "Tor Error")
            }
            return "Tor OFF"
        }()
        let subtitleText: String = {
            if tor.phase.isConnected {
                let ping = tor.currentLatencyMs > 0 ? TorManager.formatLatency(tor.currentLatencyMs) : "OK"
                return "\(tor.activeTransportLabel) • \(ping)"
            }
            if case .connecting(_, let summary) = tor.phase {
                return summary
            }
            return tor.isExternalVPNActive
                ? L10n.t("VPN обнаружен", "VPN detected")
                : L10n.t("Нажмите, чтобы включить", "Tap to connect")
        }()
        let menuShape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let selectedBridgesCount = bridgeStore.bridges.filter { $0.isSelected && $0.isEnabled && $0.lastStatus != .offline }.count
        let totalBlocked = settings.totalBlockedTrackers + settings.totalBlockedRedirects
        let leadingPad = metrics.horizontalPadding + (metrics.isCompact ? 42 : 48)
        let menuWidth = max(220, min(hasWebPage ? 290 : 272, metrics.width - leadingPad - 12))
        let maxMenuHeight = min(metrics.height * 0.72, 560)

        return Group {
            if !hasWebPage {
                // HOME PAGE: Compact Tor-Only Liquid Glass menu
                VStack(alignment: .leading, spacing: 10) {
                    shieldTorHeader(statusColor: statusColor, statusText: statusText, subtitleText: subtitleText, isLight: isLight, fg: fg, subFg: subFg)
                        .padding(.horizontal, 14)
                        .padding(.top, 12)

                    HStack(spacing: 5) {
                        torQuickModeChip(L10n.t("Авто", "Auto"), active: settings.torMode == .auto, isLight: isLight, fg: fg) {
                            selectTorModeFromShield(.auto)
                        }
                        torQuickModeChip("VPN", active: settings.torMode == .vpnDirect, isLight: isLight, fg: fg) {
                            selectTorModeFromShield(.vpnDirect)
                        }
                        torQuickModeChip(L10n.t("Мосты", "Bridges"), active: settings.torMode == .bridges, isLight: isLight, fg: fg) {
                            selectTorModeFromShield(.bridges)
                        }
                        torQuickModeChip("Snow", active: settings.torMode == .snowflake, isLight: isLight, fg: fg) {
                            selectTorModeFromShield(.snowflake)
                        }
                    }
                    .padding(.horizontal, 12)

                    Divider().background(divColor).padding(.horizontal, 14)

                    VStack(spacing: 0) {
                        shieldMenuRow(
                            symbol: "antenna.radiowaves.left.and.right",
                            title: L10n.t("Мосты Tor", "Tor Bridges"),
                            trailingText: "\(selectedBridgesCount)/\(bridgeStore.bridges.count)",
                            fg: fg
                        ) {
                            closeShieldMenu()
                            store.showBridgesSheet = true
                        }
                        shieldMenuRow(
                            symbol: "slider.horizontal.3",
                            title: L10n.t("Настройки Tor…", "Tor Settings…"),
                            fg: fg
                        ) {
                            closeShieldMenu()
                            store.showTorSheet = true
                        }
                    }
                    .padding(.bottom, 6)
                }
                .frame(width: menuWidth)
                .fixedSize(horizontal: false, vertical: true)
            } else {
                // WEBSITE: Scrollable iOS 27 Safari Liquid Glass Menu (matches photo-7/8/9, replaces ...)
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 2) {
                        shieldTorHeader(statusColor: statusColor, statusText: statusText, subtitleText: subtitleText, isLight: isLight, fg: fg, subFg: subFg)
                            .padding(.horizontal, 14)
                            .padding(.top, 12)
                            .padding(.bottom, 6)

                        if tor.phase.isConnected {
                            shieldMenuRow("arrow.triangle.2.circlepath", L10n.t("Новая цепочка (IP)", "New Circuit (IP)"), fg: fg) {
                                closeShieldMenu()
                                tor.requestNewCircuit()
                            }
                        }

                        Divider().background(divColor).padding(.horizontal, 16).padding(.vertical, 3)

                        // Reader & Translation (Safari photo-7 style)
                        shieldMenuRow("doc.text", L10n.t("Показать «Для чтения»", "Show Reader"), fg: fg) {
                            closeShieldMenu()
                            store.extractReaderCommand? { title, blocks in
                                store.readerTitle = title
                                store.readerBlocks = blocks
                                store.showReaderMode = true
                            }
                        }
                        // Single-tap page + image translation to Russian (no nested language buttons, zero clipping)
                        shieldMenuRow(
                            "translate",
                            store.isPageTranslated
                                ? L10n.t("Показать оригинал", "Show Original")
                                : (settings.translationTarget == .ru
                                   ? L10n.t("Перевести на русский", "Translate to Russian")
                                   : L10n.t("Перевести на \(settings.translationTarget.title)", "Translate to \(settings.translationTarget.title)")),
                            trailingDot: store.isPageTranslated ? ThemePalette.online : nil,
                            fg: fg
                        ) {
                            let targetCode = settings.translationTarget.rawValue
                            Haptics.selection()
                            closeShieldMenu()
                            store.translatePageCommand?(targetCode)
                        }
                        // Temporary Hide Elements (restores on reload or X cancel)
                        shieldMenuRow(
                            "eye.slash.circle",
                            store.isHideElementMode
                                ? L10n.t("Завершить скрытие элементов", "Done Hiding Elements")
                                : L10n.t("Скрыть элементы", "Hide Elements"),
                            fg: fg
                        ) {
                            let next = !store.isHideElementMode
                            closeShieldMenu()
                            if next {
                                store.hideElementsHiddenCount = 0
                                withAnimation(Motion.smooth(reduced: settings.reducedMotionOverride)) {
                                    store.isHideElementMode = true
                                }
                                store.setHideElementModeCommand?(true)
                            } else {
                                store.finishHideElementsCommand?(true)
                                withAnimation(Motion.smooth(reduced: settings.reducedMotionOverride)) {
                                    store.isHideElementMode = false
                                }
                            }
                        }

                        Divider().background(divColor).padding(.horizontal, 16).padding(.vertical, 3)

                        // Share, Bookmark, Read Later, Find
                        shieldMenuRow("square.and.arrow.up", L10n.t("Поделиться", "Share"), fg: fg) {
                            let raw = store.activeTab?.url
                            let u = raw.map { settings.stripTrackingParams ? URLSanitizer.stripTrackingParameters(from: $0) : $0 }
                            closeShieldMenu()
                            shieldShareURL = u
                        }
                        shieldMenuRow("bookmark", L10n.t("Добавить в: Закладки", "Add Bookmark"), fg: fg) {
                            if let tab = store.activeTab, let url = tab.url {
                                store.addFavorite(title: tab.title, urlString: url.absoluteString)
                            }
                            closeShieldMenu()
                        }
                        shieldMenuRow(
                            store.isCurrentPageInReadingList ? "bookmark.fill" : "book",
                            store.isCurrentPageInReadingList
                                ? L10n.t("Убрать из «Дочитать»", "Remove Read Later")
                                : L10n.t("Дочитать позже", "Read Later"),
                            fg: fg
                        ) {
                            store.toggleCurrentPageInReadingList()
                            closeShieldMenu()
                        }
                        shieldMenuRow("doc.text.magnifyingglass", L10n.t("Найти на странице", "Find on Page"), fg: fg) {
                            closeShieldMenu()
                            withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                                store.showFindInPage = true
                            }
                        }

                        Divider().background(divColor).padding(.horizontal, 16).padding(.vertical, 3)

                        // Aura Block & Desktop Mode (Safari photo-7/8)
                        shieldMenuRow(
                            settings.adBlockMode == .off ? "shield.slash" : "checkmark.shield.fill",
                            settings.adBlockMode == .off
                                ? L10n.t("Включить Aura Block", "Enable Aura Block")
                                : "Aura Block • \(L10n.t("Вкл", "On"))",
                            subtitle: totalBlocked > 0 ? L10n.t("Заблокировано: \(totalBlocked)", "Blocked: \(totalBlocked)") : nil,
                            trailingToggleOn: settings.adBlockMode != .off,
                            fg: fg,
                            subFg: subFg
                        ) {
                            settings.adBlockMode = (settings.adBlockMode == .off) ? .premium : .off
                            closeShieldMenu()
                            store.reloadCommand?()
                        }
                        shieldMenuRow(
                            (store.activeTab?.desktopMode ?? false) ? "iphone" : "desktopcomputer",
                            (store.activeTab?.desktopMode ?? false)
                                ? L10n.t("Мобильная версия сайта", "Request Mobile Website")
                                : L10n.t("Запросить версию для ПК", "Request Desktop Website"),
                            fg: fg
                        ) {
                            store.toggleDesktopModeForActiveTab()
                            closeShieldMenu()
                        }

                        // OLED Night Dimmer (smooth custom slider — zero ScrollView fight or stretched thumb)
                        AuraDimmerSlider(
                            value: $settings.comicBrightnessDimmer,
                            accent: wpTheme.activeAccent,
                            fg: fg,
                            subFg: subFg,
                            isLight: isLight
                        )
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)

                        Divider().background(divColor).padding(.horizontal, 16).padding(.vertical, 3)

                        // Listen, PDF, Offline, Private Vault (Safari photo-8/9)
                        shieldMenuRow(
                            store.isSpeakingPage ? "stop.circle.fill" : "waveform",
                            store.isSpeakingPage
                                ? L10n.t("Остановить чтение", "Stop Listening")
                                : L10n.t("Слушать страницу", "Listen to Page"),
                            fg: fg
                        ) {
                            closeShieldMenu()
                            if store.isSpeakingPage {
                                PageSpeechService.shared.stop()
                            } else {
                                store.extractReaderCommand? { title, blocks in
                                    let full = ([title] + blocks).joined(separator: ". ")
                                    let langCode = settings.translationTarget == .en ? "en-US" : "ru-RU"
                                    PageSpeechService.shared.toggleSpeaking(text: full, languageCode: langCode)
                                }
                            }
                        }
                        shieldMenuRow(
                            "doc.richtext",
                            isExportingPDF
                                ? L10n.t("Создание PDF…", "Creating PDF…")
                                : L10n.t("Скриншот страницы (PDF)", "Full-Page PDF"),
                            fg: fg
                        ) {
                            guard !isExportingPDF, let exportPDF = store.exportFullPagePDFCommand else {
                                closeShieldMenu()
                                return
                            }
                            isExportingPDF = true
                            closeShieldMenu()
                            exportPDF { pdf in
                                isExportingPDF = false
                                if let pdf { shieldPDFURL = pdf }
                                else { store.showToast(L10n.t("Ошибка PDF", "PDF failed"), symbol: "exclamationmark.triangle", style: .warning) }
                            }
                        }
                        shieldMenuRow("arrow.down.doc", L10n.t("Сохранить оффлайн", "Save Offline"), fg: fg) {
                            closeShieldMenu()
                            store.saveOfflineArchiveCommand?()
                        }
                        shieldMenuRow("lock.fill", L10n.t("В приватную папку", "Send to Private Folder"), fg: fg) {
                            store.sendActiveTabToVault()
                            closeShieldMenu()
                        }

                        Divider().background(divColor).padding(.horizontal, 16).padding(.vertical, 3)

                        // Deep Navigation Rows (Safari photo-9 bottom)
                        shieldMenuRow("antenna.radiowaves.left.and.right", L10n.t("Мосты и Tor…", "Tor & Bridges…"), trailingText: "\(selectedBridgesCount)/\(bridgeStore.bridges.count)", showChevron: true, fg: fg) {
                            closeShieldMenu()
                            store.showTorSheet = true
                        }
                        shieldMenuRow("lock.shield", L10n.t("Конфиденциальность и безопасность", "Privacy & Security"), showChevron: true, fg: fg) {
                            closeShieldMenu()
                            store.showSiteSecurity = true
                        }
                        shieldMenuRow("gearshape", L10n.t("Настройки сайта…", "Website Settings…"), showChevron: true, fg: fg) {
                            closeShieldMenu()
                            store.showPerSiteSheet = true
                        }
                        Spacer(minLength: 8)
                    }
                }
                .frame(width: menuWidth)
                .frame(maxHeight: maxMenuHeight)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background {
            LiquidGlassBackground(
                shape: menuShape,
                tintOpacity: max(0.58, settings.glassOpacity * 0.90),
                interactive: false,
                specularStrength: 1.05
            )
            .overlay {
                menuShape.fill(
                    LinearGradient(
                        colors: isLight
                            ? [Color.white.opacity(0.42), Color.white.opacity(0.16)]
                            : [Color.white.opacity(0.10), Color.black.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .clipShape(menuShape)
        }
        .shadow(color: .black.opacity(isLight ? 0.14 : 0.42), radius: 18, y: 8)
    }

    private func shieldTorHeader(statusColor: Color, statusText: String, subtitleText: String, isLight: Bool, fg: Color, subFg: Color) -> some View {
        HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(statusColor.opacity(isLight ? 0.14 : 0.18))
                    .frame(width: 36, height: 36)
                OnionShieldGlyph(statusColor: statusColor, size: 19, isLight: isLight, pulsing: tor.phase.isConnecting)
            }
            VStack(alignment: .leading, spacing: 1.5) {
                Text(statusText)
                    .font(ThemePalette.uiFont(14.5, weight: .semibold))
                    .foregroundStyle(fg)
                    .lineLimit(1)
                Text(subtitleText)
                    .font(ThemePalette.uiFont(11.5))
                    .foregroundStyle(subFg)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                Haptics.medium()
                tor.toggleConnection()
            } label: {
                ZStack {
                    Capsule()
                        .fill((tor.phase.isConnected || tor.phase.isConnecting) ? ThemePalette.online : (isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.18)))
                        .frame(width: 48, height: 28)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 22, height: 22)
                        .shadow(color: .black.opacity(0.20), radius: 2, y: 1)
                        .offset(x: (tor.phase.isConnected || tor.phase.isConnecting) ? 10 : -10)
                }
                .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: tor.phase.isConnected || tor.phase.isConnecting)
            }
            .buttonStyle(.plain)
        }
    }

    private func shieldMenuRow(
        _ symbol: String,
        _ title: String,
        subtitle: String? = nil,
        trailingText: String? = nil,
        trailingDot: Color? = nil,
        trailingToggleOn: Bool? = nil,
        showChevron: Bool = false,
        fg: Color,
        subFg: Color = .secondary,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: 13) {
                Image(systemName: symbol)
                    .font(.system(size: 16.5, weight: .regular))
                    .foregroundStyle(fg.opacity(0.92))
                    .frame(width: 22, alignment: .center)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(ThemePalette.uiFont(14.5, weight: .regular))
                        .foregroundStyle(fg)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle {
                        Text(subtitle)
                            .font(ThemePalette.uiFont(11.5))
                            .foregroundStyle(subFg)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 6)
                if let trailingText {
                    Text(trailingText)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(fg.opacity(0.5))
                }
                if let trailingToggleOn {
                    Image(systemName: trailingToggleOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16.5, weight: .medium))
                        .foregroundStyle(trailingToggleOn ? ThemePalette.online : fg.opacity(0.28))
                } else if let trailingDot {
                    Circle().fill(trailingDot).frame(width: 8, height: 8)
                } else if showChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(fg.opacity(0.35))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func torQuickModeChip(_ title: String, active: Bool, isLight: Bool, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(ThemePalette.uiFont(11.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .white : fg.opacity(0.86))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6.5)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(active ? wpTheme.activeAccent : (isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.10)))
                )
        }
        .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride))
    }

    private func selectTorModeFromShield(_ mode: TorMode) {
        Haptics.selection()
        settings.torMode = mode
    }

    private func shieldMenuRow(
        symbol: String,
        title: String,
        trailingText: String? = nil,
        trailingDot: Color? = nil,
        trailingToggleOn: Bool? = nil,
        fg: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.light()
            action()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(fg.opacity(0.88))
                    .frame(width: 20, alignment: .center)
                Text(title)
                    .font(ThemePalette.uiFont(14, weight: .regular))
                    .foregroundStyle(fg)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
                Spacer(minLength: 6)
                if let trailingText {
                    Text(trailingText)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(fg.opacity(0.5))
                }
                if let trailingToggleOn {
                    Image(systemName: trailingToggleOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(trailingToggleOn ? ThemePalette.online : fg.opacity(0.28))
                } else if let trailingDot {
                    Circle()
                        .fill(trailingDot)
                        .frame(width: 8, height: 8)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(fg.opacity(0.32))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride, pressedScale: 0.975))
    }

    private func closeShieldMenu() {
        withAnimation(Motion.popover(reduced: settings.reducedMotionOverride)) {
            store.showShieldMenu = false
        }
    }
}

private struct AuraDimmerSlider: View {
    @Binding var value: Double
    let accent: Color
    let fg: Color
    let subFg: Color
    let isLight: Bool

    @State private var localValue: Double = 0
    @State private var isDragging = false

    private let maxDimmer: Double = 0.75

    var body: some View {
        let ratio = max(0, min(1, localValue / maxDimmer))
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sun.min.fill")
                    .font(.system(size: 13.5))
                    .foregroundStyle(isDragging ? accent : subFg)
                Text(L10n.t("Затемнение OLED", "OLED Dimmer"))
                    .font(ThemePalette.uiFont(13.5, weight: .medium))
                    .foregroundStyle(fg.opacity(0.92))
                Spacer()
                Text("\(Int((localValue * 100).rounded()))%")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(isDragging ? accent : subFg)
                    .contentTransition(.numericText())
            }
            GeometryReader { geo in
                let trackW = max(1, geo.size.width)
                let thumbSize: CGFloat = isDragging ? 22 : 18
                let usableW = max(1, trackW - thumbSize)
                let thumbX = usableW * ratio

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.16))
                        .frame(height: 5)
                    Capsule()
                        .fill(accent)
                        .frame(width: max(6, thumbX + thumbSize * 0.5), height: 5)
                    Circle()
                        .fill(Color.white)
                        .frame(width: thumbSize, height: thumbSize)
                        .shadow(color: .black.opacity(0.28), radius: isDragging ? 5 : 3, y: 1)
                        .overlay(Circle().strokeBorder(isLight ? Color.black.opacity(0.08) : Color.clear, lineWidth: 0.6))
                        .offset(x: thumbX)
                }
                .frame(height: 24)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            if !isDragging {
                                isDragging = true
                                Haptics.soft()
                            }
                            let nextRatio = max(0, min(1, g.location.x / trackW))
                            localValue = nextRatio * maxDimmer
                        }
                        .onEnded { g in
                            let nextRatio = max(0, min(1, g.location.x / trackW))
                            let finalVal = nextRatio * maxDimmer
                            localValue = finalVal
                            value = finalVal
                            withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                                isDragging = false
                            }
                        }
                )
            }
            .frame(height: 24)
        }
        .onAppear { localValue = value }
        .onChange(of: value) { _, newVal in
            if !isDragging { localValue = newVal }
        }
    }
}

private extension TorConnectionPhase {
    var isErrorColor: Bool {
        if case .error = self { return true }
        return false
    }
}

extension Notification.Name {
    static let darkOnionComicScroll = Notification.Name("darkOnionComicScroll")
}

// MARK: - Isolated Performance Layers (prevent Tor logs, loadProgress & scroll pixels from redrawing RootBrowserView/TabsOverviewView)

private struct ActiveTabBrowserLayer: View {
    let metrics: DeviceMetrics
    @ObservedObject var store: BrowserStore
    @ObservedObject var tor: TorManager
    @ObservedObject var settings: AppSettings
    @ObservedObject private var telemetry = LiveBrowserTelemetry.shared
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    let onOpenTorSheet: () -> Void

    var body: some View {
        let currentTab = store.activeTab
        let currentURL = currentTab?.url
        let isBlockedByTor = (currentURL != nil) && (tor.shouldBlockClearnetRequests || (currentTab?.isOnion == true && !tor.hasLiveProxy))
        let showWebView = (currentURL != nil) && !isBlockedByTor
        let barCollapsed = settings.autoHideBarOnScroll && telemetry.isBarCollapsed && (currentURL != nil)
        let barInset: CGFloat = barCollapsed
            ? (36 + max(4, metrics.bottomBarPaddingBottom - 10) + 10)
            : (metrics.bottomBarCapsuleHeight + metrics.bottomBarPaddingBottom + 16)

        ZStack {
            // Permanently mounted host backed by RAM-only LRU WebViewPool (0ms instant switch, zero black flash)
            WebViewContainer(
                activeTab: currentTab,
                activeURL: currentURL,
                bottomBarInset: barInset,
                proxyGeneration: tor.proxyGeneration,
                store: store,
                tor: tor,
                settings: settings
            )
            .ignoresSafeArea(edges: .bottom)
            .opacity(showWebView ? 1 : 0)
            .allowsHitTesting(showWebView)
            .overlay {
                if showWebView && settings.comicBrightnessDimmer > 0.01 {
                    Color.black.opacity(settings.comicBrightnessDimmer)
                        .allowsHitTesting(false)
                        .ignoresSafeArea()
                }
            }

            if let url = currentURL, isBlockedByTor {
                torWaitingCard(url: url)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
            } else if currentURL == nil {
                StartPageView(
                    metrics: metrics,
                    store: store,
                    tor: tor,
                    settings: settings,
                    onOpenTorSheet: onOpenTorSheet
                )
                .background {
                    WallpaperBackdrop(settings: settings)
                }
            }
        }
        .onChange(of: WebViewContainer.securitySignature(tor: tor, settings: settings)) { _, sig in
            WebViewPool.shared.syncSecuritySignature(sig)
        }
    }

    private func torWaitingCard(url: URL) -> some View {
        VStack(spacing: 18) {
            Spacer()
            OnionShieldGlyph(statusColor: tor.phase.isConnecting ? ThemePalette.warning : ThemePalette.danger, size: 54, isLight: ThemePalette.isLight, pulsing: tor.phase.isConnecting)
            VStack(spacing: 6) {
                Text(tor.phase.isConnecting ? L10n.t("Подключаем Tor…", "Connecting Tor…") : L10n.t("Ожидание сети Tor", "Waiting for Tor"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(ThemePalette.primaryText(highContrast: true))
                Text(url.host ?? url.absoluteString)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(ThemePalette.secondaryText(highContrast: true))
                    .lineLimit(1).padding(.horizontal, 36)
            }
            if case .connecting(let p, let summary) = tor.phase {
                VStack(spacing: 8) {
                    ProgressView(value: Double(p) / 100.0).tint(ThemePalette.online).frame(maxWidth: 220)
                    Text("\(p)% • \(summary)").font(.system(size: 12.5)).foregroundStyle(ThemePalette.secondaryText(highContrast: true))
                }
            }
            HStack(spacing: 10) {
                Button { tor.connect() } label: {
                    Text(tor.phase.isConnecting ? L10n.t("Перезапуск", "Restart") : L10n.t("Подключить Tor", "Connect Tor"))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 20).padding(.vertical, 11).background(Capsule().fill(wpTheme.activeAccent))
                }
                .buttonStyle(LiquidPressStyle())
                Button { onOpenTorSheet() } label: {
                    Text(L10n.t("Настроить", "Configure"))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(ThemePalette.primaryText(highContrast: true))
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(Capsule().fill(ThemePalette.surface(mode: settings.themeMode)).overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 1)))
                }
                .buttonStyle(LiquidPressStyle())
            }
            Spacer()
        }
        .padding(.bottom, 70)
    }
}

private struct BarAwareBottomPadding: ViewModifier {
    let metrics: DeviceMetrics
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: BrowserStore
    @ObservedObject private var telemetry = LiveBrowserTelemetry.shared
    let extra: CGFloat
    let collapsedHeight: CGFloat

    func body(content: Content) -> some View {
        let collapsed = settings.autoHideBarOnScroll && telemetry.isBarCollapsed && (store.activeTab?.url != nil)
        content.padding(.bottom, (collapsed ? collapsedHeight : metrics.bottomBarCapsuleHeight) + metrics.bottomBarPaddingBottom + extra)
    }
}

private struct ScrollEdgePillOverlay: View {
    let metrics: DeviceMetrics
    let store: BrowserStore
    @ObservedObject var settings: AppSettings
    @ObservedObject private var telemetry = LiveBrowserTelemetry.shared

    var body: some View {
        if telemetry.showScrollEdgeButton {
            let isLight = settings.themeMode.resolvedIsLight
            let fg: Color = isLight ? Color(hex: "1C1C1E") : .white
            let divColor: Color = isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.14)
            let collapsed = settings.autoHideBarOnScroll && telemetry.isBarCollapsed

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    VStack(spacing: 0) {
                        Button {
                            Haptics.light()
                            store.scrollToEdgeCommand?(true)
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(fg.opacity(telemetry.isNearPageBottom ? 1.0 : 0.78))
                                .frame(width: 38, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.t("Вверх", "Scroll to Top"))

                        Rectangle()
                            .fill(divColor)
                            .frame(width: 20, height: 0.6)

                        Button {
                            Haptics.light()
                            store.scrollToEdgeCommand?(false)
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(fg.opacity(telemetry.isNearPageBottom ? 0.35 : 0.92))
                                .frame(width: 38, height: 34)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.t("Вниз", "Scroll to Bottom"))
                    }
                    .background {
                        LiquidGlassBackground(shape: Capsule(), tintOpacity: max(0.76, settings.glassOpacity), interactive: true)
                    }
                    .shadow(color: .black.opacity(isLight ? 0.10 : 0.36), radius: 10, y: 4)
                }
            }
            .padding(.trailing, max(12, metrics.horizontalPadding - 2))
            .padding(.bottom, (collapsed ? 36 : metrics.bottomBarCapsuleHeight) + metrics.bottomBarPaddingBottom + 14)
            .transition(.scale(scale: 0.85, anchor: .trailing).combined(with: .opacity))
        }
    }
}

