import Foundation
import SwiftUI

enum AuraWidgetStyle: String, CaseIterable, Codable, Identifiable {
    case slate = "slate"
    case oled = "oled"
    case aurora = "aurora"
    case neon = "neon"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .slate: return "Slate"
        case .oled: return "OLED"
        case .aurora: return "Аврора"
        case .neon: return "Неон"
        }
    }

    var backgroundGradient: LinearGradient {
        switch self {
        case .slate:
            return LinearGradient(
                colors: [Color(red: 0.04, green: 0.06, blue: 0.10), Color(red: 0.07, green: 0.11, blue: 0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .oled:
            return LinearGradient(
                colors: [Color.black, Color(red: 0.03, green: 0.04, blue: 0.06)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .aurora:
            return LinearGradient(
                colors: [Color(red: 0.03, green: 0.08, blue: 0.16), Color(red: 0.05, green: 0.18, blue: 0.22), Color(red: 0.07, green: 0.06, blue: 0.18)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .neon:
            return LinearGradient(
                colors: [Color(red: 0.05, green: 0.05, blue: 0.12), Color(red: 0.06, green: 0.16, blue: 0.34)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    var accentColor: Color {
        switch self {
        case .slate: return Color(red: 0.04, green: 0.52, blue: 1.0)
        case .oled: return Color(red: 0.19, green: 0.82, blue: 0.35)
        case .aurora: return Color(red: 0.20, green: 0.83, blue: 0.72)
        case .neon: return Color(red: 0.38, green: 0.65, blue: 1.0)
        }
    }
}

struct AuraWidgetConfig: Codable, Equatable {
    var showTorStatus: Bool = true
    var showPing: Bool = true
    var showTransport: Bool = true
    var showBlockedCount: Bool = true
    var showExitIP: Bool = false
    var showTabCount: Bool = true
    var showSearchBar: Bool = true
    var showQuickActions: Bool = true
    var style: AuraWidgetStyle = .slate

    static let `default` = AuraWidgetConfig()
}

struct AuraWidgetSnapshot: Codable, Equatable {
    var torConnected: Bool = false
    var torConnecting: Bool = false
    var torStatusText: String = "Tor OFF"
    var transportLabel: String = "Ожидание"
    var pingMs: Int = 0
    var blockedCount: Int = 0
    var exitIP: String = "—"
    var openTabsCount: Int = 0
    var updatedAt: Date = Date()

    static let `default` = AuraWidgetSnapshot()
}

enum AuraWidgetBridge {
    static let appGroupID = "group.com.darkonion.browser"
    private static let configKey = "AuraWeb.WidgetConfig.v1"
    private static let snapshotKey = "AuraWeb.WidgetSnapshot.v1"

    /// Uses shared App Group container automatically if signed with a provisioning profile that includes it,
    /// and falls back cleanly to standard defaults on unsigned free-account Sideloadly builds.
    static var sharedDefaults: UserDefaults {
        if let suite = UserDefaults(suiteName: appGroupID) {
            return suite
        }
        return .standard
    }

    static var isAppGroupShared: Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) != nil
    }

    static func loadConfig() -> AuraWidgetConfig {
        let store = isAppGroupShared ? sharedDefaults : .standard
        guard let data = store.data(forKey: configKey),
              let decoded = try? JSONDecoder().decode(AuraWidgetConfig.self, from: data) else {
            return .default
        }
        return decoded
    }

    static func saveConfig(_ config: AuraWidgetConfig) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        UserDefaults.standard.set(data, forKey: configKey)
        if isAppGroupShared {
            sharedDefaults.set(data, forKey: configKey)
        }
    }

    static func loadSnapshot() -> AuraWidgetSnapshot {
        let store = isAppGroupShared ? sharedDefaults : .standard
        guard let data = store.data(forKey: snapshotKey),
              let decoded = try? JSONDecoder().decode(AuraWidgetSnapshot.self, from: data) else {
            return .default
        }
        return decoded
    }

    static func saveSnapshot(_ snapshot: AuraWidgetSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        UserDefaults.standard.set(data, forKey: snapshotKey)
        if isAppGroupShared {
            sharedDefaults.set(data, forKey: snapshotKey)
        }
    }
}
