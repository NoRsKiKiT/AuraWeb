import SwiftUI
import WidgetKit
import ActivityKit

// Dynamic Island & Lock Screen Live Activity (Home Screen widgets removed).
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
        DarkOnionLiveActivity()
    }
}
