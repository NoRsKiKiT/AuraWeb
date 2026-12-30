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
    private let moatBuiltinURL = URL(string: "https://bridges.torproject.org/moat/circumvention/builtin")!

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
        if needsBalancedSeed {
            var customs: [TorBridge] = bridges.filter(\.isCustom)
            var existing = Set(customs.map(\.rawLine))
            if bridges.isEmpty {
                for legacyKey in [legacyStorageKeyV3, legacyStorageKeyV2, legacyStorageKeyV1] {
                    if let old = SecureCryptoBox.loadEncrypted([TorBridge].self, forKey: legacyKey) {
                        for b in old where b.isCustom && existing.insert(b.rawLine).inserted {
                            customs.append(b)
                        }
                    }
                }
            }
            seedFromBundle()
            if !customs.isEmpty {
                var customKeys = Set(customs.map { Self.fingerprint(of: $0) })
                let nonDupAutos = bridges.filter { !customKeys.contains(Self.fingerprint(of: $0)) }
                bridges = Self.curateBest(customs + nonDupAutos)
                save()
            }
            UserDefaults.standard.set(true, forKey: balancedMigrationKey)
        } else if bridges.count > Self.maxBestBridges + bridges.filter(\.isCustom).count {
            bridges = Self.curateBest(bridges)
            save()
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

    func seedFromBundle() {
        guard let url = Bundle.main.url(forResource: "bridges_ru", withExtension: nil) ?? Bundle.main.url(forResource: "bridges_ru", withExtension: "txt"),
              let content = try? String(contentsOf: url, encoding: .utf8) else { return }
        let parsed = Self.curateBest(Self.parseBridgeLines(content, isCustom: false))
        guard !parsed.isEmpty else { return }
        bridges = parsed
        // Pre-select balanced mix: 4 obfs4 IPv4 + 2 WebTunnel so Tor survives either DPI or VPN resets
        var pickedO4 = 0, pickedWT = 0
        for idx in bridges.indices {
            if bridges[idx].transport == .obfs4 && pickedO4 < 4 {
                bridges[idx].isSelected = true
                pickedO4 += 1
            } else if bridges[idx].transport == .webtunnel && pickedWT < 2 {
                bridges[idx].isSelected = true
                pickedWT += 1
            }
        }
        lastSourceName = "Лучшие мосты (\(bridges.count))"
        UserDefaults.standard.set(true, forKey: balancedMigrationKey)
        save()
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
        let currentOnlineOrWorked = bridges.filter { $0.isSelected && $0.isEnabled && $0.lastStatus != .offline }.count
        var removed = 0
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
                if currentOnlineOrWorked - removed <= 2 { break }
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
            save()
        }
        return removed
    }

    func pickFailoverBridges(afterFailed current: [TorBridge], network: NetworkKind, preferWebTunnel: Bool = false) -> [TorBridge] {
        for b in current { failedBridgeIDs.insert(b.id) }
        let pool = bridges.filter { $0.isEnabled && !failedBridgeIDs.contains($0.id) && $0.lastStatus != .offline }
        let fallbackPool = pool.isEmpty ? bridges.filter { $0.isEnabled && !failedBridgeIDs.contains($0.id) } : pool
        let preferred = fallbackPool.filter { network == .wifi ? $0.workedOnWifi : $0.workedOnCellular }
        let base = preferred.isEmpty ? fallbackPool : preferred
        let sorted = base.sorted { a, b in
            if preferWebTunnel {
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
        let picked = Self.deduplicatedByFingerprint(bridges.filter { $0.isSelected && $0.isEnabled })
        if !picked.isEmpty { return picked }
        if network == .wifi {
            let wifiBest = Self.deduplicatedByFingerprint(bridges.filter { $0.workedOnWifi && $0.isEnabled })
            if !wifiBest.isEmpty { return Array(wifiBest.prefix(4)) }
        } else if network == .cellular {
            let lteBest = Self.deduplicatedByFingerprint(bridges.filter { $0.workedOnCellular && $0.isEnabled })
            if !lteBest.isEmpty { return Array(lteBest.prefix(4)) }
        }
        let online = Self.deduplicatedByFingerprint(bridges.filter { $0.lastStatus == .online && $0.isEnabled }.sorted { ($0.latencyMs ?? 9999) < ($1.latencyMs ?? 9999) })
        if !online.isEmpty { return Array(online.prefix(4)) }
        let preferObfs4 = AppSettings.shared.preferObfs4OverWebTunnel
        let filtered = Self.deduplicatedByFingerprint(bridges.filter { $0.isEnabled && $0.transport == (preferObfs4 ? .obfs4 : .webtunnel) })
        return Array((filtered.isEmpty ? Self.deduplicatedByFingerprint(bridges) : filtered).prefix(4))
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
        case "meek_lite", "meek": transport = .vanilla; addressToken = tokens[1]
        default: transport = .vanilla; addressToken = tokens[0]
        }
        var (testHost, testPort) = splitHostPort(addressToken)
        var displayAddress = addressToken
        if transport == .webtunnel,
           let urlToken = tokens.first(where: { $0.lowercased().hasPrefix("url=") }),
           let urlStr = urlToken.split(separator: "=", maxSplits: 1).last,
           let parsedURL = URL(string: String(urlStr)),
           let realHost = parsedURL.host, !realHost.isEmpty {
            testHost = realHost
            testPort = UInt16(parsedURL.port ?? (parsedURL.scheme == "http" ? 80 : 443))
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
        let existing = Set(bridges.map(\.rawLine))
        var added = 0
        for var b in parsed where !existing.contains(b.rawLine) {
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
        isUpdating = true
        lastStatusMessage = "Загружаем свежие мосты…"
        defer { isUpdating = false }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var merged: [TorBridge] = []
        var sourcesHit: [String] = []

        let customTrimmed = (customURLString ?? AppSettings.shared.bridgeFeedURL).trimmingCharacters(in: .whitespacesAndNewlines)
        if !customTrimmed.isEmpty, let customURL = URL(string: customTrimmed), ["https", "http"].contains(customURL.scheme?.lowercased() ?? "") {
            if let text = await fetchText(url: customURL, session: session) {
                let parsed = Self.parseBridgeLines(text, isCustom: true)
                if !parsed.isEmpty { merged.append(contentsOf: parsed); sourcesHit.append("Свой URL") }
            }
        }
        for mirror in defaultMirrors {
            if sourcesHit.contains(where: { $0.hasPrefix("GitLab") }) && mirror.name.hasPrefix("GitHub") { continue }
            guard let url = URL(string: mirror.url), let text = await fetchText(url: url, session: session) else { continue }
            let parsed = Self.parseBridgeLines(text, isCustom: false)
            if !parsed.isEmpty { merged.append(contentsOf: parsed); sourcesHit.append(mirror.name) }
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
        let prevMap = Dictionary(bridges.map { ($0.rawLine, $0) }, uniquingKeysWith: { a, _ in a })
        var dedup = Set<String>()
        var nextList: [TorBridge] = []
        for c in customs where dedup.insert(Self.fingerprint(of: c)).inserted { nextList.append(c) }
        for var b in merged where dedup.insert(Self.fingerprint(of: b)).inserted {
            if let prev = prevMap[b.rawLine] {
                b.isSelected = prev.isSelected; b.latencyMs = prev.latencyMs
                b.lastStatus = prev.lastStatus; b.lastTestedAt = prev.lastTestedAt
                b.workedOnWifi = prev.workedOnWifi; b.workedOnCellular = prev.workedOnCellular
            }
            nextList.append(b)
        }
        nextList = Self.curateBest(nextList)
        if !nextList.contains(where: \.isSelected) {
            var c = 0
            for i in nextList.indices where nextList[i].transport == .obfs4 && c < 6 { nextList[i].isSelected = true; c += 1 }
        }
        bridges = nextList
        lastUpdatedAt = Date()
        lastSourceName = sourcesHit.first ?? "Сеть"
        lastStatusMessage = "Обновлено: \(bridges.count) лучших (\(sourcesHit.joined(separator: ", ")))"
        save()
        if !silent { Haptics.success() }
    }

    private func fetchText(url: URL, session: URLSession) async -> String? {
        guard let (data, resp) = try? await session.data(from: url),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func fetchMoatBuiltin(session: URLSession) async -> [TorBridge]? {
        guard let (data, resp) = try? await session.data(from: moatBuiltinURL),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: [String]] else { return nil }
        var lines: [String] = []
        for key in ["obfs4", "webtunnel", "snowflake"] { if let list = json[key] { lines.append(contentsOf: list) } }
        return Self.parseBridgeLines(lines.joined(separator: "\n"), isCustom: false)
    }

    // MARK: - Fast Auto Pre-Flight Selector

    func quickSelectReachableBridges(limit: Int = 18, pick: Int = 6) async -> [TorBridge] {
        let currentKey = "\(TorManager.shared.currentNetworkKind.rawValue)|\(TorManager.shared.detectedVPNInterface)|\(TorManager.shared.isExternalVPNActive)"
        if lastQuickTestNetworkKey == currentKey {
            // Reuse recent verified results (under 5 min) only on the exact same network/VPN interface
            let freshCutoff = Date().addingTimeInterval(-300)
            let vpnActive = TorManager.shared.isExternalVPNActive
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
                for b in recentlyOnline where b.transport == .obfs4 && picked.count < 4 { picked.append(b) }
                var wt = 0
                for b in recentlyOnline where b.transport == .webtunnel && wt < 2 {
                    if !picked.contains(where: { $0.id == b.id }) { picked.append(b); wt += 1 }
                }
                for b in recentlyOnline where !picked.contains(where: { $0.id == b.id }) && picked.count < pick {
                    picked.append(b)
                }
                return Self.deduplicatedByFingerprint(picked)
            }
        }
        lastQuickTestNetworkKey = currentKey

        let customPool = bridges.filter { $0.isEnabled && $0.isCustom }
        let obfs4Pool = bridges.filter { $0.isEnabled && !$0.isCustom && $0.transport == .obfs4 }
            .sorted { ($0.latencyMs ?? 9999) < ($1.latencyMs ?? 9999) }
        let wtPool = bridges.filter { $0.isEnabled && !$0.isCustom && $0.transport == .webtunnel }
            .sorted { ($0.latencyMs ?? 9999) < ($1.latencyMs ?? 9999) }
        let wtTake = min(6, wtPool.count)
        let obfs4Take = max(0, limit - customPool.count - wtTake)
        let sample = Self.deduplicatedByFingerprint(
            customPool + Array(obfs4Pool.prefix(obfs4Take)) + Array(wtPool.prefix(wtTake))
        )
        guard !sample.isEmpty else { return [] }

        var liveResults: [(UUID, BridgeTransport, Int)] = []
        await withTaskGroup(of: (UUID, BridgeTransport, Int?).self) { group in
            for b in sample {
                let id = b.id
                let tr = b.transport
                let bridgeCopy = b
                group.addTask { (id, tr, await Self.measureBridgeLatency(bridgeCopy, timeout: 2.2)) }
            }
            for await (id, tr, rtt) in group {
                if let idx = bridges.firstIndex(where: { $0.id == id }) {
                    bridges[idx].latencyMs = rtt
                    bridges[idx].lastTestedAt = Date()
                    bridges[idx].lastStatus = rtt != nil ? .online : .offline
                }
                if let rtt { liveResults.append((id, tr, rtt)) }
            }
        }
        let vpnActive = TorManager.shared.isExternalVPNActive
        liveResults.sort { a, b in
            let aFake = a.2 < 15 && vpnActive
            let bFake = b.2 < 15 && vpnActive
            if aFake != bFake { return !aFake }
            return a.2 < b.2
        }
        // Pick balanced live mix: up to 4 obfs4 + up to 2 WebTunnel (fill remainder with fastest)
        var pickedIDs: [UUID] = []
        for item in liveResults where item.1 == .obfs4 && pickedIDs.count < 4 { pickedIDs.append(item.0) }
        var wtCount = 0
        for item in liveResults where item.1 == .webtunnel && wtCount < 2 {
            pickedIDs.append(item.0); wtCount += 1
        }
        for item in liveResults where !pickedIDs.contains(item.0) && pickedIDs.count < pick {
            pickedIDs.append(item.0)
        }
        let pickedSet = Set(pickedIDs)
        if !pickedSet.isEmpty {
            for idx in bridges.indices {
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
        let candidates = Array(bridges.filter { b in
            switch filter { case .all: return true; case .custom: return b.isCustom; default: return b.transport == filter }
        }.prefix(limit))
        guard !candidates.isEmpty else { return }
        isTesting = true; testProgress = 0
        lastStatusMessage = "Тестируем \(candidates.count) мостов…"
        let ids = Set(candidates.map(\.id))
        for idx in bridges.indices where ids.contains(bridges[idx].id) { bridges[idx].lastStatus = .testing }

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
        let online = bridges.filter { $0.lastStatus == .online }.sorted { a, b in
            let aFake = (a.latencyMs ?? 999) < 15 && vpnActive
            let bFake = (b.latencyMs ?? 999) < 15 && vpnActive
            if aFake != bFake { return !aFake }
            return (a.latencyMs ?? 99_999) < (b.latencyMs ?? 99_999)
        }
        if autoSelectBest, !online.isEmpty {
            let best = Set(online.prefix(5).map(\.id))
            for idx in bridges.indices { bridges[idx].isSelected = best.contains(bridges[idx].id) }
            lastStatusMessage = "Выбраны лучшие \(best.count) мостов (лучший: \(online.first?.latencyMs ?? 0) мс)"
            Haptics.success()
        } else if let fastest = online.first?.latencyMs {
            lastStatusMessage = "Онлайн: \(online.count)/\(candidates.count) • Лучший: \(fastest) мс"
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
           let url = URL(string: String(rawURL)) {
            return await measureWebTunnelHTTPS(url: url, timeout: timeout)
        }
        if bridge.transport == .snowflake,
           let brokerURL = URL(string: "https://snowflake-broker.torproject.net/") {
            return await measureWebTunnelHTTPS(url: brokerURL, timeout: timeout)
        }
        return await measureObfs4Reachability(host: bridge.testHost, port: bridge.testPort, timeout: timeout)
    }

    private static func measureWebTunnelHTTPS(url: URL, timeout: TimeInterval) async -> Int? {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: cfg)
        defer { session.finishTasksAndInvalidate() }
        let start = CFAbsoluteTimeGetCurrent()
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        do {
            let (_, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            // WebTunnel / Snowflake broker return 2xx/400/404/405/426 when TLS+server are genuinely healthy; reject 5xx
            guard http.statusCode < 500 else { return nil }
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
                private let lock = NSLock(); private var resumed = false
                func claim() -> Bool { lock.lock(); defer { lock.unlock() }; guard !resumed else { return false }; resumed = true; return true }
            }
            let once = OnceState()
            @Sendable func finish(_ value: Int?) { guard once.claim() else { return }; connection.cancel(); continuation.resume(returning: value) }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    let rtt = max(1, Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded()))
                    // Verify socket stays open for 220ms and isn't immediately reset/EOF'd by DPI or returning plaintext HTTP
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
            queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
            connection.start(queue: queue)
        }
    }

    static func measureTCPLatency(host: String, port: UInt16, timeout: TimeInterval) async -> Int? {
        await measureObfs4Reachability(host: host, port: port, timeout: timeout)
    }
}
