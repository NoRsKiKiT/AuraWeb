import WidgetKit
import SwiftUI
import ActivityKit

// MARK: - Shared Widget Palette (Matches Aura Web Unified Slate-Navy Design)

private enum AuraWidgetPalette {
    static let background = LinearGradient(
        colors: [Color(red: 0.04, green: 0.06, blue: 0.10), Color(red: 0.07, green: 0.10, blue: 0.16)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let cardFill = Color.white.opacity(0.08)
    static let cardBorder = Color.white.opacity(0.12)
    static let accent = Color(red: 0.04, green: 0.52, blue: 1.0)
    static let green = Color(red: 0.19, green: 0.82, blue: 0.35)
    static let textPrimary = Color.white
    static let textSecondary = Color(red: 0.60, green: 0.65, blue: 0.72)
}

// MARK: - Timeline Entries & Provider

struct AuraWidgetEntry: TimelineEntry {
    let date: Date
}

struct AuraStaticProvider: TimelineProvider {
    func placeholder(in context: Context) -> AuraWidgetEntry { AuraWidgetEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (AuraWidgetEntry) -> Void) {
        completion(AuraWidgetEntry(date: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<AuraWidgetEntry>) -> Void) {
        let next = Calendar.current.date(byAdding: .hour, value: 6, to: .now) ?? .now
        completion(Timeline(entries: [AuraWidgetEntry(date: .now)], policy: .after(next)))
    }
}

// MARK: - Q20 #1: Quick Search Widget (Быстрый поиск + Голос)

struct QuickSearchWidgetView: View {
    var entry: AuraStaticProvider.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "globe.americas.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(AuraWidgetPalette.accent)
                Text("Aura Web")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(AuraWidgetPalette.textPrimary)
                Spacer()
                Link(destination: URL(string: "darkonion://tor-open")!) {
                    HStack(spacing: 4) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Tor")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(AuraWidgetPalette.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(AuraWidgetPalette.green.opacity(0.16)))
                }
            }

            HStack(spacing: 8) {
                Link(destination: URL(string: "darkonion://search")!) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AuraWidgetPalette.textSecondary)
                        Text("Поиск или адрес сайта…")
                            .font(.system(size: 13.5))
                            .foregroundStyle(AuraWidgetPalette.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(AuraWidgetPalette.cardFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(AuraWidgetPalette.cardBorder, lineWidth: 0.7)
                            )
                    )
                }

                Link(destination: URL(string: "darkonion://voice")!) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 39, height: 39)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(AuraWidgetPalette.accent)
                        )
                }
            }

            HStack(spacing: 8) {
                widgetChip("Tor ON/OFF", symbol: "power", url: "darkonion://tor-toggle", tint: AuraWidgetPalette.green)
                widgetChip("Новый IP", symbol: "arrow.triangle.2.circlepath", url: "darkonion://tor-new-circuit", tint: AuraWidgetPalette.accent)
                widgetChip("Защита", symbol: "checkmark.shield.fill", url: "darkonion://privacy", tint: .orange)
            }
        }
        .padding(13)
        .containerBackground(AuraWidgetPalette.background, for: .widget)
        .widgetURL(URL(string: "darkonion://search"))
    }

    private func widgetChip(_ title: String, symbol: String, url: String, tint: Color) -> some View {
        Link(destination: URL(string: url)!) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AuraWidgetPalette.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(AuraWidgetPalette.cardFill)
            )
        }
    }
}

struct QuickSearchWidget: Widget {
    let kind = "QuickSearchWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AuraStaticProvider()) { entry in
            QuickSearchWidgetView(entry: entry)
        }
        .configurationDisplayName("Быстрый поиск")
        .description("Строка поиска Aura Web, голосовой ввод и быстрые команды Tor.")
        .supportedFamilies([.systemMedium])
    }
}

// MARK: - Q20 #2: Tor Status & Controls Widget (Статус Tor и управление)

struct TorWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AuraStaticProvider.Entry

    var body: some View {
        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(AuraWidgetPalette.green.opacity(0.18))
                            .frame(width: 34, height: 34)
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AuraWidgetPalette.green)
                    }
                    Spacer()
                    Text("TOR")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundStyle(AuraWidgetPalette.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }
                Spacer(minLength: 4)
                Text("Aura Web")
                    .font(.system(size: 15.5, weight: .bold))
                    .foregroundStyle(AuraWidgetPalette.textPrimary)
                Text("Запуск / переключение")
                    .font(.system(size: 11))
                    .foregroundStyle(AuraWidgetPalette.textSecondary)
                    .lineLimit(1)
            }
            .padding(14)
            .containerBackground(AuraWidgetPalette.background, for: .widget)
            .widgetURL(URL(string: "darkonion://tor-toggle"))
        } else {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "shield.lefthalf.filled")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AuraWidgetPalette.green)
                        Text("Tor • Aura Web")
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(AuraWidgetPalette.textPrimary)
                    }
                    Text("Управление каналом и цепочками без захода в настройки.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AuraWidgetPalette.textSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 2)
                    Text("Живой пинг — в Dynamic Island")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(AuraWidgetPalette.textSecondary.opacity(0.85))
                }
                VStack(spacing: 8) {
                    Link(destination: URL(string: "darkonion://tor-toggle")!) {
                        HStack(spacing: 5) {
                            Image(systemName: "power")
                            Text("ON/OFF")
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 104, height: 34)
                        .background(Capsule().fill(AuraWidgetPalette.green))
                    }
                    Link(destination: URL(string: "darkonion://tor-new-circuit")!) {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text("Новый IP")
                        }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 104, height: 32)
                        .background(Capsule().fill(AuraWidgetPalette.accent.opacity(0.28)))
                        .overlay(Capsule().strokeBorder(AuraWidgetPalette.accent.opacity(0.55), lineWidth: 0.7))
                    }
                    Link(destination: URL(string: "darkonion://tor-open")!) {
                        Text("Управление")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(AuraWidgetPalette.textSecondary)
                    }
                }
            }
            .padding(14)
            .containerBackground(AuraWidgetPalette.background, for: .widget)
            .widgetURL(URL(string: "darkonion://tor-open"))
        }
    }
}

struct DarkOnionHomeWidget: Widget {
    let kind = "DarkOnionHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AuraStaticProvider()) { entry in
            TorWidgetView(entry: entry)
        }
        .configurationDisplayName("Статус Tor и управление")
        .description("Быстрое включение Tor, смена IP-цепочки и переход к мостам.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Q20 #4: Aura Block Shield Widget (Счётчик Aura Block)

struct AuraBlockWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AuraStaticProvider.Entry

    private let bars: [CGFloat] = [0.38, 0.62, 0.48, 0.85, 0.72, 0.94, 0.68]

    var body: some View {
        if family == .systemSmall {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(AuraWidgetPalette.accent)
                    Spacer()
                    Text("ON")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(AuraWidgetPalette.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(AuraWidgetPalette.green.opacity(0.16)))
                }
                miniBarChart(maxHeight: 28).frame(height: 28)
                Text("Aura Block")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(AuraWidgetPalette.textPrimary)
                Text("Трекеры и окна")
                    .font(.system(size: 11))
                    .foregroundStyle(AuraWidgetPalette.textSecondary)
                    .lineLimit(1)
            }
            .padding(14)
            .containerBackground(AuraWidgetPalette.background, for: .widget)
            .widgetURL(URL(string: "darkonion://privacy"))
        } else {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(AuraWidgetPalette.accent)
                        Text("Aura Block")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(AuraWidgetPalette.textPrimary)
                    }
                    Text("Блокировка рекламы, попапов, трекеров и редиректов.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(AuraWidgetPalette.textSecondary)
                        .lineLimit(2)
                    Spacer(minLength: 2)
                    Text("Нажмите, чтобы открыть отчёт")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AuraWidgetPalette.accent)
                }
                VStack(alignment: .trailing, spacing: 8) {
                    Text("ЗАЩИТА")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(AuraWidgetPalette.green)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(AuraWidgetPalette.green.opacity(0.16)))
                    miniBarChart(maxHeight: 48)
                        .frame(width: 96, height: 48)
                }
            }
            .padding(14)
            .containerBackground(AuraWidgetPalette.background, for: .widget)
            .widgetURL(URL(string: "darkonion://privacy"))
        }
    }

    private func miniBarChart(maxHeight: CGFloat) -> some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(bars.enumerated()), id: \.offset) { idx, ratio in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(AuraWidgetPalette.accent.opacity(idx == 5 ? 1.0 : 0.38))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(6, ratio * maxHeight))
            }
        }
    }
}

struct AuraBlockWidget: Widget {
    let kind = "AuraBlockWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AuraStaticProvider()) { entry in
            AuraBlockWidgetView(entry: entry)
        }
        .configurationDisplayName("Aura Block")
        .description("Быстрый переход к щиту и отчёту блокировщика рекламы и трекеров.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Q20 #6: Lock Screen Widgets (Экран блокировки)

struct AuraLockScreenWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: AuraStaticProvider.Entry

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 1) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 18, weight: .semibold))
                    Text("TOR")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                }
            }
            .containerBackground(.clear, for: .widget)
            .widgetURL(URL(string: "darkonion://tor-toggle"))

        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 20, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Aura Web")
                        .font(.system(size: 13.5, weight: .bold))
                    Text("Tor ON/OFF • Поиск")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .containerBackground(.clear, for: .widget)
            .widgetURL(URL(string: "darkonion://tor-toggle"))

        case .accessoryInline:
            Label("Aura Web • Tor", systemImage: "shield.lefthalf.filled")
                .containerBackground(.clear, for: .widget)
                .widgetURL(URL(string: "darkonion://tor-open"))

        default:
            Image(systemName: "shield.lefthalf.filled")
                .containerBackground(.clear, for: .widget)
        }
    }
}

struct AuraLockScreenWidget: Widget {
    let kind = "AuraLockScreenWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AuraStaticProvider()) { entry in
            AuraLockScreenWidgetView(entry: entry)
        }
        .configurationDisplayName("Aura Web • Экран блокировки")
        .description("Мгновенный запуск Aura Web и переключатель Tor прямо с экрана блокировки.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - Live Activity & Interactive Dynamic Island (iPhone 14 Pro – 17 Pro Max, Lock Screen on iPhone 12+)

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
                    Text("\(context.state.transportLabel) • \(context.state.isConnected ? "\(context.state.latencyMs) мс" : "\(context.state.progress)%")")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.72))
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
            .activityBackgroundTint(Color.black)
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
                            Text(context.state.transportLabel)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Link("Новая цепочка", destination: URL(string: "darkonion://tor-new-circuit")!)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.green)
                            Link("Управление", destination: URL(string: "darkonion://tor-open")!)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.leading, 8)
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
        QuickSearchWidget()
        DarkOnionHomeWidget()
        AuraBlockWidget()
        AuraLockScreenWidget()
        DarkOnionLiveActivity()
    }
}
