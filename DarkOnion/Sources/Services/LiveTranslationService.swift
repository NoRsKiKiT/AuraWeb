import Foundation
import NaturalLanguage

/// High-accuracy batch translator combining:
/// - On-device Apple Neural Engine Translation (when language pack installed)
/// - Whole-batch NaturalLanguage source detection so short lines inherit page/comic language
/// - ALL-CAPS comic lettering normalization to sentence case for dramatically better MT fluency
/// - Parallel Chrome-protocol JSON batching + GTX / MyMemory fallbacks with Latin-leak retry
actor LiveTranslationService {
    static let shared = LiveTranslationService()

    private var cache: [String: String] = [:]
    private let fastSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 3.6
        cfg.timeoutIntervalForResource = 6.0
        cfg.httpMaximumConnectionsPerHost = 10
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg, delegate: SafeCrossHostRedirectDelegate.shared, delegateQueue: nil)
    }()
    private let directSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 9.0
        cfg.timeoutIntervalForResource = 15.0
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg, delegate: SafeCrossHostRedirectDelegate.shared, delegateQueue: nil)
    }()
    private var cachedTorGen: UUID?
    private var cachedTorSession: URLSession?
    private var lastFallbackWarningAt: Date = .distantPast

    func clearCache() {
        cache.removeAll()
        cachedTorSession?.invalidateAndCancel()
        cachedTorSession = nil
        cachedTorGen = nil
    }

    func translateBatchStrict(
        _ texts: [String],
        target: String = "ru",
        sourceHint: String? = nil,
        useTor: Bool = false,
        accurate: Bool = true
    ) async -> (texts: [String], translatedFlags: [Bool]) {
        guard !texts.isEmpty else { return ([], []) }
        let cappedTexts = texts.count > 200 ? Array(texts.prefix(200)) : texts
        var output = cappedTexts
        var flags = [Bool](repeating: false, count: cappedTexts.count)
        var uniqueToIndices: [String: [Int]] = [:]
        var uniqueOrder: [String] = []

        for (i, raw) in cappedTexts.enumerated() {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, shouldTranslate(trimmed, target: target) else { continue }
            let key = "\(target)|\(accurate ? "a" : "f")|\(trimmed)"
            if let hit = cache[key] {
                output[i] = Self.applyOriginalPadding(from: raw, translated: hit)
                flags[i] = true
            } else {
                if uniqueToIndices[trimmed] == nil {
                    uniqueToIndices[trimmed] = [i]
                    uniqueOrder.append(trimmed)
                } else {
                    uniqueToIndices[trimmed]?.append(i)
                }
            }
        }

        guard !uniqueOrder.isEmpty else { return (output, flags) }

        let detectedBatchSource = Self.detectSourceLanguage(hint: sourceHint, texts: uniqueOrder)
        let normalizedOrder = uniqueOrder.map { Self.normalizeComicCase($0) }
        var origByNormalizedIndex: [String] = uniqueOrder

        let (blockClearnet, torWanted) = await MainActor.run {
            (
                TorManager.shared.shouldBlockClearnetRequests,
                TorManager.shared.torSessionWanted || TorManager.shared.phase.isConnected || TorManager.shared.phase.isConnecting
            )
        }
        let protectedMode = useTor || torWanted || blockClearnet

        // Always prefer Apple's native on-device Neural Engine Translation when pack is already installed (zero network leak!)
        var nativeOutcome: AppleTranslationBridge.NativeTranslateOutcome?
        if accurate || protectedMode {
            let outcome = await AppleTranslationBridge.shared.translateWithOutcome(
                normalizedOrder,
                sourceHint: detectedBatchSource == "auto" ? nil : detectedBatchSource,
                target: target,
                allowAutoPrepare: false
            )
            nativeOutcome = outcome
            if case .translated(let nativeTranslated) = outcome, nativeTranslated.count == uniqueOrder.count {
                var remainingIndices: [Int] = []
                for idx in 0..<uniqueOrder.count {
                    let clean = nativeTranslated[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                    let orig = origByNormalizedIndex[idx]
                    if !clean.isEmpty && !Self.looksUntranslated(original: orig, candidate: clean, target: target) {
                        cache["\(target)|\(accurate ? "a" : "f")|\(orig)"] = clean
                        if let outIndices = uniqueToIndices[orig] {
                            for outIdx in outIndices {
                                output[outIdx] = Self.applyOriginalPadding(from: cappedTexts[outIdx], translated: clean)
                                flags[outIdx] = true
                            }
                        }
                    } else if protectedMode {
                        // In protected/on-device mode, do NOT draw untranslated flags on proper nouns/brands,
                        // and do NOT falsely claim the language pack is missing!
                        if let outIndices = uniqueToIndices[orig] {
                            for outIdx in outIndices where !clean.isEmpty && clean.lowercased() != orig.lowercased() {
                                output[outIdx] = Self.applyOriginalPadding(from: cappedTexts[outIdx], translated: clean)
                                flags[outIdx] = true
                            }
                        }
                    } else {
                        remainingIndices.append(idx)
                    }
                }
                if protectedMode || remainingIndices.isEmpty { return (output, flags) }
                origByNormalizedIndex = remainingIndices.map { uniqueOrder[$0] }
            }
        }

        // In Tor or Kill Switch mode, never silently leak page text to external HTTP translation APIs.
        if protectedMode {
            if case .packNotInstalled(let srcCode, let tgtCode) = nativeOutcome,
               Date().timeIntervalSince(lastFallbackWarningAt) > 25 {
                lastFallbackWarningAt = Date()
                await MainActor.run {
                    let torWarn = (useTor || torWanted)
                        ? L10n.t(" (Tor активен — внешний перевод заблокирован)", " (Tor active — external translation blocked)")
                        : ""
                    BrowserStore.shared.showToast(
                        L10n.t(
                            "Требуется пакет Apple \(srcCode)→\(tgtCode)\(torWarn)",
                            "Apple \(srcCode)→\(tgtCode) pack required\(torWarn)"
                        ),
                        symbol: "arrow.down.circle",
                        style: .warning
                    )
                }
            }
            return (output, flags)
        }

        let session = await activeSession(useTor: useTor, accurate: accurate)
        guard let session else { return (output, flags) }

        let sendTexts = origByNormalizedIndex.map { Self.normalizeComicCase($0) }
        let chunks = Self.buildChunks(
            originals: origByNormalizedIndex,
            sendTexts: sendTexts,
            maxItems: accurate ? 24 : 80,
            maxChars: accurate ? 2600 : 7200
        )
        let maxConcurrent = useTor ? (accurate ? 2 : 4) : (accurate ? 6 : 10)

        await withTaskGroup(of: [(String, String)].self) { group in
            var iterator = chunks.makeIterator()
            func launchNext() {
                guard let chunk = iterator.next() else { return }
                group.addTask {
                    await self.translateChunk(
                        chunk,
                        sourceLang: detectedBatchSource,
                        target: target,
                        session: session,
                        accurate: accurate
                    )
                }
            }
            for _ in 0..<min(maxConcurrent, chunks.count) { launchNext() }
            for await resolved in group {
                for (orig, translated) in resolved {
                    let clean = Self.decodeBasicHTMLEntities(translated).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !clean.isEmpty, clean.lowercased() != orig.lowercased() else { continue }
                    cache["\(target)|\(accurate ? "a" : "f")|\(orig)"] = clean
                    if let indices = uniqueToIndices[orig] {
                        for idx in indices {
                            output[idx] = Self.applyOriginalPadding(from: cappedTexts[idx], translated: clean)
                            flags[idx] = true
                        }
                    }
                }
                launchNext()
            }
        }
        if cache.count > 8000 {
            cache.removeAll(keepingCapacity: true)
        }
        return (output, flags)
    }

    func translateBatch(_ texts: [String], target: String = "ru", sourceHint: String? = nil, useTor: Bool = false, accurate: Bool = true) async -> [String] {
        await translateBatchStrict(texts, target: target, sourceHint: sourceHint, useTor: useTor, accurate: accurate).texts
    }

    // MARK: - Source Detection & Comic Case Normalization

    private static func detectSourceLanguage(hint: String?, texts: [String]) -> String {
        if let hint, !hint.isEmpty, hint != "auto" {
            return hint.hasPrefix("zh") ? "zh-CN" : String(hint.prefix(2)).lowercased()
        }
        let sample = texts
            .prefix(28)
            .map { normalizeComicCase($0) }
            .joined(separator: " ")
            .prefix(1400)
        guard sample.count >= 8 else { return "auto" }
        let rec = NLLanguageRecognizer()
        rec.processString(String(sample))
        guard let lang = rec.dominantLanguage, lang != .undetermined else { return "auto" }
        let hyp = rec.languageHypotheses(withMaximum: 1)
        let conf = hyp[lang] ?? 0
        guard conf >= 0.42 else { return "auto" }
        let raw = lang.rawValue.lowercased()
        if raw.hasPrefix("zh") { return "zh-CN" }
        if let base = raw.split(separator: "-").first, base.count == 2 {
            return String(base)
        }
        return "auto"
    }

    private static let knownAcronyms: Set<String> = [
        "URL", "API", "PDF", "VPN", "TOR", "DNS", "SSL", "TLS", "CSS", "HTML",
        "HTTP", "HTTPS", "JSON", "XML", "FAQ", "IOS", "MAC", "USB", "CPU", "GPU",
        "RAM", "SSD", "DVD", "GPS", "VIP", "PRO", "MAX", "HDR", "FPS", "ID",
        "UI", "UX", "AI", "RU", "EN", "US", "EU", "UK", "TV", "HD", "GIF", "PNG", "JPG"
    ]

    private static func decodeBasicHTMLEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var s = text
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
        if let re = try? NSRegularExpression(pattern: "&#(\\d+);") {
            let matches = re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed()
            for m in matches {
                if let codeRange = Range(m.range(at: 1), in: s),
                   let fullRange = Range(m.range, in: s),
                   let scalarVal = UInt32(s[codeRange]),
                   let scalar = UnicodeScalar(scalarVal) {
                    s.replaceSubrange(fullRange, with: String(scalar))
                }
            }
        }
        return s
    }

    /// Converts SHOUTING ALL-CAPS comic text ("SOLO UN DÍA, TE VAS", "WAIT!", "STOP") to natural Sentence case
    /// so neural translators recognize grammar and vocabulary instead of treating words as acronyms.
    private static func normalizeComicCase(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let alphaOnly = trimmed.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)).uppercased()
        if knownAcronyms.contains(alphaOnly) { return trimmed }
        let letters = trimmed.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard letters.count >= 3 else { return trimmed }
        let upperCount = letters.filter { CharacterSet.uppercaseLetters.contains($0) }.count
        guard Double(upperCount) / Double(letters.count) >= 0.80 else { return trimmed }

        let lowered = trimmed.lowercased()
        var result = ""
        var capitalizeNext = true
        for ch in lowered {
            if capitalizeNext && ch.isLetter {
                result.append(contentsOf: String(ch).uppercased())
                capitalizeNext = false
            } else {
                result.append(ch)
                if ch == "." || ch == "!" || ch == "?" || ch == "\n" {
                    capitalizeNext = true
                }
            }
        }
        return result
    }

    private static func looksUntranslated(original: String, candidate: String, target: String) -> Bool {
        let origTrim = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let candTrim = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if candTrim.isEmpty { return true }
        let unchanged = candTrim.lowercased() == origTrim.lowercased()
        if target == "ru" || target == "uk" {
            if origTrim.count >= 3 && unchanged { return true }
            let letters = candTrim.unicodeScalars.filter { CharacterSet.letters.contains($0) }
            if letters.count >= 6 {
                let latin = letters.filter { (0x0041...0x024F).contains($0.value) }.count
                if Double(latin) / Double(letters.count) > 0.55 { return true }
            }
        } else if origTrim.count >= 6 && unchanged {
            return true
        }
        return false
    }

    private static func applyOriginalPadding(from original: String, translated: String) -> String {
        let leadCount = original.prefix(while: { $0.isWhitespace || $0.isNewline }).count
        let trailCount = original.reversed().prefix(while: { $0.isWhitespace || $0.isNewline }).count
        if leadCount == 0 && trailCount == 0 { return translated }
        let lead = leadCount > 0 ? String(original.prefix(leadCount)) : ""
        let trail = trailCount > 0 ? String(original.suffix(trailCount)) : ""
        return lead + translated + trail
    }

    private struct TextChunk: Sendable {
        let originals: [String]
        let sendTexts: [String]
    }

    private static func buildChunks(originals: [String], sendTexts: [String], maxItems: Int, maxChars: Int) -> [TextChunk] {
        var result: [TextChunk] = []
        var curOrig: [String] = []
        var curSend: [String] = []
        var curLen = 0
        for (orig, send) in zip(originals, sendTexts) {
            let addLen = send.utf8.count + 4
            if !curSend.isEmpty && (curSend.count >= maxItems || curLen + addLen > maxChars) {
                result.append(TextChunk(originals: curOrig, sendTexts: curSend))
                curOrig = []
                curSend = []
                curLen = 0
            }
            curOrig.append(orig)
            curSend.append(send)
            curLen += addLen
        }
        if !curSend.isEmpty {
            result.append(TextChunk(originals: curOrig, sendTexts: curSend))
        }
        return result
    }

    private func translateChunk(
        _ chunk: TextChunk,
        sourceLang: String,
        target: String,
        session: URLSession,
        accurate: Bool
    ) async -> [(String, String)] {
        if let arr = await fetchChromeExBatch(texts: chunk.sendTexts, source: sourceLang, target: target, session: session),
           arr.count == chunk.originals.count {
            var out: [(String, String)] = []
            out.reserveCapacity(chunk.originals.count)
            var missed: [(String, String)] = []
            for i in 0..<chunk.originals.count {
                let orig = chunk.originals[i]
                let send = chunk.sendTexts[i]
                let clean = arr[i].trimmingCharacters(in: .whitespacesAndNewlines)
                if !Self.looksUntranslated(original: send, candidate: clean, target: target) {
                    out.append((orig, clean))
                } else if accurate {
                    missed.append((orig, send))
                } else if !clean.isEmpty {
                    out.append((orig, clean))
                }
            }
            if accurate && !missed.isEmpty {
                let extras = await fallbackTranslateItems(missed, source: sourceLang, target: target, session: session, allowMyMemory: true)
                out.append(contentsOf: extras)
            }
            return out
        }

        let pairs = Array(zip(chunk.originals, chunk.sendTexts))
        return await fallbackTranslateItems(pairs, source: sourceLang, target: target, session: session, allowMyMemory: accurate)
    }

    private func fallbackTranslateItems(
        _ items: [(String, String)],
        source: String,
        target: String,
        session: URLSession,
        allowMyMemory: Bool
    ) async -> [(String, String)] {
        let maxConcurrent = session.configuration.proxyConfigurations.isEmpty ? 4 : 2
        var out: [(String, String)] = []
        await withTaskGroup(of: (String, String)?.self) { group in
            var it = items.makeIterator()
            func enqueueNext() {
                guard let (orig, send) = it.next() else { return }
                group.addTask {
                    var single = await self.fetchGoogleGtxSingle(text: send, source: source, target: target, session: session)
                    if (single == nil || Self.looksUntranslated(original: send, candidate: single ?? "", target: target)),
                       source != "auto" {
                        if let retry = await self.fetchGoogleGtxSingle(text: send, source: "auto", target: target, session: session),
                           !retry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            single = retry
                        }
                    }
                    if (single == nil || Self.looksUntranslated(original: send, candidate: single ?? "", target: target)) && allowMyMemory {
                        if let mm = await self.fetchMyMemory(text: send, source: source, target: target, session: session) {
                            let cleanMM = Self.decodeBasicHTMLEntities(mm).trimmingCharacters(in: .whitespacesAndNewlines)
                            if !cleanMM.isEmpty && !Self.looksUntranslated(original: send, candidate: cleanMM, target: target) {
                                single = cleanMM
                            }
                        }
                    }
                    guard let clean = single?.trimmingCharacters(in: .whitespacesAndNewlines), !clean.isEmpty else {
                        return nil
                    }
                    return (orig, clean)
                }
            }
            for _ in 0..<min(maxConcurrent, items.count) { enqueueNext() }
            for await pair in group {
                if let pair { out.append(pair) }
                enqueueNext()
            }
        }
        return out
    }

    private func shouldTranslate(_ text: String, target: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard letters.count >= 2 else { return false }
        if target == "ru" || target == "uk" {
            let cyr = letters.filter { (0x0400...0x04FF).contains($0.value) }.count
            if Double(cyr) / Double(max(1, letters.count)) > 0.72 { return false }
        }
        return true
    }

    private func activeSession(useTor: Bool, accurate: Bool) async -> URLSession? {
        let (gen, proxy, hasLiveProxy, blockClearnet) = await MainActor.run {
            (
                TorManager.shared.proxyGeneration,
                TorManager.shared.activeProxyConfiguration,
                TorManager.shared.hasLiveProxy,
                TorManager.shared.shouldBlockClearnetRequests
            )
        }
        guard useTor else {
            return blockClearnet ? nil : (accurate ? directSession : fastSession)
        }
        guard hasLiveProxy, let proxy else {
            return nil
        }
        if cachedTorGen == gen, let existing = cachedTorSession {
            return existing
        }
        cachedTorSession?.finishTasksAndInvalidate()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = accurate ? 16 : 9
        cfg.timeoutIntervalForResource = accurate ? 26 : 14
        cfg.httpMaximumConnectionsPerHost = accurate ? 4 : 6
        cfg.proxyConfigurations = [proxy]
        let created = URLSession(configuration: cfg, delegate: SafeCrossHostRedirectDelegate.shared, delegateQueue: nil)
        cachedTorGen = gen
        cachedTorSession = created
        return created
    }

    private func fetchChromeExBatch(texts: [String], source: String, target: String, session: URLSession) async -> [String]? {
        guard let url = URL(string: "https://translate.googleapis.com/translate_a/t?client=dict-chrome-ex&sl=\(source)&tl=\(target)") else {
            return nil
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        var bodyParts: [String] = []
        bodyParts.reserveCapacity(texts.count)
        for t in texts {
            guard let enc = t.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            bodyParts.append("q=\(enc)")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_4 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        req.httpBody = Data(bodyParts.joined(separator: "&").utf8)

        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let raw = try JSONSerialization.jsonObject(with: data) as? [Any] else { return nil }
            var results: [String] = []
            results.reserveCapacity(raw.count)
            for elem in raw {
                if let pair = elem as? [Any], let first = pair.first as? String {
                    results.append(first)
                } else if let str = elem as? String {
                    results.append(str)
                } else {
                    results.append("")
                }
            }
            return results
        } catch {
            return nil
        }
    }

    private func fetchGoogleGtxSingle(text: String, source: String, target: String, session: URLSession) async -> String? {
        guard let url = URL(string: "https://translate.googleapis.com/translate_a/single?client=gtx&sl=\(source)&tl=\(target)&dt=t") else {
            return nil
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data("q=\(encoded)".utf8)
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let root = try JSONSerialization.jsonObject(with: data) as? [Any],
                  let sentences = root.first as? [Any] else { return nil }
            var acc = ""
            for s in sentences {
                if let pair = s as? [Any], let seg = pair.first as? String { acc += seg }
            }
            return acc.isEmpty ? nil : acc
        } catch {
            return nil
        }
    }

    private func fetchMyMemory(text: String, source: String, target: String, session: URLSession) async -> String? {
        guard text.count <= 450,
              var comps = URLComponents(string: "https://api.mymemory.translated.net/get") else { return nil }
        let srcPair = (source == "auto" || source.isEmpty) ? "autodetect" : source
        comps.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "\(srcPair)|\(target)")
        ]
        guard let url = comps.url else { return nil }
        do {
            let (data, resp) = try await session.data(from: url)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  (json["responseStatus"] as? Int) == 200,
                  (json["quotaFinished"] as? Bool) != true,
                  let rd = json["responseData"] as? [String: Any],
                  let t = rd["translatedText"] as? String,
                  !t.uppercased().contains("MYMEMORY WARNING") else { return nil }
            return t
        } catch {
            return nil
        }
    }
}
