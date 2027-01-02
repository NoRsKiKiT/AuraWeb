import Foundation
import Network
import Combine

@MainActor
final class BridgeStore: ObservableObject {
    static let shared = BridgeStore()

    @Published var bridges: [TorBridge] = []
    @Published var isUpdating: Bool = false
    @Published var isTesting: Bool = false
    @Published var testProgress: Double = 0
    @Published var lastUpdatedAt: Date?
    @Published var lastSourceName: String = "Встроенная база РФ"
    @Published var lastStatusMessage: String?

    private let legacyStorageKeyV1 = "DarkOnion.Bridges.v1"
    private let legacyStorageKeyV2 = "DarkOnion.Bridges.v2"
    private let legacyStorageKeyV3 = "DarkOnion.Bridges.v3"
    private let storageKey = "DarkOnion.Bridges.v4"
    private let updatedAtKey = "DarkOnion.Bridges.UpdatedAt"
    private let sourceNameKey = "DarkOnion.Bridges.SourceName"
    private var failedBridgeIDs: Set<UUID> = []

    private let defaultMirrors: [(name: String, url: String)] = [
        ("GitLab RU obfs4", "https://gitlab.com/igareck/vpn-configs-for-russia/-/raw/main/TOR-BRIDGES/TOR_BRIDGES_OBFS4.txt"),
        ("GitHub RU obfs4", "https://raw.githubusercontent.com/igareck/vpn-configs-for-russia/main/TOR-BRIDGES/TOR_BRIDGES_OBFS4.txt"),
        ("GitLab RU WebTunnel", "https://gitlab.com/igareck/vpn-configs-for-russia/-/raw/main/TOR-BRIDGES/TOR_BRIDGES_WEBTUNNEL.txt"),
        ("GitHub RU WebTunnel", "https://raw.githubusercontent.com/igareck/vpn-configs-for-russia/main/TOR-BRIDGES/TOR_BRIDGES_WEBTUNNEL.txt")
    ]
    private let moatBuiltinURL = URL(string: "https://bridges.torproject.org/moat/circumvention/builtin")

    static let maxBestBridges = 30
    private let balancedMigrationKey = "DarkOnion.Bridges.BalancedV5"
    private var lastQuickTestNetworkKey: String = ""

    private init() {
        load()
        let needsBalancedSeed: Bool = {
            if bridges.isEmpty { return true }
            if !UserDefaults.standard.bool(forKey: balancedMigrationKey) {
                let hasWebTunnel = bridges.contains { $0.transport == .webtunnel }
                return !hasWebTunnel
            }
            return false
        }()
        if needsBalancedSeed || bridges.count < 12 {
            let existingList = bridges
            var customs: [TorBridge] = existingList.filter(\.isCustom)
            var existing = Set(customs.map(\.rawLine))
            if existingList.isEmpty {
                for legacyKey in [legacyStorageKeyV3, legacyStorageKeyV2, legacyStorageKeyV1] {
                    if let old = SecureCryptoBox.loadEncrypted([TorBridge].self, forKey: legacyKey) {
                        for b in old where b.isCustom && existing.insert(b.rawLine).inserted {
                            customs.append(b)
                        }
                    }
                }
            }
            let prevAutos = existingList.filter { !$0.isCustom }
            seedFromBundle(preserveCustom: false)
            let merged = customs + prevAutos + bridges
            bridges = Self.curateBest(merged)
            _ = ensureSelectionIfEmpty()
            UserDefaults.standard.set(true, forKey: balancedMigrationKey)
            save()
        } else {
            var changed = false
            if bridges.count > Self.maxBestBridges + bridges.filter(\.isCustom).count {
                bridges = Self.curateBest(bridges)
                changed = true
            }
            if ensureSelectionIfEmpty() {
                changed = true
            }
            if changed { save() }
        }
    }

    private func load() {
        if let decoded = SecureCryptoBox.loadEncrypted([TorBridge].self, forKey: storageKey), !decoded.isEmpty {
            bridges = decoded
        }
        lastUpdatedAt = UserDefaults.standard.object(forKey: updatedAtKey) as? Date
        if let source = UserDefaults.standard.string(forKey: sourceNameKey), !source.isEmpty { lastSourceName = source }
    }

    func save() {
        SecureCryptoBox.saveEncrypted(bridges, forKey: storageKey)
        UserDefaults.standard.set(lastUpdatedAt, forKey: updatedAtKey)
        UserDefaults.standard.set(lastSourceName, forKey: sourceNameKey)
    }

    static func fingerprint(of bridge: TorBridge) -> String {
        let tokens = bridge.rawLine.split(separator: " ").map(String.init)
        if let fp = tokens.first(where: { $0.count == 40 && $0.allSatisfy { $0.isHexDigit } }) {
            return fp.uppercased()
        }
        if let fpTok = tokens.first(where: { $0.lowercased().hasPrefix("fingerprint=") }) {
            return String(fpTok.dropFirst("fingerprint=".count)).uppercased()
        }
        return bridge.displayAddress.lowercased()
    }

    static func deduplicatedByFingerprint(_ list: [TorBridge]) -> [TorBridge] {
        var seen = Set<String>()
        var result: [TorBridge] = []
        for b in list {
            let key = fingerprint(of: b)
            if seen.insert(key).inserted {
                result.append(b)
            }
        }
        return result
    }

    /// Always keeps all custom bridges and trims auto/network bridges to a transport-balanced top 30
    /// (up to 20 obfs4 + 8 WebTunnel + 2 Vanilla/Snowflake fallback) so VPN/ISP blocks have fallbacks.
    static func curateBest(_ list: [TorBridge], cap: Int = maxBestBridges) -> [TorBridge] {
        let deduped = deduplicatedByFingerprint(list)
        let customs = deduped.filter(\.isCustom)
        let rankScore: (TorBridge, TorBridge) -> Bool = { a, b in
            if a.lastStatus != b.lastStatus {
                let sRank: (TorBridge.BridgeStatus) -> Int = {
                    switch $0 { case .online: return 0; case .testing: return 1; case .untested: return 2; case .offline: return 3 }
                }
                return sRank(a.lastStatus) < sRank(b.lastStatus)
            }
            let wA = (a.workedOnWifi || a.workedOnCellular) ? 0 : 1
            let wB = (b.workedOnWifi || b.workedOnCellular) ? 0 : 1
            if wA != wB { return wA < wB }
            if a.isSelected != b.isSelected { return a.isSelected && !b.isSelected }
            let isV4A = !a.testHost.contains(":") && a.testHost.contains(".")
            let isV4B = !b.testHost.contains(":") && b.testHost.contains(".")
            if isV4A != isV4B { return isV4A && !isV4B }
            return (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
        }

        let autos = deduped.filter { !$0.isCustom }
        let obfs4Pool = autos.filter { $0.transport == .obfs4 }.sorted(by: rankScore)
        let wtPool = autos.filter { $0.transport == .webtunnel }.sorted(by: rankScore)
        let otherPool = autos.filter { $0.transport != .obfs4 && $0.transport != .webtunnel }.sorted(by: rankScore)

        let maxAuto = max(0, cap)
        let keepWT = Array(wtPool.prefix(min(8, maxAuto)))
        let keepOther = Array(otherPool.prefix(min(2, max(0, maxAuto - keepWT.count))))
        let keepObfs4 = Array(obfs4Pool.prefix(max(0, maxAuto - keepWT.count - keepOther.count)))

        var curated = keepObfs4 + keepWT + keepOther
        if curated.count < maxAuto {
            let used = Set(curated.map { fingerprint(of: $0) })
            let extras = autos.filter { !used.contains(fingerprint(of: $0)) }.sorted(by: rankScore)
            curated.append(contentsOf: extras.prefix(maxAuto - curated.count))
        }
        return customs + curated
    }

    func seedFromBundle(preserveCustom: Bool = true) {
        let existingCustoms = preserveCustom ? bridges.filter(\.isCustom) : []
        guard let url = Bundle.main.url(forResource: "bridges_ru", withExtension: nil) ?? Bundle.main.url(forResource: "bridges_ru", withExtension: "txt"),
              let content = try? String(contentsOf: url, encoding: .utf8) else { return }
        let parsed = Self.curateBest(existingCustoms + Self.parseBridgeLines(content, isCustom: false))
        guard !parsed.isEmpty else { return }
        bridges = parsed
        // Pre-select balanced mix: 4 obfs4 IPv4 + 2 WebTunnel so Tor survives either DPI or VPN resets
        var pickedO4 = 0, pickedWT = 0
        for idx in bridges.indices {
            if bridges[idx].isCustom {
                bridges[idx].isSelected = true
            } else if bridges[idx].transport == .obfs4 && pickedO4 < 4 {
                bridges[idx].isSelected = true
                pickedO4 += 1
            } else if bridges[idx].transport == .webtunnel && pickedWT < 2 {
                bridges[idx].isSelected = true
                pickedWT += 1
            }
        }
        _ = ensureSelectionIfEmpty()
        lastSourceName = "Лучшие мосты (\(bridges.count))"
        UserDefaults.standard.set(true, forKey: balancedMigrationKey)
        save()
    }

    @discardableResult
    private func ensureSelectionIfEmpty() -> Bool {
        let hasActiveSelected = bridges.contains { $0.isSelected && $0.isEnabled && $0.lastStatus != .offline }
        guard !hasActiveSelected, !bridges.isEmpty else { return false }
        let enabledIndices = bridges.indices.filter { bridges[$0].isEnabled && bridges[$0].lastStatus != .offline }
        let pool = enabledIndices.isEmpty ? Array(bridges.indices.filter { bridges[$0].isEnabled }) : enabledIndices
        guard !pool.isEmpty else { return false }
        var picked = 0
        var seenFP = Set<String>()
        for idx in pool where bridges[idx].transport == .obfs4 && picked < 4 {
            let fp = Self.fingerprint(of: bridges[idx])
            if seenFP.insert(fp).inserted {
                bridges[idx].isSelected = true
                picked += 1
            }
        }
        var pickedWT = 0
        for idx in pool where bridges[idx].transport == .webtunnel && pickedWT < 2 {
            let fp = Self.fingerprint(of: bridges[idx])
            if seenFP.insert(fp).inserted {
                bridges[idx].isSelected = true
                pickedWT += 1
                picked += 1
            }
        }
        if picked == 0 {
            for idx in pool.prefix(4) {
                bridges[idx].isSelected = true
                picked += 1
            }
        }
        return picked > 0
    }

    // MARK: - Wi-Fi / Cellular Memory & Auto-Failover

    func markBridgesWorked(_ ids: [UUID], on network: NetworkKind) {
        let set = Set(ids)
        for idx in bridges.indices where set.contains(bridges[idx].id) {
            if network == .wifi { bridges[idx].workedOnWifi = true }
            if network == .cellular { bridges[idx].workedOnCellular = true }
        }
        save()
    }

    func resetFailoverMemory() {
        failedBridgeIDs.removeAll()
    }

    func markBridgesOffline(matchingAddresses addresses: [String]) -> Int {
        guard !addresses.isEmpty else { return 0 }
        let needles = Set(addresses.map { $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        guard !needles.isEmpty else { return 0 }
        let currentSelectedAlive = bridges.filter { $0.isSelected && $0.isEnabled && $0.lastStatus != .offline }.count
        var removed = 0
        var selectedRemoved = 0
        for idx in bridges.indices {
            if bridges[idx].isCustom || bridges[idx].workedOnWifi || bridges[idx].workedOnCellular { continue }
            let addr = bridges[idx].displayAddress.lowercased()
            let host = bridges[idx].testHost.lowercased()
            let hostPort = "\(host):\(bridges[idx].testPort)"
            let fp = Self.fingerprint(of: bridges[idx]).lowercased()
            let hit = needles.contains(where: { n in
                addr == n || hostPort == n || host == n || (!fp.isEmpty && fp.count == 40 && n == fp)
            })
            if hit && (bridges[idx].isSelected || bridges[idx].lastStatus != .offline) {
                if bridges[idx].isSelected && (currentSelectedAlive - selectedRemoved <= 2) { continue }
                if bridges[idx].isSelected { selectedRemoved += 1 }
                bridges[idx].lastStatus = .offline
                bridges[idx].isSelected = false
                failedBridgeIDs.insert(bridges[idx].id)
                removed += 1
            }
        }
        if removed > 0 {
            let currentSelected = bridges.filter { $0.isSelected && $0.isEnabled && $0.lastStatus != .offline }.count
            if currentSelected < 4 {
                let candidates = bridges.indices.filter {
                    bridges[$0].isEnabled && !bridges[$0].isSelected && bridges[$0].lastStatus != .offline && !failedBridgeIDs.contains(bridges[$0].id)
                }.sorted { i, j in
                    let a = bridges[i], b = bridges[j]
                    let isV4A = !a.testHost.contains(":") && a.testHost.contains(".")
                    let isV4B = !b.testHost.contains(":") && b.testHost.contains(".")
                    let ra = (a.transport == .webtunnel) ? 0 : ((a.transport == .obfs4 && isV4A) ? 1 : 2)
                    let rb = (b.transport == .webtunnel) ? 0 : ((b.transport == .obfs4 && isV4B) ? 1 : 2)
                    return ra != rb ? ra < rb : (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
                }
                for idx in candidates.prefix(6 - currentSelected) {
                    bridges[idx].isSelected = true
                }
            }
            _ = ensureSelectionIfEmpty()
            save()
        }
        return removed
    }

    func pickFailoverBridges(
        afterFailed current: [TorBridge],
        network: NetworkKind,
        preferWebTunnel: Bool = false,
        preferredTransport: BridgeTransport? = nil
    ) -> [TorBridge] {
        for b in current { failedBridgeIDs.insert(b.id) }
        let pool = bridges.filter { $0.isEnabled && !failedBridgeIDs.contains($0.id) && $0.lastStatus != .offline }
        let fallbackPool = pool.isEmpty ? bridges.filter { $0.isEnabled && !failedBridgeIDs.contains($0.id) && $0.lastStatus != .offline } : pool
        let preferred: [TorBridge]
        switch network {
        case .wifi: preferred = fallbackPool.filter(\.workedOnWifi)
        case .cellular: preferred = fallbackPool.filter(\.workedOnCellular)
        case .other: preferred = []
        }
        let base: [TorBridge]
        if let preferredTransport {
            let filtered = fallbackPool.filter { $0.transport == preferredTransport }
            base = filtered.isEmpty ? (preferred.isEmpty ? fallbackPool : preferred) : filtered
        } else if preferWebTunnel {
            // When explicitly pivoting to WebTunnel (e.g. LTE carrier throttling obfs4), search the full pool
            // so previously-working Wi-Fi/LTE obfs4 entries never mask available WebTunnel bridges.
            let wtPool = fallbackPool.filter { $0.transport == .webtunnel }
            base = wtPool.isEmpty ? (preferred.isEmpty ? fallbackPool : preferred) : wtPool
        } else {
            base = preferred.isEmpty ? fallbackPool : preferred
        }
        let sorted = base.sorted { a, b in
            if let preferredTransport {
                let aMatch = a.transport == preferredTransport
                let bMatch = b.transport == preferredTransport
                if aMatch != bMatch { return aMatch && !bMatch }
            } else if preferWebTunnel {
                let aWT = a.transport == .webtunnel
                let bWT = b.transport == .webtunnel
                if aWT != bWT { return aWT && !bWT }
            }
            let aFake = (a.latencyMs ?? 999) < 15 && TorManager.shared.isExternalVPNActive
            let bFake = (b.latencyMs ?? 999) < 15 && TorManager.shared.isExternalVPNActive
            if aFake != bFake { return !aFake }
            return (a.latencyMs ?? 500) < (b.latencyMs ?? 500)
        }
        let next = Array(Self.deduplicatedByFingerprint(sorted).prefix(6))
        if !next.isEmpty {
            let nextIDs = Set(next.map(\.id))
            for idx in bridges.indices { bridges[idx].isSelected = nextIDs.contains(bridges[idx].id) }
            save()
        }
        return next
    }

    func selectedBridges(for network: NetworkKind = .other) -> [TorBridge] {
        let picked = Self.deduplicatedByFingerprint(bridges.filter { $0.isSelected && $0.isEnabled && $0.lastStatus != .offline })
        if !picked.isEmpty { return picked }
        if network == .wifi {
            let wifiBest = Self.deduplicatedByFingerprint(bridges.filter { $0.workedOnWifi && $0.isEnabled && $0.lastStatus != .offline })
            if !wifiBest.isEmpty { return Array(wifiBest.prefix(4)) }
        } else if network == .cellular {
            let lteBest = Self.deduplicatedByFingerprint(bridges.filter { $0.workedOnCellular && $0.isEnabled && $0.lastStatus != .offline })
            if !lteBest.isEmpty { return Array(lteBest.prefix(4)) }
        }
        let online = Self.deduplicatedByFingerprint(bridges.filter { $0.lastStatus == .online && $0.isEnabled }.sorted { ($0.latencyMs ?? 9999) < ($1.latencyMs ?? 9999) })
        if !online.isEmpty { return Array(online.prefix(4)) }
        let preferObfs4 = AppSettings.shared.preferObfs4OverWebTunnel
        let enabled = Self.deduplicatedByFingerprint(bridges.filter(\.isEnabled))
        let filtered = enabled.filter { $0.transport == (preferObfs4 ? .obfs4 : .webtunnel) }
        return Array((filtered.isEmpty ? enabled : filtered).prefix(4))
    }

    func bridges(ofTransport transport: BridgeTransport, for network: NetworkKind, limit: Int = 6, excluding excludedIDs: Set<UUID> = []) -> [TorBridge] {
        let enabled = bridges.filter { $0.isEnabled && $0.lastStatus != .offline && $0.transport == transport }
        let preferred = enabled.filter { !excludedIDs.contains($0.id) }
        let pool = preferred.count >= 4 ? preferred : enabled
        let ranked = pool.sorted { a, b in
            let score: (TorBridge) -> Int = { x in
                let worked = (network == .wifi && x.workedOnWifi) || (network == .cellular && x.workedOnCellular)
                let isIPv4 = !x.testHost.contains(":") && x.testHost.contains(".")
                if x.isCustom { return 0 }
                if worked && isIPv4 { return 1 }
                if worked { return 2 }
                if x.lastStatus == .online && isIPv4 { return 3 }
                if x.lastStatus == .online { return 4 }
                return isIPv4 ? 5 : 6
            }
            let sa = score(a), sb = score(b)
            if sa != sb { return sa < sb }
            return (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
        }
        return Array(Self.deduplicatedByFingerprint(ranked).prefix(limit))
    }

    // MARK: - Parser

    static func parseBridgeLines(_ rawText: String, isCustom: Bool) -> [TorBridge] {
        var result: [TorBridge] = []
        var seen = Set<String>()
        for raw in rawText.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#"), !line.hasPrefix("//") else { continue }
            if line.lowercased().hasPrefix("bridge ") { line = String(line.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard seen.insert(line).inserted, let bridge = buildBridge(from: line, isCustom: isCustom) else { continue }
            result.append(bridge)
        }
        return result
    }

    private static func buildBridge(from line: String, isCustom: Bool) -> TorBridge? {
        let tokens = line.split(separator: " ").map(String.init)
        guard tokens.count >= 2 else { return nil }
        let transport: BridgeTransport
        let addressToken: String
        switch tokens[0].lowercased() {
        case "obfs4": transport = .obfs4; addressToken = tokens[1]
        case "webtunnel": transport = .webtunnel; addressToken = tokens[1]
        case "snowflake": transport = .snowflake; addressToken = tokens[1]
        case "meek_lite", "meek": return nil
        default: transport = .vanilla; addressToken = tokens[0]
        }
        var (testHost, testPort) = splitHostPort(addressToken)
        var displayAddress = addressToken
        if transport == .webtunnel,
           let urlToken = tokens.first(where: { $0.lowercased().hasPrefix("url=") }),
           let urlStr = urlToken.split(separator: "=", maxSplits: 1).last,
           let parsedURL = URL(string: String(urlStr)),
           let realHost = parsedURL.host, !realHost.isEmpty {
            let defaultPort: UInt16 = (parsedURL.scheme?.lowercased() == "http") ? 80 : 443
            guard let safePort = parsedURL.port.flatMap({ UInt16(exactly: $0) }) ?? (parsedURL.port == nil ? defaultPort : nil),
                  safePort > 0 else { return nil }
            testHost = realHost
            testPort = safePort
            displayAddress = realHost
        }
        if transport == .snowflake {
            testHost = "snowflake-broker.torproject.net"
            testPort = 443
            displayAddress = "Snowflake WebRTC"
        }
        guard !testHost.isEmpty, testPort > 0 else { return nil }
        return TorBridge(rawLine: line, transport: transport, displayAddress: displayAddress, testHost: testHost, testPort: testPort, isCustom: isCustom)
    }

    private static func splitHostPort(_ token: String) -> (String, UInt16) {
        if token.hasPrefix("["), let closeIdx = token.firstIndex(of: "]") {
            let host = String(token[token.index(after: token.startIndex)..<closeIdx])
            let after = token[token.index(after: closeIdx)...]
            if after.hasPrefix(":"), let port = UInt16(after.dropFirst()) { return (host, port) }
            return (host, 443)
        }
        guard let lastColon = token.lastIndex(of: ":") else { return ("", 0) }
        guard let port = UInt16(token[token.index(after: lastColon)...]) else { return ("", 0) }
        return (String(token[..<lastColon]), port)
    }

    // MARK: - Manual Management

    @discardableResult
    func addCustomBridges(text: String) -> Int {
        let parsed = Self.parseBridgeLines(text, isCustom: true)
        guard !parsed.isEmpty else { return 0 }
        var existingFP = Set(bridges.map { Self.fingerprint(of: $0) })
        var added = 0
        for var b in parsed where existingFP.insert(Self.fingerprint(of: b)).inserted {
            b.isSelected = true
            bridges.insert(b, at: 0)
            added += 1
        }
        if added > 0 { save(); Haptics.success() }
        return added
    }

    func toggleSelection(for bridge: TorBridge) {
        guard let idx = bridges.firstIndex(where: { $0.id == bridge.id }) else { return }
        bridges[idx].isSelected.toggle()
        save(); Haptics.selection()
    }

    func selectOnly(_ bridge: TorBridge) {
        for idx in bridges.indices { bridges[idx].isSelected = (bridges[idx].id == bridge.id) }
        save(); Haptics.success()
    }

    func setSelectionForAll(matching filter: BridgeTransport, selected: Bool) {
        var changed = false
        for idx in bridges.indices {
            let b = bridges[idx]
            let matches: Bool
            switch filter {
            case .all: matches = true
            case .custom: matches = b.isCustom
            default: matches = (b.transport == filter)
            }
            if matches && bridges[idx].isSelected != selected {
                bridges[idx].isSelected = selected
                changed = true
            }
        }
        if changed {
            save()
            Haptics.selection()
        }
    }

    func delete(bridge: TorBridge) {
        bridges.removeAll { $0.id == bridge.id }
        save()
    }

    func exportText() -> String { bridges.map(\.rawLine).joined(separator: "\n") }

    // MARK: - Network Updater

    func updateFromNetwork(customURLString: String? = nil, silent: Bool = false) async {
        guard !isUpdating else { return }
        if (TorManager.shared.shouldBlockClearnetRequests || AppSettings.shared.failClosedKillSwitch) && !TorManager.shared.hasLiveProxy {
            if !silent {
                lastStatusMessage = "Включён Kill-Switch — обновление мостов выполнится через Tor после подключения."
                Haptics.warning()
            }
            return
        }
        isUpdating = true
        lastStatusMessage = "Загружаем свежие мосты…"
        defer { isUpdating = false }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        if TorManager.shared.hasLiveProxy, let proxy = TorManager.shared.activeProxyConfiguration {
            config.proxyConfigurations = [proxy]
        }
        let session = URLSession(configuration: config, delegate: SafeCrossHostRedirectDelegate.shared, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var merged: [TorBridge] = []
        var sourcesHit: [String] = []
        var gotGitLabObfs4 = false
        var gotGitLabWebTunnel = false

        let customTrimmed = (customURLString ?? AppSettings.shared.bridgeFeedURL).trimmingCharacters(in: .whitespacesAndNewlines)
        if !customTrimmed.isEmpty, let customURL = URL(string: customTrimmed), customURL.scheme?.lowercased() == "https" {
            if let text = await fetchText(url: customURL, session: session) {
                let parsed = Self.parseBridgeLines(text, isCustom: false)
                if !parsed.isEmpty { merged.append(contentsOf: parsed); sourcesHit.append("Свой URL") }
            }
        }
        for mirror in defaultMirrors {
            if mirror.name == "GitHub RU obfs4" && gotGitLabObfs4 { continue }
            if mirror.name == "GitHub RU WebTunnel" && gotGitLabWebTunnel { continue }
            guard let url = URL(string: mirror.url), let text = await fetchText(url: url, session: session) else { continue }
            let parsed = Self.parseBridgeLines(text, isCustom: false)
            if !parsed.isEmpty {
                merged.append(contentsOf: parsed)
                sourcesHit.append(mirror.name)
                if mirror.name == "GitLab RU obfs4" { gotGitLabObfs4 = true }
                if mirror.name == "GitLab RU WebTunnel" { gotGitLabWebTunnel = true }
            }
        }
        if let moat = await fetchMoatBuiltin(session: session), !moat.isEmpty {
            merged.append(contentsOf: moat); sourcesHit.append("Tor Moat")
        }
        guard !merged.isEmpty else {
            lastStatusMessage = "Сеть недоступна — оставлена локальная база (\(bridges.count))."
            if !silent { Haptics.warning() }
            return
        }

        let customs = bridges.filter(\.isCustom)
        let prevAutos = bridges.filter { !$0.isCustom }
        let prevByFP = Dictionary(bridges.map { (Self.fingerprint(of: $0), $0) }, uniquingKeysWith: { a, _ in a })
        var dedup = Set<String>()
        var nextList: [TorBridge] = []
        for c in customs where dedup.insert(Self.fingerprint(of: c)).inserted { nextList.append(c) }
        for var b in merged {
            let fp = Self.fingerprint(of: b)
            guard dedup.insert(fp).inserted else { continue }
            if let prev = prevByFP[fp] {
                b.isSelected = prev.isSelected; b.latencyMs = prev.latencyMs
                b.lastStatus = prev.lastStatus; b.lastTestedAt = prev.lastTestedAt
                b.workedOnWifi = prev.workedOnWifi; b.workedOnCellular = prev.workedOnCellular
            }
            nextList.append(b)
        }
        // Never wipe a healthy local seed down to a tiny partial response (e.g. Tor Moat only returns 1 unique obfs4!)
        if nextList.filter({ !$0.isCustom }).count < 12 {
            for b in prevAutos where dedup.insert(Self.fingerprint(of: b)).inserted {
                nextList.append(b)
            }
            if nextList.filter({ !$0.isCustom }).count < 12,
               let url = Bundle.main.url(forResource: "bridges_ru", withExtension: nil) ?? Bundle.main.url(forResource: "bridges_ru", withExtension: "txt"),
               let seedText = try? String(contentsOf: url, encoding: .utf8) {
                for b in Self.parseBridgeLines(seedText, isCustom: false) where dedup.insert(Self.fingerprint(of: b)).inserted {
                    nextList.append(b)
                }
            }
        }
        bridges = Self.curateBest(nextList)
        _ = ensureSelectionIfEmpty()
        lastUpdatedAt = Date()
        lastSourceName = sourcesHit.first ?? "Сеть"
        lastStatusMessage = "Обновлено: \(bridges.count) лучших (\(sourcesHit.joined(separator: ", ")))"
        save()
        if !silent { Haptics.success() }
    }

    private func fetchText(url: URL, session: URLSession) async -> String? {
        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              data.count <= 2 * 1024 * 1024 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func fetchMoatBuiltin(session: URLSession) async -> [TorBridge]? {
        guard let moatBuiltinURL,
              let (data, resp) = try? await session.data(from: moatBuiltinURL),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              data.count <= 512 * 1024,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var lines: [String] = []
        for key in ["obfs4", "webtunnel", "snowflake"] {
            if let list = json[key] as? [String] { lines.append(contentsOf: list) }
        }
        return Self.parseBridgeLines(lines.joined(separator: "\n"), isCustom: false)
    }

    // MARK: - Fast Auto Pre-Flight Selector

    func quickSelectReachableBridges(limit: Int = 18, pick: Int = 6) async -> [TorBridge] {
        let isCellular = (TorManager.shared.currentNetworkKind == .cellular)
        let vpnActive = TorManager.shared.isExternalVPNActive
        let lteNoVPN = isCellular && !vpnActive
        // Never emit direct clearnet pre-flight TCP/HTTPS probes when Kill Switch is enabled or Tor is connected.
        if AppSettings.shared.failClosedKillSwitch || TorManager.shared.shouldBlockClearnetRequests || TorManager.shared.phase.isConnected {
            let enabled = Self.deduplicatedByFingerprint(bridges.filter { $0.isEnabled && $0.lastStatus != .offline })
            let ranked = enabled.sorted { a, b in
                let rank: (TorBridge) -> Int = { x in
                    if lteNoVPN {
                        if x.transport == .webtunnel && x.lastStatus == .online { return 0 }
                        if x.transport == .webtunnel { return 1 }
                        if x.isCustom { return 2 }
                        if x.transport == .snowflake { return 3 }
                        return 4
                    }
                    if x.lastStatus == .online { return 0 }
                    if x.isCustom { return 1 }
                    if x.transport == .webtunnel { return 2 }
                    if x.transport == .obfs4 { return 3 }
                    return 4
                }
                let ra = rank(a), rb = rank(b)
                return ra != rb ? ra < rb : (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
            }
            return Array(ranked.prefix(pick))
        }

        let wtTarget = lteNoVPN ? pick : (isCellular ? 3 : 2)
        let obfs4Target = lteNoVPN ? 0 : (isCellular ? 3 : 4)
        let currentKey = "\(TorManager.shared.currentNetworkKind.rawValue)|\(TorManager.shared.detectedVPNInterface)|\(vpnActive)"
        if lastQuickTestNetworkKey == currentKey {
            // Reuse recent verified results (under 5 min) only on the exact same network/VPN interface
            let freshCutoff = Date().addingTimeInterval(-300)
            let recentlyOnline = bridges.filter {
                $0.isEnabled && $0.lastStatus == .online && ($0.lastTestedAt ?? .distantPast) > freshCutoff
            }.sorted { a, b in
                let aFake = (a.latencyMs ?? 999) < 15 && vpnActive
                let bFake = (b.latencyMs ?? 999) < 15 && vpnActive
                if aFake != bFake { return !aFake }
                return (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
            }
            if recentlyOnline.count >= 3 {
                var picked: [TorBridge] = []
                var seenFP = Set<String>()
                var o4 = 0, wt = 0
                if isCellular {
                    for b in recentlyOnline where b.transport == .webtunnel && wt < wtTarget {
                        if seenFP.insert(Self.fingerprint(of: b)).inserted { picked.append(b); wt += 1 }
                    }
                    for b in recentlyOnline where b.transport == .obfs4 && o4 < obfs4Target {
                        if seenFP.insert(Self.fingerprint(of: b)).inserted { picked.append(b); o4 += 1 }
                    }
                } else {
                    for b in recentlyOnline where b.transport == .obfs4 && o4 < obfs4Target {
                        if seenFP.insert(Self.fingerprint(of: b)).inserted { picked.append(b); o4 += 1 }
                    }
                    for b in recentlyOnline where b.transport == .webtunnel && wt < wtTarget {
                        if seenFP.insert(Self.fingerprint(of: b)).inserted { picked.append(b); wt += 1 }
                    }
                }
                for b in recentlyOnline where picked.count < pick {
                    if seenFP.insert(Self.fingerprint(of: b)).inserted { picked.append(b) }
                }
                return picked
            }
        }
        lastQuickTestNetworkKey = currentKey

        let customPool = Array(bridges.filter { $0.isEnabled && $0.isCustom }.prefix(6))
        let obfs4Pool = bridges.filter { $0.isEnabled && !$0.isCustom && $0.transport == .obfs4 }
            .sorted { ($0.latencyMs ?? 9999) < ($1.latencyMs ?? 9999) }
        let wtPool = bridges.filter { $0.isEnabled && !$0.isCustom && $0.transport == .webtunnel }
            .sorted { ($0.latencyMs ?? 9999) < ($1.latencyMs ?? 9999) }
        let wtTake = min(lteNoVPN ? 10 : (isCellular ? 8 : 6), wtPool.count)
        let obfs4Take = max(4, limit - customPool.count - wtTake)
        let sample = Self.deduplicatedByFingerprint(
            customPool + Array(obfs4Pool.prefix(obfs4Take)) + Array(wtPool.prefix(wtTake))
        )
        guard !sample.isEmpty else { return [] }

        var liveResults: [(UUID, BridgeTransport, Int)] = []
        var offlineIDs: [UUID] = []
        await withTaskGroup(of: (UUID, BridgeTransport, Int?).self) { group in
            for b in sample {
                let id = b.id
                let tr = b.transport
                let bridgeCopy = b
                group.addTask { (id, tr, await Self.measureBridgeLatency(bridgeCopy, timeout: 2.5)) }
            }
            for await (id, tr, rtt) in group {
                if let rtt {
                    liveResults.append((id, tr, rtt))
                    if let idx = bridges.firstIndex(where: { $0.id == id }) {
                        bridges[idx].latencyMs = rtt
                        bridges[idx].lastTestedAt = Date()
                        bridges[idx].lastStatus = .online
                    }
                } else {
                    offlineIDs.append(id)
                }
            }
        }
        // Only mark failures offline if at least one bridge responded (prevents poisoning cache during full outage)
        if !liveResults.isEmpty {
            let offlineSet = Set(offlineIDs)
            for idx in bridges.indices where offlineSet.contains(bridges[idx].id) && !bridges[idx].isCustom {
                bridges[idx].latencyMs = nil
                bridges[idx].lastTestedAt = Date()
                bridges[idx].lastStatus = .offline
            }
        }
        liveResults.sort { a, b in
            let aFake = a.2 < 15 && vpnActive
            let bFake = b.2 < 15 && vpnActive
            if aFake != bFake { return !aFake }
            return a.2 < b.2
        }
        var pickedIDs: [UUID] = []
        var seenFP = Set<String>()
        let byID = Dictionary(bridges.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var o4Count = 0, wtCount = 0
        if isCellular {
            for item in liveResults where item.1 == .webtunnel && wtCount < wtTarget {
                if let b = byID[item.0], seenFP.insert(Self.fingerprint(of: b)).inserted {
                    pickedIDs.append(item.0); wtCount += 1
                }
            }
            for item in liveResults where item.1 == .obfs4 && o4Count < obfs4Target {
                if let b = byID[item.0], seenFP.insert(Self.fingerprint(of: b)).inserted {
                    pickedIDs.append(item.0); o4Count += 1
                }
            }
        } else {
            for item in liveResults where item.1 == .obfs4 && o4Count < obfs4Target {
                if let b = byID[item.0], seenFP.insert(Self.fingerprint(of: b)).inserted {
                    pickedIDs.append(item.0); o4Count += 1
                }
            }
            for item in liveResults where item.1 == .webtunnel && wtCount < wtTarget {
                if let b = byID[item.0], seenFP.insert(Self.fingerprint(of: b)).inserted {
                    pickedIDs.append(item.0); wtCount += 1
                }
            }
        }
        for item in liveResults where pickedIDs.count < pick {
            if let b = byID[item.0], seenFP.insert(Self.fingerprint(of: b)).inserted {
                pickedIDs.append(item.0)
            }
        }
        let pickedSet = Set(pickedIDs)
        if !pickedSet.isEmpty {
            for idx in bridges.indices {
                if bridges[idx].isCustom { continue }
                bridges[idx].isSelected = pickedSet.contains(bridges[idx].id)
            }
            save()
            return Self.deduplicatedByFingerprint(
                bridges.filter { pickedSet.contains($0.id) }.sorted { a, b in
                    let aFake = (a.latencyMs ?? 999) < 15 && vpnActive
                    let bFake = (b.latencyMs ?? 999) < 15 && vpnActive
                    if aFake != bFake { return !aFake }
                    return (a.latencyMs ?? 9999) < (b.latencyMs ?? 9999)
                }
            )
        }
        save()
        return []
    }

    // MARK: - Concurrent TCP / HTTPS Ping Test

    func testBridges(filter: BridgeTransport = .all, limit: Int = 35, autoSelectBest: Bool = false) async {
        guard !isTesting else { return }
        if AppSettings.shared.failClosedKillSwitch || TorManager.shared.phase.isConnected || TorManager.shared.shouldBlockClearnetRequests || (TorManager.shared.torSessionWanted && !TorManager.shared.hasLiveProxy) {
            lastStatusMessage = "Для прямого пинга мостов отключите Tor / Kill-Switch (защита от утечки IP)."
            Haptics.warning()
            return
        }
        let candidates = Array(bridges.filter { b in
            switch filter { case .all: return true; case .custom: return b.isCustom; default: return b.transport == filter }
        }.prefix(limit))
        guard !candidates.isEmpty else { return }
        isTesting = true; testProgress = 0
        lastStatusMessage = "Тестируем \(candidates.count) мостов…"
        let candidateIDs = Set(candidates.map(\.id))
        for idx in bridges.indices where candidateIDs.contains(bridges[idx].id) { bridges[idx].lastStatus = .testing }

        let total = Double(candidates.count); var done = 0.0
        await withTaskGroup(of: (UUID, Int?).self) { group in
            var it = candidates.makeIterator()
            func next() {
                if let b = it.next() {
                    let id = b.id
                    let copy = b
                    group.addTask { (id, await Self.measureBridgeLatency(copy, timeout: 2.8)) }
                }
            }
            for _ in 0..<min(8, candidates.count) { next() }
            for await (id, rtt) in group {
                done += 1; testProgress = done / total
                if let idx = bridges.firstIndex(where: { $0.id == id }) {
                    bridges[idx].latencyMs = rtt; bridges[idx].lastTestedAt = Date()
                    bridges[idx].lastStatus = rtt != nil ? .online : .offline
                }
                next()
            }
        }
        let vpnActive = TorManager.shared.isExternalVPNActive
        bridges.sort { a, b in
            let r: (TorBridge) -> Int = { $0.isSelected ? 0 : ($0.lastStatus == .online ? 1 : ($0.lastStatus == .offline ? 3 : 2)) }
            let ra = r(a), rb = r(b)
            if ra != rb { return ra < rb }
            let aFake = (a.latencyMs ?? 999) < 15 && vpnActive
            let bFake = (b.latencyMs ?? 999) < 15 && vpnActive
            if aFake != bFake { return !aFake }
            return (a.latencyMs ?? 99_999) < (b.latencyMs ?? 99_999)
        }
        let testedOnline = Self.deduplicatedByFingerprint(
            bridges.filter { candidateIDs.contains($0.id) && $0.lastStatus == .online }.sorted { a, b in
                let aFake = (a.latencyMs ?? 999) < 15 && vpnActive
                let bFake = (b.latencyMs ?? 999) < 15 && vpnActive
                if aFake != bFake { return !aFake }
                return (a.latencyMs ?? 99_999) < (b.latencyMs ?? 99_999)
            }
        )
        if autoSelectBest, !testedOnline.isEmpty {
            let best = Set(testedOnline.prefix(5).map(\.id))
            for idx in bridges.indices { bridges[idx].isSelected = best.contains(bridges[idx].id) }
            lastStatusMessage = "Выбраны лучшие \(best.count) мостов (лучший: \(testedOnline.first?.latencyMs ?? 0) мс)"
            Haptics.success()
        } else if let fastest = testedOnline.first?.latencyMs {
            lastStatusMessage = "Онлайн: \(testedOnline.count)/\(candidates.count) • Лучший: \(fastest) мс"
            Haptics.light()
        } else {
            lastStatusMessage = "Доступных мостов не найдено — попробуйте VPN или Snowflake."
            Haptics.warning()
        }
        isTesting = false; save()
    }

    static func measureBridgeLatency(_ bridge: TorBridge, timeout: TimeInterval) async -> Int? {
        if bridge.transport == .webtunnel,
           let urlToken = bridge.rawLine.split(separator: " ").first(where: { $0.lowercased().hasPrefix("url=") }),
           let rawURL = urlToken.split(separator: "=", maxSplits: 1).last,
           let url = URL(string: String(rawURL)),
           url.scheme?.lowercased() == "https" {
            return await measureWebTunnelHTTPS(url: url, timeout: timeout)
        }
        if bridge.transport == .snowflake,
           let brokerURL = URL(string: "https://snowflake-broker.torproject.net/") {
            return await measureWebTunnelHTTPS(url: brokerURL, timeout: timeout)
        }
        return await measureObfs4Reachability(host: bridge.testHost, port: bridge.testPort, timeout: timeout)
    }

    private static func measureWebTunnelHTTPS(url: URL, timeout: TimeInterval) async -> Int? {
        guard url.scheme?.lowercased() == "https",
              SafeCrossHostRedirectDelegate.isSafeFetchTarget(url, activeHost: nil) else { return nil }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: cfg, delegate: SafeCrossHostRedirectDelegate.shared, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let start = CFAbsoluteTimeGetCurrent()
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        do {
            let (_, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            // Reject captive-portal cross-host redirects and ISP censorship status 451 / 5xx
            if let finalHost = http.url?.host?.lowercased(), let origHost = url.host?.lowercased(), finalHost != origHost {
                return nil
            }
            guard http.statusCode < 500 && http.statusCode != 451 else { return nil }
            return max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
        } catch {
            return nil
        }
    }

    /// Real 2-stage obfs4 check: TCP connect + 220ms socket-survival read to catch DPI RST/EOF sinkholes and fake HTTP error replies
    /// (without sending a raw TLS ClientHello, which real obfs4 servers intentionally drop).
    static func measureObfs4Reachability(host: String, port: UInt16, timeout: TimeInterval) async -> Int? {
        await withCheckedContinuation { continuation in
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { continuation.resume(returning: nil); return }
            let connection = NWConnection(to: NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort), using: .tcp)
            let start = CFAbsoluteTimeGetCurrent()
            let queue = DispatchQueue(label: "darkonion.bridge.ping.\(UUID().uuidString)")
            final class OnceState: @unchecked Sendable {
                private let lock = NSLock(); private var resumed = false; private var isReady = false
                func claim() -> Bool { lock.lock(); defer { lock.unlock() }; guard !resumed else { return false }; resumed = true; return true }
                func markReady() { lock.lock(); isReady = true; lock.unlock() }
                func checkReady() -> Bool { lock.lock(); defer { lock.unlock() }; return isReady }
            }
            let once = OnceState()
            @Sendable func finish(_ value: Int?) { guard once.claim() else { return }; connection.cancel(); continuation.resume(returning: value) }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.markReady()
                    let rtt = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 32) { data, _, isComplete, error in
                        if error != nil || isComplete {
                            finish(nil)
                            return
                        }
                        if let data, let prefix = String(data: data, encoding: .ascii), prefix.hasPrefix("HTTP/") {
                            finish(nil)
                            return
                        }
                        finish(rtt)
                    }
                    queue.asyncAfter(deadline: .now() + 0.22) {
                        finish(rtt)
                    }
                case .failed, .cancelled: finish(nil)
                default: break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                if !once.checkReady() { finish(nil) }
            }
            connection.start(queue: queue)
        }
    }

    static func measureTCPLatency(host: String, port: UInt16, timeout: TimeInterval) async -> Int? {
        await measureObfs4Reachability(host: host, port: port, timeout: timeout)
    }
}
