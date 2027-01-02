import Foundation
import SwiftUI
import UIKit
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif

/// On-device Apple Neural Engine translation bridge (same Translation engine as Safari).
/// Resolves ANY source language dynamically against all regional variants in
/// `LanguageAvailability().supportedLanguages` so downloaded packs are never falsely reported missing.
@MainActor
final class AppleTranslationBridge: ObservableObject {
    static let shared = AppleTranslationBridge()

    enum PackAvailability: Equatable {
        case installed
        case supported
        case unsupported
        case unavailable
    }

    enum NativeTranslateOutcome {
        case translated([String])
        case packNotInstalled(source: String, target: String)
        case unsupportedPair
        case failed(String)
    }

    struct PendingJob {
        let id: UUID
        let texts: [String]
        let sourceLang: Locale.Language
        let targetLang: Locale.Language
        let pairKey: String
        let prepareOnly: Bool
        let completion: (NativeTranslateOutcome) -> Void
    }

    struct PendingPackPrompt: Identifiable, Equatable {
        let id = UUID()
        let source: String
        let target: String
    }

    @Published var isPackInstalledForCurrentTarget: Bool = false
    @Published var isCheckingPack: Bool = false
    @Published var packStatusByTarget: [String: PackAvailability] = [:]
    @Published var lastPackError: String?
    @Published var pendingPackDownloadPrompt: PendingPackPrompt?
    @Published var activeJobToken: UUID = UUID()
    @Published var activeSourceID: String = "en"
    @Published var activeTargetID: String = "ru"

    private var queue: [PendingJob] = []
    private var isProcessing = false
    private var cachedInstalledPairs: [String: (status: PackAvailability, checkedAt: Date, src: Locale.Language, tgt: Locale.Language)] = [:]
    private var cachedSupportedLanguages: [Locale.Language] = []
    private var autoPromptedPairs: Set<String> = []
    private var activePairKey: String = ""
    private var jobTimeoutTask: Task<Void, Never>?
    private nonisolated(unsafe) var activeObserver: NSObjectProtocol?

    private init() {
        activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.invalidateNegativeCache()
            }
        }
    }

    deinit {
        if let activeObserver {
            NotificationCenter.default.removeObserver(activeObserver)
        }
    }

    func invalidateNegativeCache() {
        cachedInstalledPairs = cachedInstalledPairs.filter { $0.value.status == .installed }
    }

    static func detectDominantLanguage(in texts: [String]) -> String {
        let normalized = texts.prefix(32).map { line -> String in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            let letters = trimmed.unicodeScalars.filter { CharacterSet.letters.contains($0) }
            guard letters.count >= 4 else { return trimmed }
            let upper = letters.filter { CharacterSet.uppercaseLetters.contains($0) }.count
            return Double(upper) / Double(letters.count) >= 0.78 ? trimmed.lowercased() : trimmed
        }
        let sample = normalized.joined(separator: " ").prefix(1600)
        guard !sample.isEmpty else { return "en" }
        let rec = NLLanguageRecognizer()
        rec.processString(String(sample))
        if let lang = rec.dominantLanguage, lang != .undetermined {
            let code = lang.rawValue.lowercased()
            if code.hasPrefix("zh-hant") || code.hasPrefix("zh-tw") || code.hasPrefix("zh-hk") {
                return "zh-Hant"
            }
            if code.hasPrefix("zh") { return "zh-Hans" }
            if let base = code.split(separator: "-").first {
                return String(base)
            }
            return code
        }
        return "en"
    }

    #if canImport(Translation)
    @available(iOS 18.0, *)
    private func loadSupportedLanguages(using avail: LanguageAvailability) async -> [Locale.Language] {
        if !cachedSupportedLanguages.isEmpty {
            return cachedSupportedLanguages
        }
        let langs = await avail.supportedLanguages
        if !langs.isEmpty {
            cachedSupportedLanguages = langs
        }
        return langs
    }

    /// Returns ALL matching `Locale.Language` candidates (e.g. `en-US`, `en-GB`, `en`) so we detect
    /// whichever regional pack is actually installed on the device instead of checking only one hardcoded locale.
    @available(iOS 18.0, *)
    private func candidateLanguages(for raw: String, in supported: [Locale.Language]) -> [Locale.Language] {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
        let lower = cleaned.lowercased()
        guard !lower.isEmpty, lower != "auto" else {
            return candidateLanguages(for: "en", in: supported)
        }
        let normalized: String
        if lower == "zh-cn" || lower == "zh-sg" || lower == "zh" {
            normalized = "zh-Hans"
        } else if lower == "zh-tw" || lower == "zh-hk" || lower == "zh-mo" {
            normalized = "zh-Hant"
        } else {
            normalized = cleaned
        }

        var out: [Locale.Language] = []
        var seen = Set<String>()
        func add(_ lang: Locale.Language) {
            let key = lang.minimalIdentifier.lowercased()
            if seen.insert(key).inserted { out.append(lang) }
        }

        // Exact match first
        for l in supported where l.minimalIdentifier.lowercased() == normalized.lowercased() {
            add(l)
        }
        // Specific Chinese script match
        if normalized.lowercased().hasPrefix("zh-hant") {
            for l in supported where l.languageCode?.identifier == "zh" && l.script?.identifier == "Hant" { add(l) }
        } else if normalized.lowercased().hasPrefix("zh-hans") {
            for l in supported where l.languageCode?.identifier == "zh" && l.script?.identifier == "Hans" { add(l) }
        } else {
            let wanted = Locale.Language(identifier: normalized)
            if let base = wanted.languageCode?.identifier.lowercased() {
                // Base without region first, then preferred US/RU variants, then any other regional variant
                for l in supported where l.languageCode?.identifier.lowercased() == base && l.region == nil { add(l) }
                for l in supported where l.languageCode?.identifier.lowercased() == base { add(l) }
            }
        }
        if out.isEmpty {
            add(Locale.Language(identifier: normalized))
        }
        return out
    }

    @available(iOS 18.0, *)
    private func resolveBestPair(
        rawSource: String,
        rawTarget: String,
        sampleText: String?,
        using avail: LanguageAvailability
    ) async -> (status: PackAvailability, src: Locale.Language, tgt: Locale.Language) {
        let supported = await loadSupportedLanguages(using: avail)
        let srcCandidates = candidateLanguages(for: rawSource, in: supported)
        let tgtCandidates = candidateLanguages(for: rawTarget, in: supported)
        let primarySrc = srcCandidates[0]
        let primaryTgt = tgtCandidates[0]

        let cacheKey = "\(primarySrc.languageCode?.identifier ?? rawSource)->\(primaryTgt.languageCode?.identifier ?? rawTarget)"
        if let cached = cachedInstalledPairs[cacheKey] {
            let ttl: TimeInterval = (cached.status == .installed) ? 300 : 5
            if Date().timeIntervalSince(cached.checkedAt) < ttl {
                return (cached.status, cached.src, cached.tgt)
            }
        }

        // Check every regional pair candidate to find whichever pack is ACTUALLY downloaded on this iPhone!
        var foundSupported: (Locale.Language, Locale.Language)?
        for s in srcCandidates {
            for t in tgtCandidates {
                let st = await avail.status(from: s, to: t)
                if st == .installed {
                    cachedInstalledPairs[cacheKey] = (.installed, Date(), s, t)
                    return (.installed, s, t)
                }
                if st == .supported && foundSupported == nil {
                    foundSupported = (s, t)
                }
            }
        }

        // Cross-check with status(for: sampleText, to:) when sample text is provided (handles mixed-script pages)
        if let sampleText, sampleText.count >= 12 {
            let trimmed = String(sampleText.prefix(400))
            for t in tgtCandidates {
                if let st = try? await avail.status(for: trimmed, to: t) {
                    if st == .installed {
                        cachedInstalledPairs[cacheKey] = (.installed, Date(), primarySrc, t)
                        return (.installed, primarySrc, t)
                    }
                    if st == .supported && foundSupported == nil {
                        foundSupported = (primarySrc, t)
                    }
                }
            }
        }

        if let pair = foundSupported {
            cachedInstalledPairs[cacheKey] = (.supported, Date(), pair.0, pair.1)
            return (.supported, pair.0, pair.1)
        }
        cachedInstalledPairs[cacheKey] = (.unsupported, Date(), primarySrc, primaryTgt)
        return (.unsupported, primarySrc, primaryTgt)
    }
    #endif

    func refreshPackStatus(source: String = "en", target: String) async {
        guard #available(iOS 18.0, *) else {
            packStatusByTarget[target] = .unavailable
            isPackInstalledForCurrentTarget = false
            return
        }
        #if canImport(Translation)
        isCheckingPack = true
        defer { isCheckingPack = false }
        let avail = LanguageAvailability()
        invalidateNegativeCache()
        let resolved = await resolveBestPair(rawSource: source, rawTarget: target, sampleText: nil, using: avail)
        packStatusByTarget[target] = resolved.status
        isPackInstalledForCurrentTarget = (resolved.status == .installed)
        #else
        packStatusByTarget[target] = .unavailable
        isPackInstalledForCurrentTarget = false
        #endif
    }

    func translateWithOutcome(
        _ texts: [String],
        sourceHint: String? = nil,
        target: String,
        allowAutoPrepare: Bool = true
    ) async -> NativeTranslateOutcome {
        guard !texts.isEmpty else { return .translated([]) }
        guard #available(iOS 18.0, *) else { return .unsupportedPair }
        #if canImport(Translation)
        let avail = LanguageAvailability()
        let detected = Self.detectDominantLanguage(in: texts)
        let rawSource: String
        if let hint = sourceHint?.trimmingCharacters(in: .whitespacesAndNewlines),
           !hint.isEmpty, hint.lowercased() != "auto" {
            // Prefer dominant text detector when HTML lang disagrees or is missing (e.g. Russian site with en attr or vice-versa)
            rawSource = texts.joined(separator: " ").count >= 24 ? detected : hint
        } else {
            rawSource = detected
        }

        let sample = texts.prefix(8).joined(separator: " ")
        let resolved = await resolveBestPair(rawSource: rawSource, rawTarget: target, sampleText: sample, using: avail)
        if resolved.src.languageCode == resolved.tgt.languageCode && resolved.src.script == resolved.tgt.script {
            return .translated(texts)
        }

        packStatusByTarget[target] = resolved.status
        isPackInstalledForCurrentTarget = (resolved.status == .installed)
        let pairKey = "\(resolved.src.minimalIdentifier)->\(resolved.tgt.minimalIdentifier)"

        switch resolved.status {
        case .installed:
            break
        case .supported:
            return .packNotInstalled(source: resolved.src.minimalIdentifier, target: resolved.tgt.minimalIdentifier)
        case .unsupported, .unavailable:
            return .unsupportedPair
        }

        return await withCheckedContinuation { continuation in
            let job = PendingJob(
                id: UUID(),
                texts: texts,
                sourceLang: resolved.src,
                targetLang: resolved.tgt,
                pairKey: pairKey,
                prepareOnly: false
            ) { outcome in
                continuation.resume(returning: outcome)
            }
            enqueue(job)
        }
        #else
        return .unsupportedPair
        #endif
    }

    func confirmPendingPackDownload() {
        guard let prompt = pendingPackDownloadPrompt else { return }
        pendingPackDownloadPrompt = nil
        requestLanguagePackDownload(source: prompt.source, target: prompt.target)
    }

    func dismissPendingPackDownload() {
        if let prompt = pendingPackDownloadPrompt {
            autoPromptedPairs.remove("\(prompt.source)->\(prompt.target)")
        }
        pendingPackDownloadPrompt = nil
    }

    func translateIfInstalled(_ texts: [String], sourceHint: String? = nil, target: String) async -> [String]? {
        let outcome = await translateWithOutcome(texts, sourceHint: sourceHint, target: target, allowAutoPrepare: false)
        if case .translated(let list) = outcome { return list }
        return nil
    }

    /// Prompts iOS to download the offline Apple language pack for the resolved pair,
    /// then automatically translates the active page (DOM + images) on success.
    func requestLanguagePackDownload(source: String = "en", target: String) {
        guard #available(iOS 18.0, *) else { return }
        #if canImport(Translation)
        lastPackError = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let avail = LanguageAvailability()
            let supported = await self.loadSupportedLanguages(using: avail)
            let srcLang = self.candidateLanguages(for: source, in: supported)[0]
            let tgtLang = self.candidateLanguages(for: target, in: supported)[0]
            let pairKey = "\(srcLang.minimalIdentifier)->\(tgtLang.minimalIdentifier)"
            let job = PendingJob(
                id: UUID(),
                texts: [],
                sourceLang: srcLang,
                targetLang: tgtLang,
                pairKey: pairKey,
                prepareOnly: true
            ) { [weak self] outcome in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    switch outcome {
                    case .translated:
                        self.invalidateNegativeCache()
                        await self.refreshPackStatus(source: srcLang.minimalIdentifier, target: tgtLang.minimalIdentifier)
                        let activeLang = BrowserStore.shared.activeTranslatedLanguage
                        let tgtCode = activeLang.isEmpty ? AppSettings.shared.translationTarget.rawValue : activeLang
                        if BrowserStore.shared.activeTab?.url != nil {
                            BrowserStore.shared.showToast(
                                L10n.t("Пакет установлен — перевожу страницу", "Pack installed — translating page"),
                                symbol: "checkmark.circle.fill",
                                style: .success
                            )
                            BrowserStore.shared.retranslateActivePageCommand?(tgtCode)
                        }
                    case .failed(let msg):
                        self.lastPackError = msg
                        self.autoPromptedPairs.remove(pairKey)
                        BrowserStore.shared.showToast(
                            L10n.t("Не удалось загрузить пакет: \(msg.prefix(48))", "Pack download failed: \(msg.prefix(48))"),
                            symbol: "exclamationmark.triangle.fill",
                            style: .warning
                        )
                    default:
                        break
                    }
                }
            }
            self.enqueue(job)
        }
        #endif
    }

    private func enqueue(_ job: PendingJob) {
        queue.append(job)
        pumpNextIfNeeded()
    }

    fileprivate func peekCurrentJob() -> PendingJob? {
        queue.first
    }

    fileprivate func markActivePair(_ pairKey: String) {
        activePairKey = pairKey
    }

    fileprivate func completeCurrentJob(with outcome: NativeTranslateOutcome) {
        jobTimeoutTask?.cancel()
        jobTimeoutTask = nil
        guard !queue.isEmpty else {
            isProcessing = false
            return
        }
        let finished = queue.removeFirst()
        isProcessing = false
        finished.completion(outcome)
        pumpNextIfNeeded()
    }

    private func pumpNextIfNeeded() {
        guard !isProcessing, let next = queue.first else { return }
        isProcessing = true
        activeSourceID = next.sourceLang.minimalIdentifier
        activeTargetID = next.targetLang.minimalIdentifier
        activeJobToken = next.id
        jobTimeoutTask?.cancel()
        let timeoutNs: UInt64 = next.prepareOnly ? 90_000_000_000 : 18_000_000_000
        let jobID = next.id
        jobTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNs)
            guard !Task.isCancelled, let self, self.peekCurrentJob()?.id == jobID else { return }
            self.completeCurrentJob(with: .failed(L10n.t("таймаут движка перевода", "translation engine timeout")))
        }
    }
}

/// Persistent invisible host mounted once on `RootBrowserView` so `TranslationSession` stays alive across sheets/menus.
struct AppleTranslationHostView: View {
    @ObservedObject var bridge = AppleTranslationBridge.shared

    var body: some View {
        #if canImport(Translation)
        if #available(iOS 18.0, *) {
            TranslationTaskRunner(bridge: bridge)
        } else {
            Color.clear.frame(width: 0, height: 0)
        }
        #else
        Color.clear.frame(width: 0, height: 0)
        #endif
    }
}

#if canImport(Translation)
@available(iOS 18.0, *)
private struct TranslationTaskRunner: View {
    @ObservedObject var bridge: AppleTranslationBridge
    @State private var config: TranslationSession.Configuration?
    @State private var isTaskRunning = false

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .onChange(of: bridge.activeJobToken, initial: true) { _, _ in
                guard let job = bridge.peekCurrentJob() else { return }
                let src = job.sourceLang
                let tgt = job.targetLang
                if var existing = config,
                   existing.source == src,
                   existing.target == tgt {
                    // Do NOT invalidate an already-running session for the same pair — its while loop drains the queue.
                    if !isTaskRunning {
                        existing.invalidate()
                        config = existing
                    }
                } else {
                    bridge.markActivePair(job.pairKey)
                    config = TranslationSession.Configuration(source: src, target: tgt)
                }
            }
            .translationTask(config) { session in
                await MainActor.run { isTaskRunning = true }
                defer {
                    Task { @MainActor in
                        isTaskRunning = false
                        // If a job arrived right as the task exited, re-trigger runner once.
                        if let pending = bridge.peekCurrentJob() {
                            if var existing = config,
                               existing.source == pending.sourceLang,
                               existing.target == pending.targetLang {
                                existing.invalidate()
                                config = existing
                            } else {
                                bridge.markActivePair(pending.pairKey)
                                config = TranslationSession.Configuration(source: pending.sourceLang, target: pending.targetLang)
                            }
                        }
                    }
                }
                while let (job, currentCfg) = await MainActor.run(body: { (bridge.peekCurrentJob(), config) }) {
                    guard let job, job.sourceLang == currentCfg?.source && job.targetLang == currentCfg?.target else {
                        break
                    }
                    if job.prepareOnly {
                        do {
                            try await session.prepareTranslation()
                            await MainActor.run { bridge.completeCurrentJob(with: .translated([])) }
                        } catch {
                            let msg = error.localizedDescription
                            await MainActor.run { bridge.completeCurrentJob(with: .failed(msg)) }
                        }
                        continue
                    }
                    do {
                        let requests = job.texts.enumerated().map { idx, text in
                            TranslationSession.Request(sourceText: text, clientIdentifier: String(idx))
                        }
                        let responses = try await session.translations(from: requests)
                        var results = job.texts
                        for resp in responses {
                            if let idStr = resp.clientIdentifier,
                               let idx = Int(idStr),
                               results.indices.contains(idx) {
                                let clean = resp.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
                                if !clean.isEmpty {
                                    results[idx] = clean
                                }
                            }
                        }
                        await MainActor.run { bridge.completeCurrentJob(with: .translated(results)) }
                    } catch {
                        let msg = error.localizedDescription
                        await MainActor.run { bridge.completeCurrentJob(with: .failed(msg)) }
                    }
                }
            }
    }
}
#endif
