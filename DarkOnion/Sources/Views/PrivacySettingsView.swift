import SwiftUI

struct PrivacySettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var browser: BrowserStore

    @State private var showWipeConfirm = false
    @State private var showFullWipeConfirm = false
    @State private var cacheSizeBytes: Int64 = 0
    @State private var isClearingCache = false

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { settings.adBlockMode == .off ? Color(hex: "8E8E93") : Color(hex: "34C759") }
    private var totalBlocked: Int { settings.totalBlockedTrackers + settings.totalBlockedRedirects }

    var body: some View {
        List {
            // 1. Hero Aura Block Shield Dashboard (Brave Shields + Safari Privacy Report)
            Section {
                VStack(spacing: 14) {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(isLight ? 0.14 : 0.18))
                                .frame(width: 54, height: 54)
                            Image(systemName: settings.adBlockMode == .off ? "shield.slash.fill" : "checkmark.shield.fill")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(accent)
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
                        metricBox(L10n.t("Всего", "Total"), "\(totalBlocked)", accent)
                        metricBox(L10n.t("Трекеры", "Trackers"), "\(settings.totalBlockedTrackers)", Color(hex: "0A84FF"))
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
                }
                .padding(.vertical, 6)
                .listRowBackground(rowBg)
            }

            // 2. Aura Block Shields (Brave + AdBlock Premium parity)
            Section(L10n.t("ЩИТЫ AURA BLOCK", "AURA BLOCK SHIELDS")) {
                iconToggle("hand.raised.fill", Color(hex: "FF3B30"), L10n.t("Блокировать всплывающие окна", "Block pop-ups"), isOn: $settings.blockPopups)
                iconToggle("arrow.uturn.backward.circle.fill", Color(hex: "FF9500"), L10n.t("Анти-редирект и кликджекинг", "Anti-redirect & clickjacking"), isOn: $settings.antiRedirectEnabled)
                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "eye.slash.fill", colors: [Color(hex: "5856D6")], size: 28)
                    Picker(L10n.t("Cookie-баннеры", "Cookie banners"), selection: $settings.cookieBannerMode) {
                        ForEach(CookieBannerMode.allCases) { c in Text(c.title).tag(c) }
                    }
                    .tint(textSecondary)
                }
                .listRowBackground(rowBg)
                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "bolt.shield.fill", colors: [Color(hex: "AF52DE")], size: 28)
                    Picker(L10n.t("Скрипты (JS)", "Scripts (JS)"), selection: $settings.securityLevel) {
                        ForEach(SecurityLevel.allCases) { lvl in Text(lvl.title).tag(lvl) }
                    }
                    .tint(textSecondary)
                }
                .listRowBackground(rowBg)
            }

            // 3. Safari & Brave Privacy Controls
            Section(L10n.t("ПРИВАТНОСТЬ (SAFARI / BRAVE)", "PRIVACY (SAFARI / BRAVE)")) {
                iconToggle("link.badge.plus", Color(hex: "34C759"), L10n.t("Удалять utm / fbclid из ссылок", "Strip tracking params (utm/fbclid)"), isOn: $settings.stripTrackingParams)
                iconToggle("network.badge.shield.half.filled", Color(hex: "0A84FF"), L10n.t("Защита от утечки IP (WebRTC)", "Block WebRTC IP leak"), isOn: $settings.blockWebRTC)
                iconToggle("lock.fill", Color(hex: "34C759"), L10n.t("Всегда HTTPS (кроме .onion)", "HTTPS-Only (except .onion)"), isOn: $settings.httpsOnlyClearnet)
                iconToggle("theatermasks.fill", Color(hex: "30B0C7"), L10n.t("Скрывать отпечаток браузера", "Fingerprint protection (UA)"), isOn: $settings.randomizeUserAgent)
                iconToggle("clock.badge.xmark", Color(hex: "8E8E93"), L10n.t("Не писать .onion в историю", "Skip .onion in history"), isOn: $settings.skipHistoryForOnion)
                iconToggle("key.fill", Color(hex: "007AFF"), L10n.t("Предлагать сохранять пароли", "Offer to save passwords"), isOn: $settings.offerSavePasswords)
                iconToggle("arrow.up.forward.app.fill", Color(hex: "FF9500"), L10n.t("Спрашивать перед внешними app", "Confirm external apps"), isOn: $settings.confirmExternalApps)
                iconToggle("trash.circle.fill", Color(hex: "FF3B30"), L10n.t("Очищать данные при выходе", "Clear data on exit"), isOn: $settings.clearDataOnExit)
                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "lock.shield.fill", colors: [Color(hex: "34C759")], size: 28)
                    Text(L10n.t("Локальное шифрование", "Local encryption"))
                        .font(ThemePalette.uiFont(15))
                        .foregroundStyle(textPrimary)
                    Spacer()
                    Text("AES-256-GCM")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(hex: "34C759"))
                }
                .listRowBackground(rowBg)
            }

            // 4. Site Rules & Translation Cache
            Section {
                NavigationLink { siteRulesView } label: {
                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "slider.horizontal.3", colors: [Color(hex: "636366")], size: 28)
                        Text(L10n.t("Правила для сайтов", "Per-site rules"))
                            .font(ThemePalette.uiFont(15.5))
                            .foregroundStyle(textPrimary)
                        Spacer()
                        Text("\(settings.sitePreferences.count)")
                            .font(.system(size: 13.5, design: .monospaced))
                            .foregroundStyle(textSecondary)
                    }
                }
                .listRowBackground(rowBg)

                if !browser.activeLiveTranslateHosts.isEmpty {
                    Button {
                        browser.activeLiveTranslateHosts.removeAll()
                        browser.isPageTranslated = false
                        Haptics.light()
                    } label: {
                        HStack(spacing: 12) {
                            TelegramSquircleIcon(symbol: "translate", colors: [Color(hex: "5856D6")], size: 28)
                            Text(L10n.t("Сбросить сайты с переводом", "Reset live-translated sites"))
                                .font(ThemePalette.uiFont(15.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Text("\(browser.activeLiveTranslateHosts.count)")
                                .font(.system(size: 13.5, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        }
                    }
                    .listRowBackground(rowBg)
                }
            }

            // 5. Cache & Clear Browsing Data
            Section(L10n.t("КЭШ И ОЧИСТКА", "CACHE & DATA")) {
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
                        TelegramSquircleIcon(symbol: "internaldrive.fill", colors: [Color(hex: "0A84FF")], size: 28)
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

                Button(role: .destructive) {
                    showWipeConfirm = true
                } label: {
                    Label(L10n.t("Очистить кэш, cookies и историю", "Clear cache, cookies & history"), systemImage: "trash")
                }
                .listRowBackground(rowBg)

                Button(role: .destructive) {
                    showFullWipeConfirm = true
                } label: {
                    Label(L10n.t("Полный сброс (с приватной папкой)", "Full wipe (including private folder)"), systemImage: "flame")
                }
                .listRowBackground(rowBg)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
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

    private func iconToggle(_ symbol: String, _ color: Color, _ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 28)
            Toggle(title, isOn: isOn)
                .font(ThemePalette.uiFont(15))
                .foregroundStyle(textPrimary)
        }
        .listRowBackground(rowBg)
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
