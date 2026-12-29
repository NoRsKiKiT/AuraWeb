import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss

    @State private var showTorModal = false
    @State private var showBridgesModal = false
    @State private var showUpdatesSheet = false
    @State private var showDiagnosticsSheet = false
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
        case .disconnected: return tor.isExternalVPNActive ? Color(hex: "0A84FF") : textSecondary.opacity(0.45)
        }
    }

    private enum SettingsRoute: Hashable {
        case general, privacy, passwords, mediaVault, personalization, downloads, history, archive, about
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

                    HStack(spacing: 12) {
                        iosIcon("magnifyingglass", Color(hex: "007AFF"))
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
                    }
                    .listRowBackground(rowBg)
                }

                // 2. Privacy & Security (Private Folder goes DIRECTLY to Face ID -> Local Media Storage!)
                Section {
                    NavigationLink(value: SettingsRoute.privacy) {
                        compactRow("hand.raised.fill", Color(hex: "007AFF"),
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
                        compactRow("arrow.down.circle.fill", Color(hex: "007AFF"),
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
                        safariNavRow("stethoscope", Color(hex: "8E8E93"),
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
                        .foregroundStyle(Color(hex: "007AFF"))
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
        let glowColor = tor.phase.isConnected ? Color(hex: "34C759") : (tor.isExternalVPNActive ? Color(hex: "0A84FF") : settings.accentPalette.color)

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
                        heroMiniChip(symbol: "lock.fill", text: "AES-256", color: Color(hex: "0A84FF"))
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
                    accent: tor.phase.isConnected ? Color(hex: "34C759") : (tor.isExternalVPNActive ? Color(hex: "0A84FF") : Color(hex: "8E8E93"))
                ) {
                    Haptics.light()
                    showTorModal = true
                }
                heroActionCard(
                    symbol: "antenna.radiowaves.left.and.right",
                    title: L10n.t("Мосты", "Bridges"),
                    subtitle: bestPing != nil ? "\(selectedBridges)/\(bridgeStore.bridges.count) • \(bestPing!)мс" : "\(selectedBridges)/\(bridgeStore.bridges.count)",
                    accent: Color(hex: "30B0C7")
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

    private func safariNavRow(_ symbol: String, _ color: Color, _ title: String, _ value: String?) -> some View {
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

    // MARK: - Streamlined General Submenu

    private var generalSettingsSubmenu: some View {
        Form {
            Section(L10n.t("Язык", "Language")) {
                Picker("", selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { lang in Text(lang.title).tag(lang) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(rowBg)
            }

            Section(L10n.t("Вкладки", "Tabs")) {
                Toggle(L10n.t("Открывать ссылки в фоне", "Open links in background"), isOn: $settings.openLinksInBackground)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Новая вкладка рядом с текущей", "Open new tab next to current"), isOn: $settings.openNewTabNextToCurrent)
                    .listRowBackground(rowBg)
                Picker(L10n.t("Автозакрытие вкладок", "Close old tabs"), selection: $settings.autoCloseOldTabs) {
                    ForEach(AutoCloseTabsPeriod.allCases) { p in Text(p.title).tag(p) }
                }
                .listRowBackground(rowBg)
                Toggle(L10n.t("Подтверждать «Закрыть все»", "Confirm Close All"), isOn: $settings.confirmCloseAllTabs)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Свайп по панели меняет вкладки", "Swipe bar to switch tabs"), isOn: $settings.swipeBarSwitchesTabs)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Восстанавливать вкладки", "Restore tabs"), isOn: $settings.restoreLastSession)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Сохранять историю просмотров", "Save browsing history"), isOn: $settings.saveHistory)
                    .listRowBackground(rowBg)
            }

            Section(L10n.t("Удобство и жесты", "Convenience & Gestures")) {
                Toggle(L10n.t("Полный адрес (URL) в строке", "Show full URL in bar"), isOn: $settings.showFullURLInBar)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Скрывать панель при прокрутке", "Hide bar while scrolling"), isOn: $settings.autoHideBarOnScroll)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Потянуть для обновления", "Pull to refresh"), isOn: $settings.pullToRefreshEnabled)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Свайп от края «Назад / Вперёд»", "Edge swipe Back / Forward"), isOn: $settings.edgeSwipeNavigation)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Полоса загрузки в панели", "Loading bar in capsule"), isOn: $settings.showLoadingBarOnCapsule)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Запоминать позицию прокрутки", "Remember scroll position"), isOn: $settings.restoreScrollPosition)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Предпросмотр ссылок", "Link previews"), isOn: $settings.linkPreviewsEnabled)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Распознавать номера и даты", "Detect phone numbers & dates"), isOn: $settings.dataDetectorsEnabled)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Размытие в многозадачности", "Blur in App Switcher"), isOn: $settings.appSwitcherPrivacyBlur)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Встряхнуть — экстренный выход", "Shake for panic exit"), isOn: $settings.panicShakeEnabled)
                    .listRowBackground(rowBg)
                Picker(L10n.t("Тактильный отклик", "Haptics Strength"), selection: $settings.hapticsStrength) {
                    ForEach(HapticsStrength.allCases) { hs in Text(hs.title).tag(hs) }
                }
                .listRowBackground(rowBg)
                Button {
                    UIPasteboard.general.string = ""
                    Haptics.success()
                    browser.showToast(L10n.t("Буфер обмена очищен", "Clipboard cleared"), symbol: "sparkles", style: .success)
                } label: {
                    Label(L10n.t("Очистить буфер обмена", "Clear clipboard"), systemImage: "doc.on.clipboard")
                        .foregroundStyle(textPrimary)
                }
                .listRowBackground(rowBg)
            }

            Section(L10n.t("Сайты и видео", "Sites & Video")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.t("Масштаб страниц", "Page zoom"))
                            .font(ThemePalette.uiFont(15))
                        Spacer()
                        Text("\(Int((settings.defaultPageZoom * 100).rounded()))%")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(settings.accentPalette.color)
                    }
                    Slider(value: $settings.defaultPageZoom, in: 0.85...1.25, step: 0.05)
                        .tint(settings.accentPalette.color)
                        .onChange(of: settings.defaultPageZoom) { _, newZoom in
                            browser.applyPageZoomCommand?(newZoom)
                        }
                }
                .listRowBackground(rowBg)

                Toggle(L10n.t("Кнопка скачивания в плеере", "Download button in player"), isOn: $settings.videoHUDEnabled)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Блокировать автовоспроизведение", "Block autoplay"), isOn: $settings.blockAutoplay)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Отчёт Tor на главной", "Tor report on home"), isOn: $settings.showTorReportCard)
                    .listRowBackground(rowBg)
            }

            Section(L10n.t("Tor и мосты", "Tor & Bridges")) {
                Toggle(L10n.t("Автоподбор рабочего моста", "Auto-failover to working bridge"), isOn: $settings.autoFailoverBridges)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Автообновление списка мостов", "Auto-update bridge list"), isOn: $settings.autoUpdateBridges)
                    .listRowBackground(rowBg)
            }

            Section(L10n.t("Перевод (как в Safari)", "Translation (Safari-style)")) {
                Picker(L10n.t("OCR язык комиксов", "Comic OCR language"), selection: $settings.ocrSourceLanguage) {
                    ForEach(OCRSourceLanguage.allCases) { lang in
                        Text(lang.title).tag(lang)
                    }
                }
                .listRowBackground(rowBg)

                if #available(iOS 18.0, *) {
                    OfflineTranslationPackRow(
                        targetLangCode: settings.translationTarget.rawValue,
                        textPrimary: textPrimary,
                        rowBg: rowBg
                    )
                }
            }

            Section {
                Button(L10n.t("Вернуть стандартное избранное", "Restore default favorites")) {
                    browser.resetDefaultFavorites()
                }
                .foregroundStyle(Color(hex: "007AFF"))
                .listRowBackground(rowBg)
            }
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Основные", "General"))
        .navigationBarTitleDisplayMode(.inline)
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
                            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.7))
                    } else {
                        OnionShieldGlyph(statusColor: settings.accentPalette.color, size: 58, isLight: ThemePalette.isLight, pulsing: false)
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
                    "Сделал Костя, студент. Захотелось нормальный быстрый браузер на iPhone с Tor, щитом Aura Block и без лишнего мусора.",
                    "Made by Kostya, a student. Wanted a fast, clean iPhone browser with built-in Tor, Aura Block, and no extra clutter."
                ))
                .font(ThemePalette.uiFont(14.5))
                .foregroundStyle(textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 2)
                .listRowBackground(rowBg)
            }

            Section(L10n.t("СБОРКА И ДВИЖОК", "BUILD & ENGINE")) {
                aboutInfoRow(L10n.t("Разработчик", "Developer"), L10n.t("Костя (студент)", "Kostya (student)"))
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
                        TelegramSquircleIcon(symbol: "square.and.arrow.down.fill", colors: [Color(hex: "0A84FF")], size: 28)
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
                if let repoURL = URL(string: "https://github.com/NoRsKiKiT/DarkOnion") {
                    Link(destination: repoURL) {
                        HStack(spacing: 12) {
                            TelegramSquircleIcon(symbol: "chevron.left.forwardslash.chevron.right", colors: [Color(hex: "30363D")], size: 28)
                            Text("GitHub • NoRsKiKiT/DarkOnion")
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

private struct DiagnosticsView: View {
    @ObservedObject var tor: TorManager
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var settings: AppSettings

    var body: some View {
        List {
            Section(L10n.t("Компоненты", "Components")) {
                infoRow("Aura Web", "V 1.0 (build 1)")
                infoRow("Tor", "0.4.9.18 (CTor)")
                infoRow("Transports", "Lyrebird 0.10.1 / Snowflake 2.15.4")
                infoRow(L10n.t("Сеть", "Network"), tor.currentNetworkKind.title)
                infoRow(
                    L10n.t("Внешний VPN", "External VPN"),
                    tor.isExternalVPNActive
                        ? "\(tor.detectedVPNInterface.isEmpty ? L10n.t("Активен", "Active") : tor.detectedVPNInterface) (\(tor.vpnDetectionReason))"
                        : L10n.t("Не обнаружен", "Not detected")
                )
                Button {
                    Haptics.light()
                    tor.refreshVPNStatus()
                } label: {
                    HStack {
                        Text(L10n.t("Перепроверить статус VPN", "Re-check VPN status"))
                            .foregroundStyle(settings.accentPalette.color)
                        Spacer()
                        Image(systemName: "arrow.clockwise").foregroundStyle(settings.accentPalette.color)
                    }
                }.listRowBackground(ThemePalette.surface(mode: settings.themeMode))
                infoRow("Aura Block", settings.adBlockMode.title)
                infoRow(L10n.t("Трекеров блок.", "Trackers blocked"), "\(settings.totalBlockedTrackers)")
                infoRow(L10n.t("Редиректов блок.", "Redirects blocked"), "\(settings.totalBlockedRedirects)")
                infoRow(L10n.t("Мостов в базе", "Bridges"), "\(bridgeStore.bridges.count)")
                infoRow(L10n.t("Экран", "Screen"), "\(Int(UIScreen.main.bounds.width))×\(Int(UIScreen.main.bounds.height)) pt")
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
        .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
        .navigationTitle(L10n.t("Диагностика", "Diagnostics"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(ThemePalette.primaryText(highContrast: true))
            Spacer()
            Text(v).foregroundStyle(.secondary).font(.system(size: 13.5, design: .monospaced))
        }.listRowBackground(ThemePalette.surface(mode: settings.themeMode))
    }
}

private struct GitHubUpdatesSheet: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var checker: UpdateCheckerService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        TelegramSquircleIcon(symbol: statusSymbol, colors: [statusColor], size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(statusTitle)
                                .font(ThemePalette.uiFont(16, weight: .semibold))
                                .foregroundStyle(textPrimary)
                            Text(statusSubtitle)
                                .font(ThemePalette.uiFont(12.5))
                                .foregroundStyle(textSecondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        if checker.state == .checking { ProgressView() }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(rowBg)
                }

                Section(L10n.t("УСТАНОВЛЕННАЯ СБОРКА", "INSTALLED BUILD")) {
                    row(L10n.t("Приложение", "App"), "Aura Web V 1.0")
                    row(L10n.t("Коммит", "Commit"), checker.installedCommitSHA)
                    row(L10n.t("Дата сборки", "Build Date"), checker.formattedInstalledBuildDate)
                }

                if let info = currentInfo {
                    Section(info.isNewerBuild ? L10n.t("ДОСТУПНА НОВАЯ ВЕРСИЯ", "NEW VERSION AVAILABLE") : L10n.t("ПОСЛЕДНИЙ РЕЛИЗ GITHUB", "LATEST GITHUB RELEASE")) {
                        row(L10n.t("Новая сборка", "Latest Commit"), info.releaseCommitSHA)
                        row(L10n.t("Размер IPA", "IPA Size"), info.formattedSize)
                        if !info.releaseNotes.isEmpty {
                            Text(info.releaseNotes)
                                .font(ThemePalette.uiFont(12.5))
                                .foregroundStyle(textSecondary)
                                .listRowBackground(rowBg)
                        }
                        if let ipaURL = info.ipaDownloadURL {
                            Button {
                                Haptics.medium()
                                openURL(ipaURL)
                            } label: {
                                HStack(spacing: 12) {
                                    TelegramSquircleIcon(symbol: "arrow.down.circle.fill", colors: [Color(hex: "30B866")], size: 28)
                                    Text(info.isNewerBuild ? L10n.t("Скачать новую версию", "Download New Version") : L10n.t("Скачать DarkOnion.ipa", "Download IPA"))
                                        .font(ThemePalette.uiFont(15, weight: .semibold))
                                        .foregroundStyle(textPrimary)
                                    Spacer()
                                    Text(info.formattedSize)
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .foregroundStyle(textSecondary)
                                }
                            }
                            .listRowBackground(rowBg)
                        }
                        Button { openURL(info.releasePageURL) } label: {
                            HStack(spacing: 12) {
                                TelegramSquircleIcon(symbol: "safari.fill", colors: [Color(hex: "0A84FF")], size: 28)
                                Text(L10n.t("Открыть GitHub Releases", "Open GitHub Releases"))
                                    .font(ThemePalette.uiFont(15))
                                    .foregroundStyle(textPrimary)
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                            }
                        }
                        .listRowBackground(rowBg)
                    }
                }

                Section {
                    Toggle(L10n.t("Проверять через Tor", "Check via Tor"), isOn: $settings.updateCheckViaTor)
                        .listRowBackground(rowBg)
                    Button {
                        Haptics.light()
                        Task { await checker.checkForUpdates(useTorProxy: settings.updateCheckViaTor) }
                    } label: {
                        HStack {
                            Spacer()
                            if checker.state == .checking { ProgressView().padding(.trailing, 6) }
                            Text(L10n.t("Проверить сейчас", "Check Now"))
                                .font(ThemePalette.uiFont(15.5, weight: .semibold))
                                .foregroundStyle(Color(hex: "0A84FF"))
                            Spacer()
                        }
                    }
                    .disabled(checker.state == .checking)
                    .listRowBackground(rowBg)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Обновления", "Updates"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(textPrimary)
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

    private var currentInfo: GitHubUpdateInfo? {
        switch checker.state {
        case .upToDate(let info), .updateAvailable(let info): return info
        default: return nil
        }
    }

    private var statusColor: Color {
        switch checker.state {
        case .updateAvailable: return Color(hex: "34C759")
        case .upToDate: return Color(hex: "0A84FF")
        case .failed: return Color(hex: "E5484D")
        default: return Color(hex: "636366")
        }
    }

    private var statusSymbol: String {
        switch checker.state {
        case .updateAvailable: return "arrow.down.app.fill"
        case .upToDate: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var statusTitle: String {
        switch checker.state {
        case .idle: return L10n.t("Проверка GitHub", "GitHub Check")
        case .checking: return L10n.t("Проверяю…", "Checking…")
        case .upToDate: return L10n.t("Установлена последняя сборка", "Up to date")
        case .updateAvailable: return L10n.t("Доступна новая версия!", "New Version Available!")
        case .failed: return L10n.t("Ошибка проверки", "Check failed")
        }
    }

    private var statusSubtitle: String {
        switch checker.state {
        case .idle: return checker.ownerRepo
        case .checking: return checker.ownerRepo
        case .upToDate(let info): return info.formattedDate
        case .updateAvailable(let info): return "\(info.releaseCommitSHA) • \(info.formattedSize)"
        case .failed(let msg): return msg
        }
    }

    private func row(_ key: String, _ val: String) -> some View {
        HStack {
            Text(key).font(ThemePalette.uiFont(14.5)).foregroundStyle(textPrimary)
            Spacer()
            Text(val).font(.system(size: 13.5, design: .monospaced)).foregroundStyle(textSecondary).lineLimit(1)
        }
        .listRowBackground(rowBg)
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
            TelegramSquircleIcon(symbol: "tray.full.fill", colors: [Color(hex: "30B0C7")], size: 28)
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
        let accent = badge ? Color(hex: "34C759") : Color(hex: "5856D6")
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
                        .foregroundStyle(appleTranslation.isPackInstalledForCurrentTarget ? Color(hex: "34C759") : Color(hex: "007AFF"))
                }
            }
        }
        .listRowBackground(rowBg)
        .task {
            await appleTranslation.refreshPackStatus(source: "en", target: targetLangCode)
        }
    }
}
