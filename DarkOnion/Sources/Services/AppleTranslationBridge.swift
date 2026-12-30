import Foundation
import SwiftUI
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif

/// On-device Apple Neural Engine translation bridge (the same Translation engine Safari uses).
/// Uses NaturalLanguage for <1ms source detection and LanguageAvailability so pages/comics
/// translate offline when language packs are installed, falling back seamlessly to fast HTTP batching otherwise.
@MainActor
final class AppleTranslationBridge: ObservableObject {
    static let shared = AppleTranslationBridge()

    struct PendingJob {
        let id: UUID
        let texts: [String]
        let sourceLang: String
        let targetLang: String
        let prepareOnly: Bool
        let completion: ([String]?) -> Void
    }

    @Published var isPackInstalledForCurrentTarget: Bool = false
    @Published var isCheckingPack: Bool = false
    @Published var activeJobToken: UUID = UUID()
    @Published var activeSourceID: String = "en"
    @Published var activeTargetID: String = "ru"

    private var queue: [PendingJob] = []
    private var isProcessing = false
    private var cachedInstalledPairs: [String: Bool] = [:]

    private init() {}

    static func detectDominantLanguage(in texts: [String]) -> String {
        let sample = texts.prefix(24).joined(separator: " ").prefix(1200)
        guard !sample.isEmpty else { return "en" }
        let rec = NLLanguageRecognizer()
        rec.processString(String(sample))
        if let lang = rec.dominantLanguage, lang != .undetermined {
            let code = lang.rawValue.lowercased()
            if code.hasPrefix("zh") { return "zh-Hans" }
            if let base = code.split(separator: "-").first {
                return String(base)
            }
            return code
        }
        return "en"
    }

    func refreshPackStatus(source: String = "en", target: String) async {
        guard #available(iOS 18.0, *) else {
            isPackInstalledForCurrentTarget = false
            return
        }
        #if canImport(Translation)
        isCheckingPack = true
        defer { isCheckingPack = false }
        let avail = LanguageAvailability()
        let srcLang = Locale.Language(identifier: source)
        let tgtLang = Locale.Language(identifier: target)
        let status = await avail.status(from: srcLang, to: tgtLang)
        let installed = (status == .installed)
        cachedInstalledPairs["\(source)->\(target)"] = installed
        isPackInstalledForCurrentTarget = installed
        #else
        isPackInstalledForCurrentTarget = false
        #endif
    }

    /// Translates strings on-device via Apple's Translation framework ONLY if the language pair
    /// is already installed (no modal popups interrupting comic reading). Returns `nil` to signal HTTP fallback.
    func translateIfInstalled(_ texts: [String], sourceHint: String? = nil, target: String) async -> [String]? {
        guard !texts.isEmpty else { return [] }
        guard #available(iOS 18.0, *) else { return nil }
        #if canImport(Translation)
        let src = (sourceHint?.isEmpty == false && sourceHint != "auto")
            ? sourceHint!
            : Self.detectDominantLanguage(in: texts)
        if src == target { return texts }
        let pairKey = "\(src)->\(target)"
        let installed: Bool
        if let cached = cachedInstalledPairs[pairKey] {
            installed = cached
        } else {
            let avail = LanguageAvailability()
            let st = await avail.status(from: Locale.Language(identifier: src), to: Locale.Language(identifier: target))
            installed = (st == .installed)
            cachedInstalledPairs[pairKey] = installed
        }
        guard installed else { return nil }

        return await withCheckedContinuation { continuation in
            let job = PendingJob(
                id: UUID(),
                texts: texts,
                sourceLang: src,
                targetLang: target,
                prepareOnly: false
            ) { result in
                continuation.resume(returning: result)
            }
            enqueue(job)
        }
        #else
        return nil
        #endif
    }

    /// Prompts iOS to download the offline Safari/Apple language pack (e.g., EN ↔ RU).
    func requestLanguagePackDownload(source: String = "en", target: String) {
        guard #available(iOS 18.0, *) else { return }
        #if canImport(Translation)
        let job = PendingJob(
            id: UUID(),
            texts: [],
            sourceLang: source,
            targetLang: target,
            prepareOnly: true
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.refreshPackStatus(source: source, target: target)
            }
        }
        enqueue(job)
        #endif
    }

    private var jobTimeoutTask: Task<Void, Never>?

    private func enqueue(_ job: PendingJob) {
        queue.append(job)
        pumpNextIfNeeded()
    }

    fileprivate func peekCurrentJob() -> PendingJob? {
        queue.first
    }

    fileprivate func completeCurrentJob(with result: [String]?) {
        jobTimeoutTask?.cancel()
        jobTimeoutTask = nil
        guard !queue.isEmpty else {
            isProcessing = false
            return
        }
        let finished = queue.removeFirst()
        isProcessing = false
        finished.completion(result)
        pumpNextIfNeeded()
    }

    private func pumpNextIfNeeded() {
        guard !isProcessing, let next = queue.first else { return }
        isProcessing = true
        activeSourceID = next.sourceLang
        activeTargetID = next.targetLang
        activeJobToken = next.id
        jobTimeoutTask?.cancel()
        let timeoutNs: UInt64 = next.prepareOnly ? 90_000_000_000 : 12_000_000_000
        let jobID = next.id
        jobTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNs)
            guard !Task.isCancelled, let self, self.peekCurrentJob()?.id == jobID else { return }
            self.completeCurrentJob(with: nil)
        }
    }
}

/// Tiny invisible SwiftUI host attached once inside `RootBrowserView` to power on-device iOS 18+/26+ TranslationSession.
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
            .onChange(of: bridge.activeJobToken) { _, _ in
                guard let job = bridge.peekCurrentJob() else { return }
                let src = Locale.Language(identifier: job.sourceLang)
                let tgt = Locale.Language(identifier: job.targetLang)
                if var existing = config,
                   existing.source == src,
                   existing.target == tgt {
                    existing.invalidate()
                    config = existing
                } else {
                    config = TranslationSession.Configuration(source: src, target: tgt)
                }
            }
            .translationTask(config) { session in
                guard let job = await MainActor.run(body: { bridge.peekCurrentJob() }) else { return }
                if job.prepareOnly {
                    do {
                        try await session.prepareTranslation()
                    } catch {
                        // User cancelled or network unavailable
                    }
                    await MainActor.run { bridge.completeCurrentJob(with: []) }
                    return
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
                    await MainActor.run { bridge.completeCurrentJob(with: results) }
                } catch {
                    await MainActor.run { bridge.completeCurrentJob(with: nil) }
                }
            }
    }
}
#endif
