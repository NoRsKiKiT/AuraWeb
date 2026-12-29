import WidgetKit
import SwiftUI
import ActivityKit

// MARK: - Timeline Provider (Reads shared App Group snapshot when available)

struct AuraLiveWidgetEntry: TimelineEntry {
    let date: Date
    let config: AuraWidgetConfig
    let snapshot: AuraWidgetSnapshot
}

struct AuraLiveWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> AuraLiveWidgetEntry {
        AuraLiveWidgetEntry(
            date: .now,
            config: .default,
            snapshot: AuraWidgetSnapshot(
                torConnected: true,
                torConnecting: false,
                torStatusText: "Tor ON",
                transportLabel: "WebTunnel",
                pingMs: 142,
                blockedCount: 38,
                exitIP: "185.220.100.x",
                openTabsCount: 4
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (AuraLiveWidgetEntry) -> Void) {
        completion(makeCurrentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AuraLiveWidgetEntry>) -> Void) {
        let entry = makeCurrentEntry()
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: .now) ?? .now
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func makeCurrentEntry() -> AuraLiveWidgetEntry {
        let cfg = AuraWidgetBridge.loadConfig()
        let snap = AuraWidgetBridge.loadSnapshot()
        return AuraLiveWidgetEntry(date: .now, config: cfg, snapshot: snap)
    }
}

// MARK: - Exactly 3 Home Screen Widget Sizes: Square (Small), Medium, Large

struct AuraMultiSizeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AuraLiveWidgetEntry

    private var cfg: AuraWidgetConfig { entry.config }
    private var snap: AuraWidgetSnapshot { entry.snapshot }
    private var accent: Color { cfg.style.accentColor }
    private var green: Color { Color(red: 0.19, green: 0.82, blue: 0.45) }
    private var textSecondary: Color { Color(red: 0.62, green: 0.68, blue: 0.76) }
    private var isSharedLive: Bool { AuraWidgetBridge.isAppGroupShared }

    private var statusColor: Color {
        if snap.torConnected { return green }
        if snap.torConnecting { return Color(red: 0.98, green: 0.75, blue: 0.14) }
        return textSecondary
    }

    private var pingLabel: String {
        snap.pingMs > 0 ? "\(snap.pingMs) мс" : (isSharedLive ? "—" : "Live")
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallSquareView
            case .systemMedium:
                mediumView
            case .systemLarge:
                largeView
            default:
                mediumView
            }
        }
        .containerBackground(cfg.style.backgroundGradient, for: .widget)
    }

    // 1) Square (systemSmall)
    private var smallSquareView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(statusColor.opacity(0.18))
                        .frame(width: 32, height: 32)
                    Image(systemName: snap.torConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(statusColor)
                }
                Spacer()
                if cfg.showPing {
                    Text(pingLabel)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(snap.torConnected ? green : textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(0.09)))
                }
            }

            Spacer(minLength: 2)

            if cfg.showTorStatus {
                Text(snap.torConnected ? "Tor ON" : (snap.torConnecting ? "Запуск…" : "Aura Web"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }

            if cfg.showBlockedCount {
                HStack(spacing: 4) {
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(accent)
                    Text(isSharedLive || snap.blockedCount > 0 ? "Блок: \(snap.blockedCount)" : "Aura Block")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(textSecondary)
                        .lineLimit(1)
                }
            } else if cfg.showTransport {
                Text(snap.transportLabel)
                    .font(.system(size: 11.5))
                    .foregroundStyle(textSecondary)
                    .lineLimit(1)
            }

            if cfg.showTabCount {
                Text("Вкладок: \(snap.openTabsCount)")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(textSecondary.opacity(0.85))
            }
        }
        .padding(13)
        .widgetURL(URL(string: "darkonion://tor-open"))
    }

    // 2) Medium Rectangle (systemMedium)
    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 9, height: 9)
                    Text(cfg.showTorStatus ? snap.torStatusText : "Aura Web")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Spacer()
                if cfg.showPing {
                    metricPill(label: pingLabel, tint: snap.torConnected ? green : textSecondary)
                }
                if cfg.showTabCount {
                    metricPill(label: "\(snap.openTabsCount) вкл.", tint: accent)
                }
            }

            HStack(spacing: 8) {
                if cfg.showBlockedCount {
                    statTile(
                        title: "Aura Block",
                        value: isSharedLive || snap.blockedCount > 0 ? "\(snap.blockedCount)" : "ON",
                        symbol: "checkmark.shield.fill",
                        tint: accent
                    )
                }
                if cfg.showTransport {
                    statTile(
                        title: "Транспорт",
                        value: snap.transportLabel,
                        symbol: "antenna.radiowaves.left.and.right",
                        tint: statusColor
                    )
                }
                if cfg.showExitIP {
                    statTile(
                        title: "Выход",
                        value: snap.exitIP,
                        symbol: "globe",
                        tint: .cyan
                    )
                }
            }

            if cfg.showSearchBar || cfg.showQuickActions {
                HStack(spacing: 8) {
                    if cfg.showSearchBar {
                        Link(destination: URL(string: "darkonion://search")!) {
                            HStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(textSecondary)
                                Text("Поиск в Aura Web…")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(textSecondary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.08)))
                        }
                    }
                    if cfg.showQuickActions {
                        Link(destination: URL(string: "darkonion://tor-new-circuit")!) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 30)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent.opacity(0.85)))
                        }
                        Link(destination: URL(string: "darkonion://tor-toggle")!) {
                            Image(systemName: "power")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(snap.torConnected ? .black : .white)
                                .frame(width: 34, height: 30)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(snap.torConnected ? green : Color.white.opacity(0.14)))
                        }
                    }
                }
            }
        }
        .padding(13)
        .widgetURL(URL(string: "darkonion://tor-open"))
    }

    // 3) Large Dashboard (systemLarge)
    private var largeView: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(accent.opacity(0.22))
                            .frame(width: 40, height: 40)
                        Text("A")
                            .font(.system(size: 20, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Aura Web")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(.white)
                        Text(cfg.showTorStatus ? snap.torStatusText : "Приватный браузер")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(statusColor)
                    }
                }
                Spacer()
                Link(destination: URL(string: "darkonion://tor-toggle")!) {
                    HStack(spacing: 5) {
                        Image(systemName: "power")
                        Text(snap.torConnected ? "ON" : "OFF")
                    }
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(snap.torConnected ? .black : .white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(snap.torConnected ? green : Color.white.opacity(0.14)))
                }
            }

            // Live Metrics Grid
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                if cfg.showPing {
                    largeMetricCard(title: "Пинг Tor", value: pingLabel, symbol: "waveform.path.ecg", tint: snap.torConnected ? green : textSecondary)
                }
                if cfg.showBlockedCount {
                    largeMetricCard(title: "Aura Block", value: isSharedLive || snap.blockedCount > 0 ? "\(snap.blockedCount)" : "ON", symbol: "checkmark.shield.fill", tint: accent)
                }
                if cfg.showTransport {
                    largeMetricCard(title: "Транспорт", value: snap.transportLabel, symbol: "antenna.radiowaves.left.and.right", tint: statusColor)
                }
                if cfg.showTabCount {
                    largeMetricCard(title: "Вкладки", value: "\(snap.openTabsCount)", symbol: "square.on.square", tint: .cyan)
                }
            }

            if cfg.showExitIP {
                HStack(spacing: 8) {
                    Image(systemName: "globe")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.cyan)
                    Text("Выходной IP:")
                        .font(.system(size: 12))
                        .foregroundStyle(textSecondary)
                    Text(snap.exitIP)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.07)))
            }

            if cfg.showSearchBar {
                HStack(spacing: 8) {
                    Link(destination: URL(string: "darkonion://search")!) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(textSecondary)
                            Text("Поиск в Aura Web или .onion…")
                                .font(.system(size: 13.5))
                                .foregroundStyle(textSecondary)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
                    }
                    Link(destination: URL(string: "darkonion://voice")!) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent))
                    }
                }
            }

            Spacer(minLength: 0)

            if cfg.showQuickActions {
                HStack(spacing: 8) {
                    actionChip("Новый IP", symbol: "arrow.triangle.2.circlepath", url: "darkonion://tor-new-circuit", tint: accent)
                    actionChip("Защита", symbol: "shield.checkered", url: "darkonion://privacy", tint: green)
                    actionChip("Tor", symbol: "slider.horizontal.3", url: "darkonion://tor-open", tint: .orange)
                }
            }
        }
        .padding(15)
        .widgetURL(URL(string: "darkonion://tor-open"))
    }

    private func metricPill(label: String, tint: Color) -> some View {
        Text(label)
            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(0.16)))
    }

    private func statTile(title: String, value: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(title)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(textSecondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.07)))
    }

    private func largeMetricCard(title: String, value: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                Spacer()
            }
            Text(value)
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(textSecondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.07)))
    }

    private func actionChip(_ title: String, symbol: String, url: String, tint: Color) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.08)))
        }
    }
}

struct AuraStatusWidget: Widget {
    let kind = "DarkOnionHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AuraLiveWidgetProvider()) { entry in
            AuraMultiSizeWidgetView(entry: entry)
        }
        .configurationDisplayName("Aura Web")
        .description("3 размера (квадрат, средний, большой) — настраивается в Персонализации → Виджеты.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

// MARK: - Real-Time Live Activity & Dynamic Island (Works even on free Sideloadly!)

struct DarkOnionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TorActivityAttributes.self) { context in
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(context.state.isConnected ? Color.green.opacity(0.22) : Color.white.opacity(0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: context.state.isConnected ? "checkmark.shield.fill" : (context.state.isError ? "exclamationmark.shield.fill" : "shield.lefthalf.filled"))
                        .foregroundStyle(context.state.isConnected ? Color.green : (context.state.isError ? Color.red : Color.yellow))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.statusText)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                    Text("\(context.state.transportLabel) • \(context.state.isConnected ? "\(context.state.latencyMs) мс" : "\(context.state.progress)%") • Блок \(context.state.blockedCount)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.76))
                }
                Spacer()
                Link(destination: URL(string: "darkonion://tor-new-circuit")!) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(8)
                        .background(Circle().fill(Color.white.opacity(0.16)))
                }
            }
            .padding(14)
            .activityBackgroundTint(Color(red: 0.04, green: 0.06, blue: 0.10))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: context.state.isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                            .foregroundStyle(context.state.isConnected ? .green : .yellow)
                        Text("Aura Web")
                            .font(.system(size: 13, weight: .bold))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.isConnected ? "\(context.state.latencyMs) мс" : "\(context.state.progress)%")
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(context.state.isConnected ? .green : .yellow)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if !context.state.isConnected {
                            ProgressView(value: Double(max(5, context.state.progress)) / 100.0)
                                .tint(.green)
                        }
                        HStack {
                            Text("\(context.state.transportLabel) • Блок: \(context.state.blockedCount) • Вкл: \(context.state.openTabsCount)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Link("Новый IP", destination: URL(string: "darkonion://tor-new-circuit")!)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.green)
                        }
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .foregroundStyle(context.state.isConnected ? .green : (context.state.isError ? .red : .yellow))
            } compactTrailing: {
                Text(context.state.isConnected ? "\(context.state.latencyMs)ms" : "\(context.state.progress)%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
            } minimal: {
                Image(systemName: "shield.lefthalf.filled")
                    .foregroundStyle(context.state.isConnected ? .green : .yellow)
            }
            .widgetURL(URL(string: "darkonion://tor-open"))
        }
    }
}

@main
struct DarkOnionWidgetsBundle: WidgetBundle {
    var body: some Widget {
        AuraStatusWidget()
        DarkOnionLiveActivity()
    }
}
