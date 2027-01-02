import SwiftUI

struct PrivacySettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var browser: BrowserStore
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    @State private var showWipeConfirm = false
    @State private var showFullWipeConfirm = false
    @State private var cacheSizeBytes: Int64 = 0
    @State private var isClearingCache = false
    @State private var isRefreshingRules = false
    @State private var newBlockedDomain = ""
    @State private var newAllowlistDomain = ""

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var activeAccent: Color { wpTheme.activeAccent }
    private var shieldColor: Color { settings.adBlockMode == .off ? Color(hex: "8E8E93") : Color(hex: "34C759") }
    private var totalBlocked: Int { settings.totalBlockedTrackers + settings.totalBlockedRedirects }

    var body: some View {
        List {
            // 1. Hero Aura Block Shield Dashboard
            Section {
                VStack(spacing: 14) {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(shieldColor.opacity(isLight ? 0.14 : 0.18))
                                .frame(width: 54, height: 54)
                            Image(systemName: settings.adBlockMode == .off ? "shield.slash.fill" : "checkmark.shield.fill")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(shieldColor)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("Aura Block")
                                    .font(ThemePalette.uiFont(19, weight: .bold))
                                    .foregroundStyle(textPrimary)
                                if settings.adBlockMode == .premium {
                                    Text("PRO")
                                        .font(.system(size: 9.5, weight: .heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(Color(hex: "34C759")))
                                }
                            }
                            Text(settings.adBlockMode.description)
                                .font(ThemePalette.uiFont(12))
                                .foregroundStyle(textSecondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }

                    // 3 Mini Counters
                    HStack(spacing: 8) {
                        metricBox(L10n.t("Всего", "Total"), "\(totalBlocked)", shieldColor)
                        metricBox(L10n.t("Трекеры", "Trackers"), "\(settings.totalBlockedTrackers)", activeAccent)
                        metricBox(L10n.t("Редиректы", "Popups"), "\(settings.totalBlockedRedirects)", Color(hex: "FF9500"))
                    }

                    // Mode Segmented Control
                    Picker("", selection: $settings.adBlockMode) {
                        ForEach(AdBlockMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    BlockedStatsBarChart(settings: settings)

                    Button {
                        guard !isRefreshingRules else { return }
                        isRefreshingRules = true
                        Haptics.light()
                        Task {
                            await ContentBlockerService.shared.forceRecompileAll(customDomains: settings.customBlockedDomains)
                            isRefreshingRules = false
                            Haptics.success()
                            browser.showToast(
                                L10n.t("Фильтры Aura Block обновлены", "Aura Block rules rebuilt"),
                                symbol: "checkmark.shield.fill",
                                style: .success
                            )
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if isRefreshingRules {
                                ProgressView().controlSize(.mini).tint(activeAccent)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            Text(L10n.t(
                                "Обновить фильтры (\(ContentBlockerService.totalBuiltInDomains + settings.customBlockedDomains.count))",
                                "Rebuild rules (\(ContentBlockerService.totalBuiltInDomains + settings.customBlockedDomains.count))"
                            ))
                            .font(ThemePalette.uiFont(13, weight: .semibold))
                        }
                        .foregroundStyle(activeAccent)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(activeAccent.opacity(isLight ? 0.10 : 0.16)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 6)
                .listRowBackground(rowBg)
            }

            // 2. Ad, Popup & Annoyance Shields
            Section(L10n.t("БЛОКИРОВКА РЕКЛАМЫ", "AD & POPUP BLOCKING")) {
                iconToggle("hand.raised.fill", [Color(hex: "FF3B30"), Color(hex: "FF6B4A")], L10n.t("Всплывающие окна", "Block pop-ups"), isOn: $settings.blockPopups)
                iconToggle("arrow.uturn.backward.circle.fill", [Color(hex: "F97316"), Color(hex: "FB923C")], L10n.t("Анти-редирект и кликджекинг", "Anti-redirect & hijack"), isOn: $settings.antiRedirectEnabled)
                iconToggle("sparkles.rectangle.stack.fill", [Color(hex: "007AFF"), Color(hex: "38BDF8")], L10n.t("Баннеры и «В приложение»", "App banners & overlays"), isOn: $settings.blockAnnoyances)
                iconToggle("cpu.fill", [Color(hex: "EC4899"), Color(hex: "F43F5E")], L10n.t("Блок крипто-майнеров", "Block crypto-miners"), isOn: $settings.blockCryptoMiners)

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "eye.slash.fill", colors: [Color(hex: "5856D6"), Color(hex: "8B5CF6")], size: 28)
                    Picker(selection: $settings.cookieBannerMode) {
                        ForEach(CookieBannerMode.allCases) { c in
                            Text(c.title).tag(c)
                        }
                    } label: {
                        Text(L10n.t("Cookie-баннеры", "Cookie banners"))
                            .font(ThemePalette.uiFont(15))
                            .foregroundStyle(textPrimary)
                    }
                    .pickerStyle(.menu)
                    .tint(textSecondary)
                }
                .listRowBackground(rowBg)
            }

            // 2b. Aura Block Pro Shields
            Section {
                iconToggle("wand.and.stars.inverse", [Color(hex: "7C3AED"), Color(hex: "A855F7")],
                           L10n.t("Косметическая очистка", "Cosmetic filtering"),
                           isOn: $settings.cosmeticFilteringEnabled)
                iconToggle("play.slash.fill", [Color(hex: "E11D48"), Color(hex: "FB7185")],
                           L10n.t("Видеореклама (VAST / Skip)", "Video ad shield (Skip)"),
                           isOn: $settings.blockVideoAds)
                iconToggle("shield.checkered", [Color(hex: "0D9488"), Color(hex: "2DD4BF")],
                           L10n.t("Обход анти-адблока", "Bypass anti-adblock walls"),
                           isOn: $settings.blockAntiAdblockWalls)
                iconToggle("bell.slash.fill", [Color(hex: "F59E0B"), Color(hex: "FBBF24")],
                           L10n.t("Блок пуш-запросов", "Block push & subscribe prompts"),
                           isOn: $settings.blockPushPrompts)
                iconToggle("person.2.slash.fill", [Color(hex: "2563EB"), Color(hex: "60A5FA")],
                           L10n.t("Соц-виджеты и пиксели", "Social widgets & pixels"),
                           isOn: $settings.blockSocialTrackers)
                iconToggle("exclamationmark.shield.fill", [Color(hex: "DC2626"), Color(hex: "F87171")],
                           L10n.t("Анти-фишинг и вредоносные", "Malware & phishing shield"),
                           isOn: $settings.blockMalwareDomains)
            } header: {
                Text("AURA BLOCK PRO")
            } footer: {
                Text(L10n.t(
                    "Скрывает пустые рекламные блоки, окна анти-адблока, VAST-вставки и запросы уведомлений. Применяется к новым и обновлённым вкладкам.",
                    "Hides leftover ad frames, anti-adblock walls, VAST video ads, and push permission prompts. Applies to new and reloaded tabs."
                ))
            }

            // 3. Anti-Tracking, Fingerprint & Network Hardening
            Section(L10n.t("ЗАЩИТА ОТ СЛЕЖКИ", "ANTI-TRACKING & HARDENING")) {
                iconToggle("hand.raised.fingers.spread.fill", [Color(hex: "4F46E5"), Color(hex: "818CF8")], L10n.t("Защита от фингерпринтинга", "Anti-fingerprinting"), isOn: $settings.blockFingerprinting)
                iconToggle("checkmark.message.fill", [Color(hex: "28CD41"), Color(hex: "34C759")], L10n.t("Global Privacy Control и DNT", "Global Privacy Control & DNT"), isOn: $settings.sendGPCAndDNT)
                iconToggle("link.badge.plus", [Color(hex: "0EA5E9"), Color(hex: "22D3EE")], L10n.t("Чистить трекинг в ссылках", "Strip tracking params"), isOn: $settings.stripTrackingParams)
                iconToggle("network.badge.shield.half.filled", [Color(hex: "0284C7"), Color(hex: "38BDF8")], L10n.t("Защита WebRTC (утечка IP)", "Block WebRTC IP leak"), isOn: $settings.blockWebRTC)
                iconToggle("lock.shield.fill", [Color(hex: "7C3AED"), Color(hex: "A855F7")], L10n.t("Режим блокировки WebKit в Tor", "WebKit Lockdown Mode in Tor"), isOn: $settings.lockdownModeInTor)
                iconToggle("shield.lefthalf.filled.badge.checkmark", [Color(hex: "6366F1"), Color(hex: "818CF8")], L10n.t("Режим блокировки всегда", "WebKit Lockdown Mode always"), isOn: $settings.lockdownModeAlways)
                iconToggle("airplayvideo", [Color(hex: "F97316"), Color(hex: "FB923C")], L10n.t("Блок AirPlay / PiP в Tor", "Block AirPlay / PiP in Tor"), isOn: $settings.blockAirPlayInTor)
                iconToggle("lock.fill", [Color(hex: "16A34A"), Color(hex: "4ADE80")], L10n.t("Только HTTPS (кроме .onion)", "HTTPS-Only (except .onion)"), isOn: $settings.httpsOnlyClearnet)
                iconToggle("person.crop.circle.badge.questionmark", [Color(hex: "636366"), Color(hex: "8E8E93")], L10n.t("Маскировать User-Agent", "Randomize User-Agent"), isOn: $settings.randomizeUserAgent)
            }

            // 4. Custom Blocklist, Exceptions & Site Rules
            Section(L10n.t("СПИСКИ И ИСКЛЮЧЕНИЯ", "LISTS & EXCEPTIONS")) {
                NavigationLink { customBlocklistView } label: {
                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "nosign", colors: [Color(hex: "FF3B30")], size: 28)
                        Text(L10n.t("Свой чёрный список", "Custom blocklist"))
                            .font(ThemePalette.uiFont(15))
                            .foregroundStyle(textPrimary)
                        Spacer()
                        Text("\(settings.customBlockedDomains.count)")
                            .font(.system(size: 13.5, design: .monospaced))
                            .foregroundStyle(textSecondary)
                    }
                }
                .listRowBackground(rowBg)

                NavigationLink { allowlistView } label: {
                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "checkmark.circle.fill", colors: [Color(hex: "34C759")], size: 28)
                        Text(L10n.t("Исключения (без блокировки)", "Allowlist (paused sites)"))
                            .font(ThemePalette.uiFont(15))
                            .foregroundStyle(textPrimary)
                        Spacer()
                        Text("\(settings.allowlistedHosts.count)")
                            .font(.system(size: 13.5, design: .monospaced))
                            .foregroundStyle(textSecondary)
                    }
                }
                .listRowBackground(rowBg)

                NavigationLink { siteRulesView } label: {
                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "slider.horizontal.3", colors: [Color(hex: "636366")], size: 28)
                        Text(L10n.t("Правила для сайтов", "Per-site rules"))
                            .font(ThemePalette.uiFont(15))
                            .foregroundStyle(textPrimary)
                        Spacer()
                        Text("\(settings.sitePreferences.count)")
                            .font(.system(size: 13.5, design: .monospaced))
                            .foregroundStyle(textSecondary)
                    }
                }
                .listRowBackground(rowBg)
            }

            // 5. Key Privacy Controls
            Section(L10n.t("ПРИВАТНОСТЬ", "PRIVACY")) {
                iconToggle("key.fill", [Color(hex: "F59E0B"), Color(hex: "FBBF24")], L10n.t("Сохранять пароли", "Offer to save passwords"), isOn: $settings.offerSavePasswords)
                iconToggle("eye.trianglebadge.exclamationmark.fill", [Color(hex: "7C3AED"), Color(hex: "A855F7")], L10n.t("Защита от скриншотов", "Block screenshots (Private)"), isOn: $settings.blockPrivateScreenshots)
                iconToggle("clock.badge.xmark", [Color(hex: "636366"), Color(hex: "8E8E93")], L10n.t("Не писать .onion в историю", "Skip .onion in history"), isOn: $settings.skipHistoryForOnion)
                iconToggle("trash.circle.fill", [Color(hex: "FF3B30"), Color(hex: "FF6B4A")], L10n.t("Очищать данные при выходе", "Clear data on exit"), isOn: $settings.clearDataOnExit)
                iconToggle("arrow.up.forward.app.fill", [Color(hex: "F97316"), Color(hex: "FB923C")], L10n.t("Спрашивать перед внеш. прил.", "Confirm external apps"), isOn: $settings.confirmExternalApps)
            }

            // 6. Cache & Clear Browsing Data
            Section(L10n.t("ОЧИСТКА ДАННЫХ", "CLEAR DATA")) {
                Button {
                    guard !isClearingCache else { return }
                    isClearingCache = true
                    Haptics.light()
                    Task {
                        await WebCacheService.clearWebCachesOnly()
                        cacheSizeBytes = await WebCacheService.calculateCacheSizeBytes()
                        isClearingCache = false
                        browser.showToast(L10n.t("Кэш сайтов очищен", "Web cache cleared"), symbol: "sparkles", style: .success)
                    }
                } label: {
                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "internaldrive.fill", colors: [Color(hex: "0284C7"), Color(hex: "38BDF8")], size: 28)
                        Text(L10n.t("Очистить кэш сайтов", "Clear Web Cache"))
                            .font(ThemePalette.uiFont(15))
                            .foregroundStyle(textPrimary)
                        Spacer()
                        if isClearingCache {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(WebCacheService.formatBytes(cacheSizeBytes))
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        }
                    }
                }
                .listRowBackground(rowBg)

                Button(role: .destructive) { showWipeConfirm = true } label: {
                    Label(L10n.t("Очистить кэш, cookies и историю", "Clear cache, cookies & history"), systemImage: "trash")
                }
                .listRowBackground(rowBg)

                Button(role: .destructive) { showFullWipeConfirm = true } label: {
                    Label(L10n.t("Полный сброс (с приватной папкой)", "Full wipe (including private folder)"), systemImage: "flame")
                }
                .listRowBackground(rowBg)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .tint(activeAccent)
        .navigationTitle(L10n.t("Конфиденциальность", "Privacy"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            cacheSizeBytes = await WebCacheService.calculateCacheSizeBytes()
        }
        .confirmationDialog(L10n.t("Очистить cookies, кэш и историю?", "Clear cookies, cache & history?"), isPresented: $showWipeConfirm, titleVisibility: .visible) {
            Button(L10n.t("Очистить", "Clear"), role: .destructive) { Task { await browser.wipeAllBrowsingData(includeVault: false) } }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(L10n.t("Удалить ВСЕ данные?", "Delete ALL data?"), isPresented: $showFullWipeConfirm, titleVisibility: .visible) {
            Button(L10n.t("Удалить всё", "Delete all"), role: .destructive) { Task { await browser.wipeAllBrowsingData(includeVault: true) } }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        }
    }

    private func metricBox(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .contentTransition(.numericText())
            Text(label)
                .font(ThemePalette.uiFont(10.5))
                .foregroundStyle(textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(isLight ? Color.black.opacity(0.04) : Color.white.opacity(0.06)))
    }

    private func iconToggle(_ symbol: String, _ colors: [Color], _ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: colors, size: 28)
            Toggle(title, isOn: isOn)
                .font(ThemePalette.uiFont(15))
                .foregroundStyle(textPrimary)
                .tint(activeAccent)
        }
        .listRowBackground(rowBg)
    }

    private var customBlocklistView: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    TextField("ads.example.com", text: $newBlockedDomain)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button {
                        if settings.addCustomBlockedDomain(newBlockedDomain) {
                            newBlockedDomain = ""
                            Haptics.success()
                            Task {
                                _ = await ContentBlockerService.shared.reloadUserBlocklist(domains: settings.customBlockedDomains)
                            }
                        } else {
                            Haptics.warning()
                        }
                    } label: {
                        Text(L10n.t("Добавить", "Add"))
                            .fontWeight(.semibold)
                            .foregroundStyle(activeAccent)
                    }
                    .disabled(newBlockedDomain.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ДОБАВИТЬ ДОМЕН", "ADD DOMAIN"))
            } footer: {
                Text(L10n.t("Все поддомены указанного сайта будут блокироваться через WebKit на уровне сети.", "All subdomains of the entered host are blocked directly in WebKit."))
            }

            Section(L10n.t("ЗАБЛОКИРОВАННЫЕ (\(settings.customBlockedDomains.count))", "BLOCKED (\(settings.customBlockedDomains.count))")) {
                if settings.customBlockedDomains.isEmpty {
                    Text(L10n.t("Список пуст.", "No custom domains yet."))
                        .foregroundStyle(.secondary)
                        .listRowBackground(rowBg)
                } else {
                    ForEach(settings.customBlockedDomains, id: \.self) { domain in
                        Text(domain)
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(textPrimary)
                            .listRowBackground(rowBg)
                            .swipeActions {
                                Button(L10n.t("Удалить", "Delete"), role: .destructive) {
                                    settings.removeCustomBlockedDomain(domain)
                                    Task {
                                        _ = await ContentBlockerService.shared.reloadUserBlocklist(domains: settings.customBlockedDomains)
                                    }
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Чёрный список", "Blocklist"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var allowlistView: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    TextField("example.com", text: $newAllowlistDomain)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button {
                        if settings.addAllowlistedHost(newAllowlistDomain) {
                            newAllowlistDomain = ""
                            Haptics.success()
                        } else {
                            Haptics.warning()
                        }
                    } label: {
                        Text(L10n.t("Добавить", "Add"))
                            .fontWeight(.semibold)
                            .foregroundStyle(activeAccent)
                    }
                    .disabled(newAllowlistDomain.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ПАУЗА AURA BLOCK", "PAUSE AURA BLOCK"))
            }

            Section(L10n.t("ИСКЛЮЧЕНИЯ (\(settings.allowlistedHosts.count))", "ALLOWLIST (\(settings.allowlistedHosts.count))")) {
                if settings.allowlistedHosts.isEmpty {
                    Text(L10n.t("Нет исключений.", "No allowlisted sites."))
                        .foregroundStyle(.secondary)
                        .listRowBackground(rowBg)
                } else {
                    ForEach(settings.allowlistedHosts, id: \.self) { host in
                        Text(host)
                            .font(.system(size: 14, design: .monospaced))
                            .foregroundStyle(textPrimary)
                            .listRowBackground(rowBg)
                            .swipeActions {
                                Button(L10n.t("Удалить", "Delete"), role: .destructive) {
                                    settings.removeAllowlistedHost(host)
                                }
                            }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Исключения", "Allowlist"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var siteRulesView: some View {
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
                        pref?.adBlockOverride.map { "Aura Block: \($0.title)" },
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
}

private struct BlockedStatsBarChart: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        let series = settings.last7DaysBlockedSeries()
        let maxVal = max(1, series.map(\.count).max() ?? 1)
        let accent = settings.adBlockMode == .off ? Color(hex: "8E8E93") : Color(hex: "34C759")
        let secondary = ThemePalette.secondaryText(highContrast: true)

        HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(series.enumerated()), id: \.offset) { idx, item in
                let ratio = CGFloat(item.count) / CGFloat(maxVal)
                let barH = max(5, ratio * 38)
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(idx == series.count - 1 ? accent : accent.opacity(0.45))
                        .frame(height: barH)
                    Text(item.label)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(secondary.opacity(0.85))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 54, alignment: .bottom)
        .padding(.top, 2)
    }
}
