import Foundation
import SwiftUI
import UIKit
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif

/// On-device Apple Neural Engine translation bridge (same Translation engine as Safari).
/// Resolves bare language codes ("en", "ru", "zh-CN") against `LanguageAvailability().supportedLanguages`
/// and reuses an active `TranslationSession` across batches to avoid false "pack not installed" errors.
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

    @Published var isPackInstalledForCurrentTarget: Bool = false
    @Published var isCheckingPack: Bool = false
    @Published var packStatusByTarget: [String: PackAvailability] = [:]
    @Published var lastPackError: String?
    @Published var activeJobToken: UUID = UUID()
    @Published var activeSourceID: String = "en"
    @Published var activeTargetID: String = "ru"

    private var queue: [PendingJob] = []
    private var isProcessing = false
    private var cachedInstalledPairs: [String: (status: PackAvailability, checkedAt: Date)] = [:]
    private var cachedSupportedLanguages: [Locale.Language] = []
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
        let sample = texts.prefix(28).joined(separator: " ").prefix(1400)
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

    @available(iOS 18.0, *)
    private func resolveSupportedLanguage(_ raw: String, in supported: [Locale.Language]) -> Locale.Language {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
        let lower = cleaned.lowercased()
        guard !lower.isEmpty, lower != "auto" else {
            return resolveSupportedLanguage("en", in: supported)
        }
        let candidate: String
        if lower == "zh-cn" || lower == "zh-sg" || lower == "zh" {
            candidate = "zh-Hans"
        } else if lower == "zh-tw" || lower == "zh-hk" || lower == "zh-mo" {
            candidate = "zh-Hant"
        } else {
            candidate = cleaned
        }

        // 1. Exact full identifier match
        if let exact = supported.first(where: { $0.minimalIdentifier.lowercased() == candidate.lowercased() }) {
            return exact
        }
        // 2. Match Chinese script specifically
        if candidate.lowercased().hasPrefix("zh-hant"),
           let match = supported.first(where: { $0.languageCode?.identifier == "zh" && $0.script?.identifier == "Hant" }) {
            return match
        }
        if candidate.lowercased().hasPrefix("zh-hans"),
           let match = supported.first(where: { $0.languageCode?.identifier == "zh" && $0.script?.identifier == "Hans" }) {
            return match
        }
        // 3. Match base languageCode (e.g. "en" -> "en-US", "ru" -> "ru-RU")
        let wanted = Locale.Language(identifier: candidate)
        if let base = wanted.languageCode?.identifier.lowercased() {
            if let exactBase = supported.first(where: {
                $0.languageCode?.identifier.lowercased() == base && $0.region == nil
            }) {
                return exactBase
            }
            if let anyBase = supported.first(where: {
                $0.languageCode?.identifier.lowercased() == base
            }) {
                return anyBase
            }
        }
        return wanted
    }

    @available(iOS 18.0, *)
    private func checkAvailability(from src: Locale.Language, to tgt: Locale.Language, using avail: LanguageAvailability) async -> PackAvailability {
        let key = "\(src.minimalIdentifier)->\(tgt.minimalIdentifier)"
        if let cached = cachedInstalledPairs[key] {
            let ttl: TimeInterval = (cached.status == .installed) ? 300 : 10
            if Date().timeIntervalSince(cached.checkedAt) < ttl {
                return cached.status
            }
        }
        let rawStatus = await avail.status(from: src, to: tgt)
        let mapped: PackAvailability
        switch rawStatus {
        case .installed: mapped = .installed
        case .supported: mapped = .supported
        case .unsupported: mapped = .unsupported
        @unknown default: mapped = .unavailable
        }
        cachedInstalledPairs[key] = (mapped, Date())
        return mapped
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
        let supported = await loadSupportedLanguages(using: avail)
        let srcLang = resolveSupportedLanguage(source, in: supported)
        let tgtLang = resolveSupportedLanguage(target, in: supported)
        let key = "\(srcLang.minimalIdentifier)->\(tgtLang.minimalIdentifier)"
        cachedInstalledPairs.removeValue(forKey: key)
        let st = await checkAvailability(from: srcLang, to: tgtLang, using: avail)
        packStatusByTarget[target] = st
        isPackInstalledForCurrentTarget = (st == .installed)
        #else
        packStatusByTarget[target] = .unavailable
        isPackInstalledForCurrentTarget = false
        #endif
    }

    func translateWithOutcome(_ texts: [String], sourceHint: String? = nil, target: String) async -> NativeTranslateOutcome {
        guard !texts.isEmpty else { return .translated([]) }
        guard #available(iOS 18.0, *) else { return .unsupportedPair }
        #if canImport(Translation)
        let avail = LanguageAvailability()
        let supported = await loadSupportedLanguages(using: avail)
        let rawSource: String
        if let hint = sourceHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty, hint.lowercased() != "auto" {
            rawSource = hint
        } else {
            rawSource = Self.detectDominantLanguage(in: texts)
        }
        let srcLang = resolveSupportedLanguage(rawSource, in: supported)
        let tgtLang = resolveSupportedLanguage(target, in: supported)
        if srcLang.languageCode == tgtLang.languageCode && srcLang.script == tgtLang.script {
            return .translated(texts)
        }

        let status = await checkAvailability(from: srcLang, to: tgtLang, using: avail)
        packStatusByTarget[target] = status
        isPackInstalledForCurrentTarget = (status == .installed)

        switch status {
        case .installed:
            break
        case .supported:
            return .packNotInstalled(source: srcLang.minimalIdentifier, target: tgtLang.minimalIdentifier)
        case .unsupported, .unavailable:
            // Try fallback status(for: sample, to:) only if primary resolution reported unsupported
            let sample = String(texts.prefix(8).joined(separator: " ").prefix(400))
            if !sample.isEmpty, let sampleStatus = try? await avail.status(for: sample, to: tgtLang) {
                if sampleStatus == .installed {
                    break
                } else if sampleStatus == .supported {
                    return .packNotInstalled(source: srcLang.minimalIdentifier, target: tgtLang.minimalIdentifier)
                }
            }
            return .unsupportedPair
        }

        let pairKey = "\(srcLang.minimalIdentifier)->\(tgtLang.minimalIdentifier)"
        return await withCheckedContinuation { continuation in
            let job = PendingJob(
                id: UUID(),
                texts: texts,
                sourceLang: srcLang,
                targetLang: tgtLang,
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

    func translateIfInstalled(_ texts: [String], sourceHint: String? = nil, target: String) async -> [String]? {
        let outcome = await translateWithOutcome(texts, sourceHint: sourceHint, target: target)
        if case .translated(let list) = outcome { return list }
        return nil
    }

    /// Prompts iOS to download the offline Apple language pack for the resolved pair (e.g. en-US -> ru-RU).
    func requestLanguagePackDownload(source: String = "en", target: String) {
        guard #available(iOS 18.0, *) else { return }
        #if canImport(Translation)
        lastPackError = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            let avail = LanguageAvailability()
            let supported = await self.loadSupportedLanguages(using: avail)
            let srcLang = self.resolveSupportedLanguage(source, in: supported)
            let tgtLang = self.resolveSupportedLanguage(target, in: supported)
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
                    if case .failed(let msg) = outcome {
                        self.lastPackError = msg
                        BrowserStore.shared.showToast(
                            L10n.t("Не удалось загрузить пакет: \(msg.prefix(48))", "Pack download failed: \(msg.prefix(48))"),
                            symbol: "exclamationmark.triangle.fill",
                            style: .warning
                        )
                    }
                    self.invalidateNegativeCache()
                    await self.refreshPackStatus(source: srcLang.minimalIdentifier, target: tgtLang.minimalIdentifier)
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

    fileprivate func needsConfigurationReset(for job: PendingJob) -> Bool {
        activePairKey != job.pairKey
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

/// Persistent invisible host mounted once on `RootBrowserView` so `TranslationSession` survives menu/sheet dismissal.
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
                    // Invalidate only triggers `.translationTask` to re-run with a valid session for the next batch.
                    existing.invalidate()
                    config = existing
                } else {
                    bridge.markActivePair(job.pairKey)
                    config = TranslationSession.Configuration(source: src, target: tgt)
                }
            }
            .translationTask(config) { session in
                // Drain queued jobs sharing the same language pair inside this live session to avoid repeated teardown!
                while let job = await MainActor.run(body: { bridge.peekCurrentJob() }) {
                    guard job.sourceLang == config?.source && job.targetLang == config?.target else {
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
