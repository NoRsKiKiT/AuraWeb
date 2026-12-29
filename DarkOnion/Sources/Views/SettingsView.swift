import SwiftUI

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
    @State private var showWipeConfirm = false
    @State private var showFullWipeConfirm = false
    @ObservedObject private var updateChecker = UpdateCheckerService.shared
    @ObservedObject private var archive = OfflineArchiveManager.shared

    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }

    private var torStatusBadgeText: String {
        if tor.phase.isConnected {
            return tor.currentLatencyMs > 0 ? L10n.t("\(tor.currentLatencyMs) мс", "\(tor.currentLatencyMs) ms") : L10n.t("Вкл", "On")
        }
        if case .connecting(let p, _) = tor.phase { return "\(p)%" }
        if tor.isExternalVPNActive { return "VPN" }
        return L10n.t("Выкл", "Off")
    }

    private var torStatusDotColor: Color {
        switch tor.phase {
        case .connected: return Color(hex: "34C759")
        case .connecting: return Color(hex: "FF9500")
        case .error: return Color(hex: "FF3B30")
        case .disconnected: return tor.isExternalVPNActive ? Color(hex: "007AFF") : textSecondary.opacity(0.45)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                // Compact iOS Profile-style Header
                Section {
                    HStack(spacing: 13) {
                        Image(settings.selectedAppIcon.previewAsset)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 50, height: 50)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(settings.effectiveDisguiseLabel)
                                .font(ThemePalette.uiFont(18, weight: .semibold))
                                .foregroundStyle(textPrimary)
                            Text("DarkOnion • V 1.0")
                                .font(ThemePalette.uiFont(12.5))
                                .foregroundStyle(textSecondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 2)
                    .listRowBackground(rowBg)
                }

                // 1. Tor & Network
                Section {
                    Button {
                        Haptics.light()
                        showTorModal = true
                    } label: {
                        HStack(spacing: 12) {
                            iosIcon("shield.lefthalf.filled", Color(hex: "5856D6"))
                            Text(L10n.t("Tor и маршрут", "Tor & Route"))
                                .font(ThemePalette.uiFont(15.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            HStack(spacing: 6) {
                                Circle().fill(torStatusDotColor).frame(width: 7, height: 7)
                                Text(torStatusBadgeText)
                                    .font(ThemePalette.uiFont(14.5))
                                    .foregroundStyle(textSecondary)
                            }
                            chevron
                        }
                        .contentShape(Rectangle())
                    }
                    .listRowBackground(rowBg)

                    Button {
                        Haptics.light()
                        showBridgesModal = true
                    } label: {
                        safariNavRow("antenna.radiowaves.left.and.right", Color(hex: "30B0C7"),
                                     L10n.t("Мосты", "Bridges"),
                                     "\(bridgeStore.bridges.filter(\.isSelected).count)/\(bridgeStore.bridges.count)")
                    }
                    .listRowBackground(rowBg)

                    HStack(spacing: 12) {
                        iosIcon("bolt.fill", Color(hex: "34C759"))
                        Toggle(L10n.t("Автоподключение Tor", "Auto-connect Tor"), isOn: $settings.autoConnectTor)
                            .font(ThemePalette.uiFont(15.5))
                    }
                    .listRowBackground(rowBg)
                }

                // 2. Browser Core (Compact Safari-style)
                Section(L10n.t("БРАУЗЕР", "BROWSER")) {
                    NavigationLink { generalSettingsSubmenu } label: {
                        compactRow("gear", Color(hex: "8E8E93"),
                                   L10n.t("Основные", "General"),
                                   settings.language.title, showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    HStack(spacing: 12) {
                        iosIcon("magnifyingglass", Color(hex: "007AFF"))
                        Picker(L10n.t("Поисковик", "Search"), selection: $settings.defaultSearchEngine) {
                            ForEach(SearchEngine.selectableSearchEngines) { eng in
                                Text(eng.isOnion ? "\(eng.title) (.onion)" : eng.title).tag(eng)
                            }
                        }
                        .tint(textSecondary)
                    }
                    .listRowBackground(rowBg)

                    HStack(spacing: 12) {
                        iosIcon("translate", Color(hex: "5856D6"))
                        Picker(L10n.t("Перевод", "Translate"), selection: $settings.translationTarget) {
                            ForEach(TranslationLanguage.allCases) { lang in
                                Text(lang.title).tag(lang)
                            }
                        }
                        .tint(textSecondary)
                    }
                    .listRowBackground(rowBg)
                }

                // 3. Appearance (OLED & themes strictly inside Personalization) & Library
                Section {
                    NavigationLink { PersonalizationView(settings: settings) } label: {
                        compactRow("paintbrush.fill", Color(hex: "FF2D55"),
                                   L10n.t("Персонализация", "Personalization"),
                                   settings.themeMode.title, showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { browser.showDownloadsSheet = true }
                    } label: {
                        safariNavRow("arrow.down.circle.fill", Color(hex: "007AFF"),
                                     L10n.t("Загрузки", "Downloads"), nil)
                    }
                    .listRowBackground(rowBg)

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { browser.showHistorySheet = true }
                    } label: {
                        safariNavRow("clock.fill", Color(hex: "8E8E93"),
                                     L10n.t("История", "History"), nil)
                    }
                    .listRowBackground(rowBg)

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { browser.showOfflineArchive = true }
                    } label: {
                        safariNavRow("tray.full.fill", Color(hex: "30B0C7"),
                                     L10n.t("Оффлайн-архив", "Offline Archive"),
                                     "\(archive.items.count)")
                    }
                    .listRowBackground(rowBg)
                }

                // 4. Privacy & Security
                Section {
                    NavigationLink { privacySettingsSubmenu } label: {
                        compactRow("hand.raised.fill", Color(hex: "007AFF"),
                                   L10n.t("Конфиденциальность", "Privacy"),
                                   settings.adBlockMode.title, showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { browser.showPasswordManager = true }
                    } label: {
                        safariNavRow("key.fill", Color(hex: "8E8E93"),
                                     L10n.t("Пароли", "Passwords"), "Face ID")
                    }
                    .listRowBackground(rowBg)

                    NavigationLink { vaultSettingsSubmenu } label: {
                        compactRow("faceid", Color(hex: "34C759"),
                                   settings.neutralVaultLabel,
                                   settings.vaultFaceIDEnabled ? "Face ID" : L10n.t("Открыто", "Open"), showChevron: false)
                    }
                    .listRowBackground(rowBg)
                } header: {
                    Text(L10n.t("ЗАЩИТА", "PRIVACY"))
                } footer: {
                    Text(L10n.t("Заблокировано трекеров и редиректов: \(settings.totalBlockedTrackers + settings.totalBlockedRedirects).", "Blocked trackers & redirects: \(settings.totalBlockedTrackers + settings.totalBlockedRedirects)."))
                }

                // 5. About & Diagnostics
                Section {
                    Button { showUpdatesSheet = true } label: {
                        compactRow("arrow.down.app.fill", Color(hex: "34C759"),
                                   L10n.t("Обновления", "Updates"),
                                   updateChecker.hasUpdateBadge ? L10n.t("Новое", "New") : "V 1.0",
                                   valueAccent: updateChecker.hasUpdateBadge)
                    }
                    .listRowBackground(rowBg)

                    NavigationLink { aboutAppSubmenu } label: {
                        compactRow("info.circle.fill", Color(hex: "5856D6"),
                                   L10n.t("О приложении", "About"),
                                   nil, showChevron: false)
                    }
                    .listRowBackground(rowBg)

                    Button { showDiagnosticsSheet = true } label: {
                        safariNavRow("stethoscope", Color(hex: "8E8E93"),
                                     L10n.t("Диагностика", "Diagnostics"), nil)
                    }
                    .listRowBackground(rowBg)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Настройки", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Color(hex: "007AFF"))
                }
            }
            .sheet(isPresented: $showTorModal) { TorControlSheet(tor: tor, bridgeStore: bridgeStore, settings: settings, browser: browser) }
            .sheet(isPresented: $showBridgesModal) { BridgesView(bridgeStore: bridgeStore, tor: tor, settings: settings) }
            .sheet(isPresented: $showUpdatesSheet) { GitHubUpdatesSheet(settings: settings, tor: tor, checker: updateChecker) }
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
        }
        .preferredColorScheme(ThemePalette.colorScheme)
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

    // MARK: - Streamlined General Submenu (No Clutter, No Duplicates!)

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

                Toggle(L10n.t("Блокировать автовоспроизведение", "Block autoplay"), isOn: $settings.blockAutoplay)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Отчёт Tor на главной", "Tor report on home"), isOn: $settings.showTorReportCard)
                    .listRowBackground(rowBg)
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

    // MARK: - Vault Submenu

    private var vaultSettingsSubmenu: some View {
        Form {
            Section(L10n.t("Защита папки", "Folder Protection")) {
                TextField(L10n.t("Название", "Name"), text: $settings.vaultName)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Face ID / Код-пароль", "Face ID / Passcode"), isOn: $settings.vaultFaceIDEnabled)
                    .listRowBackground(rowBg)
                Picker(L10n.t("Автоблокировка", "Auto-lock"), selection: $settings.vaultAutoLockTimeout) {
                    ForEach(AutoLockTimeout.allCases) { t in Text(t.title).tag(t) }
                }
                .listRowBackground(rowBg)
                Toggle(L10n.t("Скрывать экран при сворачивании", "Blur in App Switcher"), isOn: $settings.appSwitcherPrivacyBlur)
                    .listRowBackground(rowBg)
            }
            Section(L10n.t("Отображение", "Layout")) {
                Picker(L10n.t("Вид вкладок", "Layout"), selection: $settings.vaultViewStyle) {
                    ForEach(VaultViewStyle.allCases) { v in Text(v.title).tag(v) }
                }
                .listRowBackground(rowBg)
                Toggle(L10n.t("Сохранять входы и главы", "Persist logins & chapters"), isOn: $settings.vaultPersistCookies)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Размывать миниатюры", "Blur previews"), isOn: $settings.vaultBlurPreviews)
                    .listRowBackground(rowBg)
            }
            Section {
                Button(L10n.t("Очистить cookies папки", "Clear folder cookies"), role: .destructive) {
                    Task { await browser.wipeVaultCookiesOnly() }
                }
                .listRowBackground(rowBg)
            }
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(settings.neutralVaultLabel)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Privacy Submenu (Compact & Clear)

    private var privacySettingsSubmenu: some View {
        Form {
            Section("AdBlock Premium") {
                Picker(L10n.t("Режим", "Mode"), selection: $settings.adBlockMode) {
                    ForEach(AdBlockMode.allCases) { m in Text(m.title).tag(m) }
                }
                .listRowBackground(rowBg)
                Toggle(L10n.t("Анти-редирект и попапы", "Anti-redirect & popups"), isOn: $settings.antiRedirectEnabled)
                    .listRowBackground(rowBg)
                Picker(L10n.t("Cookie-баннеры", "Cookie banners"), selection: $settings.cookieBannerMode) {
                    ForEach(CookieBannerMode.allCases) { c in Text(c.title).tag(c) }
                }
                .listRowBackground(rowBg)
                BlockedStatsSparklineCard(settings: settings)
                    .listRowBackground(rowBg)
            }

            Section(L10n.t("Защита", "Protection")) {
                Picker(L10n.t("Уровень безопасности", "Security level"), selection: $settings.securityLevel) {
                    ForEach(SecurityLevel.allCases) { lvl in Text(lvl.title).tag(lvl) }
                }
                .listRowBackground(rowBg)
                Toggle(L10n.t("Блокировка WebRTC", "Block WebRTC"), isOn: $settings.blockWebRTC)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("HTTPS-Only (кроме .onion)", "HTTPS-Only (except .onion)"), isOn: $settings.httpsOnlyClearnet)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Не писать .onion в историю", "Skip .onion history"), isOn: $settings.skipHistoryForOnion)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Предлагать сохранять пароли", "Offer to save passwords"), isOn: $settings.offerSavePasswords)
                    .listRowBackground(rowBg)
                Toggle(L10n.t("Очищать данные при выходе", "Clear data on exit"), isOn: $settings.clearDataOnExit)
                    .listRowBackground(rowBg)

                if !browser.activeLiveTranslateHosts.isEmpty {
                    Button {
                        browser.activeLiveTranslateHosts.removeAll()
                        browser.isPageTranslated = false
                        Haptics.light()
                    } label: {
                        HStack {
                            Text(L10n.t("Сбросить сайты с переводом", "Reset live-translated sites"))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Text("\(browser.activeLiveTranslateHosts.count)")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        }
                    }
                    .listRowBackground(rowBg)
                }

                NavigationLink { siteRulesSubmenu } label: {
                    HStack {
                        Text(L10n.t("Правила для сайтов", "Site rules"))
                        Spacer()
                        Text("\(settings.sitePreferences.count)")
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(rowBg)
            }

            Section(L10n.t("Очистка", "Clear Data")) {
                Button(L10n.t("Очистить кэш, cookies и историю", "Clear cache, cookies & history"), role: .destructive) {
                    showWipeConfirm = true
                }
                .listRowBackground(rowBg)
                Button(L10n.t("Полный сброс (с папкой)", "Full wipe (with folder)"), role: .destructive) {
                    showFullWipeConfirm = true
                }
                .listRowBackground(rowBg)
            }
        }
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Конфиденциальность", "Privacy"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(L10n.t("Очистить cookies, кэш и историю?", "Clear cookies, cache & history?"), isPresented: $showWipeConfirm, titleVisibility: .visible) {
            Button(L10n.t("Очистить", "Clear"), role: .destructive) { Task { await browser.wipeAllBrowsingData(includeVault: false) } }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(L10n.t("Удалить ВСЕ данные?", "Delete ALL data?"), isPresented: $showFullWipeConfirm, titleVisibility: .visible) {
            Button(L10n.t("Удалить всё", "Delete all"), role: .destructive) { Task { await browser.wipeAllBrowsingData(includeVault: true) } }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        }
    }

    private var siteRulesSubmenu: some View {
        let hosts = settings.sitePreferences.keys.sorted()
        return List {
            if hosts.isEmpty {
                Text(L10n.t("Нет сохранённых правил для сайтов.", "No saved per-site rules."))
                    .foregroundStyle(.secondary)
                    .listRowBackground(rowBg)
            } else {
                ForEach(hosts, id: \.self) { host in
                    let pref = settings.sitePreferences[host]
                    let summaryParts: [String] = [
                        pref?.allowJavaScript == false ? "JS выкл" : nil,
                        pref?.desktopMode == true ? "ПК-версия" : nil,
                        pref?.pageZoom.map { "Масштаб \(Int(($0 * 100).rounded()))%" },
                        pref?.autoTranslateRU == true ? "Авто-перевод" : nil,
                        pref?.autoReaderMode == true ? "Чтение" : nil,
                        pref?.blockAutoplay == true ? "Без автовоспроизв." : nil,
                        pref?.adBlockOverride.map { "AdBlock: \($0.title)" },
                        pref?.cookieModeOverride.map { "Cookies: \($0.title)" },
                        pref?.antiRedirectEnabled == false ? "Редирект вкл" : nil
                    ].compactMap { $0 }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(host).font(ThemePalette.uiFont(14.5, weight: .semibold)).foregroundStyle(textPrimary)
                        Text(summaryParts.isEmpty ? L10n.t("Индивидуальные правила", "Custom overrides") : summaryParts.joined(separator: " • "))
                            .font(ThemePalette.uiFont(12))
                            .foregroundStyle(textSecondary)
                    }
                    .listRowBackground(rowBg)
                    .swipeActions {
                        Button(L10n.t("Удалить", "Delete"), role: .destructive) {
                            settings.sitePreferences.removeValue(forKey: host)
                        }
                    }
                }
                Section {
                    Button(L10n.t("Сбросить все правила", "Clear all rules"), role: .destructive) {
                        settings.sitePreferences.removeAll()
                    }
                    .listRowBackground(rowBg)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Правила для сайтов", "Site Rules"))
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
                    Text("DarkOnion")
                        .font(ThemePalette.uiFont(20, weight: .bold))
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
                    "Сделал Костя, студент. Захотелось нормальный быстрый браузер на iPhone с Tor, блокировщиком рекламы и без лишнего мусора.",
                    "Made by Kostya, a student. Wanted a fast, clean iPhone browser with built-in Tor, ad blocking, and no extra clutter."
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
                infoRow("DarkOnion", "V 1.0 (build 1)")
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
                infoRow("AdBlock", settings.adBlockMode.title)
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
                        TelegramSquircleIcon(symbol: statusSymbol, colors: [statusColor], size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(statusTitle)
                                .font(ThemePalette.uiFont(15.5, weight: .semibold))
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
                    row(L10n.t("Версия", "Version"), "V 1.0")
                    row(L10n.t("Коммит", "Commit"), checker.installedCommitSHA)
                    row(L10n.t("Дата сборки", "Build Date"), checker.formattedInstalledBuildDate)
                }

                if let info = currentInfo {
                    Section(L10n.t("ПОСЛЕДНИЙ РЕЛИЗ GITHUB", "LATEST GITHUB RELEASE")) {
                        row(L10n.t("Коммит релиза", "Release Commit"), info.releaseCommitSHA)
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
                                    Text(L10n.t("Скачать DarkOnion.ipa", "Download DarkOnion.ipa"))
                                        .font(ThemePalette.uiFont(15, weight: .medium))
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
        case .updateAvailable: return Color(hex: "30B866")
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
        case .upToDate: return L10n.t("Свежая сборка", "Up to date")
        case .updateAvailable: return L10n.t("Доступно обновление V 1.0", "New V 1.0 build")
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

private struct BlockedStatsSparklineCard: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        let series = settings.last7DaysBlockedSeries()
        let todayCount = series.last?.count ?? 0
        let weekTotal = series.reduce(0) { $0 + $1.count }
        let maxVal = max(1, series.map(\.count).max() ?? 1)
        let accent = ThemePalette.online
        let secondary = ThemePalette.secondaryText(highContrast: true)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.t("Заблокировано за 7 дней", "Blocked (Last 7 Days)"))
                    .font(ThemePalette.uiFont(12.5, weight: .semibold))
                    .foregroundStyle(secondary)
                Spacer()
                Text(L10n.t("Сегодня: \(todayCount) • Неделя: \(weekTotal)", "Today: \(todayCount) • 7d: \(weekTotal)"))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
            }

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height - 14
                let stepX = series.count > 1 ? w / CGFloat(series.count - 1) : w
                let points: [CGPoint] = series.enumerated().map { idx, item in
                    let x = CGFloat(idx) * stepX
                    let ratio = CGFloat(item.count) / CGFloat(maxVal)
                    let y = h - ratio * (h - 6) - 3
                    return CGPoint(x: x, y: y)
                }

                ZStack(alignment: .bottomLeading) {
                    if points.count >= 2 {
                        Path { p in
                            p.move(to: CGPoint(x: points[0].x, y: h))
                            for pt in points { p.addLine(to: pt) }
                            p.addLine(to: CGPoint(x: points.last!.x, y: h))
                            p.closeSubpath()
                        }
                        .fill(LinearGradient(colors: [accent.opacity(0.28), accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))

                        Path { p in
                            p.move(to: points[0])
                            for pt in points.dropFirst() { p.addLine(to: pt) }
                        }
                        .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                        ForEach(Array(points.enumerated()), id: \.offset) { idx, pt in
                            Circle()
                                .fill(idx == points.count - 1 ? accent : accent.opacity(0.7))
                                .frame(width: idx == points.count - 1 ? 6 : 4, height: idx == points.count - 1 ? 6 : 4)
                                .position(pt)
                        }
                    }

                    HStack(spacing: 0) {
                        ForEach(Array(series.enumerated()), id: \.offset) { _, item in
                            Text(item.label)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(secondary.opacity(0.8))
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 12)
                }
            }
            .frame(height: 62)
        }
        .padding(.vertical, 6)
    }
}
