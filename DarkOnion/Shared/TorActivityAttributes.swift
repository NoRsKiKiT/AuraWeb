import Foundation
import ActivityKit

struct TorActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var statusText: String
        var transportLabel: String
        var progress: Int
        var latencyMs: Int
        var isConnected: Bool
        var isError: Bool
        var blockedCount: Int = 0
        var openTabsCount: Int = 0
        var exitLabel: String = ""
    }

    var modeTitle: String
}
