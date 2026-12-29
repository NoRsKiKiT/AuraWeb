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
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                // 1. Compact Aura Block Shield Dashboard
                VStack(spacing: 10) {
                    HStack(spacing: 11) {
                        ZStack {
                            Circle()
                                .fill(accent.opacity(isLight ? 0.14 : 0.18))
                                .frame(width: 42, height: 42)
                            Image(systemName: settings.adBlockMode == .off ? "shield.slash.fill" : "checkmark.shield.fill")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("Aura Block")
                                    .font(ThemePalette.uiFont(17, weight: .bold))
                                    .foregroundStyle(textPrimary)
                                if settings.adBlockMode == .premium {
                                    Text("PRO")
                                        .font(.system(size: 9, weight: .heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(Color(hex: "34C759")))
                                }
                            }
                            Text(settings.adBlockMode.description)
                                .font(ThemePalette.uiFont(11.5))
                                .foregroundStyle(textSecondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 7) {
                        metricBox(L10n.t("Всего", "Total"), "\(totalBlocked)", accent)
                        metricBox(L10n.t("Трекеры", "Trackers"), "\(settings.totalBlockedTrackers)", Color(hex: "0A84FF"))
                        metricBox(L10n.t("Попапы", "Popups"), "\(settings.totalBlockedRedirects)", Color(hex: "FF9500"))
                    }

                    Picker("", selection: $settings.adBlockMode) {
                        ForEach(AdBlockMode.allCases) { m in Text(m.title).tag(m) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: settings.adBlockMode) { _, _ in Haptics.selection() }

                    BlockedStatsBarChart(settings: settings)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(rowBg))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))

                // 2. Shields
                privacyCard(L10n.t("ЩИТЫ AURA BLOCK", "AURA BLOCK SHIELDS")) {
                    iconToggle("hand.raised.fill", Color(hex: "FF3B30"), L10n.t("Блокировать попапы", "Block pop-ups"), isOn: $settings.blockPopups)
                    pDivider
                    iconToggle("arrow.uturn.backward.circle.fill", Color(hex: "FF9500"), L10n.t("Анти-редирект", "Anti-redirect"), isOn: $settings.antiRedirectEnabled)
                    pDivider
                    iconMenuRow("eye.slash.fill", Color(hex: "5856D6"), L10n.t("Cookie-баннеры", "Cookie banners"), value: settings.cookieBannerMode.title) {
                        ForEach(CookieBannerMode.allCases) { c in
                            Button(c.title) { settings.cookieBannerMode = c; Haptics.selection() }
                        }
                    }
                    pDivider
                    iconMenuRow("bolt.shield.fill", Color(hex: "AF52DE"), L10n.t("Скрипты (JS)", "Scripts (JS)"), value: settings.securityLevel.title) {
                        ForEach(SecurityLevel.allCases) { lvl in
                            Button(lvl.title) { settings.securityLevel = lvl; Haptics.selection() }
                        }
                    }
                }

                // 3. Privacy (Safari / Brave)
                privacyCard(L10n.t("ПРИВАТНОСТЬ", "PRIVACY")) {
                    iconToggle("link.badge.plus", Color(hex: "34C759"), L10n.t("Чистить utm / fbclid", "Strip utm / fbclid"), isOn: $settings.stripTrackingParams)
                    pDivider
                    iconToggle("network.badge.shield.half.filled", Color(hex: "0A84FF"), L10n.t("Блок WebRTC (IP)", "Block WebRTC leak"), isOn: $settings.blockWebRTC)
                    pDivider
                    iconToggle("lock.fill", Color(hex: "34C759"), L10n.t("Всегда HTTPS", "HTTPS-Only"), isOn: $settings.httpsOnlyClearnet)
                    pDivider
                    iconToggle("theatermasks.fill", Color(hex: "30B0C7"), L10n.t("Скрывать User-Agent", "Mask fingerprint"), isOn: $settings.randomizeUserAgent)
                    pDivider
                    iconToggle("clock.badge.xmark", Color(hex: "8E8E93"), L10n.t("Без .onion в истории", "Skip .onion history"), isOn: $settings.skipHistoryForOnion)
                    pDivider
                    iconToggle("key.fill", Color(hex: "007AFF"), L10n.t("Сохранять пароли", "Offer save passwords"), isOn: $settings.offerSavePasswords)
                    pDivider
                    iconToggle("arrow.up.forward.app.fill", Color(hex: "FF9500"), L10n.t("Спрашивать внешние app", "Confirm external apps"), isOn: $settings.confirmExternalApps)
                    pDivider
                    iconToggle("trash.circle.fill", Color(hex: "FF3B30"), L10n.t("Очищать при выходе", "Clear on exit"), isOn: $settings.clearDataOnExit)
                    pDivider
                    HStack(spacing: 11) {
                        TelegramSquircleIcon(symbol: "lock.shield.fill", colors: [Color(hex: "34C759")], size: 25)
                        Text(L10n.t("Шифрование", "Encryption"))
                            .font(ThemePalette.uiFont(14.5))
                            .foregroundStyle(textPrimary)
                        Spacer()
                        Text("AES-256-GCM")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Color(hex: "34C759"))
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                }

                // 4. Site Rules & Translation Cache
                privacyCard(L10n.t("ПРАВИЛА И КЭШ", "RULES & CACHE")) {
                    NavigationLink { siteRulesView } label: {
                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "slider.horizontal.3", colors: [Color(hex: "636366")], size: 25)
                            Text(L10n.t("Правила для сайтов", "Per-site rules"))
                                .font(ThemePalette.uiFont(14.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Text("\(settings.sitePreferences.count)")
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(textSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary.opacity(0.45))
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 41)
                        .contentShape(Rectangle())
                    }
                    if !browser.activeLiveTranslateHosts.isEmpty {
                        pDivider
                        Button {
                            browser.activeLiveTranslateHosts.removeAll()
                            browser.isPageTranslated = false
                            Haptics.light()
                        } label: {
                            HStack(spacing: 11) {
                                TelegramSquircleIcon(symbol: "translate", colors: [Color(hex: "5856D6")], size: 25)
                                Text(L10n.t("Сбросить сайты перевода", "Reset translated sites"))
                                    .font(ThemePalette.uiFont(14.5))
                                    .foregroundStyle(textPrimary)
                                Spacer()
                                Text("\(browser.activeLiveTranslateHosts.count)")
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundStyle(textSecondary)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 41)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    pDivider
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
                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "internaldrive.fill", colors: [Color(hex: "0A84FF")], size: 25)
                            Text(L10n.t("Очистить кэш сайтов", "Clear Web Cache"))
                                .font(ThemePalette.uiFont(14.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            if isClearingCache {
                                ProgressView().controlSize(.small)
                            } else {
                                Text(WebCacheService.formatBytes(cacheSizeBytes))
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(textSecondary)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 41)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    pDivider
                    Button {
                        showWipeConfirm = true
                    } label: {
                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "trash.fill", colors: [Color(hex: "FF3B30")], size: 25)
                            Text(L10n.t("Кэш, cookies и история", "Cache, cookies & history"))
                                .font(ThemePalette.uiFont(14.5))
                                .foregroundStyle(Color(hex: "FF3B30"))
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 41)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    pDivider
                    Button {
                        showFullWipeConfirm = true
                    } label: {
                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "flame.fill", colors: [Color(hex: "FF3B30")], size: 25)
                            Text(L10n.t("Полный сброс", "Full wipe"))
                                .font(ThemePalette.uiFont(14.5))
                                .foregroundStyle(Color(hex: "FF3B30"))
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 41)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 26)
        }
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

    private func privacyCard<Content: View>(_ header: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(header)
                .font(ThemePalette.uiFont(10.5, weight: .semibold))
                .foregroundStyle(textSecondary)
                .padding(.leading, 10)
            VStack(spacing: 0) {
                content()
            }
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(rowBg))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
        }
    }

    private var pDivider: some View {
        Divider().overlay(ThemePalette.hairline()).padding(.leading, 48)
    }

    private func metricBox(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .contentTransition(.numericText())
            Text(label)
                .font(ThemePalette.uiFont(10))
                .foregroundStyle(textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isLight ? Color.black.opacity(0.04) : Color.white.opacity(0.06)))
    }

    private func iconToggle(_ symbol: String, _ color: Color, _ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 11) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 25)
            Toggle(title, isOn: isOn)
                .font(ThemePalette.uiFont(14.5))
                .foregroundStyle(textPrimary)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 41)
    }

    private func iconMenuRow<MenuItems: View>(_ symbol: String, _ color: Color, _ title: String, value: String, @ViewBuilder items: () -> MenuItems) -> some View {
        HStack(spacing: 11) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 25)
            Text(title)
                .font(ThemePalette.uiFont(14.5))
                .foregroundStyle(textPrimary)
            Spacer(minLength: 8)
            Menu {
                items()
            } label: {
                HStack(spacing: 4) {
                    Text(value)
                        .font(ThemePalette.uiFont(13, weight: .medium))
                        .foregroundStyle(textSecondary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.6))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Capsule().fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.07)))
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 41)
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
                let barH = max(4, ratio * 28)
                VStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(idx == series.count - 1 ? accent : accent.opacity(0.45))
                        .frame(height: barH)
                    Text(item.label)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(secondary.opacity(0.85))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 44, alignment: .bottom)
        .padding(.top, 2)
    }
}
