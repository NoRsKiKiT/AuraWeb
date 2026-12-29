import SwiftUI

struct RootBrowserView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var tor: TorManager
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var vaultAuth: VaultAuthManager
    @ObservedObject private var passwordManager = PasswordManagerService.shared

    @StateObject private var voiceService = VoiceSearchService()
    @State private var showVoiceSheet = false

    var body: some View {
        GeometryReader { geo in
            let metrics = DeviceMetrics(width: geo.size.width, height: geo.size.height)

            ZStack {
                if let tab = store.activeTab, let url = tab.url {
                    if tor.shouldBlockClearnetRequests || (tab.isOnion && !tor.phase.isConnected && settings.torMode != .customSocks5) {
                        torWaitingInterstitial(url: url)
                    } else {
                        WebViewContainer(
                            tab: tab,
                            url: url,
                            proxyGeneration: tor.proxyGeneration,
                            store: store,
                            tor: tor,
                            settings: settings
                        )
                        .id("\(tab.id.uuidString)-\(tor.proxyGeneration.uuidString)")
                        .ignoresSafeArea(edges: .bottom)
                        .overlay {
                            if settings.comicBrightnessDimmer > 0.01 {
                                Color.black.opacity(settings.comicBrightnessDimmer)
                                    .allowsHitTesting(false)
                                    .ignoresSafeArea()
                            }
                        }
                    }
                } else {
                    StartPageView(
                        metrics: metrics,
                        store: store,
                        tor: tor,
                        settings: settings,
                        onOpenTorSheet: { store.showTorSheet = true }
                    )
                }

                // Floating Find-In-Page Bar
                if store.showFindInPage {
                    VStack {
                        findInPageBar.padding(.horizontal, 16).padding(.top, 8)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Floating Three-Piece Liquid Glass Bottom Bar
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
                    BottomLiquidBar(
                        metrics: metrics,
                        store: store,
                        tor: tor,
                        settings: settings,
                        onVoiceTap: { startVoiceInput() },
                        onOpenTorSheet: { store.showTorSheet = true }
                    )
                }

                // Optional comic reader edge tap zones (smooth page-down / page-up)
                if settings.comicTapTurnPages && store.activeTab?.url != nil && !store.isEditingAddress && !store.showShieldMenu {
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
                }

                // Floating iOS Liquid Glass Shield Menu (photo-3.jpg style)
                if store.showShieldMenu {
                    ZStack(alignment: .bottomLeading) {
                        Color.black.opacity(settings.themeMode == .light ? 0.14 : 0.34)
                            .ignoresSafeArea()
                            .onTapGesture {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                    store.showShieldMenu = false
                                }
                            }
                        shieldGlassPopoverMenu(metrics: metrics)
                            .padding(.leading, metrics.horizontalPadding + (metrics.isCompact ? 42 : 48))
                            .padding(.bottom, metrics.bottomBarCapsuleHeight + metrics.bottomBarPaddingBottom + 18)
                            .transition(.scale(scale: 0.86, anchor: .bottomLeading).combined(with: .opacity))
                    }
                    .zIndex(22)
                }

                if store.isEditingAddress {
                    AddressEditorOverlay(store: store, settings: settings, onVoiceTap: { startVoiceInput() })
                        .transition(.opacity)
                        .zIndex(20)
                }

                if showVoiceSheet {
                    voiceListeningOverlay.zIndex(25)
                }

                if !settings.hasCompletedOnboarding {
                    OnboardingView(settings: settings, tor: tor, browser: store)
                        .transition(.opacity)
                        .zIndex(80)
                }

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
                    .transition(.opacity)
                    .zIndex(100)
                }

                // Invisible iOS 18+/26+ Apple on-device Translation engine host
                AppleTranslationHostView()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                let needsWallpaper = (store.activeTab?.url == nil) || store.showSettings || store.showTabsOverview || !settings.hasCompletedOnboarding
                if needsWallpaper {
                    WallpaperBackdrop(settings: settings)
                } else {
                    ThemePalette.background(mode: settings.themeMode).ignoresSafeArea()
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
        .sheet(isPresented: $store.showTorSheet) { TorControlSheet(tor: tor, bridgeStore: bridgeStore, settings: settings, browser: store) }
        .sheet(isPresented: $store.showBridgesSheet) {
            BridgesView(bridgeStore: bridgeStore, tor: tor, settings: settings)
                .presentationDetents([.fraction(0.62), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $store.showTabsOverview) { TabsOverviewView(store: store, settings: settings, vaultAuth: vaultAuth) }
        .sheet(isPresented: $store.showTabSearch) { TabSearchOverlay(store: store, settings: settings, vaultAuth: vaultAuth) }
        .sheet(isPresented: $store.showSettings) { SettingsView(settings: settings, tor: tor, bridgeStore: bridgeStore, browser: store) }
        .sheet(isPresented: $store.showAddFavoriteSheet) { AddFavoriteSheet(store: store, settings: settings) }
        .sheet(isPresented: $store.showBookmarksSheet) { BookmarksManagerView(store: store, settings: settings) }
        .sheet(isPresented: $store.showPageMenu) {
            PageMenuSheet(store: store, tor: tor, settings: settings)
                .presentationDetents([.fraction(0.56), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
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
        .alert(L10n.t("Открыть внешнее приложение?", "Open external app?"), isPresented: Binding(
            get: { store.pendingExternalURL != nil },
            set: { if !$0 { store.pendingExternalURL = nil } }
        )) {
            Button(L10n.t("Открыть", "Open")) {
                if let url = store.pendingExternalURL { UIApplication.shared.open(url) }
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
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 20).padding(.vertical, 11).background(Capsule().fill(Color.white))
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
        let isLight = settings.themeMode == .light
        let primary = ThemePalette.primaryText(highContrast: true)
        let secondary = ThemePalette.secondaryText(highContrast: true)
        return HStack(spacing: 10) {
            TelegramSquircleIcon(symbol: "key.fill", colors: [Color(hex: "0A84FF")], size: 30)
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
                    .background(Capsule().fill(Color(hex: "0A84FF")))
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

    private var passwordAutofillPill: some View {
        let primary = ThemePalette.primaryText(highContrast: true)
        return Button {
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
                    store.fillLoginCommand?(first.username, first.password)
                    store.passwordFieldFocused = false
                    if !wasUnlocked { passwordManager.lock() }
                    store.showToast(L10n.t("Пароль подставлен", "Password filled"), symbol: "key.fill", style: .success)
                } else {
                    store.showPasswordManager = true
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "key.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "0A84FF"))
                Text(L10n.t("Заполнить пароль (Face ID)", "Autofill Password (Face ID)"))
                    .font(ThemePalette.uiFont(12.5, weight: .semibold))
                    .foregroundStyle(primary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background {
                LiquidGlassBackground(shape: Capsule(), tintOpacity: max(0.75, settings.glassOpacity), interactive: true)
            }
        }
        .buttonStyle(LiquidPressStyle())
    }

    // MARK: - Context-Aware Liquid Glass Shield Menu (Home: Tor-only | Website: Tor + Aura Block + Translate + Safari Privacy)

    private func shieldGlassPopoverMenu(metrics: DeviceMetrics) -> some View {
        let isLight = settings.themeMode == .light
        let fg: Color = isLight ? Color(hex: "1C1C1E") : .white
        let subFg: Color = isLight ? Color.black.opacity(0.48) : Color.white.opacity(0.58)
        let divColor: Color = isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.12)
        let hasWebPage = store.activeTab?.url != nil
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
                let ping = tor.currentLatencyMs > 0 ? "\(tor.currentLatencyMs) мс" : "OK"
                return "\(tor.activeTransportLabel) • \(ping)"
            }
            if case .connecting(_, let summary) = tor.phase {
                return summary
            }
            return tor.isExternalVPNActive
                ? L10n.t("VPN обнаружен", "VPN detected")
                : L10n.t("Нажмите, чтобы включить", "Tap to connect")
        }()
        let menuShape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let selectedBridgesCount = bridgeStore.bridges.filter(\.isSelected).count
        let totalBlocked = settings.totalBlockedTrackers + settings.totalBlockedRedirects

        return VStack(alignment: .leading, spacing: 10) {
            // Header: Tor Status + Compact iOS Power Toggle (shown both on Home and on Websites)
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
                            .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                            .offset(x: (tor.phase.isConnected || tor.phase.isConnecting) ? 10 : -10)
                    }
                    .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: tor.phase.isConnected || tor.phase.isConnecting)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)

            if !hasWebPage {
                // HOME PAGE: Compact Tor-Only controls (select mode only — no auto-connect!)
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
            } else {
                // WEBSITE: Safari-style Shield (Translate, Aura Block, Cookie Hider, Site Settings, Site Security, Tor)
                Divider().background(divColor).padding(.horizontal, 14)

                VStack(spacing: 0) {
                    shieldMenuRow(
                        symbol: "translate",
                        title: store.isPageTranslated
                            ? L10n.t("Показать оригинал", "Show Original")
                            : settings.translationTarget.translateActionTitle,
                        trailingDot: store.isPageTranslated ? ThemePalette.online : nil,
                        fg: fg
                    ) {
                        closeShieldMenu()
                        store.translatePageCommand?(settings.translationTarget.rawValue)
                    }

                    shieldMenuRow(
                        symbol: settings.adBlockMode == .off ? "shield.slash" : "shield.fill",
                        title: "Aura Block",
                        trailingText: totalBlocked > 0 ? "\(totalBlocked)" : nil,
                        trailingToggleOn: settings.adBlockMode != .off,
                        fg: fg
                    ) {
                        settings.adBlockMode = (settings.adBlockMode == .off) ? .premium : .off
                        closeShieldMenu()
                        store.reloadCommand?()
                    }

                    shieldMenuRow(
                        symbol: settings.cookieBannerMode == .off ? "eye" : "eye.slash",
                        title: L10n.t("Скрывать cookie-окна", "Hide Cookie Popups"),
                        trailingToggleOn: settings.cookieBannerMode != .off,
                        fg: fg
                    ) {
                        settings.cookieBannerMode = (settings.cookieBannerMode == .off) ? .strict : .off
                        closeShieldMenu()
                        store.reloadCommand?()
                    }

                    // In-app OLED Night Dimmer (0–75%, never changes system iOS brightness)
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: "sun.min.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(subFg)
                            Text(L10n.t("Затемнение", "Dimmer"))
                                .font(ThemePalette.uiFont(12.5, weight: .medium))
                                .foregroundStyle(fg.opacity(0.9))
                            Spacer()
                            Text("\(Int((settings.comicBrightnessDimmer * 100).rounded()))%")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(subFg)
                        }
                        Slider(value: $settings.comicBrightnessDimmer, in: 0...0.75)
                            .tint(settings.accentPalette.color)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)

                    if tor.phase.isConnected {
                        shieldMenuRow(
                            symbol: "arrow.triangle.2.circlepath",
                            title: L10n.t("Новая цепочка (IP)", "New Circuit (IP)"),
                            fg: fg
                        ) {
                            closeShieldMenu()
                            tor.requestNewCircuit()
                        }
                    }
                }

                Divider().background(divColor).padding(.horizontal, 14)

                VStack(spacing: 0) {
                    shieldMenuRow(
                        symbol: "slider.horizontal.3",
                        title: L10n.t("Настройки сайта…", "Website Settings…"),
                        fg: fg
                    ) {
                        closeShieldMenu()
                        store.showPerSiteSheet = true
                    }
                    shieldMenuRow(
                        symbol: "lock.shield",
                        title: L10n.t("Безопасность сайта…", "Site Security…"),
                        fg: fg
                    ) {
                        closeShieldMenu()
                        store.showSiteSecurity = true
                    }
                    shieldMenuRow(
                        symbol: "network",
                        title: L10n.t("Настройки Tor…", "Tor Settings…"),
                        fg: fg
                    ) {
                        closeShieldMenu()
                        store.showTorSheet = true
                    }
                }
                .padding(.bottom, 6)
            }
        }
        .frame(width: min(272, metrics.width - 44))
        .fixedSize(horizontal: false, vertical: true)
        .background {
            LiquidGlassBackground(
                shape: menuShape,
                tintOpacity: max(0.54, settings.glassOpacity * 0.86),
                interactive: false,
                specularStrength: 1.05
            )
            .overlay {
                menuShape.fill(
                    LinearGradient(
                        colors: isLight
                            ? [Color.white.opacity(0.40), Color.white.opacity(0.14)]
                            : [Color.white.opacity(0.12), Color.black.opacity(0.16)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .clipShape(menuShape)
        }
        .shadow(color: .black.opacity(isLight ? 0.16 : 0.50), radius: 24, y: 10)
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
                        .fill(active ? Color(hex: "0A84FF") : (isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.10)))
                )
        }
        .buttonStyle(.plain)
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
        .buttonStyle(.plain)
    }

    private func closeShieldMenu() {
        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.18)) {
            store.showShieldMenu = false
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
