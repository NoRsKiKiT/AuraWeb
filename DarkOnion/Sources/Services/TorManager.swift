import Foundation
import Combine
import Network
import CFNetwork
import Darwin
import ActivityKit
@preconcurrency import CTor
import IPtProxy

private final class TransportEventProxy: NSObject, IPtProxyOnTransportEventsProtocol {
    var onEvent: ((String) -> Void)?
    func connected(_ name: String?) { onEvent?("Транспорт \(name ?? "PT") готов") }
    func error(_ name: String?, error: (any Error)?) { onEvent?("Ошибка PT \(name ?? ""): \(error?.localizedDescription ?? "?")") }
    func stopped(_ name: String?, error: (any Error)?) { if let error { onEvent?("PT \(name ?? "") остановлен: \(error.localizedDescription)") } }
}

@MainActor
final class TorManager: ObservableObject {
    static let shared = TorManager()

    @Published private(set) var phase: TorConnectionPhase = .disconnected
    @Published private(set) var socksHost: String = "127.0.0.1"
    @Published private(set) var socksPort: UInt16 = 0
    @Published private(set) var proxyGeneration: UUID = UUID()
    @Published private(set) var circuitResetEpoch: Int = 0
    @Published private(set) var activeTransportLabel: String = "Ожидание"
    @Published private(set) var currentLatencyMs: Int = 0
    @Published private(set) var latencySamples: [Double] = [48, 52, 46, 54, 42, 45, 41]
    @Published private(set) var circuitHops: [TorCircuitHop] = []
    @Published private(set) var logs: [String] = []
    @Published private(set) var isExternalVPNActive: Bool = false
    @Published private(set) var detectedVPNInterface: String = ""
    @Published private(set) var vpnDetectionReason: String = ""
    @Published private(set) var currentNetworkKind: NetworkKind = .other
    @Published private(set) var isSpeedTesting: Bool = false
    @Published private(set) var lastSpeedTest: TorSpeedTestResult?
    @Published private(set) var connectedSince: Date?
    @Published private(set) var torExitCheckStatus: String = ""
    @Published private(set) var lastExitIP: String = ""
    @Published private(set) var isVerifyingExit: Bool = false

    private var torThread: TorThread?
    private var vpnDirectFailedForInterface: String?
    private var vpnDirectFailedAt: Date?
    private var isRestartingPT = false
    private var circuitCountryRetried = false
    private var exitCheckAutoRetried = false
    private var isSyncingTorLog = false
    private var lastBootstrapProgress = 0
    private var lastBootstrapProgressAt: Date = .distantPast
    private var torController: TorController?
    private var activeConfig: TorConfiguration?
    private var activeControlPortFile: URL?
    private var activeCookie: Data?
    private var activeTorDir: URL?
    private var isStartingEngine = false
    private var statusObserver: Any?
    private var circuitObserver: Any?
    private var ptController: IPtProxyController?
    private var ptEventProxy = TransportEventProxy()
    private var activePTNames: Set<String> = []
    private var monitor: NWPathMonitor?
    @Published private(set) var torSessionWanted: Bool = false
    private var connectTask: Task<Void, Never>?
    private var failoverWatchdog: Task<Void, Never>?
    private var torHealthWatchdog: Task<Void, Never>?
    private var vpnRecheckTask: Task<Void, Never>?
    private var networkTransitionTask: Task<Void, Never>?
    private var lastStableNetworkKey: String = ""
    private var lastStableVPNActive: Bool = false
    private var ptRestartGeneration: Int = 0
    private var attemptedBridges: [TorBridge] = []
    private var failoverAttempts = 0
    private var liveActivity: Activity<TorActivityAttributes>?
    private var lastLiveActivityPushAt: Date = .distantPast

    private let deadVPNInterfaceKey = "DarkOnion.DeadVPNDirectIface"
    private let deadVPNTimestampKey = "DarkOnion.DeadVPNDirectAt"
    private let bestAutoRouteKey = "DarkOnion.BestAutoRouteMap"
    private var ntorMismatchCount = 0
    private var isReconfiguringEngine = false
    private var preReconfigureBuiltCircuitIDs: Set<String> = []
    private var freshCircuitPollTask: Task<Void, Never>?
    private var exitPromotionTask: Task<Void, Never>?
    private var isPromotingConnection = false

    private init() {
        torSessionWanted = AppSettings.shared.autoConnectTor
        vpnDirectFailedForInterface = UserDefaults.standard.string(forKey: deadVPNInterfaceKey)
        vpnDirectFailedAt = UserDefaults.standard.object(forKey: deadVPNTimestampKey) as? Date
        ptEventProxy.onEvent = { [weak self] msg in
            Task { @MainActor in
                guard let self else { return }
                let lower = msg.lowercased()
                if self.isRestartingPT && (lower.contains("остановлен") || lower.contains("closed") || lower.contains("cancel")) {
                    return
                }
                if lower.contains("ntor auth mismatch") {
                    self.ntorMismatchCount += 1
                    self.appendLog("Мост отклонён (устаревший ключ #\(self.ntorMismatchCount)), исключаем…")
                    self.syncTorLogFile()
                    return
                }
                self.appendLog(msg)
            }
        }
        startNetworkMonitor()
        refreshVPNStatus()
        lastStableNetworkKey = currentAutoNetworkKey()
        lastStableVPNActive = isExternalVPNActive
    }

    private func currentAutoNetworkKey() -> String {
        let vpnTag = isExternalVPNActive ? "vpn:\(detectedVPNInterface)" : "novpn"
        return "\(currentNetworkKind.rawValue)|\(vpnTag)"
    }

    private func cachedBestAutoRoute() -> String? {
        let map = UserDefaults.standard.dictionary(forKey: bestAutoRouteKey) as? [String: String]
        return map?[currentAutoNetworkKey()]
    }

    private func saveBestAutoRoute(_ route: String) {
        var map = (UserDefaults.standard.dictionary(forKey: bestAutoRouteKey) as? [String: String]) ?? [:]
        map[currentAutoNetworkKey()] = route
        UserDefaults.standard.set(map, forKey: bestAutoRouteKey)
    }

    private func rememberDeadVPNDirect(interface: String) {
        guard !interface.isEmpty else { return }
        vpnDirectFailedForInterface = interface
        vpnDirectFailedAt = Date()
        UserDefaults.standard.set(interface, forKey: deadVPNInterfaceKey)
        UserDefaults.standard.set(vpnDirectFailedAt, forKey: deadVPNTimestampKey)
        if cachedBestAutoRoute() == "direct" {
            saveBestAutoRoute("bridges")
        }
    }

    private func isDeadVPNDirectRemembered(interface: String) -> Bool {
        guard !interface.isEmpty, vpnDirectFailedForInterface == interface, let at = vpnDirectFailedAt else { return false }
        return Date().timeIntervalSince(at) < 30 * 60
    }

    /// Dead loopback SOCKS5 port (RFC 863 discard port 9) used to fail closed before Tor is ready or after a crash.
    static let failClosedProxyConfiguration: ProxyConfiguration = {
        let endpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(integerLiteral: 9)
        )
        return ProxyConfiguration(socksv5Proxy: endpoint)
    }()

    var isCustomSocksNonLoopback: Bool {
        let host = AppSettings.shared.customSocksHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !host.isEmpty else { return false }
        return host != "127.0.0.1" && host != "localhost" && host != "::1" && host != "[::1]"
    }

    var activeProxyConfiguration: ProxyConfiguration? {
        let settings = AppSettings.shared
        let protectSession = settings.failClosedKillSwitch && (torSessionWanted || phase.isConnecting || phase.isConnected)
        switch settings.torMode {
        case .customSocks5:
            let host = settings.customSocksHost.trimmingCharacters(in: .whitespaces)
            guard phase.isConnected, let port = settings.parsedCustomSocksPort, !host.isEmpty else {
                return protectSession ? Self.failClosedProxyConfiguration : nil
            }
            let endpoint = NWEndpoint.hostPort(host: Self.makeNWHost(host), port: NWEndpoint.Port(integerLiteral: port))
            let cfg = ProxyConfiguration(socksv5Proxy: endpoint)
            if !settings.customSocksUsername.isEmpty || !settings.customSocksPassword.isEmpty {
                cfg.applyCredential(username: settings.customSocksUsername, password: settings.customSocksPassword)
            }
            return cfg
        case .auto, .vpnDirect, .bridges, .snowflake:
            guard phase.isConnected, socksPort > 0, socksPort != 9, let nwPort = NWEndpoint.Port(rawValue: socksPort) else {
                return protectSession ? Self.failClosedProxyConfiguration : nil
            }
            let cleanHost = socksHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let nwHost: NWEndpoint.Host = (cleanHost.isEmpty || cleanHost == "127.0.0.1" || cleanHost == "localhost")
                ? .ipv4(.loopback)
                : Self.makeNWHost(cleanHost)
            return ProxyConfiguration(socksv5Proxy: NWEndpoint.hostPort(host: nwHost, port: nwPort))
        }
    }

    var hasLiveProxy: Bool {
        let settings = AppSettings.shared
        if settings.torMode == .customSocks5 {
            return phase.isConnected && settings.parsedCustomSocksPort != nil && !settings.customSocksHost.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return phase.isConnected && socksPort > 0 && socksPort != 9
    }

    var shouldBlockClearnetRequests: Bool {
        let settings = AppSettings.shared
        guard settings.failClosedKillSwitch else { return false }
        guard torSessionWanted || phase.isConnecting || phase.isConnected else { return false }
        return !hasLiveProxy
    }

    var summaryLine: String {
        let settings = AppSettings.shared
        if settings.torMode == .customSocks5 {
            if let port = settings.parsedCustomSocksPort { return "SOCKS5 \(settings.customSocksHost):\(port)" }
            return "Не указан порт SOCKS5"
        }
        switch phase {
        case .connected: return "\(activeTransportLabel) • \(currentNetworkKind.title)"
        case .connecting(let p, _): return "Подключение \(p)%"
        case .disconnected: return isExternalVPNActive ? L10n.t("Tor OFF • VPN обнаружен", "Tor OFF • VPN detected") : "Tor OFF"
        case .error(let msg): return msg
        }
    }

    // MARK: - Network Type & VPN Detection

    private func startNetworkMonitor() {
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let kind: NetworkKind = path.usesInterfaceType(.wifi) ? .wifi : (path.usesInterfaceType(.cellular) ? .cellular : .other)
            let pathVPN: String? = path.usesInterfaceType(.other)
                ? path.availableInterfaces.first(where: {
                    $0.type == .other && Self.isVPNInterfaceName($0.name) && !Self.isSystemReservedTunnel($0.name)
                })?.name
                : nil
            Task { @MainActor in
                guard let self else { return }
                self.currentNetworkKind = kind
                self.refreshVPNStatus(pathVPNInterface: pathVPN)
                self.vpnRecheckTask?.cancel()
                self.vpnRecheckTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    guard !Task.isCancelled else { return }
                    self?.refreshVPNStatus()
                }
                self.networkTransitionTask?.cancel()
                self.networkTransitionTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    guard !Task.isCancelled, let self else { return }
                    self.refreshVPNStatus()
                    let newKey = self.currentAutoNetworkKey()
                    let newVPN = self.isExternalVPNActive
                    guard newKey != self.lastStableNetworkKey else { return }
                    let prevKey = self.lastStableNetworkKey
                    let vpnChanged = (newVPN != self.lastStableVPNActive)
                    self.lastStableNetworkKey = newKey
                    self.lastStableVPNActive = newVPN
                    guard self.torSessionWanted, self.phase.isConnected, AppSettings.shared.torMode != .customSocks5 else { return }
                    if self.torController?.isConnected != true {
                        self.handleUnexpectedTorLoss(reason: "ControlPort потерян при смене сети")
                        return
                    }
                    if vpnChanged && AppSettings.shared.torMode == .auto {
                        self.appendLog("Смена VPN (\(prevKey) → \(newKey)) — пересборка маршрута Tor")
                        self.connect(resetFailover: true)
                    } else {
                        // Keep live WKWebView & pooled connections intact while Tor stays on the same socksPort.
                        self.appendLog("Смена сети (\(prevKey) → \(newKey)) — Tor активен на :\(self.socksPort), WKWebView сохранён")
                        Task { await self.verifyTorExit(autoRotateIfDead: true) }
                    }
                }
            }
        }
        m.start(queue: DispatchQueue(label: "darkonion.netmon"))
        monitor = m
    }

    private nonisolated static func detectIPSupport() -> (hasIPv4: Bool, hasIPv6: Bool) {
        var hasV4 = false
        var hasV6 = false
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (true, false) }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name).lowercased()
            let isInternal = name.hasPrefix("awdl") || name.hasPrefix("llw") || isSystemReservedTunnel(name)
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0 && (flags & IFF_LOOPBACK) == 0
            if isUp, !isInternal, let addr = current.pointee.ifa_addr {
                let family = addr.pointee.sa_family
                if family == UInt8(AF_INET) || family == UInt8(AF_INET6) {
                    var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostBuffer).lowercased()
                        let isLoopOrLinkLocal = ip.isEmpty || ip.hasPrefix("127.") || ip.hasPrefix("169.254.") || ip.hasPrefix("0.") || ip == "::1" || ip.hasPrefix("fe80:") || ip == "::"
                        if !isLoopOrLinkLocal {
                            // Keep 192.0.0.x (464XLAT CLAT) counted as IPv4-capable so IPv4 obfs4 bridges keep working!
                            if family == UInt8(AF_INET) { hasV4 = true }
                            else { hasV6 = true }
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        if !hasV4 && !hasV6 { hasV4 = true }
        return (hasV4, hasV6)
    }

    private nonisolated static func isSystemReservedTunnel(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "utun0" || lower == "ipsec0"
    }

    private nonisolated static func isExplicitThirdPartyVPNName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("ppp")
            || lower.hasPrefix("wg")
            || lower.hasPrefix("awg")
            || lower.hasPrefix("tun")
            || lower.hasPrefix("tap")
            || lower.hasPrefix("xray")
            || lower.hasPrefix("v2ray")
            || lower.hasPrefix("sing")
            || lower.hasPrefix("zt")
    }

    private nonisolated static func isVPNInterfaceName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("utun")
            || lower.hasPrefix("ipsec")
            || isExplicitThirdPartyVPNName(lower)
    }

    private nonisolated static func isRealTunnelIPv4(_ ip: String) -> Bool {
        if ip.isEmpty { return false }
        // Exclude loopback, link-local, and RFC 7335 cellular CLAT/464XLAT (192.0.0.x)
        if ip.hasPrefix("127.") || ip.hasPrefix("169.254.") || ip.hasPrefix("192.0.0.") || ip.hasPrefix("0.") {
            return false
        }
        return true
    }

    private nonisolated static func isRealTunnelIPv6(_ ip: String) -> Bool {
        let lower = ip.lowercased()
        if lower.isEmpty || lower == "::1" || lower == "::" || lower.hasPrefix("fe80:") {
            return false
        }
        return true
    }

    private func collectActiveTunnelInterfaces() -> (all: Set<String>, ipv4: Set<String>) {
        var all: Set<String> = []
        var ipv4: Set<String> = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (all, ipv4) }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let name = String(cString: current.pointee.ifa_name)
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            if isUp, Self.isVPNInterfaceName(name), let addr = current.pointee.ifa_addr {
                let family = addr.pointee.sa_family
                if family == UInt8(AF_INET) || family == UInt8(AF_INET6) {
                    var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let ip = String(cString: hostBuffer)
                        if family == UInt8(AF_INET), Self.isRealTunnelIPv4(ip) {
                            all.insert(name)
                            ipv4.insert(name)
                        } else if family == UInt8(AF_INET6), Self.isRealTunnelIPv6(ip) {
                            all.insert(name)
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return (all, ipv4)
    }

    private nonisolated static func hasNonLoopbackProxy(in dict: [String: Any]) -> Bool {
        let isNonLoopback: (String?) -> Bool = { host in
            guard let h = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !h.isEmpty else { return false }
            return h != "127.0.0.1" && h != "localhost" && h != "::1" && h != "[::1]"
        }
        return ((dict["HTTPEnable"] as? Int) == 1 && isNonLoopback(dict["HTTPProxy"] as? String))
            || ((dict["SOCKSEnable"] as? Int) == 1 && isNonLoopback(dict["SOCKSProxy"] as? String))
    }

    func refreshVPNStatus(pathVPNInterface: String? = nil) {
        let activeTunnels = collectActiveTunnelInterfaces()
        let livePath = monitor?.currentPath
        let pathUsesOther = (livePath?.usesInterfaceType(.other) == true)
        let resolvedPathVPN: String? = pathVPNInterface ?? (pathUsesOther
            ? livePath?.availableInterfaces.first(where: {
                $0.type == .other && Self.isVPNInterfaceName($0.name) && !Self.isSystemReservedTunnel($0.name)
            })?.name
            : nil)

        var foundVPN = false
        var matchedName = ""
        var reason = "нет"

        // Layer 1: NWPath actively routes traffic over a non-system VPN tunnel interface.
        // Strictly requires usesInterfaceType(.other) so idle iOS utun/ipsec interfaces never trigger false positives.
        if let iface = resolvedPathVPN, !Self.isSystemReservedTunnel(iface), activeTunnels.all.contains(iface) {
            foundVPN = true
            matchedName = iface
            reason = "path"
        }

        // Layer 2: Cross-check CFNetworkCopySystemProxySettings()["__SCOPED__"] for Split-Tunnel VPNs
        // (WireGuard, OpenVPN, IKEv2, AmneziaWG, VLESS/Happ/Shadowrocket/v2ray, Tailscale, WARP).
        // Apple system utun1..N/ipsec1..N carry only IPv6 link-local/ULA IDS/Push/VoWiFi routes;
        // require either an explicit third-party tunnel prefix, an active IPv4 tunnel address, or scoped proxy.
        let proxyDict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]
        if !foundVPN, let scoped = proxyDict?["__SCOPED__"] as? [String: Any] {
            for key in scoped.keys.sorted() {
                let lower = key.lowercased()
                guard Self.isVPNInterfaceName(lower), !Self.isSystemReservedTunnel(lower) else { continue }
                let entryDict = scoped[key] as? [String: Any]
                let hasProxy = entryDict.map { Self.hasNonLoopbackProxy(in: $0) } ?? false
                let isRealSplitTunnel = Self.isExplicitThirdPartyVPNName(lower)
                    ? activeTunnels.all.contains(key)
                    : (activeTunnels.ipv4.contains(key) || hasProxy)
                if isRealSplitTunnel {
                    foundVPN = true
                    matchedName = key
                    reason = "scoped"
                    break
                }
            }
        }

        // Layer 3: Non-loopback system HTTP/SOCKS proxy (proxy-mode DPI/VPN apps like Shadowrocket/Happ/Karing).
        if !foundVPN, let proxyDict, Self.hasNonLoopbackProxy(in: proxyDict) {
            foundVPN = true
            matchedName = "proxy"
            reason = "proxy"
        }

        if isExternalVPNActive != foundVPN {
            isExternalVPNActive = foundVPN
        }
        if detectedVPNInterface != matchedName {
            detectedVPNInterface = matchedName
        }
        if vpnDetectionReason != reason {
            vpnDetectionReason = reason
        }
    }

    // MARK: - Connect / Failover / Disconnect

    func toggleConnection() {
        if phase.isConnected || phase.isConnecting { disconnect() } else { connect(resetFailover: true) }
    }

    private var connectAttemptID = UUID()
    private var isControllerAuthenticated = false
    private var forceBridgesFallback = false
    private var forceWebTunnelFallback = false
    private var forceObfs4Fallback = false
    @Published private(set) var isUsingSnowflake = false
    private var forceSnowflakeMode = false
    private var lastBootstrapLogKey = ""

    func connectWithSnowflake() {
        torSessionWanted = true
        failoverAttempts = 0
        forceBridgesFallback = true
        forceWebTunnelFallback = false
        forceObfs4Fallback = false
        forceSnowflakeMode = true
        lastBootstrapLogKey = ""
        connectTask?.cancel()
        failoverWatchdog?.cancel()
        torHealthWatchdog?.cancel()
        freshCircuitPollTask?.cancel()
        exitPromotionTask?.cancel()
        networkTransitionTask?.cancel()
        isPromotingConnection = false
        socksPort = 0
        circuitHops = []
        lastBootstrapProgress = 0
        let attemptID = UUID()
        connectAttemptID = attemptID
        connectTask = Task { [weak self] in await self?.startConnectionFlow(attemptID: attemptID) }
    }

    func connect(resetFailover: Bool = true) {
        torSessionWanted = true
        if resetFailover {
            failoverAttempts = 0
            forceBridgesFallback = false
            forceWebTunnelFallback = false
            forceObfs4Fallback = false
            forceSnowflakeMode = false
            lastBootstrapLogKey = ""
            BridgeStore.shared.resetFailoverMemory()
        }
        connectTask?.cancel()
        failoverWatchdog?.cancel()
        torHealthWatchdog?.cancel()
        freshCircuitPollTask?.cancel()
        exitPromotionTask?.cancel()
        networkTransitionTask?.cancel()
        isPromotingConnection = false
        socksPort = 0
        circuitHops = []
        lastBootstrapProgress = 0
        let attemptID = UUID()
        connectAttemptID = attemptID
        connectTask = Task { [weak self] in await self?.startConnectionFlow(attemptID: attemptID) }
    }

    private func startConnectionFlow(attemptID: UUID) async {
        refreshVPNStatus()
        let settings = AppSettings.shared

        if settings.torMode == .customSocks5 {
            pauseTorEngine()
            guard let port = settings.parsedCustomSocksPort else {
                phase = .error("Укажите корректный порт SOCKS5"); Haptics.error(); return
            }
            isUsingSnowflake = false
            circuitHops = []
            torExitCheckStatus = ""
            lastExitIP = ""
            socksHost = settings.customSocksHost.trimmingCharacters(in: .whitespaces)
            socksPort = port
            activeTransportLabel = "Свой SOCKS5"
            phase = .connecting(progress: 50, summary: "Проверка прокси…")
            syncLiveActivity()
            if let ping = await BridgeStore.measureTCPLatency(host: socksHost, port: port, timeout: 3.0) {
                guard connectAttemptID == attemptID, !Task.isCancelled else { return }
                recordLatency(ping); phase = .connected; connectedSince = Date(); proxyGeneration = UUID(); circuitResetEpoch += 1
                appendLog("Подключено к SOCKS5 \(socksHost):\(port) (\(ping) мс)")
                syncLiveActivity(); Haptics.success()
            } else {
                guard connectAttemptID == attemptID, !Task.isCancelled else { return }
                phase = .error("SOCKS5 недоступен"); syncLiveActivity(); Haptics.error()
            }
            return
        }

        let useBridges: Bool
        switch settings.torMode {
        case .vpnDirect:
            useBridges = forceSnowflakeMode
            if !forceSnowflakeMode {
                vpnDirectFailedForInterface = nil
                vpnDirectFailedAt = nil
                UserDefaults.standard.removeObject(forKey: deadVPNInterfaceKey)
                UserDefaults.standard.removeObject(forKey: deadVPNTimestampKey)
                if cachedBestAutoRoute() == "bridges" || cachedBestAutoRoute() == "snowflake" {
                    saveBestAutoRoute("direct")
                }
            }
        case .bridges:
            useBridges = true
            if cachedBestAutoRoute() == "snowflake" {
                saveBestAutoRoute("bridges")
            }
        case .snowflake:
            forceSnowflakeMode = true
            useBridges = true
        case .auto:
            if forceSnowflakeMode {
                useBridges = true
            } else {
                // With an active system VPN (Wi-Fi or LTE), try Direct first unless this VPN interface
                // recently dropped raw Tor handshakes (30 min memory) or failover already pivoted to bridges.
                let vpnFailed = isExternalVPNActive && isDeadVPNDirectRemembered(interface: detectedVPNInterface)
                useBridges = !isExternalVPNActive || forceBridgesFallback || vpnFailed
            }
        case .customSocks5:
            useBridges = forceSnowflakeMode
        }

        ntorMismatchCount = 0
        lastBootstrapProgress = 0
        lastBootstrapProgressAt = Date()
        isUsingSnowflake = forceSnowflakeMode

        if !forceSnowflakeMode && !forceWebTunnelFallback && settings.torMode == .auto && useBridges {
            phase = .connecting(progress: 4, summary: "Подбор быстрых мостов…")
            syncLiveActivity()
            let best = await BridgeStore.shared.quickSelectReachableBridges(limit: 18, pick: 6)
            guard connectAttemptID == attemptID, !Task.isCancelled else { return }
            if !best.isEmpty {
                let tag = AppSettings.shared.failClosedKillSwitch ? "кэш, без clearnet-пинга" : "по задержке"
                appendLog("Авто-подбор (\(tag)): найдено \(best.count) мостов (лучший \(best.first?.latencyMs ?? 0) мс)")
            }
        }

        phase = .connecting(progress: 7, summary: forceSnowflakeMode ? "Запуск Snowflake…" : (useBridges ? "Запуск транспортов…" : "Запуск Tor…"))
        syncLiveActivity()
        Haptics.light()

        let fm = FileManager.default
        guard let supportDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            phase = .error("Недоступна папка данных Tor")
            syncLiveActivity(); Haptics.error(); return
        }
        let torDir = activeTorDir ?? supportDir.appendingPathComponent("DarkOnionTor", isDirectory: true)
        let authDir = supportDir.appendingPathComponent("DarkOnionTorAuth", isDirectory: true)
        let ptDir = supportDir.appendingPathComponent("DarkOnionPT", isDirectory: true)
        FileProtectionHelper.hardenDirectory(torDir, protection: .completeUntilFirstUserAuthentication)
        FileProtectionHelper.hardenDirectory(authDir, protection: .completeUntilFirstUserAuthentication)
        FileProtectionHelper.hardenDirectory(ptDir, protection: .completeUntilFirstUserAuthentication)
        activeTorDir = torDir

        // Tor.framework enforces a single TORThread per process via NSAssert(_thread == nil).
        // Never create a second TorThread — reconfigure the live Tor engine via ControlPort SETCONF instead.
        if TorThread.active != nil || torThread != nil {
            await reconfigureRunningTor(attemptID: attemptID, useBridges: useBridges, settings: settings, torDir: torDir, ptDir: ptDir)
            return
        }

        // Clean stale lock / controlport / cookie / log files from prior app launches before first boot
        let controlPortURL = torDir.appendingPathComponent("controlport")
        let cookieURL = torDir.appendingPathComponent("control_auth_cookie")
        let logFileURL = torDir.appendingPathComponent("tor.log")
        let lockURL = torDir.appendingPathComponent("lock")
        try? fm.removeItem(at: lockURL)
        try? fm.removeItem(at: controlPortURL)
        try? fm.removeItem(at: cookieURL)
        try? fm.removeItem(at: logFileURL)
        fm.createFile(atPath: logFileURL.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])

        let ipSupport = Self.detectIPSupport()
        let config = TorConfiguration()
        config.ignoreMissingTorrc = true
        // Cache consensus & microdescriptors on disk so reconnects take seconds instead of re-downloading 3.5 MB
        config.avoidDiskWrites = false
        config.clientOnly = true
        config.cookieAuthentication = true
        config.autoControlPort = true
        config.dataDirectory = torDir
        config.clientAuthDirectory = authDir
        config.logfile = logFileURL
        config.geoipFile = Bundle.main.url(forResource: "geoip", withExtension: nil)
        config.geoip6File = Bundle.main.url(forResource: "geoip6", withExtension: nil)

        let options = config.options ?? NSMutableDictionary()
        options.setObject("127.0.0.1:auto IsolateDestAddr IsolateDestPort IsolateClientProtocol", forKey: "SocksPort" as NSString)
        options.setObject("0", forKey: "DNSPort" as NSString)
        options.setObject("10.192.0.0/10", forKey: "VirtualAddrNetworkIPv4" as NSString)
        options.setObject("1", forKey: "AutomapHostsOnResolve" as NSString)
        options.setObject("1", forKey: "LogMessageDomains" as NSString)
        options.setObject("1", forKey: "SafeLogging" as NSString)
        options.setObject(ipSupport.hasIPv4 ? "1" : "0", forKey: "ClientUseIPv4" as NSString)
        options.setObject(ipSupport.hasIPv6 ? "1" : "0", forKey: "ClientUseIPv6" as NSString)
        options.setObject((!ipSupport.hasIPv4 && ipSupport.hasIPv6) ? "1" : "0", forKey: "ClientPreferIPv6ORPort" as NSString)
        options.setObject("1", forKey: "UseEntryGuards" as NSString)
        options.setObject("3", forKey: "NumEntryGuards" as NSString)
        // Adaptive circuit timeouts for bridges and .onion v3 (Tor 0.4.9.18 compatible; no deprecated options)
        options.setObject("1", forKey: "LearnCircuitBuildTimeout" as NSString)
        options.setObject("30", forKey: "CircuitBuildTimeout" as NSString)
        options.setObject("45", forKey: "CircuitStreamTimeout" as NSString)
        options.setObject("64", forKey: "MaxClientCircuitsPending" as NSString)
        options.setObject("1", forKey: "EnforceDistinctSubnets" as NSString)
        options.setObject("25", forKey: "KeepalivePeriod" as NSString)
        options.setObject("90", forKey: "SocksTimeout" as NSString)
        options.setObject("auto", forKey: "ConnectionPadding" as NSString)
        options.setObject("900", forKey: "MaxCircuitDirtiness" as NSString)

        let exitCC = settings.exitCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if exitCC.count == 2 {
            options.setObject("{\(exitCC)}", forKey: "ExitNodes" as NSString)
            options.setObject("0", forKey: "StrictNodes" as NSString)
        }
        let excluded = Self.formattedExcludedCountries(from: settings.excludeCountries)
        if !excluded.isEmpty {
            options.setObject(excluded, forKey: "ExcludeExitNodes" as NSString)
        }

        var transportPlan = prepareTransportPlan(useBridges: useBridges, snowflakeOnly: forceSnowflakeMode, ptDir: ptDir)
        if useBridges && !forceSnowflakeMode && transportPlan.bridgeLines.isEmpty {
            appendLog("Транспорт мостов недоступен → переход на Snowflake")
            forceSnowflakeMode = true
            isUsingSnowflake = true
            transportPlan = prepareTransportPlan(useBridges: true, snowflakeOnly: true, ptDir: ptDir)
        }
        var extraArgs: [String] = []
        if !transportPlan.bridgeLines.isEmpty {
            options.setObject("1", forKey: "UseBridges" as NSString)
            for plugin in transportPlan.pluginLines {
                extraArgs.append(contentsOf: ["--ClientTransportPlugin", plugin])
            }
            for line in transportPlan.bridgeLines {
                extraArgs.append(contentsOf: ["--Bridge", line])
            }
        }

        config.options = options
        if !extraArgs.isEmpty {
            let currentArgs = config.arguments ?? NSMutableArray()
            currentArgs.addObjects(from: extraArgs)
            config.arguments = currentArgs
        }

        activeConfig = config
        activeControlPortFile = config.controlPortFile ?? controlPortURL
        activeTransportLabel = transportPlan.label
        phase = .connecting(progress: 12, summary: "Запуск ядра Tor…")
        syncLiveActivity()
        appendLog("Запуск Tor (\(transportPlan.label), IPv4:\(ipSupport.hasIPv4 ? 1 : 0) IPv6:\(ipSupport.hasIPv6 ? 1 : 0), мостов: \(transportPlan.bridgeLines.count))")

        let thread = TorThread(configuration: config)
        torThread = thread
        thread.start()

        guard let targetControlFile = activeControlPortFile else {
            phase = .error("Tor не создал путь control-порта"); syncLiveActivity(); Haptics.error(); return
        }
        guard let readyCookie = await waitForControlFiles(controlPortFile: targetControlFile, cookieURL: cookieURL, attemptID: attemptID, timeoutSeconds: 25.0) else {
            guard connectAttemptID == attemptID, !Task.isCancelled else { return }
            syncTorLogFile()
            let detail = await readLastTorLogIssue() ?? "Tor не успел открыть control-порт"
            phase = .error(detail)
            appendLog("Таймаут controlport / cookie: \(detail)")
            syncLiveActivity(); Haptics.error(); return
        }
        activeCookie = readyCookie
        guard connectAttemptID == attemptID, !Task.isCancelled else { return }
        attachController(controlPortFile: targetControlFile, cookie: readyCookie, chosenLabel: transportPlan.label, attemptID: attemptID, reconfigurePlan: nil)
        scheduleFailoverWatchdogIfNeeded(useBridges: useBridges, settings: settings, attemptID: attemptID)
    }

    private func reconfigureRunningTor(
        attemptID: UUID,
        useBridges: Bool,
        settings: AppSettings,
        torDir: URL,
        ptDir: URL
    ) async {
        removeObservers()
        let controlFile = activeControlPortFile ?? torDir.appendingPathComponent("controlport")
        let cookieURL = torDir.appendingPathComponent("control_auth_cookie")

        var readyCookieCandidate: Data? = activeCookie.flatMap { $0.count >= 32 ? $0 : nil }
        if readyCookieCandidate == nil {
            readyCookieCandidate = await waitForControlFiles(controlPortFile: controlFile, cookieURL: cookieURL, attemptID: attemptID, timeoutSeconds: 25.0)
        }
        guard let readyCookie = readyCookieCandidate else {
            guard connectAttemptID == attemptID, !Task.isCancelled else { return }
            syncTorLogFile()
            let detail = await readLastTorLogIssue() ?? "Не найден control-порт Tor"
            phase = .error(detail)
            appendLog("Повторный запуск: \(detail)")
            syncLiveActivity(); Haptics.error(); return
        }
        activeCookie = readyCookie
        activeControlPortFile = controlFile

        let ipSupport = Self.detectIPSupport()
        let exitCC = settings.exitCountryCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let excluded = Self.formattedExcludedCountries(from: settings.excludeCountries)
        let wantSnowflake = forceSnowflakeMode

        isReconfiguringEngine = true
        isPromotingConnection = false
        freshCircuitPollTask?.cancel()
        exitPromotionTask?.cancel()
        socksPort = 0
        circuitHops = []
        lastBootstrapProgress = 0
        preReconfigureBuiltCircuitIDs = await snapshotBuiltCircuitIDs()
        guard connectAttemptID == attemptID, !Task.isCancelled else { return }
        phase = .connecting(progress: 18, summary: wantSnowflake ? "Переключение на Snowflake…" : "Переподключение Tor…")
        syncLiveActivity()

        let plan: ReconfigurePlan = ReconfigurePlan(
            useBridges: useBridges,
            snowflakeOnly: wantSnowflake,
            ptDir: ptDir,
            ipSupport: ipSupport,
            exitCC: exitCC,
            excluded: excluded
        )

        scheduleFailoverWatchdogIfNeeded(useBridges: useBridges, settings: settings, attemptID: attemptID)
        attachController(
            controlPortFile: controlFile,
            cookie: readyCookie,
            chosenLabel: wantSnowflake ? "Snowflake" : (useBridges ? "Мосты" : (isExternalVPNActive ? "VPN + Tor" : "Прямой Tor")),
            attemptID: attemptID,
            reconfigurePlan: plan
        )
    }

    private struct ReconfigurePlan {
        let useBridges: Bool
        let snowflakeOnly: Bool
        let ptDir: URL
        let ipSupport: (hasIPv4: Bool, hasIPv6: Bool)
        let exitCC: String
        let excluded: String
    }

    private struct TransportPlan {
        var pluginLines: [String]
        var bridgeLines: [String]
        var label: String
    }

    private func prepareTransportPlan(useBridges: Bool, snowflakeOnly: Bool, ptDir: URL) -> TransportPlan {
        attemptedBridges = []
        var pluginLines: [String] = []
        var bridgeLines: [String] = []
        var chosenLabel = isExternalVPNActive ? "VPN + Tor" : "Прямой Tor"

        if snowflakeOnly {
            stopPTTransports(keeping: [IPtProxySnowflake])
            let pt = ensurePTController(stateDir: ptDir.path)
            if let pt {
                pt.snowflakeIceServers = "stun:stun.l.google.com:19302,stun:stun.antisip.com:3478,stun:stun.voys.nl:3478,stun:stun.bluesip.net:3478"
                pt.snowflakeBrokerUrl = "https://1098762253.rsc.cdn77.org/"
                pt.snowflakeFrontDomains = "docs.plesk.com,www.phpmyadmin.net"
                pt.snowflakeMaxPeers = 2
                if startPT(pt, method: IPtProxySnowflake) {
                    let p = pt.port(IPtProxySnowflake)
                    if p > 0 {
                        pluginLines.append("snowflake socks5 127.0.0.1:\(p)")
                        bridgeLines.append("snowflake 192.0.2.3:80 2B280B23E1107BB62ABFC40DDCC8824814F80A72 fingerprint=2B280B23E1107BB62ABFC40DDCC8824814F80A72 url=https://1098762253.rsc.cdn77.org/ fronts=docs.plesk.com,www.phpmyadmin.net ice=stun:stun.l.google.com:19302,stun:stun.antisip.com:3478,stun:stun.voys.nl:3478 utls-imitate=hellorandomizedalpn")
                        bridgeLines.append("snowflake 192.0.2.4:80 8838024498816A039FCBBAB14E6F40A0843051FA fingerprint=8838024498816A039FCBBAB14E6F40A0843051FA url=https://1098762253.rsc.cdn77.org/ fronts=docs.plesk.com,www.phpmyadmin.net ice=stun:stun.l.google.com:19302,stun:stun.antisip.com:3478,stun:stun.voys.nl:3478 utls-imitate=hellorandomizedalpn")
                        chosenLabel = "Snowflake"
                    }
                }
            }
            return TransportPlan(pluginLines: pluginLines, bridgeLines: bridgeLines, label: chosenLabel)
        }

        if useBridges {
            let store = BridgeStore.shared
            let failedIDs = Set(attemptedBridges.map(\.id))
            let forceWT = forceWebTunnelFallback
            let forceO4 = forceObfs4Fallback
            let lteNoVPN = (currentNetworkKind == .cellular && !isExternalVPNActive)
            // Routing policy:
            //  - Active system VPN (Wi-Fi/LTE): Direct (15s) -> obfs4 (4-6) -> WebTunnel (4-6) -> Snowflake
            //  - LTE without VPN: WebTunnel (4-6, 14s) -> Snowflake (18s) -> obfs4 (4-6, 16s)
            //  - Wi-Fi without VPN: WebTunnel + proven obfs4 (4-6, 14s) -> WebTunnel only (4-6) -> Snowflake
            let capped: [TorBridge]
            if forceO4 || (isExternalVPNActive && !forceWT) {
                let o4Pool = store.bridges(ofTransport: .obfs4, for: currentNetworkKind, limit: 6, excluding: failedIDs)
                capped = o4Pool.isEmpty ? Array(store.selectedBridges(for: currentNetworkKind).prefix(6)) : o4Pool
            } else if forceWT || lteNoVPN {
                let wtPool = store.bridges(ofTransport: .webtunnel, for: currentNetworkKind, limit: 6, excluding: failedIDs)
                capped = wtPool.isEmpty ? Array(store.selectedBridges(for: currentNetworkKind).prefix(6)) : wtPool
            } else {
                // Wi-Fi without VPN: balanced WebTunnel + proven obfs4 mix (4-6 bridges)
                let wtPool = store.bridges(ofTransport: .webtunnel, for: currentNetworkKind, limit: 3, excluding: failedIDs)
                let o4Pool = store.bridges(ofTransport: .obfs4, for: currentNetworkKind, limit: 3, excluding: failedIDs)
                var mixed = BridgeStore.deduplicatedByFingerprint(wtPool + o4Pool)
                if mixed.count < 6 {
                    let used = Set(mixed.map(\.id))
                    let extraWT = store.bridges(ofTransport: .webtunnel, for: currentNetworkKind, limit: 6, excluding: used.union(failedIDs))
                    mixed = BridgeStore.deduplicatedByFingerprint(mixed + extraWT)
                }
                if mixed.count < 4 {
                    let used = Set(mixed.map(\.id))
                    let fallback = store.selectedBridges(for: currentNetworkKind).filter { !used.contains($0.id) }
                    mixed = BridgeStore.deduplicatedByFingerprint(mixed + fallback)
                }
                capped = Array(mixed.prefix(6))
            }
            attemptedBridges = capped
            if !capped.isEmpty {
                let needed = Set(capped.map(\.transport))
                var keepMethods: Set<String> = []
                if needed.contains(.obfs4) { keepMethods.insert(IPtProxyObfs4) }
                if needed.contains(.webtunnel) { keepMethods.insert(IPtProxyWebtunnel) }
                if needed.contains(.snowflake) { keepMethods.insert(IPtProxySnowflake) }
                stopPTTransports(keeping: keepMethods)

                let pt = ensurePTController(stateDir: ptDir.path)
                var startedTransports: Set<BridgeTransport> = []
                if let pt {
                    if needed.contains(.obfs4), startPT(pt, method: IPtProxyObfs4) {
                        let p = pt.port(IPtProxyObfs4)
                        if p > 0 { pluginLines.append("obfs4 socks5 127.0.0.1:\(p)"); startedTransports.insert(.obfs4) }
                    }
                    if needed.contains(.webtunnel), startPT(pt, method: IPtProxyWebtunnel) {
                        let p = pt.port(IPtProxyWebtunnel)
                        if p > 0 { pluginLines.append("webtunnel socks5 127.0.0.1:\(p)"); startedTransports.insert(.webtunnel) }
                    }
                    if needed.contains(.snowflake) {
                        pt.snowflakeIceServers = "stun:stun.l.google.com:19302,stun:stun.antisip.com:3478,stun:stun.voys.nl:3478"
                        pt.snowflakeBrokerUrl = "https://1098762253.rsc.cdn77.org/"
                        pt.snowflakeFrontDomains = "docs.plesk.com,www.phpmyadmin.net"
                        pt.snowflakeMaxPeers = 2
                        if startPT(pt, method: IPtProxySnowflake) {
                            let p = pt.port(IPtProxySnowflake)
                            if p > 0 { pluginLines.append("snowflake socks5 127.0.0.1:\(p)"); startedTransports.insert(.snowflake) }
                        }
                    }
                }
                let usable = capped.filter { $0.transport == .vanilla || startedTransports.contains($0.transport) }
                if !usable.isEmpty {
                    for b in usable {
                        let line = b.rawLine
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: "^[Bb]ridge\\s+", with: "", options: .regularExpression)
                        bridgeLines.append(line)
                    }
                    if let firstUsable = usable.first {
                        let wtOnly = usable.allSatisfy { $0.transport == .webtunnel }
                        let o4Only = usable.allSatisfy { $0.transport == .obfs4 }
                        chosenLabel = usable.count > 1
                            ? (wtOnly ? "WebTunnel (\(usable.count))" : (o4Only ? "obfs4 (\(usable.count))" : "Мосты (\(usable.count))"))
                            : "Мост \(firstUsable.transport.title)"
                        if let ping = firstUsable.latencyMs { recordLatency(ping) }
                    }
                }
            }
        } else {
            stopPTTransports(keeping: [])
        }
        return TransportPlan(pluginLines: pluginLines, bridgeLines: bridgeLines, label: chosenLabel)
    }

    private func scheduleFailoverWatchdogIfNeeded(useBridges: Bool, settings: AppSettings, attemptID: UUID) {
        failoverWatchdog?.cancel()
        let lteNoVPN = (currentNetworkKind == .cellular && !isExternalVPNActive)
        // On LTE without VPN, Snowflake can fall back once to obfs4 if stalled; everywhere else Snowflake is final.
        if forceSnowflakeMode && !(lteNoVPN && settings.autoFailoverBridges && !forceObfs4Fallback && failoverAttempts < 2 && (settings.torMode == .auto || settings.torMode == .bridges)) {
            return
        }
        if !useBridges && settings.torMode == .auto {
            // Active system VPN: give Direct Tor a full 15s before pivoting to obfs4 -> WebTunnel -> Snowflake.
            failoverWatchdog = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.torSessionWanted, self.connectAttemptID == attemptID, !self.phase.isConnected, !self.isPromotingConnection else { return }
                    if case .connecting(let p, _) = self.phase, p >= 35 { return }
                    self.syncTorLogFile()
                    self.rememberDeadVPNDirect(interface: self.detectedVPNInterface)
                    self.forceBridgesFallback = true
                    self.forceObfs4Fallback = true
                    self.forceWebTunnelFallback = false
                    self.forceSnowflakeMode = false
                    self.failoverAttempts = 0
                    self.phase = .connecting(progress: 14, summary: "Переключаемся на obfs4…")
                    self.syncLiveActivity()
                    self.appendLog("VPN режет прямой Tor (15с) → переключение на obfs4 (4–6 мостов)…")
                    self.connect(resetFailover: false)
                }
            }
            return
        }
        guard useBridges && settings.autoFailoverBridges else { return }
        let waitSeconds: Int
        if lteNoVPN {
            waitSeconds = forceSnowflakeMode ? 18 : (failoverAttempts == 0 ? 14 : 16)
        } else {
            waitSeconds = 14
        }
        failoverWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(waitSeconds) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.torSessionWanted, self.connectAttemptID == attemptID, !self.phase.isConnected, !self.isPromotingConnection else { return }
                // If bootstrap is actively progressing past 35%/65% recently, let it finish!
                let stalledSeconds = Date().timeIntervalSince(self.lastBootstrapProgressAt)
                if case .connecting(let p, _) = self.phase, (p >= 65 && stalledSeconds < 12) || (p >= 35 && stalledSeconds < 8) {
                    self.scheduleFailoverWatchdogIfNeeded(useBridges: true, settings: settings, attemptID: attemptID)
                    return
                }
                self.syncTorLogFile()
                guard settings.torMode == .auto || settings.torMode == .bridges else { return }

                if lteNoVPN {
                    // Strict LTE order without VPN: WebTunnel (14s) -> Snowflake (18s) -> obfs4 (16s)
                    if self.failoverAttempts == 0 && !self.forceSnowflakeMode && !self.forceObfs4Fallback {
                        self.failoverAttempts = 1
                        self.forceWebTunnelFallback = false
                        self.forceObfs4Fallback = false
                        self.forceSnowflakeMode = true
                        self.forceBridgesFallback = true
                        self.phase = .connecting(progress: 16, summary: "Переключаемся на Snowflake…")
                        self.syncLiveActivity()
                        self.appendLog("LTE: WebTunnel не ответил за \(waitSeconds)с → переключение на Snowflake")
                        self.connect(resetFailover: false)
                        return
                    }
                    if self.failoverAttempts == 1 && self.forceSnowflakeMode {
                        let nextO4 = BridgeStore.shared.bridges(ofTransport: .obfs4, for: self.currentNetworkKind, limit: 6)
                        if !nextO4.isEmpty {
                            self.failoverAttempts = 2
                            self.forceSnowflakeMode = false
                            self.forceWebTunnelFallback = false
                            self.forceObfs4Fallback = true
                            self.forceBridgesFallback = true
                            self.phase = .connecting(progress: 18, summary: "Пробуем obfs4…")
                            self.syncLiveActivity()
                            self.appendLog("LTE: Snowflake не ответил за \(waitSeconds)с → резерв obfs4 (4–6 мостов)")
                            self.connect(resetFailover: false)
                        }
                        return
                    }
                    return
                }

                // Active VPN (Wi-Fi/LTE): Direct (15s) -> obfs4 (14s) -> WebTunnel (14s) -> Snowflake.
                // Wi-Fi without VPN: WebTunnel + proven obfs4 (14s) -> WebTunnel only (14s) -> Snowflake.
                if self.failoverAttempts == 0 && !self.forceWebTunnelFallback {
                    self.failoverAttempts = 1
                    self.forceWebTunnelFallback = true
                    self.forceObfs4Fallback = false
                    let nextWT = BridgeStore.shared.bridges(ofTransport: .webtunnel, for: self.currentNetworkKind, limit: 6)
                    if !nextWT.isEmpty {
                        self.phase = .connecting(progress: 16, summary: "Пробуем WebTunnel…")
                        self.syncLiveActivity()
                        self.appendLog("obfs4 не ответил за \(waitSeconds)с → переключение на WebTunnel (\(nextWT.count) мостов)")
                        self.connect(resetFailover: false)
                        return
                    }
                }
                if self.failoverAttempts < 2 && !self.forceSnowflakeMode {
                    self.failoverAttempts = 2
                    self.forceWebTunnelFallback = false
                    self.forceObfs4Fallback = false
                    self.phase = .connecting(progress: 18, summary: "Переключаемся на Snowflake…")
                    self.syncLiveActivity()
                    self.appendLog("WebTunnel не ответил за \(waitSeconds)с → авто-переключение на Snowflake")
                    self.forceSnowflakeMode = true
                    self.forceBridgesFallback = true
                    self.connect(resetFailover: false)
                }
            }
        }
    }

    private func waitForControlFiles(controlPortFile: URL, cookieURL: URL, attemptID: UUID, timeoutSeconds: Double) async -> Data? {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var ticks = 0
        while Date() < deadline {
            if connectAttemptID != attemptID || Task.isCancelled { return nil }
            ticks += 1
            if ticks % 6 == 0 { syncTorLogFile() }
            let cookie = await Task.detached(priority: .utility) { () -> Data? in
                guard let text = try? String(contentsOf: controlPortFile, encoding: .utf8),
                      text.contains("PORT="),
                      let addrPart = text.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let portStr = addrPart.components(separatedBy: ":").last,
                      let portVal = UInt16(portStr), portVal > 0,
                      let cookieData = try? Data(contentsOf: cookieURL), cookieData.count >= 32 else {
                    return nil
                }
                return cookieData
            }.value
            if let cookie { return cookie }
            try? await Task.sleep(nanoseconds: 220_000_000)
        }
        return nil
    }

    private var lastSyncedTorLogLines: Set<String> = []

    func syncTorLogFile() {
        guard !isSyncingTorLog, let dir = activeTorDir else { return }
        isSyncingTorLog = true
        let logURL = dir.appendingPathComponent("tor.log")
        let capturedAttemptID = connectAttemptID
        let hadNtorMismatch = (ntorMismatchCount > 0)
        Task.detached(priority: .utility) { [weak self] in
            let tailLines = Self.readLogTail(url: logURL, maxBytes: 16384, maxLines: 28)
            await MainActor.run {
                guard let self else { return }
                self.isSyncingTorLog = false
                guard self.connectAttemptID == capturedAttemptID else { return }
                var sawTLSStorm = false
                var badBridgeNeedles: [String] = []
                for line in tailLines where !self.lastSyncedTorLogLines.contains(line) {
                    if self.lastSyncedTorLogLines.count > 360 {
                        self.lastSyncedTorLogLines = Set(tailLines)
                    }
                    self.lastSyncedTorLogLines.insert(line)
                    self.appendLog(line)
                    let lower = line.lowercased()
                    let hasTLSFailure = lower.contains("tls_error") || lower.contains("ssl state error in handshake")
                    if hasTLSFailure && Self.hasHighFailureCount(in: lower, minCount: 3) {
                        sawTLSStorm = true
                    }
                    let isNtorFailureLine = lower.contains("ntor") || lower.contains("auth mismatch") || lower.contains("key_mismatch")
                    if hadNtorMismatch && isNtorFailureLine && !lower.contains("new bridge descriptor") && !lower.contains("(fresh)") {
                        for tok in line.split(separator: " ") {
                            let s = String(tok).trimmingCharacters(in: CharacterSet(charactersIn: "(),;[]\"'"))
                            if s.contains(":") && s.first?.isNumber == true {
                                badBridgeNeedles.append(s)
                            } else if s.count == 40 && s.allSatisfy({ $0.isHexDigit }) {
                                badBridgeNeedles.append(s)
                            }
                        }
                    }
                }
                if !badBridgeNeedles.isEmpty && self.lastBootstrapProgress < 50 {
                    let pruned = BridgeStore.shared.markBridgesOffline(matchingAddresses: badBridgeNeedles)
                    if pruned > 0 {
                        self.appendLog("Авто-очистка: исключено \(pruned) устаревших мостов (подтянута замена)")
                    }
                }
                if sawTLSStorm,
                   self.torSessionWanted,
                   AppSettings.shared.torMode == .auto,
                   !self.forceBridgesFallback,
                   !self.forceSnowflakeMode,
                   !self.phase.isConnected,
                   !self.isPromotingConnection,
                   case .connecting(let p, _) = self.phase,
                   p < 25 {
                    self.rememberDeadVPNDirect(interface: self.detectedVPNInterface)
                    self.forceBridgesFallback = true
                    if self.isExternalVPNActive {
                        self.forceObfs4Fallback = true
                        self.forceWebTunnelFallback = false
                    }
                    self.phase = .connecting(progress: 14, summary: self.isExternalVPNActive ? "Прямой канал закрыт — включаем obfs4…" : "Прямой канал закрыт — включаем мосты…")
                    self.syncLiveActivity()
                    self.appendLog("Обнаружен блок TLS (DPI/VPN) → переход на \(self.isExternalVPNActive ? "obfs4" : "мосты")…")
                    self.connect(resetFailover: false)
                }
            }
        }
    }

    private nonisolated static func hasHighFailureCount(in lowerLine: String, minCount: Int) -> Bool {
        guard let range = lowerLine.range(of: "count ") else { return false }
        let suffix = lowerLine[range.upperBound...]
        let digits = suffix.prefix(while: { $0.isNumber })
        if let value = Int(digits) { return value >= minCount }
        return false
    }

    private nonisolated static func readLogTail(url: URL, maxBytes: Int, maxLines: Int) -> [String] {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        let offset = fileSize > UInt64(maxBytes) ? fileSize - UInt64(maxBytes) : 0
        try? fh.seek(toOffset: offset)
        guard let data = try? fh.readToEnd(),
              let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return [] }
        let lines = content.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return Array(lines.suffix(maxLines))
    }

    private func readLastTorLogIssue() async -> String? {
        guard let dir = activeTorDir else { return nil }
        let logURL = dir.appendingPathComponent("tor.log")
        return await Task.detached(priority: .utility) { () -> String? in
            let lines = Self.readLogTail(url: logURL, maxBytes: 16384, maxLines: 40)
            let bad = lines.last(where: { $0.contains("[err]") || $0.contains("[warn]") }) ?? lines.last
            return bad.map { String($0.suffix(160)) }
        }.value
    }

    private func attachController(
        controlPortFile: URL,
        cookie: Data,
        chosenLabel: String,
        attemptID: UUID,
        reconfigurePlan: ReconfigurePlan?
    ) {
        let controller: TorController
        if let existing = torController, existing.isConnected {
            controller = existing
        } else {
            let fresh = TorController(controlPortFile: controlPortFile)
            torController = fresh
            isControllerAuthenticated = false
            controller = fresh
        }

        // TorController.init(controlPortFile:) already calls [self connect:nil] internally!
        // Calling connect() again when isConnected == true returns (NO, nil) and raises a bogus CocoaError.
        if !controller.isConnected {
            do {
                try controller.connect()
            } catch {
                phase = .error(error.localizedDescription)
                appendLog("Ошибка подключения к control-порту: \(error.localizedDescription)")
                syncLiveActivity(); Haptics.error(); return
            }
        }

        let afterAuth: () -> Void = { [weak self] in
            guard let self, self.connectAttemptID == attemptID else { return }
            if let plan = reconfigurePlan {
                Task { @MainActor in
                    self.removeObservers()
                    // 1) Pause Tor network and explicitly disable UseBridges BEFORE resetting Bridge/PT lines.
                    // Otherwise CTor rejects RESETCONF Bridge with 513 ("If you set UseBridges, you must specify at least one bridge")
                    // and iCepa/Tor.framework's resetConfForKey drops 513 replies without invoking completion (deadlock!).
                    _ = await self.setConfs(controller: controller, configs: [
                        ["key": "DisableNetwork", "value": "1"],
                        ["key": "UseBridges", "value": "0"]
                    ])
                    guard self.connectAttemptID == attemptID else { return }

                    var resets: [String] = ["Bridge", "ClientTransportPlugin"]
                    if plan.exitCC.count != 2 { resets.append(contentsOf: ["ExitNodes", "StrictNodes"]) }
                    if plan.excluded.isEmpty { resets.append("ExcludeExitNodes") }
                    _ = await self.resetConfs(controller: controller, keys: resets)
                    guard self.connectAttemptID == attemptID else { return }

                    // 2) Now safely stop old PTs and start the new transport plan
                    var transportPlan = self.prepareTransportPlan(useBridges: plan.useBridges, snowflakeOnly: plan.snowflakeOnly, ptDir: plan.ptDir)
                    // Never silently fall back to blocked direct Tor when bridges were requested and produced 0 lines.
                    if plan.useBridges && !plan.snowflakeOnly && transportPlan.bridgeLines.isEmpty {
                        self.appendLog("Транспорт мостов недоступен → переход на Snowflake")
                        self.forceSnowflakeMode = true
                        self.isUsingSnowflake = true
                        transportPlan = self.prepareTransportPlan(useBridges: true, snowflakeOnly: true, ptDir: plan.ptDir)
                    }
                    self.activeTransportLabel = transportPlan.label
                    self.appendLog("Перенастройка Tor (\(transportPlan.label), VPN:\(self.isExternalVPNActive ? self.detectedVPNInterface : "нет"), IPv4:\(plan.ipSupport.hasIPv4 ? 1 : 0) IPv6:\(plan.ipSupport.hasIPv6 ? 1 : 0), мостов: \(transportPlan.bridgeLines.count))")

                    // 3) Apply all config + bridges atomically while DisableNetwork=1
                    var prepConfs: [[String: String]] = [
                        ["key": "ClientUseIPv4", "value": plan.ipSupport.hasIPv4 ? "1" : "0"],
                        ["key": "ClientUseIPv6", "value": plan.ipSupport.hasIPv6 ? "1" : "0"],
                        ["key": "ClientPreferIPv6ORPort", "value": (!plan.ipSupport.hasIPv4 && plan.ipSupport.hasIPv6) ? "1" : "0"],
                        ["key": "AutomapHostsOnResolve", "value": "1"]
                    ]
                    if plan.exitCC.count == 2 {
                        prepConfs.append(["key": "ExitNodes", "value": "{\(plan.exitCC)}"])
                        prepConfs.append(["key": "StrictNodes", "value": "0"])
                    }
                    if !plan.excluded.isEmpty {
                        prepConfs.append(["key": "ExcludeExitNodes", "value": plan.excluded])
                    }
                    if !transportPlan.bridgeLines.isEmpty {
                        for plugin in transportPlan.pluginLines {
                            prepConfs.append(["key": "ClientTransportPlugin", "value": Self.torQuoted(plugin)])
                        }
                        for line in transportPlan.bridgeLines {
                            prepConfs.append(["key": "Bridge", "value": Self.torQuoted(line)])
                        }
                        prepConfs.append(["key": "UseBridges", "value": "1"])
                    } else {
                        prepConfs.append(["key": "UseBridges", "value": "0"])
                    }

                    let (prepOK, prepErr) = await self.setConfs(controller: controller, configs: prepConfs)
                    guard self.connectAttemptID == attemptID else { return }
                    if !prepOK {
                        self.appendLog("SETCONF предупреждение: \(prepErr ?? "?")")
                        if !transportPlan.bridgeLines.isEmpty && !plan.snowflakeOnly && AppSettings.shared.torMode == .auto {
                            self.appendLog("Ошибка конфигурации мостов → авто-переход на Snowflake")
                            self.forceSnowflakeMode = true
                            self.forceBridgesFallback = true
                            self.isUsingSnowflake = true
                            self.connect(resetFailover: false)
                            return
                        }
                    }

                    // 4) Install observers and resume network (retry once if ControlPort was busy)
                    self.installObservers(on: controller, chosenLabel: transportPlan.label, attemptID: attemptID)
                    var (ok, errMsg) = await self.setConfs(controller: controller, configs: [["key": "DisableNetwork", "value": "0"]])
                    guard self.connectAttemptID == attemptID else { return }
                    if !ok {
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        guard self.connectAttemptID == attemptID else { return }
                        (ok, errMsg) = await self.setConfs(controller: controller, configs: [["key": "DisableNetwork", "value": "0"]])
                        guard self.connectAttemptID == attemptID else { return }
                    }
                    if !ok {
                        self.appendLog("SETCONF DisableNetwork=0 ошибка: \(errMsg ?? "неизвестно")")
                        self.phase = .error(errMsg ?? "Ошибка применения настроек Tor")
                        self.syncLiveActivity(); Haptics.error()
                        return
                    }
                    // Never trust stale GETINFO status/bootstrap-phase == 100% from the previous config!
                    // Wait for a brand-new BUILT circuit and then verify a live request through the new SOCKS port.
                    self.phase = .connecting(progress: 35, summary: "Сборка свежей цепочки…")
                    self.syncLiveActivity()
                    self.startFreshCircuitPolling(controller: controller, label: transportPlan.label, attemptID: attemptID)
                }
            } else {
                self.isReconfiguringEngine = false
                self.installObservers(on: controller, chosenLabel: chosenLabel, attemptID: attemptID)
                self.startFreshCircuitPolling(controller: controller, label: chosenLabel, attemptID: attemptID)
            }
        }

        if isControllerAuthenticated {
            afterAuth()
            return
        }

        controller.authenticate(with: cookie) { [weak self] success, error in
            Task { @MainActor in
                guard let self, self.connectAttemptID == attemptID else { return }
                guard success else {
                    self.isControllerAuthenticated = false
                    self.phase = .error(error?.localizedDescription ?? "Ошибка аутентификации Tor")
                    self.appendLog("Ошибка auth Tor: \(error?.localizedDescription ?? "?")")
                    self.syncLiveActivity(); Haptics.error(); return
                }
                self.isControllerAuthenticated = true
                afterAuth()
            }
        }
    }

    private func installObservers(on controller: TorController, chosenLabel: String, attemptID: UUID) {
        removeObservers()
        statusObserver = controller.addObserver(forStatusEvents: { [weak self] type, _, action, arguments in
            if type == "STATUS_CLIENT", action == "BOOTSTRAP" {
                let progress = Int(arguments?["PROGRESS"] ?? "0") ?? 0
                let summary = arguments?["SUMMARY"] ?? "Подключение…"
                Task { @MainActor in
                    guard let self, self.connectAttemptID == attemptID else { return }
                    self.lastBootstrapProgress = progress
                    self.lastBootstrapProgressAt = Date()
                    if progress >= 100 {
                        if !self.isReconfiguringEngine {
                            self.finishConnection(controller: controller, label: chosenLabel, attemptID: attemptID)
                        }
                    } else if !self.phase.isConnected && !self.isPromotingConnection {
                        self.phase = .connecting(progress: max(12, progress), summary: Self.localizeBootstrap(summary))
                        self.syncLiveActivity()
                    }
                    let logKey = "\(progress):\(summary)"
                    if logKey != self.lastBootstrapLogKey {
                        self.lastBootstrapLogKey = logKey
                        self.appendLog("Bootstrap \(progress)% — \(summary)")
                    }
                }
            }
            return true
        })
        circuitObserver = controller.addObserver(forCircuitEstablished: { [weak self] established in
            guard established else { return }
            Task { @MainActor in
                guard let self, self.torSessionWanted, self.connectAttemptID == attemptID, !self.isReconfiguringEngine else { return }
                self.finishConnection(controller: controller, label: chosenLabel, attemptID: attemptID)
            }
        })
    }

    private final class CommandOnceFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !finished else { return false }
            finished = true
            return true
        }
    }

    /// Sends SETCONF / RESETCONF directly via TorController.sendCommand so Tor error replies (513/552/etc.)
    /// are surfaced immediately instead of hanging forever inside iCepa/Tor.framework's resetConfForKey/setConfs.
    private func sendConfCommand(
        controller: TorController,
        command: String,
        arguments: [String],
        timeout: TimeInterval = 6.0
    ) async -> (Bool, String?) {
        await withCheckedContinuation { continuation in
            let once = CommandOnceFlag()
            controller.sendCommand(command, arguments: arguments, data: nil) { codes, lines, stop in
                let code = codes.first?.intValue ?? 0
                if code == 650 {
                    return false
                }
                stop.pointee = true
                guard once.claim() else { return true }
                let msg = lines.first.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if code == 250 {
                    continuation.resume(returning: (true, nil))
                } else {
                    continuation.resume(returning: (false, msg.isEmpty ? "Код Tor \(code)" : "\(code) \(msg)"))
                }
                return true
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if once.claim() {
                    continuation.resume(returning: (false, "Таймаут \(command)"))
                }
            }
        }
    }

    private func resetConfs(controller: TorController, keys: [String]) async -> (Bool, String?) {
        guard !keys.isEmpty else { return (true, nil) }
        return await sendConfCommand(controller: controller, command: "RESETCONF", arguments: keys)
    }

    private func setConfs(controller: TorController, configs: [[String: String]]) async -> (Bool, String?) {
        guard !configs.isEmpty else { return (true, nil) }
        let args = configs.compactMap { item -> String? in
            guard let key = item["key"], let value = item["value"] else { return nil }
            return "\(key)=\(value)"
        }
        return await sendConfCommand(controller: controller, command: "SETCONF", arguments: args)
    }

    private func snapshotBuiltCircuitIDs() async -> Set<String> {
        guard let controller = torController, controller.isConnected else { return [] }
        return await withCheckedContinuation { continuation in
            let once = CommandOnceFlag()
            controller.getCircuits { circuits in
                guard once.claim() else { return }
                let ids = Set(circuits.filter { $0.status == TorCircuit.statusBuilt }.compactMap(\.circuitId))
                continuation.resume(returning: ids)
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                if once.claim() {
                    continuation.resume(returning: [])
                }
            }
        }
    }

    private func startFreshCircuitPolling(controller: TorController, label: String, attemptID: UUID) {
        freshCircuitPollTask?.cancel()
        freshCircuitPollTask = Task { [weak self] in
            let baseline = self?.preReconfigureBuiltCircuitIDs ?? []
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 750_000_000)
                guard !Task.isCancelled else { return }
                let currentIDs = await self?.snapshotBuiltCircuitIDs() ?? []
                guard let self, self.torSessionWanted, self.connectAttemptID == attemptID, !self.phase.isConnected, !self.isPromotingConnection else { return }
                let hasFreshBuilt = currentIDs.contains(where: { !baseline.contains($0) })
                if hasFreshBuilt {
                    self.appendLog("Свежая BUILT-цепочка собрана — проверяем SOCKS…")
                    self.isReconfiguringEngine = false
                    self.finishConnection(controller: controller, label: label, attemptID: attemptID)
                    return
                }
            }
        }
    }

    private func quickVerifySocksExit(host: String, port: UInt16) async -> (ip: String, ms: Int, isTor: Bool)? {
        guard port > 0, port != 9, let nwPort = NWEndpoint.Port(rawValue: port) else { return nil }
        let nwHost: NWEndpoint.Host = (host.isEmpty || host == "127.0.0.1" || host == "localhost") ? .ipv4(.loopback) : Self.makeNWHost(host)
        let proxy = ProxyConfiguration(socksv5Proxy: NWEndpoint.hostPort(host: nwHost, port: nwPort))
        let cfg = URLSessionConfiguration.ephemeral
        cfg.proxyConfigurations = [proxy]
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 8
        let session = URLSession(configuration: cfg, delegate: SafeCrossHostRedirectDelegate.shared, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let endpoints = [
            "https://check.torproject.org/api/ip",
            "https://api.ipify.org?format=json",
            "https://icanhazip.com"
        ]
        for raw in endpoints {
            guard !Task.isCancelled, let url = URL(string: raw) else { continue }
            let start = CFAbsoluteTimeGetCurrent()
            do {
                let (data, resp) = try await session.data(from: url)
                let ms = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
                guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode), data.count <= 64 * 1024 else { continue }
                if raw.contains("torproject.org"),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let ip = json["IP"] as? String {
                    let isTor = (json["IsTor"] as? Bool) ?? false
                    return (ip, ms, isTor)
                } else if raw.contains("ipify"),
                          let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let ip = json["ip"] as? String, !ip.isEmpty {
                    return (ip, ms, true)
                } else if let ip = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !ip.isEmpty, ip.count <= 45 {
                    return (ip, ms, true)
                }
            } catch {
                continue
            }
        }
        return nil
    }

    private func applyResolvedSocks(host: String?, port: UInt16, label: String, attemptID: UUID) {
        guard torSessionWanted, connectAttemptID == attemptID, !phase.isConnected, !isPromotingConnection, port > 0, port != 9 else { return }
        let trimmed = (host ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let resolvedHost = (trimmed.isEmpty || trimmed == "localhost" || trimmed == "0.0.0.0" || trimmed == "::1" || trimmed == "[::1]") ? "127.0.0.1" : trimmed

        isPromotingConnection = true
        freshCircuitPollTask?.cancel()
        exitPromotionTask?.cancel()
        phase = .connecting(progress: 92, summary: "Проверка канала Tor…")
        syncLiveActivity()

        exitPromotionTask = Task { [weak self] in
            let probe = await self?.quickVerifySocksExit(host: resolvedHost, port: port)
            guard let self, self.torSessionWanted, self.connectAttemptID == attemptID, !Task.isCancelled else { return }
            guard let probe else {
                self.isPromotingConnection = false
                self.appendLog("Новый SOCKS :\(port) не ответил на проверку — ждём рабочую цепочку/резерв")
                if let controller = self.torController, controller.isConnected {
                    self.startFreshCircuitPolling(controller: controller, label: label, attemptID: attemptID)
                }
                return
            }
            self.isPromotingConnection = false
            self.isReconfiguringEngine = false
            self.socksHost = resolvedHost
            self.socksPort = port
            self.activeTransportLabel = label
            self.phase = .connected
            self.connectedSince = Date()
            self.exitCheckAutoRetried = false
            self.circuitCountryRetried = false
            self.recordLatency(probe.ms)
            self.lastExitIP = probe.ip
            self.torExitCheckStatus = probe.isTor
                ? "OK • Tor IP \(probe.ip) (\(Self.formatLatency(probe.ms)))"
                : L10n.t("Выход IP \(probe.ip) (не Tor)", "Exit IP \(probe.ip) (not Tor)")
            self.proxyGeneration = UUID()
            self.circuitResetEpoch += 1
            if !self.attemptedBridges.isEmpty {
                BridgeStore.shared.markBridgesWorked(self.attemptedBridges.map(\.id), on: self.currentNetworkKind)
            }
            if AppSettings.shared.torMode == .auto {
                if self.isUsingSnowflake {
                    self.saveBestAutoRoute("snowflake")
                } else if !self.attemptedBridges.isEmpty || label.contains("Мост") || label.contains("WebTunnel") || label.contains("obfs4") {
                    self.saveBestAutoRoute("bridges")
                } else {
                    self.saveBestAutoRoute("direct")
                }
            }
            self.appendLog("Tor подключён OK • \(label) • SOCKS \(self.socksHost):\(port) • \(probe.ms) мс")
            self.syncLiveActivity(); Haptics.success()
            self.refreshCircuits()
            self.startHealthWatchdog(attemptID: attemptID)
            if AppSettings.shared.autoUpdateBridges {
                let stale = BridgeStore.shared.lastUpdatedAt.map { Date().timeIntervalSince($0) > 6 * 3600 } ?? true
                if stale {
                    Task { await BridgeStore.shared.updateFromNetwork(silent: true) }
                }
            }
        }
    }

    private func startHealthWatchdog(attemptID: UUID) {
        torHealthWatchdog?.cancel()
        guard AppSettings.shared.torMode != .customSocks5 else { return }
        torHealthWatchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.connectAttemptID == attemptID, self.phase.isConnected else { return }
                    let controllerDead = (self.torController?.isConnected != true)
                    let threadDead = (self.torThread?.isFinished == true)
                    if controllerDead || threadDead {
                        self.handleUnexpectedTorLoss(reason: threadDead ? "Поток Tor завершился" : "Соединение с Tor прервано")
                    }
                }
            }
        }
    }

    private func handleUnexpectedTorLoss(reason: String) {
        guard phase.isConnected else { return }
        torHealthWatchdog?.cancel()
        torHealthWatchdog = nil
        socksPort = 0
        circuitHops = []
        connectedSince = nil
        // Keep torSessionWanted = true so Kill-Switch stays fail-closed until user reconnects or explicitly disconnects!
        phase = .error(AppSettings.shared.failClosedKillSwitch ? "\(reason) — Kill-Switch активен" : reason)
        proxyGeneration = UUID()
        appendLog("Сбой Tor: \(reason) (fail-closed удерживается)")
        syncLiveActivity()
        Haptics.error()
    }

    private func finishConnection(controller: TorController, label: String, attemptID: UUID) {
        guard torSessionWanted, !phase.isConnected, !isPromotingConnection, !isReconfiguringEngine, connectAttemptID == attemptID else { return }
        failoverWatchdog?.cancel()
        controller.getSocks5Address { [weak self] host, portNum, error in
            Task { @MainActor in
                guard let self, self.connectAttemptID == attemptID, !self.phase.isConnected else { return }
                if error == nil, let portValue = portNum?.uint16Value, portValue > 0, portValue != 9 {
                    self.applyResolvedSocks(host: host, port: portValue, label: label, attemptID: attemptID)
                    return
                }
                // Onion Browser fallback: query net/listeners/socks directly via ControlPort
                controller.getInfoForKeys(["net/listeners/socks"]) { [weak self] values in
                    Task { @MainActor in
                        guard let self, self.connectAttemptID == attemptID, !self.phase.isConnected else { return }
                        if let entry = values.first?.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n\t")),
                           let colon = entry.lastIndex(of: ":"),
                           let portVal = UInt16(entry[entry.index(after: colon)...]), portVal > 0, portVal != 9 {
                            let hostPart = String(entry[..<colon])
                            self.applyResolvedSocks(host: hostPart, port: portVal, label: label, attemptID: attemptID)
                        } else {
                            self.phase = .error(error?.localizedDescription ?? "Не получен SOCKS5-порт")
                            self.syncLiveActivity()
                        }
                    }
                }
            }
        }
    }

    func verifyTorExit(autoRotateIfDead: Bool) async {
        guard phase.isConnected, socksPort > 0, let proxy = activeProxyConfiguration, !isVerifyingExit else {
            if !phase.isConnected || socksPort == 0 {
                BrowserStore.shared.showToast(L10n.t("Сначала подключите Tor", "Connect Tor first"), symbol: "bolt.slash", style: .warning)
            }
            return
        }
        let attemptID = connectAttemptID
        isVerifyingExit = true
        torExitCheckStatus = L10n.t("Проверка канала…", "Checking exit…")
        defer { isVerifyingExit = false }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.proxyConfigurations = [proxy]
        cfg.timeoutIntervalForRequest = 14
        cfg.timeoutIntervalForResource = 20
        let session = URLSession(configuration: cfg, delegate: SafeCrossHostRedirectDelegate.shared, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var lastErrorMsg = ""
        for pass in 0..<2 {
            guard connectAttemptID == attemptID, phase.isConnected else { return }
            let start = CFAbsoluteTimeGetCurrent()

            // 1. Primary: Official Tor Project check API
            if let torCheckURL = URL(string: "https://check.torproject.org/api/ip") {
                do {
                    let (data, resp) = try await session.data(from: torCheckURL)
                    guard connectAttemptID == attemptID, phase.isConnected else { return }
                    let ms = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
                    if let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                       data.count <= 64 * 1024,
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        let isTor = (json["IsTor"] as? Bool) ?? false
                        let ip = (json["IP"] as? String) ?? "?"
                        recordLatency(ms)
                        if isTor {
                            lastExitIP = ip
                            torExitCheckStatus = "OK • Tor IP \(ip) (\(Self.formatLatency(ms)))"
                            appendLog("Проверка Tor OK: IP \(ip) за \(ms) мс")
                        } else {
                            lastExitIP = ip
                            torExitCheckStatus = L10n.t("Выход IP \(ip) (не Tor)", "Exit IP \(ip) (not Tor)")
                            appendLog("Проверка Tor warning: IsTor=false IP=\(ip)")
                        }
                        syncLiveActivity()
                        Haptics.success()
                        return
                    }
                } catch {
                    lastErrorMsg = error.localizedDescription
                }
            }

            // 2. Fallback: ipify & icanhazip (works even if check.torproject.org rate-limits this exit node!)
            for raw in ["https://api.ipify.org?format=json", "https://icanhazip.com"] {
                guard connectAttemptID == attemptID, phase.isConnected, let url = URL(string: raw) else { continue }
                do {
                    let fStart = CFAbsoluteTimeGetCurrent()
                    let (data, resp) = try await session.data(from: url)
                    guard connectAttemptID == attemptID, phase.isConnected else { return }
                    let ms = max(1, Int(((CFAbsoluteTimeGetCurrent() - fStart) * 1000.0).rounded()))
                    guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else { continue }
                    let ip: String
                    if raw.contains("ipify"),
                       let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let val = json["ip"] as? String {
                        ip = val
                    } else {
                        ip = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "?"
                    }
                    guard !ip.isEmpty, ip.count <= 45 else { continue }
                    recordLatency(ms)
                    lastExitIP = ip
                    torExitCheckStatus = "OK • IP \(ip) (\(Self.formatLatency(ms)))"
                    appendLog("Проверка Tor OK (fallback): IP \(ip) за \(ms) мс")
                    syncLiveActivity()
                    Haptics.success()
                    return
                } catch {
                    lastErrorMsg = error.localizedDescription
                }
            }

            if pass == 0 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }

        guard connectAttemptID == attemptID, phase.isConnected else { return }
        appendLog("Проверка канала Tor ошибка: \(lastErrorMsg)")
        if autoRotateIfDead && !isUsingSnowflake && !exitCheckAutoRetried {
            exitCheckAutoRetried = true
            torExitCheckStatus = L10n.t("Цепочка тормозит → меняем IP…", "Slow circuit → rotating IP…")
            requestNewCircuit()
        } else {
            torExitCheckStatus = L10n.t("Нет ответа выхода — смените цепочку", "No exit reply — rotate circuit")
            Haptics.warning()
        }
    }

    func disconnect() {
        torSessionWanted = false
        connectAttemptID = UUID()
        connectTask?.cancel()
        connectTask = nil
        failoverWatchdog?.cancel()
        failoverWatchdog = nil
        torHealthWatchdog?.cancel()
        torHealthWatchdog = nil
        freshCircuitPollTask?.cancel()
        freshCircuitPollTask = nil
        exitPromotionTask?.cancel()
        exitPromotionTask = nil
        vpnRecheckTask?.cancel()
        vpnRecheckTask = nil
        networkTransitionTask?.cancel()
        networkTransitionTask = nil
        isPromotingConnection = false
        isReconfiguringEngine = false
        preReconfigureBuiltCircuitIDs = []
        pauseTorEngine()
        socksPort = 0; circuitHops = []; connectedSince = nil
        torExitCheckStatus = ""
        lastExitIP = ""
        isVerifyingExit = false
        isUsingSnowflake = false
        forceBridgesFallback = false
        forceWebTunnelFallback = false
        forceObfs4Fallback = false
        forceSnowflakeMode = false
        lastBootstrapProgress = 0
        lastBootstrapProgressAt = .distantPast
        ntorMismatchCount = 0
        currentLatencyMs = 0
        phase = .disconnected
        proxyGeneration = UUID()
        circuitResetEpoch += 1
        endLiveActivity()
        appendLog("Tor отключён пользователем")
        Haptics.light()
    }

    func clearLogs() {
        logs.removeAll()
        lastSyncedTorLogLines.removeAll()
        if let dir = activeTorDir {
            let logURL = dir.appendingPathComponent("tor.log")
            try? Data().write(to: logURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// Cleans potentially corrupted Tor cache/lock files after repeated early crashes
    /// WITHOUT disabling torSessionWanted, Kill-Switch, Lockdown Mode, or screenshot shields.
    func recoverCorruptStateForSafeBoot() {
        let fm = FileManager.default
        guard let supportDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return }
        let torDir = supportDir.appendingPathComponent("DarkOnionTor", isDirectory: true)
        let disposable = [
            "lock", "controlport", "control_auth_cookie", "tor.log", "state",
            "cached-certs", "cached-consensus", "cached-microdesc-consensus",
            "cached-microdescs", "cached-microdescs.new", "unverified-microdesc-consensus"
        ]
        for name in disposable {
            try? fm.removeItem(at: torDir.appendingPathComponent(name))
        }
        let ptDir = supportDir.appendingPathComponent("DarkOnionPT", isDirectory: true)
        if let ptEntries = try? fm.contentsOfDirectory(at: ptDir, includingPropertiesForKeys: nil) {
            for entry in ptEntries {
                try? fm.removeItem(at: entry)
            }
        }
        appendLog("Безопасное восстановление: очищены lock/кэш Tor (Kill-Switch сохранён)")
    }

    private func removeObservers() {
        if let obs = statusObserver { torController?.removeObserver(obs) }
        if let obs = circuitObserver { torController?.removeObserver(obs) }
        statusObserver = nil; circuitObserver = nil
    }

    private func stopPTTransports(keeping keep: Set<String> = []) {
        guard let pt = ptController else { return }
        let toStop = activePTNames.subtracting(keep)
        guard !toStop.isEmpty else { return }
        ptRestartGeneration += 1
        let gen = ptRestartGeneration
        isRestartingPT = true
        for name in toStop {
            pt.stop(name)
            activePTNames.remove(name)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, self.ptRestartGeneration == gen else { return }
            self.isRestartingPT = false
        }
    }

    private func pauseTorEngine() {
        removeObservers()
        // Do NOT call torController.disconnect() (it sends SIGNAL SHUTDOWN) or nil torThread!
        // Pausing via DisableNetwork=1 keeps the single process-wide TorThread healthy for instant reconnects.
        if let controller = torController, controller.isConnected, isControllerAuthenticated {
            controller.sendCommand("SETCONF", arguments: ["DisableNetwork=1", "UseBridges=0"], data: nil) { codes, _, stop in
                let code = codes.first?.intValue ?? 0
                if code == 650 { return false }
                stop.pointee = true
                return true
            }
            controller.sendCommand("RESETCONF", arguments: ["Bridge", "ClientTransportPlugin"], data: nil) { codes, _, stop in
                let code = codes.first?.intValue ?? 0
                if code == 650 { return false }
                stop.pointee = true
                return true
            }
        }
        stopPTTransports(keeping: [])
    }

    private static func torQuoted(_ value: String) -> String {
        let stripped = String(value.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0.value != 0
        })
        let escaped = stripped
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func formattedExcludedCountries(from raw: String) -> String {
        raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { $0.count == 2 }
            .map { "{\($0)}" }
            .joined(separator: ",")
    }

    // MARK: - Live Tor Speed Test (Streaming Download over SOCKS5!)

    func runSpeedTest() async {
        guard !isSpeedTesting, phase.isConnected, socksPort > 0, let proxy = activeProxyConfiguration else {
            BrowserStore.shared.showToast(L10n.t("Сначала подключите Tor", "Connect Tor first"), symbol: "bolt.slash", style: .warning)
            return
        }
        let attemptID = connectAttemptID
        isSpeedTesting = true
        defer { isSpeedTesting = false }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.proxyConfigurations = [proxy]
        cfg.timeoutIntervalForRequest = 16
        cfg.timeoutIntervalForResource = 24
        cfg.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)"]
        let session = URLSession(configuration: cfg, delegate: SafeCrossHostRedirectDelegate.shared, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let candidates: [(String, Int)] = [
            ("https://fsn1-speed.hetzner.com/100MB.bin", 131_072),
            ("https://proof.ovh.net/files/1Mb.dat", 131_072),
            ("https://ftp.debian.org/debian/ls-lR.gz", 98_304),
            ("https://nbg1-speed.hetzner.com/100MB.bin", 98_304),
            ("https://ash-speed.hetzner.com/100MB.bin", 65_536)
        ]

        var lastError = ""
        for (raw, targetBytes) in candidates {
            guard connectAttemptID == attemptID, phase.isConnected, let url = URL(string: raw) else { return }
            var req = URLRequest(url: url)
            req.setValue("bytes=0-\(targetBytes - 1)", forHTTPHeaderField: "Range")
            req.timeoutInterval = 16
            let start = CFAbsoluteTimeGetCurrent()
            do {
                let (data, resp) = try await session.data(for: req)
                guard connectAttemptID == attemptID, phase.isConnected else { return }
                guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    lastError = "HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0) (\(url.host ?? ""))"
                    continue
                }
                let elapsed = max(0.08, CFAbsoluteTimeGetCurrent() - start)
                let ttfb = max(1, Int((elapsed * 350.0).rounded()))
                let received = data.count
                guard received >= 4_096 else {
                    lastError = "Мало данных (\(received) Б)"
                    continue
                }
                let kbps = (Double(received) / 1024.0) / elapsed
                lastSpeedTest = TorSpeedTestResult(ttfbMs: ttfb, speedKBps: kbps, testedAt: Date())
                recordLatency(ttfb)
                appendLog("Тест скорости Tor (\(url.host ?? "")): \(lastSpeedTest?.formattedSpeed ?? "") • \(received/1024) КБ за \(String(format: "%.1f", elapsed))с")
                Haptics.success()
                return
            } catch {
                lastError = "\(url.host ?? ""): \(error.localizedDescription)"
            }
        }
        guard connectAttemptID == attemptID, phase.isConnected else { return }
        appendLog("Тест скорости Tor ошибка: \(lastError)")
        BrowserStore.shared.showToast(
            L10n.t("Тест скорости не прошёл (\(lastError.prefix(38)))", "Speed test failed (\(lastError.prefix(38)))"),
            symbol: "wifi.exclamationmark",
            style: .warning
        )
        Haptics.error()
    }

    // MARK: - Circuits & Identity

    func requestNewCircuit(completion: ((Bool) -> Void)? = nil) {
        guard let controller = torController, phase.isConnected, isControllerAuthenticated else { connect(); completion?(false); return }
        appendLog("Запрос новой цепочки (SIGNAL NEWNYM)…")
        Task { @MainActor [weak self] in
            guard let self else { completion?(false); return }
            // Send strictly SIGNAL NEWNYM (NOT controller.resetConnection(), which sends SIGNAL RELOAD / HUP and wipes in-memory bridges!).
            let (ok, err) = await self.sendConfCommand(controller: controller, command: "SIGNAL", arguments: ["NEWNYM"], timeout: 6.0)
            if ok {
                Haptics.success()
                self.appendLog("SIGNAL NEWNYM принят (без HUP)")
                try? await Task.sleep(nanoseconds: 350_000_000)
                guard self.torSessionWanted, self.phase.isConnected else { completion?(false); return }
                self.proxyGeneration = UUID()
                self.circuitResetEpoch += 1
                self.circuitCountryRetried = false
                self.refreshCircuits(); await self.measureLocalTorRTT()
                self.syncLiveActivity()
            } else {
                self.appendLog("SIGNAL NEWNYM ошибка: \(err ?? "неизвестно")")
                Haptics.error()
            }
            completion?(ok)
        }
    }

    func refreshCircuits() {
        guard let controller = torController, phase.isConnected else { return }
        controller.getCircuits { [weak self] circuits in
            guard let self else { return }
            guard let built = circuits.first(where: { $0.status == TorCircuit.statusBuilt && ($0.nodes?.count ?? 0) >= 3 }) ?? circuits.first(where: { ($0.nodes?.count ?? 0) >= 2 }),
                  let nodes = built.nodes else { return }
            controller.resolveCountries(of: nodes, testCapabilities: true) {
                Task { @MainActor in
                    guard self.phase.isConnected else { return }
                    let roles = [L10n.t("Вход", "Guard"), L10n.t("Узел", "Relay"), L10n.t("Выход", "Exit")]
                    let mapped = nodes.prefix(3).enumerated().map { idx, node in
                        TorCircuitHop(
                            id: "\(idx)-\(node.fingerprint ?? UUID().uuidString)",
                            role: roles[min(idx, 2)],
                            nickname: node.nickName ?? "Relay",
                            ip: node.ipv4Address ?? L10n.t("Скрыт", "Hidden"),
                            countryCode: node.countryCode ?? "",
                            countryName: node.localizedCountryName ?? "Tor"
                        )
                    }
                    self.circuitHops = mapped
                    if mapped.allSatisfy({ $0.countryCode.isEmpty }) && !self.circuitCountryRetried {
                        self.circuitCountryRetried = true
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        if self.phase.isConnected { self.refreshCircuits() }
                    }
                }
            }
        }
    }

    func measureLocalTorRTT() async {
        guard socksPort > 0 else { return }
        // Only populate initial ping if we don't yet have a real end-to-end exit RTT
        if currentLatencyMs == 0 {
            if let bridgeMs = BridgeStore.shared.selectedBridges(for: currentNetworkKind).first?.latencyMs, bridgeMs >= 15 {
                recordLatency(bridgeMs)
            } else if let ms = await BridgeStore.measureTCPLatency(host: socksHost, port: socksPort, timeout: 2.0) {
                recordLatency(ms)
            }
            syncLiveActivity()
        }
    }

    static func formatLatency(_ ms: Int) -> String {
        guard ms > 0 else { return "—" }
        if ms >= 1000 {
            return String(format: "%.1f %@", Double(ms) / 1000.0, L10n.t("с", "s"))
        }
        return L10n.t("\(ms) мс", "\(ms) ms")
    }

    private func recordLatency(_ ms: Int) {
        currentLatencyMs = ms
        latencySamples.append(Double(ms))
        if latencySamples.count > 16 { latencySamples.removeFirst(latencySamples.count - 16) }
    }

    // MARK: - Live Activity & Dynamic Island Updates

    private func currentExitLabel() -> String {
        return ""
    }

    func refreshLiveActivityThrottled() {
        let now = Date()
        guard now.timeIntervalSince(lastLiveActivityPushAt) >= 2.0 else { return }
        lastLiveActivityPushAt = now
        syncLiveActivity()
    }

    private func syncLiveActivity() {
        guard AppSettings.shared.liveActivityEnabled else { endLiveActivity(); return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let progress: Int
        if case .connecting(let p, _) = phase { progress = p } else if phase.isConnected { progress = 100 } else { progress = 0 }
        let isErr: Bool
        if case .error = phase { isErr = true } else { isErr = false }
        let totalBlocked = AppSettings.shared.totalBlockedTrackers + AppSettings.shared.totalBlockedRedirects
        let openTabs = BrowserStore.shared.tabs.count
        let state = TorActivityAttributes.ContentState(
            statusText: phase.statusText,
            transportLabel: activeTransportLabel,
            progress: progress,
            latencyMs: currentLatencyMs,
            isConnected: phase.isConnected,
            isError: isErr,
            blockedCount: totalBlocked,
            openTabsCount: openTabs,
            exitLabel: currentExitLabel()
        )
        if let existing = liveActivity ?? Activity<TorActivityAttributes>.activities.first {
            liveActivity = existing
            Task { await existing.update(.init(state: state, staleDate: nil)) }
        } else {
            let attr = TorActivityAttributes(modeTitle: AppSettings.shared.torMode.shortLabel)
            liveActivity = try? Activity.request(attributes: attr, content: .init(state: state, staleDate: nil), pushType: nil)
        }
    }

    private func endLiveActivity() {
        let tracked = liveActivity
        liveActivity = nil
        let allActive = Activity<TorActivityAttributes>.activities
        Task {
            if let tracked {
                await tracked.end(nil, dismissalPolicy: .immediate)
            }
            for act in allActive where act.id != tracked?.id {
                await act.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    private func ensurePTController(stateDir: String) -> IPtProxyController? {
        if let existing = ptController { return existing }
        let created = IPtProxyNewController(stateDir, true, false, "WARN", ptEventProxy)
        ptController = created
        return created
    }

    private func startPT(_ controller: IPtProxyController, method: String) -> Bool {
        if activePTNames.contains(method) { return true }
        do { try controller.start(method, proxy: ""); activePTNames.insert(method); return true }
        catch { appendLog("PT \(method) ошибка: \(error.localizedDescription)"); return false }
    }

    private static let logTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    func appendLog(_ line: String) {
        logs.append("[\(Self.logTimeFormatter.string(from: Date()))] \(line)")
        if logs.count > 160 { logs.removeFirst(logs.count - 160) }
    }

    private static func makeNWHost(_ raw: String) -> NWEndpoint.Host {
        if let ipv4 = IPv4Address(raw) { return .ipv4(ipv4) }
        if let ipv6 = IPv6Address(raw) { return .ipv6(ipv6) }
        return .name(raw, nil)
    }

    private static func localizeBootstrap(_ s: String) -> String {
        let l = s.lowercased()
        if l.contains("conn") { return "Соединение с узлом…" }
        if l.contains("handshake") { return "Рукопожатие…" }
        if l.contains("directory") || l.contains("consensus") { return "Каталог сети…" }
        if l.contains("circuit") { return "Построение цепочки…" }
        if l.contains("done") { return "Готово" }
        return "Запуск Tor…"
    }
}
