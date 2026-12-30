import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var browser: BrowserStore
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showTorModal = false
    @State private var showBridgesModal = false
    @State private var showUpdatesSheet = false
    @State private var showDiagnosticsSheet = false
    @State private var showAdvancedGeneral = false
    @State private var showExportPassAlert = false
    @State private var exportPassphrase = ""
    @State private var exportedBackupURL: URL?
    @State private var showBackupImporter = false
    @State private var pendingImportURL: URL?
    @State private var showImportPassAlert = false
    @State private var importPassphrase = ""

    private var isLight: Bool { settings.themeMode == .light }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    private var torStatusBadgeText: String {
        if tor.phase.isConnected {
            return tor.currentLatencyMs > 0 ? TorManager.formatLatency(tor.currentLatencyMs) : L10n.t("Вкл", "On")
        }
        if case .connecting(let p, _) = tor.phase { return "\(p)%" }
        return "Tor OFF"
    }

    private var torStatusDotColor: Color {
        switch tor.phase {
        case .connected: return Color(hex: "34C759")
        case .connecting: return Color(hex: "FF9500")
        case .error: return Color(hex: "FF3B30")
        case .disconnected: return tor.isExternalVPNActive ? accent : textSecondary.opacity(0.45)
        }
    }

    private enum SettingsRoute: Hashable {
        case general, favorites, privacy, passwords, mediaVault, personalization, downloads, history, archive, about
    }

    var body: some View {
        NavigationStack {
            List {
                // Flagship Aura Web Hero Banner
                Section {
                    grandHeroCard
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 6, trailing: 0))
                }

                // 1. Browser Core (Telegram grouped rows, lazy navigation)
                Section {
                    NavigationLink(value: SettingsRoute.general) {
                        compactRow("gear", Color(hex: "8E8E93"),
                                   L10n.t("Основные", "General"),
                                   settings.language.title, showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    NavigationLink(value: SettingsRoute.favorites) {
                        compactRow("star.fill", Color(hex: "FF9500"),
                                   L10n.t("Избранные", "Favorites"),
                                   "\(browser.favorites.count)", showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    HStack(spacing: 12) {
                        iosIcon("magnifyingglass", accent)
                        Text(L10n.t("Поисковик", "Search"))
                            .font(ThemePalette.uiFont(15.5, weight: .regular))
                            .foregroundStyle(textPrimary)
                        Spacer(minLength: 8)
                        Menu {
                            ForEach(SearchEngine.selectableSearchEngines) { eng in
                                Button {
                                    Haptics.selection()
                                    settings.defaultSearchEngine = eng
                                } label: {
                                    if settings.defaultSearchEngine == eng {
                                        Label(eng.isOnion ? "\(eng.title) (.onion)" : eng.title, systemImage: "checkmark")
                                    } else {
                                        Text(eng.isOnion ? "\(eng.title) (.onion)" : eng.title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(settings.defaultSearchEngine.isOnion ? "\(settings.defaultSearchEngine.title) (.onion)" : settings.defaultSearchEngine.title)
                                    .font(ThemePalette.uiFont(14.5))
                                    .foregroundStyle(textSecondary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(textSecondary.opacity(0.75))
                            }
                        }
                    }
                    .listRowBackground(rowBg)

                    HStack(spacing: 12) {
                        iosIcon("translate", Color(hex: "5856D6"))
                        Text(L10n.t("Перевод", "Translate"))
                            .font(ThemePalette.uiFont(15.5, weight: .regular))
                            .foregroundStyle(textPrimary)
                        Spacer(minLength: 8)
                        Menu {
                            ForEach(TranslationLanguage.allCases) { lang in
                                Button {
                                    Haptics.selection()
                                    settings.translationTarget = lang
                                } label: {
                                    if settings.translationTarget == lang {
                                        Label(lang.title, systemImage: "checkmark")
                                    } else {
                                        Text(lang.title)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(settings.translationTarget.title)
                                    .font(ThemePalette.uiFont(14.5))
                                    .foregroundStyle(textSecondary)
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(textSecondary.opacity(0.75))
                            }
                        }
                    }
                    .listRowBackground(rowBg)

                    HStack(spacing: 12) {
                        iosIcon("bolt.fill", Color(hex: "34C759"))
                        Toggle(L10n.t("Автоподключение Tor", "Auto-connect Tor"), isOn: $settings.autoConnectTor)
                            .font(ThemePalette.uiFont(15.5))
                            .tint(accent)
                    }
                    .listRowBackground(rowBg)
                }

                // 2. Privacy & Security (Private Folder goes DIRECTLY to Face ID -> Local Media Storage!)
                Section {
                    NavigationLink(value: SettingsRoute.privacy) {
                        compactRow("hand.raised.fill", accent,
                                   L10n.t("Конфиденциальность", "Privacy & Security"),
                                   settings.adBlockMode == .off ? L10n.t("Выкл", "Off") : settings.adBlockMode.title, showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    NavigationLink(value: SettingsRoute.passwords) {
                        compactRow("key.fill", Color(hex: "8E8E93"),
                                   L10n.t("Пароли", "Passwords"), "Face ID", showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    NavigationLink(value: SettingsRoute.mediaVault) {
                        VaultSettingsRow(title: settings.neutralVaultLabel, textPrimary: textPrimary, textSecondary: textSecondary)
                    }
                    .listRowBackground(rowBg)
                }

                // 3. Appearance & Library (Lazy direct pushes — 0ms open!)
                Section {
                    NavigationLink(value: SettingsRoute.personalization) {
                        compactRow("paintbrush.fill", Color(hex: "FF2D55"),
                                   L10n.t("Персонализация", "Personalization"),
                                   settings.themeMode.title, showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    NavigationLink(value: SettingsRoute.downloads) {
                        compactRow("arrow.down.circle.fill", accent,
                                   L10n.t("Загрузки", "Downloads"), nil, showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    NavigationLink(value: SettingsRoute.history) {
                        compactRow("clock.fill", Color(hex: "8E8E93"),
                                   L10n.t("История", "History"),
                                   browser.history.isEmpty ? nil : "\(browser.history.count)", showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    NavigationLink(value: SettingsRoute.archive) {
                        ArchiveSettingsRow(textPrimary: textPrimary, textSecondary: textSecondary)
                    }
                    .listRowBackground(rowBg)
                }

                // 4. Updates, About & Diagnostics
                Section {
                    Button { showUpdatesSheet = true } label: {
                        UpdatesSettingsRow(textPrimary: textPrimary, textSecondary: textSecondary)
                    }
                    .listRowBackground(rowBg)

                    NavigationLink(value: SettingsRoute.about) {
                        compactRow("info.circle.fill", Color(hex: "5856D6"),
                                   L10n.t("О приложении", "About Aura Web"),
                                   nil, showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    Button { showDiagnosticsSheet = true } label: {
                        settingsNavRow("stethoscope", Color(hex: "8E8E93"),
                                       L10n.t("Диагностика", "Diagnostics"), nil)
                    }
                    .listRowBackground(rowBg)
                } footer: {
                    Text(L10n.t("Aura Block заблокировал: \(settings.totalBlockedTrackers + settings.totalBlockedRedirects) трекеров и окон.", "Aura Block stopped \(settings.totalBlockedTrackers + settings.totalBlockedRedirects) trackers & popups."))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Настройки", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .general: generalSettingsSubmenu
                case .favorites: FavoritesSettingsView(store: browser, settings: settings)
                case .privacy: PrivacySettingsView(settings: settings, browser: browser)
                case .passwords: PasswordManagerView(settings: settings, isEmbedded: true)
                case .mediaVault: VaultMediaStorageView(mediaStore: VaultMediaStore.shared, settings: settings)
                case .personalization: PersonalizationView(settings: settings)
                case .downloads: DownloadsView(settings: settings, isEmbedded: true)
                case .history: HistoryView(store: browser, settings: settings, isEmbedded: true)
                case .archive: OfflineArchiveView(store: browser, settings: settings, isEmbedded: true)
                case .about: aboutAppSubmenu
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(accent)
                }
            }
            .sheet(isPresented: $showTorModal) { TorControlSheet(tor: tor, bridgeStore: bridgeStore, settings: settings, browser: browser) }
            .sheet(isPresented: $showBridgesModal) {
                BridgesView(bridgeStore: bridgeStore, tor: tor, settings: settings)
                    .presentationDetents([.fraction(0.76), .large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
            }
            .sheet(isPresented: $showUpdatesSheet) { GitHubUpdatesSheet(settings: settings, tor: tor, checker: UpdateCheckerService.shared) }
            .sheet(isPresented: $showDiagnosticsSheet) {
                NavigationStack {
                    DiagnosticsView(tor: tor, bridgeStore: bridgeStore, settings: settings)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(L10n.t("Готово", "Done")) { showDiagnosticsSheet = false }
                            }
                        }
                }
                .preferredColorScheme(ThemePalette.colorScheme)
            }
            .task {
                // Defer network check well past the sheet presentation animation so Settings opens smoothly
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled else { return }
                let checker = UpdateCheckerService.shared
                let shouldCheck: Bool = {
                    guard let last = checker.lastCheckedAt else { return true }
                    return Date().timeIntervalSince(last) > 300
                }()
                if shouldCheck && checker.state != .checking {
                    await checker.checkForUpdates(useTorProxy: settings.updateCheckViaTor)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    private var grandHeroCard: some View {
        let totalBlocked = settings.totalBlockedTrackers + settings.totalBlockedRedirects
        let selectedBridges = bridgeStore.bridges.filter(\.isSelected).count
        let bestPing = bridgeStore.bridges.compactMap { $0.lastStatus == .online ? $0.latencyMs : nil }.min()
        let glowColor = tor.phase.isConnected ? Color(hex: "34C759") : accent

        return VStack(spacing: 14) {
            // Top Identity Row
            HStack(spacing: 14) {
                ZStack(alignment: .bottomTrailing) {
                    Image(settings.selectedAppIcon.previewAsset)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .frame(width: 74, height: 74)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(glowColor.opacity(0.45), lineWidth: 1.5)
                        )
                    Circle()
                        .fill(torStatusDotColor)
                        .frame(width: 15, height: 15)
                        .overlay(Circle().stroke(rowBg, lineWidth: 2.5))
                        .offset(x: 3, y: 3)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 7) {
                        Text(settings.effectiveDisguiseLabel)
                            .font(ThemePalette.uiFont(23, weight: .bold))
                            .foregroundStyle(textPrimary)
                            .lineLimit(1)
                        Text("V 1.0")
                            .font(.system(size: 10, weight: .heavy, design: .monospaced))
                            .foregroundStyle(isLight ? Color(hex: "1C1C1E") : .white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14)))
                    }

                    // Live Status + VPN Chip
                    HStack(spacing: 6) {
                        Circle()
                            .fill(torStatusDotColor)
                            .frame(width: 7, height: 7)
                        Text(tor.phase.isConnected
                             ? "\(tor.activeTransportLabel)\(tor.currentLatencyMs > 0 ? " • \(TorManager.formatLatency(tor.currentLatencyMs))" : "")"
                             : (tor.isExternalVPNActive ? L10n.t("Tor OFF • VPN обнаружен", "Tor OFF • VPN detected") : "Tor OFF"))
                            .font(ThemePalette.uiFont(12.5, weight: .semibold))
                            .foregroundStyle(textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    // Mini Security Telemetry Strip
                    HStack(spacing: 6) {
                        heroMiniChip(symbol: "checkmark.shield.fill", text: "\(totalBlocked)", color: Color(hex: "34C759"))
                        heroMiniChip(symbol: "lock.fill", text: "AES-256", color: accent)
                    }
                }
                Spacer(minLength: 0)
            }

            // 3 Rich Elevated Control Cards
            HStack(spacing: 10) {
                heroActionCard(
                    symbol: tor.phase.isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled",
                    title: "Tor",
                    subtitle: torStatusBadgeText,
                    accent: tor.phase.isConnected ? Color(hex: "34C759") : accent
                ) {
                    Haptics.light()
                    showTorModal = true
                }
                heroActionCard(
                    symbol: "antenna.radiowaves.left.and.right",
                    title: L10n.t("Мосты", "Bridges"),
                    subtitle: bestPing != nil ? "\(selectedBridges)/\(bridgeStore.bridges.count) • \(bestPing!)мс" : "\(selectedBridges)/\(bridgeStore.bridges.count)",
                    accent: accent
                ) {
                    Haptics.light()
                    showBridgesModal = true
                }
                UpdatesHeroActionCard(isLight: isLight, textPrimary: textPrimary, textSecondary: textSecondary) {
                    Haptics.light()
                    showUpdatesSheet = true
                }
            }
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(rowBg)
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [glowColor.opacity(isLight ? 0.10 : 0.18), .clear, .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(glowColor.opacity(isLight ? 0.16 : 0.22), lineWidth: 0.8)
                }
        }
    }

    private func heroMiniChip(symbol: String, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(textPrimary.opacity(0.85))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.08)))
    }

    private func heroActionCard(symbol: String, title: String, subtitle: String, accent: Color, badge: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accent.opacity(isLight ? 0.14 : 0.22))
                            .frame(width: 30, height: 30)
                        Image(systemName: symbol)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    Spacer()
                    if badge {
                        Circle().fill(Color(hex: "34C759")).frame(width: 8, height: 8)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(ThemePalette.uiFont(13, weight: .bold))
                        .foregroundStyle(textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(ThemePalette.uiFont(10.5, weight: .medium))
                        .foregroundStyle(badge ? Color(hex: "34C759") : textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(isLight ? Color.black.opacity(0.035) : Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
        }
        .buttonStyle(LiquidPressStyle())
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary.opacity(0.45))
    }

    private func iosIcon(_ symbol: String, _ color: Color) -> some View {
        TelegramSquircleIcon(symbol: symbol, colors: [color], size: 28)
    }

    private func settingsNavRow(_ symbol: String, _ color: Color, _ title: String, _ value: String?) -> some View {
        compactRow(symbol, color, title, value, showChevron: true)
    }

    private func compactRow(_ symbol: String, _ color: Color, _ title: String, _ value: String?, showChevron: Bool = true, valueAccent: Bool = false) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 28)
            Text(title)
                .font(ThemePalette.uiFont(15.5, weight: .regular))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let value {
                if valueAccent {
                    Text(value)
                        .font(ThemePalette.uiFont(11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color(hex: "34C759")))
                } else {
                    Text(value)
                        .font(ThemePalette.uiFont(14.5))
                        .foregroundStyle(textSecondary)
                        .lineLimit(1)
                }
            }
            if showChevron {
                chevron
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - Compact General Submenu

    private var generalSettingsSubmenu: some View {
        List {
            Section {
                Picker("", selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { lang in Text(lang.title).tag(lang) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(rowBg)

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(L10n.t("Масштаб страниц", "Page zoom"))
                            .font(ThemePalette.uiFont(14.5))
                        Spacer()
                        Text("\(Int((settings.defaultPageZoom * 100).rounded()))%")
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                    }
                    Slider(value: $settings.defaultPageZoom, in: 0.85...1.25, step: 0.05)
                        .tint(accent)
                        .onChange(of: settings.defaultPageZoom) { _, newZoom in
                            browser.applyPageZoomCommand?(newZoom)
                        }
                }
                .listRowBackground(rowBg)

                Picker(L10n.t("Автозакрытие вкладок", "Close old tabs"), selection: $settings.autoCloseOldTabs) {
                    ForEach(AutoCloseTabsPeriod.allCases) { p in Text(p.title).tag(p) }
                }
                .listRowBackground(rowBg)

                Picker(L10n.t("Тактильный отклик", "Haptics"), selection: $settings.hapticsStrength) {
                    ForEach(HapticsStrength.allCases) { hs in Text(hs.title).tag(hs) }
                }
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ОСНОВНОЕ", "ESSENTIALS"))
            }

            Section {
                compactToggle(L10n.t("Открывать ссылки в фоне", "Open links in background"), isOn: $settings.openLinksInBackground)
                compactToggle(L10n.t("Свайп по панели меняет вкладки", "Swipe bar to switch tabs"), isOn: $settings.swipeBarSwitchesTabs)
                compactToggle(L10n.t("Скрывать панель при прокрутке", "Hide bar while scrolling"), isOn: $settings.autoHideBarOnScroll)
                compactToggle(L10n.t("Восстанавливать вкладки", "Restore tabs"), isOn: $settings.restoreLastSession)
                compactToggle(L10n.t("Сохранять историю", "Save history"), isOn: $settings.saveHistory)
                compactToggle(L10n.t("Полный адрес в строке", "Full URL in bar"), isOn: $settings.showFullURLInBar)
            } header: {
                Text(L10n.t("ВКЛАДКИ И ПАНЕЛЬ", "TABS & BAR"))
            }

            Section {
                compactToggle(L10n.t("Кнопка скачивания в плеере", "Download button in player"), isOn: $settings.videoHUDEnabled)
                compactToggle(L10n.t("Автоподбор рабочего моста", "Auto-failover bridge"), isOn: $settings.autoFailoverBridges)
                compactToggle(L10n.t("Автообновление мостов", "Auto-update bridges"), isOn: $settings.autoUpdateBridges)
                Picker(L10n.t("Язык OCR", "OCR Language"), selection: $settings.ocrSourceLanguage) {
                    ForEach(OCRSourceLanguage.allCases) { lang in
                        Text(lang.title).tag(lang)
                    }
                }
                .listRowBackground(rowBg)

                if #available(iOS 18.0, *) {
                    OfflineTranslationPackRow(
                        targetLangCode: settings.translationTarget.rawValue,
                        textPrimary: textPrimary,
                        rowBg: rowBg,
                        accent: accent
                    )
                }
            } header: {
                Text(L10n.t("МЕДИА, TOR И ПЕРЕВОД", "MEDIA, TOR & TRANSLATE"))
            }

            Section {
                DisclosureGroup(L10n.t("Дополнительные параметры", "More options"), isExpanded: $showAdvancedGeneral) {
                    compactToggle(L10n.t("Новая вкладка рядом", "Open new tab next to current"), isOn: $settings.openNewTabNextToCurrent)
                    compactToggle(L10n.t("Подтверждать «Закрыть все»", "Confirm Close All"), isOn: $settings.confirmCloseAllTabs)
                    compactToggle(L10n.t("Потянуть для обновления", "Pull to refresh"), isOn: $settings.pullToRefreshEnabled)
                    compactToggle(L10n.t("Свайп от края Назад/Вперёд", "Edge swipe Back/Forward"), isOn: $settings.edgeSwipeNavigation)
                    compactToggle(L10n.t("Полоса загрузки в капсуле", "Loading bar in capsule"), isOn: $settings.showLoadingBarOnCapsule)
                    compactToggle(L10n.t("Запоминать прокрутку", "Remember scroll position"), isOn: $settings.restoreScrollPosition)
                    compactToggle(L10n.t("Предпросмотр ссылок", "Link previews"), isOn: $settings.linkPreviewsEnabled)
                    compactToggle(L10n.t("Распознавать номера и даты", "Detect phones & dates"), isOn: $settings.dataDetectorsEnabled)
                    compactToggle(L10n.t("Блокировать автовоспроизведение", "Block autoplay"), isOn: $settings.blockAutoplay)
                    compactToggle(L10n.t("Отчёт Tor на главной", "Tor report on home"), isOn: $settings.showTorReportCard)
                    compactToggle(L10n.t("Размытие в переключателе", "Blur in App Switcher"), isOn: $settings.appSwitcherPrivacyBlur)
                    compactToggle(L10n.t("Встряхнуть — паника", "Shake for panic exit"), isOn: $settings.panicShakeEnabled)
                }
                .font(ThemePalette.uiFont(14.5, weight: .medium))
                .foregroundStyle(textPrimary)
                .listRowBackground(rowBg)
            }

            Section {
                HStack(spacing: 10) {
                    Button {
                        UIPasteboard.general.string = ""
                        Haptics.success()
                        browser.showToast(L10n.t("Буфер очищен", "Clipboard cleared"), symbol: "sparkles", style: .success)
                    } label: {
                        Label(L10n.t("Очистить буфер", "Clear clip"), systemImage: "doc.on.clipboard")
                            .font(ThemePalette.uiFont(13.5, weight: .semibold))
                            .foregroundStyle(textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(rowBg))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ThemePalette.cardBorder(mode: settings.themeMode), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)

                    Button {
                        Haptics.light()
                        browser.resetDefaultFavorites()
                    } label: {
                        Label(L10n.t("Сброс избранного", "Reset favs"), systemImage: "arrow.counterclockwise")
                            .font(ThemePalette.uiFont(13.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(isLight ? 0.10 : 0.16)))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accent.opacity(0.28), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Основные", "General"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func compactToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .font(ThemePalette.uiFont(14.5))
            .tint(accent)
            .listRowBackground(rowBg)
    }

    // MARK: - About Submenu

    private var aboutAppSubmenu: some View {
        let buildCommit = (Bundle.main.object(forInfoDictionaryKey: "DarkOnionBuildCommit") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shortCommit = (buildCommit?.isEmpty == false) ? String(buildCommit!.prefix(7)) : "dev"

        return List {
            Section {
                VStack(spacing: 10) {
                    if let uiImg = UIImage(named: "IconPreviewObsidian") {
                        Image(uiImage: uiImg)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 72, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(accent.opacity(0.35), lineWidth: 1.0))
                    } else {
                        OnionShieldGlyph(statusColor: accent, size: 58, isLight: ThemePalette.isLight, pulsing: false)
                    }
                    Text("Aura Web")
                        .font(ThemePalette.uiFont(21, weight: .bold))
                        .foregroundStyle(textPrimary)
                    Text("V 1.0 • iOS")
                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section(L10n.t("О ПРОЕКТЕ", "ABOUT")) {
                Text(L10n.t(
                    "Личный браузер для iPhone с Tor, блокировкой рекламы Aura Block и удобными вкладками.",
                    "Personal iPhone browser with built-in Tor, Aura Block ad protection, and clean tabs."
                ))
                .font(ThemePalette.uiFont(14.5))
                .foregroundStyle(textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 2)
                .listRowBackground(rowBg)
            }

            Section(L10n.t("СБОРКА И ДВИЖОК", "BUILD & ENGINE")) {
                aboutInfoRow(L10n.t("Версия", "Version"), "V 1.0")
                aboutInfoRow(L10n.t("Сборка", "Commit"), shortCommit)
                aboutInfoRow(L10n.t("Движок", "Engine"), "WKWebView (WebKit)")
                aboutInfoRow("Tor", "CTor 0.4.9.18")
            }

            Section(L10n.t("РЕЗЕРВНАЯ КОПИЯ", "BACKUP")) {
                Button {
                    Haptics.light()
                    exportPassphrase = ""
                    showExportPassAlert = true
                } label: {
                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "square.and.arrow.up.fill", colors: [Color(hex: "34C759")], size: 28)
                        Text(L10n.t("Экспорт резервной копии", "Export Backup"))
                            .font(ThemePalette.uiFont(15))
                            .foregroundStyle(textPrimary)
                        Spacer()
                        Text("AES-256")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(textSecondary)
                    }
                }
                .listRowBackground(rowBg)

                Button {
                    Haptics.light()
                    showBackupImporter = true
                } label: {
                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "square.and.arrow.down.fill", colors: [accent], size: 28)
                        Text(L10n.t("Импорт резервной копии", "Import Backup"))
                            .font(ThemePalette.uiFont(15))
                            .foregroundStyle(textPrimary)
                        Spacer()
                        chevron
                    }
                }
                .listRowBackground(rowBg)
            }

            Section(L10n.t("ИСХОДНЫЙ КОД", "SOURCE CODE")) {
                if let repoURL = URL(string: "https://github.com/NoRsKiKiT/AuraWeb") {
                    Link(destination: repoURL) {
                        HStack(spacing: 12) {
                            TelegramSquircleIcon(symbol: "chevron.left.forwardslash.chevron.right", colors: [Color(hex: "30363D")], size: 28)
                            Text("GitHub • NoRsKiKiT/AuraWeb")
                                .font(ThemePalette.uiFont(15))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(textSecondary)
                        }
                    }
                    .listRowBackground(rowBg)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("О приложении", "About"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(L10n.t("Экспорт копии", "Export Backup"), isPresented: $showExportPassAlert) {
            SecureField(L10n.t("Пароль шифрования (необязательно)", "Password (optional)"), text: $exportPassphrase)
            Button(L10n.t("Экспорт", "Export")) {
                do {
                    exportedBackupURL = try AuraBackupService.exportBackupFile(passphrase: exportPassphrase)
                } catch {
                    browser.showToast(error.localizedDescription, symbol: "exclamationmark.triangle", style: .error)
                }
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t(
                "Сохраняются избранное, правила Aura Block, свои мосты и настройки. С паролем файл шифруется AES-256-GCM.",
                "Saves favorites, Aura Block rules, custom bridges, and settings. Adding a password encrypts with AES-256-GCM."
            ))
        }
        .alert(L10n.t("Пароль копии", "Backup Password"), isPresented: $showImportPassAlert) {
            SecureField(L10n.t("Пароль расшифровки", "Decryption password"), text: $importPassphrase)
            Button(L10n.t("Импорт", "Import")) {
                guard let url = pendingImportURL else { return }
                do {
                    let msg = try AuraBackupService.importBackupFile(url: url, passphrase: importPassphrase)
                    browser.showToast(msg, symbol: "checkmark.circle.fill", style: .success)
                } catch {
                    browser.showToast(L10n.t("Неверный пароль или файл", "Wrong password or invalid file"), symbol: "exclamationmark.triangle", style: .error)
                }
                pendingImportURL = nil
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) { pendingImportURL = nil }
        }
        .sheet(isPresented: Binding(
            get: { exportedBackupURL != nil },
            set: { if !$0 { exportedBackupURL = nil } }
        )) {
            if let fileURL = exportedBackupURL {
                ShareSheet(items: [fileURL])
            }
        }
        .fileImporter(
            isPresented: $showBackupImporter,
            allowedContentTypes: [.data, .json, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let first = urls.first else { return }
                if AuraBackupService.peekIsEncrypted(url: first) {
                    pendingImportURL = first
                    importPassphrase = ""
                    showImportPassAlert = true
                } else {
                    do {
                        let msg = try AuraBackupService.importBackupFile(url: first, passphrase: "")
                        browser.showToast(msg, symbol: "checkmark.circle.fill", style: .success)
                    } catch {
                        browser.showToast(L10n.t("Не удалось прочитать файл копии", "Could not read backup file"), symbol: "exclamationmark.triangle", style: .error)
                    }
                }
            case .failure:
                break
            }
        }
    }

    private func aboutInfoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(ThemePalette.uiFont(15)).foregroundStyle(textPrimary)
            Spacer(minLength: 10)
            Text(value).font(.system(size: 13.5, design: .monospaced)).foregroundStyle(textSecondary).lineLimit(1)
        }
        .listRowBackground(rowBg)
    }
}

// MARK: - Redesigned Diagnostics Dashboard (Unified Tor/Bridges/Wallpaper Palette)

private struct DiagnosticsView: View {
    @ObservedObject var tor: TorManager
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    @State private var showRecentLogs = false

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    private var commitShort: String {
        let raw = (Bundle.main.object(forInfoDictionaryKey: "DarkOnionBuildCommit") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? "dev" : String(raw.prefix(7))
    }

    private var totalBlocked: Int {
        settings.totalBlockedTrackers + settings.totalBlockedRedirects
    }

    private var selectedBridges: Int {
        bridgeStore.bridges.filter(\.isSelected).count
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                // 4 Wide Rectangular Live Telemetry Cards
                VStack(spacing: 10) {
                    diagRectCard(
                        symbol: tor.phase.isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled",
                        title: "Tor",
                        sub: tor.phase.isConnected ? tor.activeTransportLabel : L10n.t("Сеть не подключена", "Disconnected"),
                        value: tor.phase.isConnected ? (tor.currentLatencyMs > 0 ? TorManager.formatLatency(tor.currentLatencyMs) : L10n.t("Онлайн", "Online")) : "OFF",
                        badge: tor.phase.isConnected ? L10n.t("АКТИВЕН", "ON") : "OFF",
                        tint: tor.phase.isConnected ? Color(hex: "34C759") : accent
                    )
                    diagRectCard(
                        symbol: tor.isExternalVPNActive ? "network.badge.shield.half.filled" : "wifi",
                        title: L10n.t("Сеть и VPN", "Network & VPN"),
                        sub: tor.isExternalVPNActive
                            ? (tor.detectedVPNInterface.isEmpty ? L10n.t("Туннель активен", "Tunnel active") : tor.detectedVPNInterface)
                            : L10n.t("Прямое подключение", "Direct connection"),
                        value: tor.isExternalVPNActive ? "VPN" : tor.currentNetworkKind.title,
                        badge: tor.isExternalVPNActive ? L10n.t("VPN", "VPN") : L10n.t("ПРЯМОЕ", "DIRECT"),
                        tint: tor.isExternalVPNActive ? Color(hex: "34C759") : accent
                    )
                    diagRectCard(
                        symbol: "hand.raised.shield.fill",
                        title: "Aura Block",
                        sub: L10n.t("Режим: \(settings.adBlockMode.title) • Правил: \(ContentBlockerService.totalBuiltInDomains + settings.customBlockedDomains.count)", "Mode: \(settings.adBlockMode.title) • Rules: \(ContentBlockerService.totalBuiltInDomains + settings.customBlockedDomains.count)"),
                        value: "\(totalBlocked)",
                        badge: settings.adBlockMode == .off ? "OFF" : "PRO",
                        tint: settings.adBlockMode == .off ? Color(hex: "8E8E93") : Color(hex: "34C759")
                    )
                    diagRectCard(
                        symbol: "antenna.radiowaves.left.and.right",
                        title: L10n.t("Мосты Tor", "Tor Bridges"),
                        sub: L10n.t("Онлайн: \(bridgeStore.bridges.filter { $0.lastStatus == .online }.count) • Своих: \(bridgeStore.bridges.filter(\.isCustom).count)", "Online: \(bridgeStore.bridges.filter { $0.lastStatus == .online }.count) • Custom: \(bridgeStore.bridges.filter(\.isCustom).count)"),
                        value: "\(selectedBridges)/\(bridgeStore.bridges.count)",
                        badge: L10n.t("ВЫБРАНО", "ACTIVE"),
                        tint: accent
                    )
                }

                // Quick Actions Strip
                HStack(spacing: 10) {
                    Button {
                        Haptics.light()
                        tor.refreshVPNStatus()
                        BrowserStore.shared.showToast(L10n.t("Сеть перепроверена", "Network checked"), symbol: "arrow.clockwise", style: .info)
                    } label: {
                        Label(L10n.t("Проверить VPN", "Check VPN"), systemImage: "arrow.clockwise")
                            .font(ThemePalette.uiFont(13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent))
                    }
                    .buttonStyle(LiquidPressStyle())

                    Button {
                        copyReport()
                    } label: {
                        Label(L10n.t("Копировать", "Copy"), systemImage: "doc.on.doc")
                            .font(ThemePalette.uiFont(13.5, weight: .semibold))
                            .foregroundStyle(textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(cardBg))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ThemePalette.cardBorder(mode: settings.themeMode), lineWidth: 0.8))
                    }
                    .buttonStyle(LiquidPressStyle())
                }

                // System & Engine Specs Card
                VStack(spacing: 0) {
                    sectionTitle(L10n.t("КОМПОНЕНТЫ И СИСТЕМА", "COMPONENTS & SYSTEM"))
                    specRow("Aura Web", "V 1.0 • \(commitShort)")
                    specDivider
                    specRow("Tor", "0.4.9.18 (CTor)")
                    specDivider
                    specRow("Transports", "Lyrebird 0.10.1 / Snowflake")
                    specDivider
                    specRow(L10n.t("Трекеры блок.", "Trackers blocked"), "\(settings.totalBlockedTrackers)")
                    specDivider
                    specRow(L10n.t("Редиректы блок.", "Popups blocked"), "\(settings.totalBlockedRedirects)")
                    specDivider
                    specRow(L10n.t("Выходной IP", "Exit IP"), tor.phase.isConnected && !tor.lastExitIP.isEmpty ? tor.lastExitIP : "—")
                    specDivider
                    specRow(L10n.t("Экран", "Display"), "\(Int(UIScreen.main.bounds.width))×\(Int(UIScreen.main.bounds.height)) pt")
                }
                .padding(.bottom, 6)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(cardBg)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ThemePalette.cardBorder(mode: settings.themeMode), lineWidth: 0.7))
                )

                // Collapsible Live Tor Log Tail
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                            showRecentLogs.toggle()
                        }
                    } label: {
                        HStack {
                            Label(L10n.t("Последние события Tor", "Recent Tor Log"), systemImage: "terminal")
                                .font(ThemePalette.uiFont(14, weight: .semibold))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Text("\(tor.logs.count)")
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(textSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(textSecondary)
                                .rotationEffect(.degrees(showRecentLogs ? 90 : 0))
                        }
                    }
                    .buttonStyle(.plain)

                    if showRecentLogs {
                        let tail = Array(tor.logs.suffix(12))
                        if tail.isEmpty {
                            Text(L10n.t("Логов пока нет", "No logs yet"))
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        } else {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(tail.enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(textSecondary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isLight ? Color.black.opacity(0.04) : Color.black.opacity(0.28)))
                        }
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(cardBg)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ThemePalette.cardBorder(mode: settings.themeMode), lineWidth: 0.7))
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 28)
        }
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Диагностика", "Diagnostics"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func diagRectCard(symbol: String, title: String, sub: String, value: String, badge: String, tint: Color) -> some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(isLight ? 0.14 : 0.22))
                    .frame(width: 42, height: 42)
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint)
            }

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(ThemePalette.uiFont(15, weight: .semibold))
                        .foregroundStyle(textPrimary)
                        .lineLimit(1)
                    Text(badge)
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(tint.opacity(isLight ? 0.12 : 0.18)))
                }
                Text(sub)
                    .font(ThemePalette.uiFont(12))
                    .foregroundStyle(textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
            }

            Spacer(minLength: 8)

            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(cardBg)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(tint.opacity(0.24), lineWidth: 0.85))
        )
    }

    private func sectionTitle(_ s: String) -> some View {
        HStack {
            Text(s)
                .font(ThemePalette.uiFont(11, weight: .semibold))
                .foregroundStyle(textSecondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 6)
    }

    private var specDivider: some View {
        Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
    }

    private func specRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).font(ThemePalette.uiFont(14)).foregroundStyle(textPrimary)
            Spacer()
            Text(v).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(textSecondary).lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    private func copyReport() {
        let lines = [
            "Aura Web V 1.0 (\(commitShort))",
            "Tor: \(tor.phase.statusText) | \(tor.activeTransportLabel) | \(tor.currentLatencyMs)ms",
            "Network: \(tor.currentNetworkKind.title) | VPN: \(tor.isExternalVPNActive ? tor.detectedVPNInterface : "none")",
            "Aura Block: \(settings.adBlockMode.title) (trackers=\(settings.totalBlockedTrackers), redirects=\(settings.totalBlockedRedirects))",
            "Bridges: \(selectedBridges)/\(bridgeStore.bridges.count)"
        ]
        UIPasteboard.general.setItems(
            [["public.utf8-plain-text": lines.joined(separator: "\n")]],
            options: [.localOnly: true]
        )
        Haptics.success()
        BrowserStore.shared.showToast(L10n.t("Отчёт скопирован", "Report copied"), symbol: "doc.on.doc", style: .success)
    }
}

// MARK: - Redesigned Updates Sheet (Unified Tor/Bridges/Wallpaper Palette)

private struct GitHubUpdatesSheet: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var checker: UpdateCheckerService
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 14) {
                    // Hero Status Card
                    VStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(statusColor.opacity(isLight ? 0.14 : 0.22))
                                .frame(width: 68, height: 68)
                                .overlay(Circle().strokeBorder(statusColor.opacity(0.40), lineWidth: 1.2))
                            if checker.state == .checking {
                                ProgressView().controlSize(.large).tint(statusColor)
                            } else {
                                Image(systemName: statusSymbol)
                                    .font(.system(size: 30, weight: .semibold))
                                    .foregroundStyle(statusColor)
                            }
                        }

                        VStack(spacing: 4) {
                            Text(statusTitle)
                                .font(ThemePalette.uiFont(19, weight: .bold))
                                .foregroundStyle(textPrimary)
                                .multilineTextAlignment(.center)
                            Text(statusSubtitle)
                                .font(ThemePalette.uiFont(12.5))
                                .foregroundStyle(textSecondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }

                        Text("V 1.0 • \(checker.installedCommitSHA)")
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(statusColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(statusColor.opacity(isLight ? 0.12 : 0.18)))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .padding(.horizontal, 16)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(cardBg)
                            .overlay(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(LinearGradient(colors: [statusColor.opacity(isLight ? 0.08 : 0.14), .clear], startPoint: .top, endPoint: .bottom))
                            )
                            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(statusColor.opacity(0.26), lineWidth: 0.9))
                    )

                    // Side-by-side Installed vs GitHub Compare
                    HStack(spacing: 10) {
                        compareCard(
                            title: L10n.t("Установлено", "Installed"),
                            commit: checker.installedCommitSHA,
                            detail: checker.formattedInstalledBuildDate,
                            tint: accent
                        )
                        compareCard(
                            title: "GitHub",
                            commit: currentInfo?.releaseCommitSHA ?? "—",
                            detail: currentInfo?.formattedSize ?? checker.ownerRepo,
                            tint: currentInfo?.isNewerBuild == true ? Color(hex: "34C759") : textSecondary
                        )
                    }

                    if let info = currentInfo, !info.releaseNotes.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(L10n.t("ОПИСАНИЕ РЕЛИЗА", "RELEASE NOTES"))
                                .font(ThemePalette.uiFont(11, weight: .semibold))
                                .foregroundStyle(textSecondary)
                            Text(info.releaseNotes)
                                .font(ThemePalette.uiFont(13.5))
                                .foregroundStyle(textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
                    }

                    // Primary Actions
                    if let info = currentInfo, let ipaURL = info.ipaDownloadURL {
                        Button {
                            Haptics.medium()
                            openURL(ipaURL)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 17, weight: .semibold))
                                Text(info.isNewerBuild ? L10n.t("Скачать новую сборку", "Download New Build") : L10n.t("Скачать IPA (\(info.formattedSize))", "Download IPA (\(info.formattedSize))"))
                                    .font(ThemePalette.uiFont(15, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(info.isNewerBuild ? Color(hex: "34C759") : accent))
                        }
                        .buttonStyle(LiquidPressStyle())
                    }

                    HStack(spacing: 10) {
                        Button {
                            Haptics.light()
                            Task { await checker.checkForUpdates(useTorProxy: settings.updateCheckViaTor) }
                        } label: {
                            Label(L10n.t("Проверить", "Check"), systemImage: "arrow.clockwise")
                                .font(ThemePalette.uiFont(14, weight: .semibold))
                                .foregroundStyle(textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(cardBg))
                                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(ThemePalette.cardBorder(mode: settings.themeMode), lineWidth: 0.7))
                        }
                        .disabled(checker.state == .checking)
                        .buttonStyle(LiquidPressStyle())

                        if let pageURL = currentInfo?.releasePageURL ?? URL(string: "https://github.com/\(checker.ownerRepo)/releases/tag/latest") {
                            Button {
                                openURL(pageURL)
                            } label: {
                                Label("GitHub", systemImage: "arrow.up.right.square")
                                    .font(ThemePalette.uiFont(14, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent.opacity(isLight ? 0.10 : 0.16)))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.opacity(0.26), lineWidth: 0.7))
                            }
                            .buttonStyle(LiquidPressStyle())
                        }
                    }

                    // Tor proxy toggle
                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "shield.lefthalf.filled", colors: [Color(hex: "34C759")], size: 28)
                        Toggle(L10n.t("Проверять через Tor", "Check via Tor"), isOn: $settings.updateCheckViaTor)
                            .font(ThemePalette.uiFont(14.5))
                            .tint(accent)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Обновления", "Updates"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(accent)
                }
            }
            .task {
                if checker.state == .idle {
                    await checker.checkForUpdates(useTorProxy: settings.updateCheckViaTor)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    private func compareCard(title: String, commit: String, detail: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(ThemePalette.uiFont(10.5, weight: .semibold))
                .foregroundStyle(textSecondary)
            Text(commit)
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
                .lineLimit(1)
            Text(detail)
                .font(ThemePalette.uiFont(11.5))
                .foregroundStyle(textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(cardBg)
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ThemePalette.cardBorder(mode: settings.themeMode), lineWidth: 0.7))
        )
    }

    private var currentInfo: GitHubUpdateInfo? {
        switch checker.state {
        case .upToDate(let info), .updateAvailable(let info): return info
        default: return nil
        }
    }

    private var statusColor: Color {
        switch checker.state {
        case .updateAvailable: return Color(hex: "34C759")
        case .upToDate: return accent
        case .failed: return Color(hex: "E5484D")
        default: return Color(hex: "8E8E93")
        }
    }

    private var statusSymbol: String {
        switch checker.state {
        case .updateAvailable: return "arrow.down.app.fill"
        case .upToDate: return "checkmark.seal.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var statusTitle: String {
        switch checker.state {
        case .idle: return L10n.t("Проверка GitHub", "GitHub Check")
        case .checking: return L10n.t("Проверяю…", "Checking…")
        case .upToDate: return L10n.t("Последняя сборка", "Up to date")
        case .updateAvailable: return L10n.t("Доступно обновление", "Update available")
        case .failed: return L10n.t("Не удалось проверить", "Check failed")
        }
    }

    private var statusSubtitle: String {
        switch checker.state {
        case .idle, .checking: return checker.ownerRepo
        case .upToDate(let info): return info.formattedDate
        case .updateAvailable(let info): return "\(info.releaseCommitSHA) • \(info.formattedSize)"
        case .failed(let msg): return msg
        }
    }
}

private struct VaultSettingsRow: View {
    let title: String
    let textPrimary: Color
    let textSecondary: Color
    @ObservedObject private var vaultMedia = VaultMediaStore.shared

    var body: some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: "faceid", colors: [Color(hex: "34C759")], size: 28)
            Text(title)
                .font(ThemePalette.uiFont(15.5, weight: .regular))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text(vaultMedia.items.isEmpty ? "Face ID" : "\(vaultMedia.photoCount) ф • \(vaultMedia.videoCount) в")
                .font(ThemePalette.uiFont(14.5))
                .foregroundStyle(textSecondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

private struct ArchiveSettingsRow: View {
    let textPrimary: Color
    let textSecondary: Color
    @ObservedObject private var archive = OfflineArchiveManager.shared

    var body: some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: "tray.full.fill", colors: [ThemePalette.accent], size: 28)
            Text(L10n.t("Оффлайн-архив", "Offline Archive"))
                .font(ThemePalette.uiFont(15.5, weight: .regular))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Text("\(archive.items.count)")
                .font(ThemePalette.uiFont(14.5))
                .foregroundStyle(textSecondary)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

private struct UpdatesSettingsRow: View {
    let textPrimary: Color
    let textSecondary: Color
    @ObservedObject private var updateChecker = UpdateCheckerService.shared

    var body: some View {
        let hasBadge = updateChecker.hasUpdateBadge
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: "arrow.down.app.fill", colors: [Color(hex: "34C759")], size: 28)
            Text(L10n.t("Обновления", "Updates"))
                .font(ThemePalette.uiFont(15.5, weight: .regular))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if hasBadge {
                Text(L10n.t("Новая версия", "New Version"))
                    .font(ThemePalette.uiFont(11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color(hex: "34C759")))
            } else {
                Text("V 1.0")
                    .font(ThemePalette.uiFont(14.5))
                    .foregroundStyle(textSecondary)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary.opacity(0.45))
        }
        .contentShape(Rectangle())
    }
}

private struct UpdatesHeroActionCard: View {
    let isLight: Bool
    let textPrimary: Color
    let textSecondary: Color
    let action: () -> Void
    @ObservedObject private var updateChecker = UpdateCheckerService.shared

    var body: some View {
        let badge = updateChecker.hasUpdateBadge
        let accent = badge ? Color(hex: "34C759") : ThemePalette.accent
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(accent.opacity(isLight ? 0.14 : 0.22))
                            .frame(width: 30, height: 30)
                        Image(systemName: "arrow.down.app.fill")
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    Spacer()
                    if badge {
                        Circle().fill(Color(hex: "34C759")).frame(width: 8, height: 8)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("Обновл.", "Updates"))
                        .font(ThemePalette.uiFont(13, weight: .bold))
                        .foregroundStyle(textPrimary)
                        .lineLimit(1)
                    Text(badge ? L10n.t("Новое!", "New!") : L10n.t("Актуально", "Latest"))
                        .font(ThemePalette.uiFont(10.5, weight: .medium))
                        .foregroundStyle(badge ? Color(hex: "34C759") : textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(isLight ? Color.black.opacity(0.035) : Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
        }
        .buttonStyle(LiquidPressStyle())
    }
}

@available(iOS 18.0, *)
private struct OfflineTranslationPackRow: View {
    let targetLangCode: String
    let textPrimary: Color
    let rowBg: Color
    let accent: Color
    @ObservedObject private var appleTranslation = AppleTranslationBridge.shared

    var body: some View {
        Button {
            Haptics.light()
            appleTranslation.requestLanguagePackDownload(source: "en", target: targetLangCode)
        } label: {
            HStack {
                Text(L10n.t("Оффлайн-пакет перевода iOS", "iOS Offline Translation Pack"))
                    .foregroundStyle(textPrimary)
                Spacer()
                if appleTranslation.isCheckingPack {
                    ProgressView().controlSize(.small)
                } else {
                    Text(appleTranslation.isPackInstalledForCurrentTarget
                         ? L10n.t("Установлен", "Installed")
                         : L10n.t("Скачать", "Download"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium))
                        .foregroundStyle(appleTranslation.isPackInstalledForCurrentTarget ? Color(hex: "34C759") : accent)
                }
            }
        }
        .listRowBackground(rowBg)
        .task {
            await appleTranslation.refreshPackStatus(source: "en", target: targetLangCode)
        }
    }
}

// MARK: - Favorites Settings Manager (Add, Edit, Reorder, Delete, Grid)

private struct FavoritesSettingsView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @State private var showResetConfirm = false

    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    var body: some View {
        List {
            Section(L10n.t("ВИД НА ГЛАВНОЙ", "HOME LAYOUT")) {
                Picker(L10n.t("Колонок в ряд", "Columns"), selection: $settings.favoriteColumns) {
                    Text("3").tag(3)
                    Text("4").tag(4)
                }
                .pickerStyle(.segmented)
                .listRowBackground(rowBg)

                Toggle(L10n.t("Подписи под иконками", "Show icon labels"), isOn: $settings.showFavoriteLabels)
                    .font(ThemePalette.uiFont(15))
                    .tint(accent)
                    .listRowBackground(rowBg)

                Toggle(L10n.t("Кнопка «+ Добавить»", "Show Add button"), isOn: $settings.showAddFavoriteTile)
                    .font(ThemePalette.uiFont(15))
                    .tint(accent)
                    .listRowBackground(rowBg)
            }

            Section {
                if store.favorites.isEmpty {
                    Text(L10n.t("Список избранного пуст.", "No favorites yet."))
                        .foregroundStyle(textSecondary)
                        .listRowBackground(rowBg)
                } else {
                    ForEach(store.favorites) { fav in
                        Button {
                            Haptics.selection()
                            store.editingFavorite = fav
                            store.showAddFavoriteSheet = true
                        } label: {
                            HStack(spacing: 12) {
                                FavoriteBrandIcon(item: fav, size: 34, iconShape: settings.favoriteIconShape)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(fav.title)
                                        .font(ThemePalette.uiFont(15, weight: .semibold))
                                        .foregroundStyle(textPrimary)
                                        .lineLimit(1)
                                    Text(fav.urlString)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(textSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Image(systemName: "pencil")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(textSecondary.opacity(0.65))
                            }
                        }
                        .listRowBackground(rowBg)
                        .swipeActions(edge: .trailing) {
                            Button(L10n.t("Удалить", "Delete"), role: .destructive) {
                                store.deleteFavorite(fav)
                            }
                        }
                    }
                    .onMove { offsets, destination in
                        store.moveFavorite(fromOffsets: offsets, toOffset: destination)
                        Haptics.selection()
                    }
                }
            } header: {
                Text(L10n.t("САЙТЫ (\(store.favorites.count))", "SITES (\(store.favorites.count))"))
            } footer: {
                Text(L10n.t("Нажмите «Править» сверху, чтобы менять порядок перетаскиванием.", "Tap Edit to drag and reorder favorites."))
            }

            Section {
                Button {
                    Haptics.light()
                    store.editingFavorite = nil
                    store.showAddFavoriteSheet = true
                } label: {
                    Label(L10n.t("Добавить сайт", "Add Site"), systemImage: "plus.circle.fill")
                        .font(ThemePalette.uiFont(15, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .listRowBackground(rowBg)

                Button(role: .destructive) {
                    showResetConfirm = true
                } label: {
                    Label(L10n.t("Сбросить к стандартным", "Restore Defaults"), systemImage: "arrow.counterclockwise")
                }
                .listRowBackground(rowBg)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Избранные", "Favorites"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                EditButton()
                    .foregroundStyle(accent)
            }
        }
        .confirmationDialog(
            L10n.t("Сбросить список избранного?", "Restore default favorites?"),
            isPresented: $showResetConfirm,
            titleVisibility: .visible
        ) {
            Button(L10n.t("Сбросить", "Restore"), role: .destructive) {
                store.resetDefaultFavorites()
                Haptics.success()
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        }
    }
}
