import SwiftUI
import WidgetKit

struct WidgetCustomizationView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var tor = TorManager.shared
    @ObservedObject private var store = BrowserStore.shared

    @State private var config: AuraWidgetConfig = AuraWidgetBridge.loadConfig()
    @State private var previewSize: Int = 0 // 0 = S, 1 = M, 2 = L

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var borderCol: Color { ThemePalette.cardBorder(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { settings.accentPalette.color }

    private var liveSnapshot: AuraWidgetSnapshot {
        var connecting = false
        if case .connecting = tor.phase { connecting = true }
        let blocked = settings.totalBlockedTrackers + settings.totalBlockedRedirects
        return AuraWidgetSnapshot(
            torConnected: tor.phase.isConnected,
            torConnecting: connecting,
            torStatusText: tor.phase.statusText,
            transportLabel: tor.activeTransportLabel,
            pingMs: tor.currentLatencyMs,
            blockedCount: blocked,
            exitIP: tor.phase.isConnected && !tor.lastExitIP.isEmpty ? tor.lastExitIP : "—",
            openTabsCount: store.tabs.count,
            updatedAt: Date()
        )
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                // Live Size Switcher
                Picker("", selection: $previewSize) {
                    Text(L10n.t("Квадрат (S)", "Small (S)")).tag(0)
                    Text(L10n.t("Средний (M)", "Medium (M)")).tag(1)
                    Text(L10n.t("Большой (L)", "Large (L)")).tag(2)
                }
                .pickerStyle(.segmented)
                .onChange(of: previewSize) { _, _ in Haptics.selection() }

                // Real-time Interactive Preview Card
                VStack(spacing: 10) {
                    Group {
                        if previewSize == 0 {
                            widgetSmallPreview(snap: liveSnapshot)
                                .frame(width: 164, height: 164)
                        } else if previewSize == 1 {
                            widgetMediumPreview(snap: liveSnapshot)
                                .frame(maxWidth: 344)
                                .frame(height: 164)
                        } else {
                            widgetLargePreview(snap: liveSnapshot)
                                .frame(maxWidth: 344)
                                .frame(height: 312)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.9)
                    )
                    .shadow(color: .black.opacity(isLight ? 0.14 : 0.40), radius: 16, y: 8)
                    .animation(.spring(response: 0.38, dampingFraction: 0.86), value: previewSize)
                    .animation(.easeInOut(duration: 0.22), value: config)

                    Text(L10n.t("Живые данные из Aura Web в реальном времени", "Live preview using real-time Aura Web data"))
                        .font(ThemePalette.uiFont(11.5))
                        .foregroundStyle(textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)

                // Style Picker
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.t("Стиль виджета", "Widget Style"))
                        .font(ThemePalette.uiFont(13.5, weight: .semibold))
                        .foregroundStyle(textPrimary)

                    HStack(spacing: 8) {
                        ForEach(AuraWidgetStyle.allCases) { st in
                            let selected = config.style == st
                            Button {
                                Haptics.selection()
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    config.style = st
                                }
                            } label: {
                                VStack(spacing: 5) {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(st.backgroundGradient)
                                        .frame(height: 40)
                                        .overlay(
                                            Circle()
                                                .fill(st.accentColor)
                                                .frame(width: 10, height: 10)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                .strokeBorder(selected ? accent : borderCol, lineWidth: selected ? 2.0 : 0.8)
                                        )
                                    Text(st.title)
                                        .font(ThemePalette.uiFont(11.5, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? textPrimary : textSecondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))

                // Metrics Toggles
                VStack(spacing: 0) {
                    sectionHeader(L10n.t("Показания на виджетах", "Displayed Metrics"))
                    toggleRow("shield.lefthalf.filled", L10n.t("Статус Tor", "Tor Status"), isOn: $config.showTorStatus)
                    rowDivider
                    toggleRow("speedometer", L10n.t("Пинг / задержка", "Ping / Latency"), isOn: $config.showPing)
                    rowDivider
                    toggleRow("antenna.radiowaves.left.and.right", L10n.t("Транспорт / мост", "Transport / Bridge"), isOn: $config.showTransport)
                    rowDivider
                    toggleRow("hand.raised.shield.fill", L10n.t("Счётчик Aura Block", "Aura Block Counter"), isOn: $config.showBlockedCount)
                    rowDivider
                    toggleRow("network", L10n.t("Выходной IP (при Tor ON)", "Exit IP (when Tor ON)"), isOn: $config.showExitIP)
                    rowDivider
                    toggleRow("square.on.square", L10n.t("Количество вкладок", "Open Tabs Count"), isOn: $config.showTabCount)
                    rowDivider
                    toggleRow("magnifyingglass", L10n.t("Строка поиска (M / L)", "Search Bar (M / L)"), isOn: $config.showSearchBar)
                    rowDivider
                    toggleRow("bolt.fill", L10n.t("Быстрые действия (L)", "Quick Actions (L)"), isOn: $config.showQuickActions)
                }
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))

                // Apply Button
                Button {
                    saveAndReload()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                            .font(.system(size: 17, weight: .semibold))
                        Text(L10n.t("Применить и обновить виджеты", "Apply & Reload Widgets"))
                            .font(ThemePalette.uiFont(15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(accent)
                    )
                }
                .buttonStyle(LiquidPressStyle())

                // Honest Sideloadly / App Group Note
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: AuraWidgetBridge.isAppGroupShared ? "checkmark.seal.fill" : "info.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AuraWidgetBridge.isAppGroupShared ? ThemePalette.online : Color(hex: "F59E0B"))
                        .padding(.top, 1)
                    Text(
                        AuraWidgetBridge.isAppGroupShared
                        ? L10n.t(
                            "Общий контейнер App Group активен — виджеты на экране «Домой» обновляются живыми данными автоматически.",
                            "App Group sharing is active — Home Screen widgets update automatically with live telemetry."
                        )
                        : L10n.t(
                            "При бесплатной подписи Sideloadly iOS изолирует виджеты рабочего стола от данных приложения (без App Group), чтобы подпись не слетала. Dynamic Island и экран блокировки (Live Activity) при этом всегда показывают живые данные в реальном времени.",
                            "With free Sideloadly signing, iOS sandboxes Home Screen widgets without App Groups so signing stays intact. Dynamic Island & Lock Screen Live Activity always stream real-time metrics."
                        )
                    )
                    .font(ThemePalette.uiFont(12))
                    .foregroundStyle(textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(13)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg.opacity(0.82)))
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 34)
        }
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Виджеты", "Widgets"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: config) { _, newCfg in
            AuraWidgetBridge.saveConfig(newCfg)
        }
    }

    private func saveAndReload() {
        AuraWidgetBridge.saveConfig(config)
        tor.pushWidgetSnapshot(reloadTimelines: true)
        WidgetCenter.shared.reloadAllTimelines()
        Haptics.success()
        store.showToast(L10n.t("Настройки виджетов применены", "Widget settings applied"), symbol: "square.grid.2x2.fill", style: .success)
    }

    private func sectionHeader(_ text: String) -> some View {
        HStack {
            Text(text.uppercased())
                .font(ThemePalette.uiFont(11.5, weight: .semibold))
                .foregroundStyle(textSecondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private var rowDivider: some View {
        Divider().overlay(ThemePalette.hairline()).padding(.leading, 42)
    }

    private func toggleRow(_ icon: String, _ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(config.style.accentColor)
                .frame(width: 20)
            Toggle(title, isOn: isOn)
                .font(ThemePalette.uiFont(14.5))
                .foregroundStyle(textPrimary)
                .tint(accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Live Previews matching DarkOnionWidgets.swift

    private func statusColor(for snap: AuraWidgetSnapshot) -> Color {
        if snap.torConnected { return Color(red: 0.19, green: 0.82, blue: 0.45) }
        if snap.torConnecting { return Color(red: 0.98, green: 0.75, blue: 0.14) }
        return Color(red: 0.62, green: 0.68, blue: 0.76)
    }

    private func pingText(for snap: AuraWidgetSnapshot) -> String {
        snap.pingMs > 0 ? "\(snap.pingMs) мс" : (snap.torConnected ? "—" : "Off")
    }

    private func widgetSmallPreview(snap: AuraWidgetSnapshot) -> some View {
        let sc = statusColor(for: snap)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(sc.opacity(0.18))
                        .frame(width: 32, height: 32)
                    Image(systemName: snap.torConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(sc)
                }
                Spacer()
                if config.showPing {
                    Text(pingText(for: snap))
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(snap.torConnected ? sc : .white.opacity(0.65))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }
            }
            Spacer(minLength: 2)
            if config.showTorStatus {
                Text(snap.torConnected ? "Tor ON" : (snap.torConnecting ? "Запуск…" : "Aura Web"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            if config.showBlockedCount {
                HStack(spacing: 4) {
                    Image(systemName: "hand.raised.fill").font(.system(size: 9.5)).foregroundStyle(config.style.accentColor)
                    Text("\(snap.blockedCount) блок.").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                }
            }
            if config.showTransport {
                Text(snap.transportLabel)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
            }
            if config.showTabCount {
                Text("\(snap.openTabsCount) вкл.")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(config.style.backgroundGradient)
    }

    private func widgetMediumPreview(snap: AuraWidgetSnapshot) -> some View {
        let sc = statusColor(for: snap)
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(sc.opacity(0.18))
                        .frame(width: 38, height: 38)
                    Image(systemName: snap.torConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(sc)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(config.showTorStatus ? (snap.torConnected ? "Aura Web • Tor ON" : "Aura Web • Tor OFF") : "Aura Web")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if config.showTransport {
                        Text(snap.transportLabel)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.62))
                            .lineLimit(1)
                    }
                }
                Spacer()
                if config.showPing {
                    Text(pingText(for: snap))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(snap.torConnected ? sc : .white.opacity(0.65))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }
            }
            HStack(spacing: 8) {
                if config.showBlockedCount {
                    miniStat("Aura Block", "\(snap.blockedCount)")
                }
                if config.showTabCount {
                    miniStat(L10n.t("Вкладки", "Tabs"), "\(snap.openTabsCount)")
                }
                if config.showExitIP {
                    miniStat("Exit IP", snap.exitIP)
                }
            }
            if config.showSearchBar {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(config.style.accentColor)
                    Text(L10n.t("Поиск или .onion…", "Search or .onion…"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(.white.opacity(0.58))
                    Spacer()
                }
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Capsule().fill(Color.white.opacity(0.10)))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(config.style.backgroundGradient)
    }

    private func widgetLargePreview(snap: AuraWidgetSnapshot) -> some View {
        let sc = statusColor(for: snap)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(sc.opacity(0.18))
                        .frame(width: 42, height: 42)
                    Image(systemName: snap.torConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(sc)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(config.showTorStatus ? (snap.torConnected ? "Tor ON • Защищено" : "Aura Web • Tor OFF") : "Aura Web")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    if config.showTransport {
                        Text(snap.transportLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.62))
                    }
                }
                Spacer()
                if config.showPing {
                    Text(pingText(for: snap))
                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(snap.torConnected ? sc : .white.opacity(0.65))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                if config.showBlockedCount { miniStat("Aura Block", "\(snap.blockedCount)") }
                if config.showTabCount { miniStat(L10n.t("Вкладки", "Tabs"), "\(snap.openTabsCount)") }
                if config.showExitIP { miniStat("Exit IP", snap.exitIP) }
                if config.showPing { miniStat(L10n.t("Задержка", "Latency"), pingText(for: snap)) }
            }
            if config.showSearchBar {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)).foregroundStyle(config.style.accentColor)
                    Text(L10n.t("Поиск Google, Torch или .onion…", "Search Google, Torch or .onion…"))
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.60))
                    Spacer()
                }
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(Capsule().fill(Color.white.opacity(0.10)))
            }
            Spacer(minLength: 0)
            if config.showQuickActions {
                HStack(spacing: 8) {
                    previewPill("plus", L10n.t("Вкладка", "New Tab"))
                    previewPill("eyeglasses", L10n.t("Частная", "Private"))
                    previewPill("antenna.radiowaves.left.and.right", L10n.t("Мосты", "Bridges"))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(config.style.backgroundGradient)
    }

    private func miniStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
    }

    private func previewPill(_ icon: String, _ title: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold))
            Text(title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 32)
        .background(Capsule().fill(config.style.accentColor.opacity(0.26)))
    }
}
