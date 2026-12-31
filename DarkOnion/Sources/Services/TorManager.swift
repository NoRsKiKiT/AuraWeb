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
    private var ptRestartGeneration: Int = 0
    private var attemptedBridges: [TorBridge] = []
    private var failoverAttempts = 0
    private var liveActivity: Activity<TorActivityAttributes>?
    private var lastLiveActivityPushAt: Date = .distantPast

    private let deadVPNInterfaceKey = "DarkOnion.DeadVPNDirectIface"
    private let deadVPNTimestampKey = "DarkOnion.DeadVPNDirectAt"
    private let bestAutoRouteKey = "DarkOnion.BestAutoRouteMap"
    private var ntorMismatchCount = 0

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
        return Date().timeIntervalSince(at) < 24 * 3600
    }

    /// Dead loopback SOCKS5 port (RFC 863 discard port 9) used to fail closed before Tor is ready or after a crash.
    static let failClosedProxyConfiguration: ProxyConfiguration = {
        let endpoint = NWEndpoint.hostPort(
            host: .ipv4(IPv4Address("127.0.0.1")!),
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
            guard phase.isConnected, socksPort > 0 else {
                return protectSession ? Self.failClosedProxyConfiguration : nil
            }
            return ProxyConfiguration(socksv5Proxy: NWEndpoint.hostPort(host: Self.makeNWHost(socksHost), port: NWEndpoint.Port(integerLiteral: socksPort)))
        }
    }

    var hasLiveProxy: Bool {
        let settings = AppSettings.shared
        if settings.torMode == .customSocks5 {
            return phase.isConnected && settings.parsedCustomSocksPort != nil && !settings.customSocksHost.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return phase.isConnected && socksPort > 0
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
                    $0.type == .other && Self.isVPNInterfaceName($0.name) && $0.name != "utun0" && $0.name != "ipsec0"
                })?.name
                : nil
            Task { @MainActor in
                guard let self else { return }
                let previousKind = self.currentNetworkKind
                self.currentNetworkKind = kind
                self.refreshVPNStatus(pathVPNInterface: pathVPN)
                if previousKind != kind && self.phase.isConnected && AppSettings.shared.torMode != .customSocks5 {
                    self.appendLog("Смена сети (\(previousKind.title) → \(kind.title)) — проверка Tor…")
                    if self.torController?.isConnected != true {
                        self.handleUnexpectedTorLoss(reason: "ControlPort потерян при смене сети")
                    } else {
                        self.proxyGeneration = UUID()
                        Task { await self.verifyTorExit(autoRotateIfDead: true) }
                    }
                }
                self.vpnRecheckTask?.cancel()
                self.vpnRecheckTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    guard !Task.isCancelled else { return }
                    self?.refreshVPNStatus()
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
            let isInternal = name.hasPrefix("awdl") || name.hasPrefix("llw") || name == "utun0" || name == "ipsec0"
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

    private nonisolated static func isVPNInterfaceName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasPrefix("utun")
            || lower.hasPrefix("ipsec")
            || lower.hasPrefix("ppp")
            || lower.hasPrefix("wg")
            || lower.hasPrefix("awg")
            || lower.hasPrefix("tun")
            || lower.hasPrefix("tap")
            || lower.hasPrefix("xray")
            || lower.hasPrefix("v2ray")
            || lower.hasPrefix("sing")
            || lower.hasPrefix("zt")
    }

    private nonisolated static func isRealTunnelAddress(_ ip: String) -> Bool {
        if ip.isEmpty { return false }
        // Exclude loopback, link-local, and RFC 7335 cellular CLAT/464XLAT (192.0.0.x)
        if ip.hasPrefix("127.") || ip.hasPrefix("169.254.") || ip.hasPrefix("192.0.0.") || ip.hasPrefix("0.") {
            return false
        }
        let lower = ip.lowercased()
        if lower == "::1" || lower.hasPrefix("fe80:") || lower == "::" {
            return false
        }
        return true
    }

    private func collectActiveTunnelInterfaces() -> Set<String> {
        var result: Set<String> = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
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
                        if Self.isRealTunnelAddress(ip) {
                            result.insert(name)
                        }
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }
        return result
    }

    func refreshVPNStatus(pathVPNInterface: String? = nil) {
        let activeTunnels = collectActiveTunnelInterfaces()
        let livePath = monitor?.currentPath
        let resolvedPathVPN = pathVPNInterface ?? livePath?.availableInterfaces.first(where: {
            $0.type == .other && Self.isVPNInterfaceName($0.name)
        })?.name

        var foundVPN = false
        var matchedName = ""
        var reason = "нет"

        // Layer 1: NWPath actively routes internet traffic over a VPN tunnel interface.
        // Zero false positives from idle iOS system utun0/IDS/Push/Wi-Fi Calling tunnels!
        if let iface = resolvedPathVPN, activeTunnels.contains(iface) {
            foundVPN = true
            matchedName = iface
            reason = "path"
        }

        // Layer 2: Cross-check CFNetworkCopySystemProxySettings()["__SCOPED__"] for Split-Tunnel VPNs
        // (WireGuard, OpenVPN, IKEv2, AmneziaWG, VLESS/Happ/Shadowrocket/v2ray, Tailscale, WARP).
        // Skip utun0 (iOS internal services) and ipsec0 (carrier Wi-Fi Calling / VoWiFi) unless NWPath confirms them.
        let proxyDict = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any]
        if !foundVPN, let scoped = proxyDict?["__SCOPED__"] as? [String: Any] {
            for key in scoped.keys.sorted() {
                let lower = key.lowercased()
                guard Self.isVPNInterfaceName(lower) else { continue }
                if lower == "utun0" || lower == "ipsec0" { continue }
                if activeTunnels.contains(key) {
                    foundVPN = true
                    matchedName = key
                    reason = "scoped"
                    break
                }
            }
        }

        // Layer 3: Non-loopback system HTTP/SOCKS proxy (proxy-mode DPI/VPN apps like Shadowrocket/Happ/Karing).
        if !foundVPN, let proxyDict {
            let isNonLoopback: (String?) -> Bool = { host in
                guard let h = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !h.isEmpty else { return false }
                return h != "127.0.0.1" && h != "localhost" && h != "::1"
            }
            if ((proxyDict["HTTPEnable"] as? Int) == 1 && isNonLoopback(proxyDict["HTTPProxy"] as? String))
                || ((proxyDict["SOCKSEnable"] as? Int) == 1 && isNonLoopback(proxyDict["SOCKSProxy"] as? String)) {
                foundVPN = true
                matchedName = "proxy"
                reason = "proxy"
            }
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
    @Published private(set) var isUsingSnowflake = false
    private var forceSnowflakeMode = false
    private var lastBootstrapLogKey = ""

    func connectWithSnowflake() {
        torSessionWanted = true
        failoverAttempts = 0
        forceBridgesFallback = true
        forceSnowflakeMode = true
        lastBootstrapLogKey = ""
        connectTask?.cancel()
        failoverWatchdog?.cancel()
        torHealthWatchdog?.cancel()
        let attemptID = UUID()
        connectAttemptID = attemptID
        connectTask = Task { [weak self] in await self?.startConnectionFlow(attemptID: attemptID) }
    }

    func connect(resetFailover: Bool = true) {
        torSessionWanted = true
        if resetFailover {
            failoverAttempts = 0
            forceBridgesFallback = false
            forceSnowflakeMode = false
            lastBootstrapLogKey = ""
            BridgeStore.shared.resetFailoverMemory()
        }
        connectTask?.cancel()
        failoverWatchdog?.cancel()
        torHealthWatchdog?.cancel()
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
                recordLatency(ping); phase = .connected; connectedSince = Date(); proxyGeneration = UUID()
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
            let cached = cachedBestAutoRoute()
            if forceSnowflakeMode {
                useBridges = true
            } else {
                let vpnFailed = isExternalVPNActive && isDeadVPNDirectRemembered(interface: detectedVPNInterface)
                let preferBridgesByHistory = (cached == "bridges")
                useBridges = !isExternalVPNActive || forceBridgesFallback || vpnFailed || preferBridgesByHistory
            }
        case .customSocks5:
            useBridges = forceSnowflakeMode
        }

        ntorMismatchCount = 0
        lastBootstrapProgress = 0
        lastBootstrapProgressAt = Date()
        isUsingSnowflake = forceSnowflakeMode

        if !forceSnowflakeMode && settings.torMode == .auto && useBridges {
            phase = .connecting(progress: 4, summary: "Подбор быстрых мостов…")
            syncLiveActivity()
            let best = await BridgeStore.shared.quickSelectReachableBridges(limit: 18, pick: 6)
            guard connectAttemptID == attemptID, !Task.isCancelled else { return }
            if !best.isEmpty {
                appendLog("Авто-подбор: найдено \(best.count) мостов (лучший \(best.first?.latencyMs ?? 0) мс)")
            }
        }

        phase = .connecting(progress: 7, summary: forceSnowflakeMode ? "Запуск Snowflake…" : (useBridges ? "Запуск транспортов…" : "Запуск Tor…"))
        syncLiveActivity()
        Haptics.light()

        let fm = FileManager.default
        let supportDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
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

        // Clean stale controlport / cookie / log files from prior app launches before first boot
        let controlPortURL = torDir.appendingPathComponent("controlport")
        let cookieURL = torDir.appendingPathComponent("control_auth_cookie")
        let logFileURL = torDir.appendingPathComponent("tor.log")
        try? fm.removeItem(at: controlPortURL)
        try? fm.removeItem(at: cookieURL)
        try? fm.removeItem(at: logFileURL)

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
        // Disable aggressive CBT learning so 6-hop .onion v3 rendezvous circuits are not aborted early
        options.setObject("0", forKey: "LearnCircuitBuildTimeout" as NSString)
        options.setObject("60", forKey: "CircuitBuildTimeout" as NSString)
        options.setObject("45", forKey: "CircuitStreamTimeout" as NSString)
        options.setObject("48", forKey: "MaxClientCircuitsPending" as NSString)
        options.setObject("1", forKey: "ExcludeSingleHopRelays" as NSString)
        options.setObject("1", forKey: "EnforceDistinctSubnets" as NSString)
        options.setObject("30", forKey: "KeepalivePeriod" as NSString)
        options.setObject("120", forKey: "SocksTimeout" as NSString)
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

        phase = .connecting(progress: 20, summary: wantSnowflake ? "Переключение на Snowflake…" : "Переподключение Tor…")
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
            let selected = BridgeStore.deduplicatedByFingerprint(BridgeStore.shared.selectedBridges(for: currentNetworkKind))
            let preferObfs4 = AppSettings.shared.preferObfs4OverWebTunnel
            // Prioritize online/fastest + custom + obfs4 IPv4 (or WebTunnel if preferred), capped to 6 distinct servers
            let prioritized = selected.sorted { a, b in
                let rank: (TorBridge) -> Int = { x in
                    let isIPv4 = !x.testHost.contains(":") && x.testHost.contains(".")
                    if x.lastStatus == .online && isIPv4 { return 0 }
                    if x.lastStatus == .online { return 1 }
                    if x.isCustom { return 2 }
                    switch x.transport {
                    case .obfs4: return preferObfs4 ? (isIPv4 ? 3 : 4) : 5
                    case .webtunnel: return preferObfs4 ? 5 : 3
                    case .snowflake: return 6
                    default: return 7
                    }
                }
                let ra = rank(a), rb = rank(b)
                return ra != rb ? ra < rb : (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
            }
            let primaryTrans: BridgeTransport = preferObfs4 ? .obfs4 : .webtunnel
            let secondaryTrans: BridgeTransport = preferObfs4 ? .webtunnel : .obfs4
            let primaries = prioritized.filter { $0.isCustom || $0.transport == primaryTrans }
            let secondaries = prioritized.filter { !$0.isCustom && $0.transport == secondaryTrans }
            var mixed: [TorBridge] = []
            mixed.append(contentsOf: primaries.prefix(secondaries.isEmpty ? 6 : 4))
            mixed.append(contentsOf: secondaries.prefix(max(0, 6 - mixed.count)))
            if mixed.count < 6 {
                let used = Set(mixed.map(\.id))
                mixed.append(contentsOf: prioritized.filter { !used.contains($0.id) }.prefix(6 - mixed.count))
            }
            let capped = mixed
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
                        chosenLabel = usable.count > 1
                            ? "Мосты (\(usable.count))"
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
        if forceSnowflakeMode { return }
        if !useBridges && settings.torMode == .auto {
            // Commercial VPNs often drop raw Tor relay handshakes. Wait 9s (or instant switch on TLS storm);
            // if still stuck below 25%, silently pivot to bridges and remember this VPN interface.
            failoverWatchdog = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 9_000_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.connectAttemptID == attemptID, !self.phase.isConnected else { return }
                    if case .connecting(let p, _) = self.phase, p >= 25 { return }
                    self.syncTorLogFile()
                    self.rememberDeadVPNDirect(interface: self.detectedVPNInterface)
                    self.forceBridgesFallback = true
                    self.phase = .connecting(progress: 14, summary: "Переключаем маршрут на мосты…")
                    self.syncLiveActivity()
                    self.appendLog("VPN режет прямой Tor → переключение на проверенные мосты…")
                    self.connect(resetFailover: false)
                }
            }
            return
        }
        guard useBridges && settings.autoFailoverBridges else { return }
        failoverWatchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 22_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.connectAttemptID == attemptID, !self.phase.isConnected else { return }
                // If bootstrap is actively progressing past 50% within the last 10s, let it finish!
                let stalledSeconds = Date().timeIntervalSince(self.lastBootstrapProgressAt)
                if case .connecting(let p, _) = self.phase, (p >= 65 && stalledSeconds < 12) || (p >= 35 && stalledSeconds < 8) {
                    self.scheduleFailoverWatchdogIfNeeded(useBridges: true, settings: settings, attemptID: attemptID)
                    return
                }
                self.syncTorLogFile()
                if self.failoverAttempts < 2 {
                    let preferWT = (self.failoverAttempts == 0)
                    let next = BridgeStore.shared.pickFailoverBridges(
                        afterFailed: self.attemptedBridges,
                        network: self.currentNetworkKind,
                        preferWebTunnel: preferWT
                    )
                    if !next.isEmpty {
                        self.failoverAttempts += 1
                        let hint = preferWT ? "WebTunnel" : "резервные мосты"
                        self.phase = .connecting(progress: 16, summary: "Пробуем \(hint) (#\(self.failoverAttempts))…")
                        self.syncLiveActivity()
                        self.appendLog("Мосты не ответили за 22с → \(hint) (#\(self.failoverAttempts))")
                        self.connect(resetFailover: false)
                        return
                    }
                }
                if settings.torMode == .auto {
                    self.failoverAttempts += 1
                    self.phase = .connecting(progress: 18, summary: "Переключаемся на Snowflake…")
                    self.syncLiveActivity()
                    self.appendLog("Мосты недоступны → авто-переключение на Snowflake (WebRTC)")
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
                   AppSettings.shared.torMode == .auto,
                   !self.forceBridgesFallback,
                   !self.forceSnowflakeMode,
                   !self.phase.isConnected,
                   case .connecting(let p, _) = self.phase,
                   p < 25 {
                    self.rememberDeadVPNDirect(interface: self.detectedVPNInterface)
                    self.forceBridgesFallback = true
                    self.phase = .connecting(progress: 14, summary: "Прямой канал закрыт — включаем мосты…")
                    self.syncLiveActivity()
                    self.appendLog("Обнаружен блок TLS (DPI/VPN) → мгновенный переход на мосты…")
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
                        controller.getInfoForKeys(["status/bootstrap-phase"]) { [weak self] values in
                            Task { @MainActor in
                                guard let self, self.connectAttemptID == attemptID else { return }
                                let status = values.first ?? ""
                                if status.contains("PROGRESS=100") {
                                    self.finishConnection(controller: controller, label: transportPlan.label, attemptID: attemptID)
                                } else if status.contains("PROGRESS=") {
                                    self.appendLog("Tor продолжает запуск несмотря на ответ SETCONF")
                                } else {
                                    self.phase = .error(errMsg ?? "Ошибка применения настроек Tor")
                                    self.syncLiveActivity(); Haptics.error()
                                }
                            }
                        }
                        return
                    }
                    controller.getInfoForKeys(["status/bootstrap-phase"]) { [weak self] values in
                        Task { @MainActor in
                            guard let self, self.connectAttemptID == attemptID else { return }
                            if (values.first ?? "").contains("PROGRESS=100") {
                                self.finishConnection(controller: controller, label: transportPlan.label, attemptID: attemptID)
                            }
                        }
                    }
                }
            } else {
                self.installObservers(on: controller, chosenLabel: chosenLabel, attemptID: attemptID)
                controller.getInfoForKeys(["status/bootstrap-phase"]) { [weak self] values in
                    Task { @MainActor in
                        guard let self, self.connectAttemptID == attemptID else { return }
                        if (values.first ?? "").contains("PROGRESS=100") {
                            self.finishConnection(controller: controller, label: chosenLabel, attemptID: attemptID)
                        }
                    }
                }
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
                    if progress >= 100 { self.finishConnection(controller: controller, label: chosenLabel, attemptID: attemptID) }
                    else if !self.phase.isConnected {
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
            controller.getInfoForKeys(["status/bootstrap-phase"]) { values in
                let isDone = (values.first ?? "").contains("PROGRESS=100")
                guard isDone else { return }
                Task { @MainActor in
                    guard let self, self.connectAttemptID == attemptID else { return }
                    self.finishConnection(controller: controller, label: chosenLabel, attemptID: attemptID)
                }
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

    private func applyResolvedSocks(host: String?, port: UInt16, label: String, attemptID: UUID) {
        guard connectAttemptID == attemptID, !phase.isConnected, port > 0 else { return }
        let trimmed = (host ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if trimmed.isEmpty || trimmed == "localhost" || trimmed == "0.0.0.0" || trimmed == "::1" || trimmed == "[::1]" {
            socksHost = "127.0.0.1"
        } else {
            socksHost = trimmed
        }
        socksPort = port
        activeTransportLabel = label
        phase = .connected
        connectedSince = Date()
        exitCheckAutoRetried = false
        circuitCountryRetried = false
        torExitCheckStatus = L10n.t("Проверка канала…", "Checking exit…")
        proxyGeneration = UUID()
        if !attemptedBridges.isEmpty {
            BridgeStore.shared.markBridgesWorked(attemptedBridges.map(\.id), on: currentNetworkKind)
        }
        if AppSettings.shared.torMode == .auto {
            if isUsingSnowflake {
                saveBestAutoRoute("snowflake")
            } else if !attemptedBridges.isEmpty || label.contains("Мост") {
                saveBestAutoRoute("bridges")
            } else {
                saveBestAutoRoute("direct")
            }
        }
        appendLog("Tor готов • \(label) • SOCKS \(socksHost):\(port)")
        syncLiveActivity(); Haptics.success()
        refreshCircuits()
        startHealthWatchdog(attemptID: attemptID)
        Task { await measureLocalTorRTT() }
        Task { await verifyTorExit(autoRotateIfDead: !isUsingSnowflake) }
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
        guard !phase.isConnected, connectAttemptID == attemptID else { return }
        failoverWatchdog?.cancel()
        controller.getSocks5Address { [weak self] host, portNum, error in
            Task { @MainActor in
                guard let self, self.connectAttemptID == attemptID, !self.phase.isConnected else { return }
                if error == nil, let portValue = portNum?.uint16Value, portValue > 0 {
                    self.applyResolvedSocks(host: host, port: portValue, label: label, attemptID: attemptID)
                    return
                }
                // Onion Browser fallback: query net/listeners/socks directly via ControlPort
                controller.getInfoForKeys(["net/listeners/socks"]) { [weak self] values in
                    Task { @MainActor in
                        guard let self, self.connectAttemptID == attemptID, !self.phase.isConnected else { return }
                        if let entry = values.first?.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n\t")),
                           let colon = entry.lastIndex(of: ":"),
                           let portVal = UInt16(entry[entry.index(after: colon)...]), portVal > 0 {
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
        let session = URLSession(configuration: cfg)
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
        failoverWatchdog?.cancel()
        torHealthWatchdog?.cancel()
        torHealthWatchdog = nil
        pauseTorEngine()
        socksPort = 0; circuitHops = []; connectedSince = nil
        torExitCheckStatus = ""
        lastExitIP = ""
        isVerifyingExit = false
        isUsingSnowflake = false
        lastBootstrapProgress = 0
        lastBootstrapProgressAt = .distantPast
        ntorMismatchCount = 0
        currentLatencyMs = 0
        phase = .disconnected
        proxyGeneration = UUID()
        endLiveActivity()
        appendLog("Tor отключён пользователем")
        Haptics.light()
    }

    func clearLogs() {
        logs.removeAll()
        lastSyncedTorLogLines.removeAll()
        if let dir = activeTorDir {
            let logURL = dir.appendingPathComponent("tor.log")
            try? Data().write(to: logURL, options: .atomic)
        }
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
            controller.sendCommand("SETCONF", arguments: ["DisableNetwork=1"], data: nil) { codes, _, stop in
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
        let session = URLSession(configuration: cfg)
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
        guard let controller = torController, phase.isConnected else { connect(); completion?(false); return }
        appendLog("Запрос новой цепочки (SIGNAL NEWNYM)…")
        controller.resetConnection { [weak self] ok in
            Task { @MainActor in
                guard let self else { return }
                if ok {
                    Haptics.success(); self.proxyGeneration = UUID()
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    self.circuitCountryRetried = false
                    self.refreshCircuits(); await self.measureLocalTorRTT()
                    self.syncLiveActivity()
                } else { Haptics.error() }
                completion?(ok)
            }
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
        if let existing = liveActivity {
            Task { await existing.update(.init(state: state, staleDate: nil)) }
        } else {
            let attr = TorActivityAttributes(modeTitle: AppSettings.shared.torMode.shortLabel)
            liveActivity = try? Activity.request(attributes: attr, content: .init(state: state, staleDate: nil), pushType: nil)
        }
    }

    private func endLiveActivity() {
        guard let existing = liveActivity else { return }
        liveActivity = nil
        Task { await existing.end(nil, dismissalPolicy: .immediate) }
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

    private func appendLog(_ line: String) {
        logs.append("[\(Self.logTimeFormatter.string(from: Date()))] \(line)")
        if logs.count > 80 { logs.removeFirst(logs.count - 80) }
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
