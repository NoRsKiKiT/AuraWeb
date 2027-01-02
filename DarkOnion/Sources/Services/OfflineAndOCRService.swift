import Foundation
import UIKit
import Vision
import CoreImage
import Photos
import Combine

// MARK: - Offline Page & Image Archive (Comic chapters & single photos)

struct OfflineArchiveItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case webArchive
        case image
    }
    var id: UUID = UUID()
    var title: String
    var sourceURL: String
    var filename: String
    var kind: Kind
    var byteSize: Int64
    var createdAt: Date = Date()

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file)
    }
}

@MainActor
final class OfflineArchiveManager: ObservableObject {
    static let shared = OfflineArchiveManager()
    @Published var items: [OfflineArchiveItem] = []

    private let key = "DarkOnion.OfflineArchive.v1"
    let directory: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("OfflineArchive", isDirectory: true)
        FileProtectionHelper.hardenDirectory(dir)
        self.directory = dir
        load()
    }

    func fileURL(for item: OfflineArchiveItem) -> URL {
        let base = directory.standardizedFileURL
        let clean = (item.filename as NSString).lastPathComponent
        let candidate = base.appendingPathComponent(clean).standardizedFileURL
        guard candidate.path.hasPrefix(base.path + "/") else {
            return base.appendingPathComponent("invalid")
        }
        return candidate
    }

    func saveWebArchive(data: Data, title: String, sourceURL: String) {
        let safe = "page-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).webarchive"
        let url = directory.appendingPathComponent(safe)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            let entry = OfflineArchiveItem(
                title: title.isEmpty ? sourceURL : title,
                sourceURL: sourceURL,
                filename: safe,
                kind: .webArchive,
                byteSize: Int64(data.count)
            )
            items.insert(entry, at: 0)
            save()
            Haptics.success()
        } catch {
            Haptics.error()
        }
    }

    func saveImage(data: Data, title: String, sourceURL: String, ext: String = "jpg") {
        let cleanExt = String(ext.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression).prefix(8))
        let safeExt = cleanExt.isEmpty ? "jpg" : cleanExt
        let safe = "img-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(6)).\(safeExt)"
        let url = directory.appendingPathComponent(safe)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            let entry = OfflineArchiveItem(
                title: title.isEmpty ? "Фото" : title,
                sourceURL: sourceURL,
                filename: safe,
                kind: .image,
                byteSize: Int64(data.count)
            )
            items.insert(entry, at: 0)
            save()
            Haptics.success()
        } catch {
            Haptics.error()
        }
    }

    func delete(_ item: OfflineArchiveItem) {
        try? FileManager.default.removeItem(at: fileURL(for: item))
        items.removeAll { $0.id == item.id }
        save()
    }

    func clearAll() {
        for item in items {
            try? FileManager.default.removeItem(at: fileURL(for: item))
        }
        items.removeAll()
        save()
    }

    private func load() {
        if let decoded = SecureCryptoBox.loadEncrypted([OfflineArchiveItem].self, forKey: key) {
            items = decoded
        }
    }

    private func save() {
        SecureCryptoBox.saveEncrypted(items, forKey: key)
    }
}

// MARK: - Original-Quality Photo Saver (Photos Gallery, Zero Recompression)

enum ImageSaveService {
    static func downloadOriginalImageData(
        from url: URL,
        usingTor: Bool,
        referer: String? = nil,
        cookieHeader: String? = nil,
        userAgent: String? = nil,
        allowedLocalHost: String? = nil
    ) async -> (Data, String)? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        let (proxy, hasLiveProxy, blockClearnet) = await MainActor.run {
            (TorManager.shared.activeProxyConfiguration, TorManager.shared.hasLiveProxy, TorManager.shared.shouldBlockClearnetRequests)
        }
        if blockClearnet && !usingTor { return nil }
        if usingTor && (!hasLiveProxy || proxy == nil) { return nil }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 25
        if usingTor, let proxy {
            cfg.proxyConfigurations = [proxy]
        }
        let redirectDelegate = allowedLocalHost != nil
            ? SafeCrossHostRedirectDelegate(allowedLocalHost: allowedLocalHost)
            : SafeCrossHostRedirectDelegate.shared
        let session = URLSession(configuration: cfg, delegate: redirectDelegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var req = URLRequest(url: url)
        // Never leak a .onion page URL as Referer when fetching clearnet images
        if let referer, !referer.isEmpty {
            let refIsOnion = URL(string: referer)?.host?.lowercased().hasSuffix(".onion") == true
            let dstIsOnion = url.host?.lowercased().hasSuffix(".onion") == true
            if !refIsOnion || dstIsOnion {
                req.setValue(referer, forHTTPHeaderField: "Referer")
            }
        }
        if let cookieHeader, !cookieHeader.isEmpty { req.setValue(cookieHeader, forHTTPHeaderField: "Cookie") }
        if let userAgent, !userAgent.isEmpty { req.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode),
              !data.isEmpty else {
            return nil
        }
        let mime = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        if mime.hasPrefix("text/") || mime.hasPrefix("application/json") || mime.hasPrefix("application/xml") {
            return nil
        }
        let urlExt = url.pathExtension.lowercased()
        let ext: String
        if ["jpg", "jpeg", "png", "gif", "webp", "heic", "avif", "bmp", "tif", "tiff"].contains(urlExt) {
            ext = urlExt
        } else if mime.contains("png") { ext = "png" }
        else if mime.contains("gif") { ext = "gif" }
        else if mime.contains("webp") { ext = "webp" }
        else if mime.contains("heic") { ext = "heic" }
        else if mime.contains("avif") { ext = "avif" }
        else { ext = "jpg" }
        return (data, ext)
    }

    static func saveOriginalImageToPhotos(data: Data, filename: String, completion: @escaping @MainActor (Bool, String) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in
                    completion(false, L10n.t("Разрешите доступ к Фото в Настройках iOS", "Allow Photos access in iOS Settings"))
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                let opts = PHAssetResourceCreationOptions()
                opts.originalFilename = filename
                req.addResource(with: .photo, data: data, options: opts)
            }) { ok, err in
                if ok {
                    Task { @MainActor in
                        completion(true, L10n.t("Сохранено в галерею (оригинал)", "Saved to Photos (original)"))
                    }
                } else if let img = UIImage(data: data) {
                    // Fallback only if Photos rejects raw container (e.g. legacy WebP/AVIF)
                    PHPhotoLibrary.shared().performChanges({
                        PHAssetChangeRequest.creationRequestForAsset(from: img)
                    }) { ok2, err2 in
                        Task { @MainActor in
                            completion(ok2, ok2
                                ? L10n.t("Сохранено в галерею", "Saved to Photos")
                                : (err2?.localizedDescription ?? err?.localizedDescription ?? L10n.t("Не удалось сохранить фото", "Failed to save photo")))
                        }
                    }
                } else {
                    Task { @MainActor in
                        completion(false, err?.localizedDescription ?? L10n.t("Не удалось сохранить фото", "Failed to save photo"))
                    }
                }
            }
        }
    }
}

// MARK: - On-Device Photo Text OCR (Vision) for Comic & Page Image Translation

struct OCRTextBlock: Identifiable, Equatable {
    let id: UUID = UUID()
    let text: String
    /// Normalized Vision coordinates (origin at bottom-left, 0...1)
    let boundingBox: CGRect
    var translatedText: String? = nil
    var bgHex: String = "#121216"
    var fgHex: String = "#FFFFFF"
    /// True when text sits directly over textured artwork/skin/wood instead of a uniform speech bubble
    var isFloatingText: Bool = false
    /// Median normalized height of individual original lines inside this bubble (0...1)
    var avgLineHeight: CGFloat = 0.03
    var lineCount: Int = 1
    /// Tight per-line bounding boxes (Vision normalized bottom-left coords) so overlays mask only glyphs
    var lineBoxes: [CGRect] = []

    var displayText: String {
        if let t = translatedText, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return t
        }
        return text
    }
}

enum ImageOCRService {
    private static let cacheLock = NSLock()
    private static var resultCache: [String: [OCRTextBlock]] = [:]
    private static var cacheOrder: [String] = []
    private static let maxCachedImages = 120

    static func cachedBlocks(forKey key: String) -> [OCRTextBlock]? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return resultCache[key]
    }

    static func storeCachedBlocks(_ blocks: [OCRTextBlock], forKey key: String) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        resultCache[key] = blocks
        cacheOrder.removeAll { $0 == key }
        cacheOrder.append(key)
        while cacheOrder.count > maxCachedImages {
            let oldest = cacheOrder.removeFirst()
            resultCache.removeValue(forKey: oldest)
        }
    }

    static func clearCache() {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        resultCache.removeAll()
        cacheOrder.removeAll()
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private static func preprocessForAccurateOCR(_ cgImage: CGImage) -> CGImage {
        let input = CIImage(cgImage: cgImage)
        var current = input
        if let controls = CIFilter(name: "CIColorControls") {
            controls.setValue(current, forKey: kCIInputImageKey)
            controls.setValue(1.18, forKey: kCIInputContrastKey)
            controls.setValue(0.08, forKey: kCIInputSaturationKey)
            controls.setValue(0.02, forKey: kCIInputBrightnessKey)
            if let out = controls.outputImage { current = out }
        }
        if let sharpen = CIFilter(name: "CIUnsharpMask") {
            sharpen.setValue(current, forKey: kCIInputImageKey)
            sharpen.setValue(1.0, forKey: kCIInputRadiusKey)
            sharpen.setValue(0.45, forKey: kCIInputIntensityKey)
            if let out = sharpen.outputImage { current = out }
        }
        return ciContext.createCGImage(current, from: input.extent) ?? cgImage
    }

    private static let ocrQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.darkonion.ocr"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 2
        return q
    }()

    static func recognizeBlocks(from image: UIImage, sourceLanguageRaw: String = "auto", targetLanguageRaw: String = "ru", accurate: Bool? = nil) async -> [OCRTextBlock] {
        let useAccurate = accurate ?? true
        let maxDim: CGFloat = useAccurate ? 2400 : 960
        guard let baseCG = normalizedCGImage(image, maxDimension: maxDim),
              baseCG.width > 12, baseCG.height > 12 else { return [] }
        let targetLevel: VNRequestTextRecognitionLevel = useAccurate ? .accurate : .fast
        let minConfidence: Float = useAccurate ? 0.16 : 0.14
        let minHeight: Float = useAccurate ? 0.0050 : 0.014

        return await withCheckedContinuation { continuation in
            let lock = NSLock()
            var didResume = false
            func finish(_ value: [OCRTextBlock]) {
                lock.lock()
                let should = !didResume
                didResume = true
                lock.unlock()
                if should { continuation.resume(returning: value) }
            }

            ocrQueue.addOperation {
                autoreleasepool {
                    // Use clean baseCG directly — harsh unsharp masking distorts condensed manga lettering
                    let ocrCG = baseCG
                    let sampler = PixelColorSampler(cgImage: baseCG)

                    func runPass(languages: [String], level: VNRequestTextRecognitionLevel, autoLang: Bool) -> ([OCRTextBlock], Double) {
                        var captured: [OCRTextBlock] = []
                        var totalWeightedScore = 0.0
                        let request = VNRecognizeTextRequest { req, _ in
                            let observations = (req.results as? [VNRecognizedTextObservation]) ?? []
                            guard !observations.isEmpty else { return }
                            var rawEntries: [(block: OCRTextBlock, confidence: Float)] = []
                            for obs in observations {
                                guard let best = obs.topCandidates(1).first,
                                      best.confidence >= minConfidence else { continue }
                                let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard Self.isMeaningfulDialogue(text) else { continue }
                                let colors = sampler?.sampleBubbleColors(boundingBox: obs.boundingBox) ?? ("#FFFFFF", "#111111", false)
                                let letterCount = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
                                totalWeightedScore += Double(best.confidence) * Double(max(1, letterCount))
                                rawEntries.append((
                                    OCRTextBlock(
                                        text: text,
                                        boundingBox: obs.boundingBox,
                                        bgHex: colors.0,
                                        fgHex: colors.1,
                                        isFloatingText: colors.2,
                                        avgLineHeight: obs.boundingBox.height,
                                        lineCount: 1,
                                        lineBoxes: [obs.boundingBox]
                                    ),
                                    best.confidence
                                ))
                            }
                            let deduped = Self.dedupeRawBlocks(rawEntries)
                            captured = Self.mergeComicBubbles(deduped)
                        }
                        request.recognitionLevel = level
                        request.usesLanguageCorrection = useAccurate
                        if #available(iOS 16.0, *) {
                            request.automaticallyDetectsLanguage = autoLang
                        }
                        request.minimumTextHeight = minHeight
                        if !languages.isEmpty {
                            request.recognitionLanguages = languages
                        }
                        let handler = VNImageRequestHandler(cgImage: ocrCG, options: [:])
                        try? handler.perform([request])
                        return (captured, totalWeightedScore)
                    }

                    if sourceLanguageRaw != "auto" && !sourceLanguageRaw.isEmpty {
                        finish(runPass(languages: [sourceLanguageRaw], level: targetLevel, autoLang: false).0)
                        return
                    }

                    if useAccurate {
                        let targetIsCyrillic = targetLanguageRaw.lowercased().hasPrefix("ru") || targetLanguageRaw.lowercased().hasPrefix("uk")
                        // Stage 1: Strict Latin pass (never mixes ru-RU so English caps like "HUH?" never become "НИН?").
                        let latinResult = runPass(
                            languages: ["en-US", "es-ES", "fr-FR", "de-DE", "pt-BR", "it-IT"],
                            level: .accurate,
                            autoLang: false
                        )
                        let latinLetters = latinResult.0.reduce(0) { acc, blk in
                            acc + blk.text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
                        }
                        let latinAvgConf = latinLetters > 0 ? (latinResult.1 / Double(latinLetters)) : 0
                        if latinLetters >= 14 && latinAvgConf >= 0.62 {
                            finish(latinResult.0)
                            return
                        }
                        // Stage 2: CJK (and Cyrillic ONLY when not translating to Cyrillic)
                        let extraLangs = targetIsCyrillic
                            ? ["ja-JP", "ko-KR", "zh-Hans", "zh-Hant"]
                            : ["ja-JP", "ko-KR", "zh-Hans", "zh-Hant", "ru-RU"]
                        let altResult = runPass(
                            languages: extraLangs,
                            level: .accurate,
                            autoLang: false
                        )
                        let filteredAlt = targetIsCyrillic
                            ? altResult.0.filter { !Self.looksLikeCyrillicHomoglyphNoise($0.text) }
                            : altResult.0
                        if !filteredAlt.isEmpty && altResult.1 > latinResult.1 * 1.12 {
                            finish(filteredAlt)
                        } else {
                            finish(latinResult.0)
                        }
                        return
                    }

                    let fastLatin = runPass(languages: ["en-US", "es-ES", "fr-FR"], level: .fast, autoLang: false)
                    let totalLatinLetters = fastLatin.0.reduce(0) { acc, blk in
                        acc + blk.text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
                    }
                    if totalLatinLetters >= 4 {
                        finish(fastLatin.0)
                        return
                    }
                    let targetIsCyr = targetLanguageRaw.lowercased().hasPrefix("ru") || targetLanguageRaw.lowercased().hasPrefix("uk")
                    let fastExtraLangs = targetIsCyr ? ["ja-JP", "ko-KR", "zh-Hans", "zh-Hant"] : ["ja-JP", "ko-KR", "zh-Hans", "ru-RU"]
                    let extraBlocks = runPass(languages: fastExtraLangs, level: .accurate, autoLang: false)
                    finish(extraBlocks.0.isEmpty ? fastLatin.0 : extraBlocks.0)
                }
            }
        }
    }

    private static func looksLikeCyrillicHomoglyphNoise(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty, letters.count <= 6 else { return false }
        let homoglyphs = Set("АВЕКМНОРСТУХИавекмнорстухи".unicodeScalars)
        return letters.allSatisfy { homoglyphs.contains($0) }
    }

    private static func dehyphenateAndJoin(_ prev: String, _ next: String) -> String {
        let nextTrim = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !nextTrim.isEmpty else { return prev }
        var left = prev.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !left.isEmpty else { return nextTrim }
        let hyphens: Set<Character> = ["-", "–", "—", "¬", "‐", "‑", "\u{00AD}"]
        if let last = left.last, hyphens.contains(last) {
            let withoutHyphen = left.dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
            if let prevChar = withoutHyphen.last, prevChar.isLetter,
               let firstNext = nextTrim.first, firstNext.isLetter {
                // Join split hyphenated word cleanly (e.g. "UNDER-" + "STAND?" -> "UNDERSTAND?")
                return withoutHyphen + nextTrim
            }
            left = withoutHyphen + " "
            return left + nextTrim
        }
        return left + " " + nextTrim
    }

    private static func isMeaningfulDialogue(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard letters.count >= 2 else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http") || trimmed.hasPrefix("www.") { return false }
        return true
    }

    private static func dedupeRawBlocks(_ entries: [(block: OCRTextBlock, confidence: Float)]) -> [OCRTextBlock] {
        guard entries.count > 1 else { return entries.map(\.block) }
        // Keep longer / higher-confidence observation when two boxes overlap heavily (prevents duplicate badges)
        let sorted = entries.sorted { a, b in
            let scoreA = Double(a.confidence) * Double(max(1, a.block.text.count))
            let scoreB = Double(b.confidence) * Double(max(1, b.block.text.count))
            return scoreA > scoreB
        }
        var kept: [OCRTextBlock] = []
        for entry in sorted {
            let bb = entry.block.boundingBox
            let area = max(0.00001, bb.width * bb.height)
            let isDup = kept.contains { existing in
                let eb = existing.boundingBox
                let ix = max(0, min(bb.maxX, eb.maxX) - max(bb.minX, eb.minX))
                let iy = max(0, min(bb.maxY, eb.maxY) - max(bb.minY, eb.minY))
                let inter = ix * iy
                guard inter > 0 else { return false }
                let minArea = max(0.00001, min(area, eb.width * eb.height))
                if inter / minArea >= 0.62 { return true }
                // Same horizontal line + partial overlap with substring duplicate ("COLOR OFEL" vs "COLOR")
                let yOverlap = iy / max(0.005, min(bb.height, eb.height))
                if yOverlap >= 0.62 && inter / minArea >= 0.36 {
                    let normNew = entry.block.text.lowercased()
                    let normOld = existing.text.lowercased()
                    if normOld.contains(normNew) || normNew.contains(normOld) { return true }
                }
                return false
            }
            if !isDup {
                kept.append(entry.block)
            }
        }
        return kept
    }

    private static func hexLuminance(_ hex: String) -> Double {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return 0.5 }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    private static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { sc in
            (0x3040...0x30FF).contains(sc.value) ||
            (0x4E00...0x9FFF).contains(sc.value) ||
            (0xAC00...0xD7AF).contains(sc.value)
        }
    }

    private static func mergeComicBubbles(_ input: [OCRTextBlock]) -> [OCRTextBlock] {
        guard input.count > 1 else { return input }
        let sorted = input.sorted {
            if abs($0.boundingBox.maxY - $1.boundingBox.maxY) > 0.012 {
                return $0.boundingBox.maxY > $1.boundingBox.maxY
            }
            return $0.boundingBox.minX < $1.boundingBox.minX
        }
        var groups: [[OCRTextBlock]] = []
        var groupUnions: [CGRect] = []
        for block in sorted {
            var placed = false
            let bb = block.boundingBox
            let lum = hexLuminance(block.bgHex)
            let isVertCJK = containsCJK(block.text) && bb.height > bb.width * 1.35
            for idx in groups.indices {
                guard let last = groups[idx].last else { continue }
                let gu = groupUnions[idx]
                let lb = last.boundingBox
                if block.isFloatingText != last.isFloatingText { continue }
                let isWhiteSpeech = !block.isFloatingText && lum > 0.78 && hexLuminance(last.bgHex) > 0.78
                let sameTone = abs(lum - hexLuminance(last.bgHex)) < 0.24
                guard sameTone else { continue }

                if isVertCJK && containsCJK(last.text) && lb.height > lb.width * 1.25 {
                    let yOverlap = min(bb.maxY, gu.maxY) - max(bb.minY, gu.minY)
                    let minH = max(0.01, min(bb.height, gu.height))
                    let avgW = max(0.008, (bb.width + lb.width) * 0.5)
                    let hGap = max(gu.minX - bb.maxX, bb.minX - gu.maxX)
                    if yOverlap / minH >= 0.45 && hGap >= -avgW * 0.35 && hGap <= avgW * 1.25 {
                        groups[idx].append(block)
                        groupUnions[idx] = gu.union(bb)
                        placed = true
                        break
                    }
                }

                let heightRatio = max(bb.height, lb.height) / max(0.005, min(bb.height, lb.height))
                if heightRatio > (isWhiteSpeech ? 2.4 : 2.1) { continue }

                let avgH = max(0.010, (bb.height + lb.height) * 0.5)
                let verticalGap = min(lb.minY - bb.maxY, gu.minY - bb.maxY)
                let xOverlap = min(bb.maxX, gu.maxX) - max(bb.minX, gu.minX)
                let minW = max(0.01, min(bb.width, gu.width))
                let centerDelta = abs(bb.midX - gu.midX)
                let maxCenterDelta = max(bb.width, gu.width) * (isWhiteSpeech ? 0.52 : 0.40)

                if verticalGap >= -avgH * 0.40 &&
                    verticalGap <= avgH * (isWhiteSpeech ? 0.95 : 0.85) &&
                    (xOverlap / minW >= 0.28 || centerDelta <= maxCenterDelta * 0.85) {
                    groups[idx].append(block)
                    groupUnions[idx] = gu.union(bb)
                    placed = true
                    break
                }
            }
            if !placed {
                groups.append([block])
                groupUnions.append(bb)
            }
        }

        return groups.map { group in
            guard group.count > 1 else { return group[0] }
            let allVertCJK = group.allSatisfy { containsCJK($0.text) && $0.boundingBox.height > $0.boundingBox.width * 1.25 }
            let ordered: [OCRTextBlock]
            if allVertCJK {
                // Classic manga vertical reading order: right-to-left columns
                ordered = group.sorted { $0.boundingBox.midX > $1.boundingBox.midX }
            } else {
                ordered = group.sorted {
                    if abs($0.boundingBox.maxY - $1.boundingBox.maxY) > ($0.boundingBox.height * 0.45) {
                        return $0.boundingBox.maxY > $1.boundingBox.maxY
                    }
                    return $0.boundingBox.minX < $1.boundingBox.minX
                }
            }
            var mergedText = ""
            var unionBox = ordered[0].boundingBox
            var collectedLines: [CGRect] = []
            for item in ordered {
                unionBox = unionBox.union(item.boundingBox)
                if item.lineBoxes.isEmpty {
                    collectedLines.append(item.boundingBox)
                } else {
                    collectedLines.append(contentsOf: item.lineBoxes)
                }
                let piece = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if mergedText.isEmpty {
                    mergedText = piece
                } else if allVertCJK {
                    mergedText += piece
                } else {
                    mergedText = Self.dehyphenateAndJoin(mergedText, piece)
                }
            }
            let heights = ordered.map { $0.boundingBox.height }.sorted()
            let medianH = heights[heights.count / 2]
            // Vote bubble color across ALL lines (prevents one edge line near an ink border from turning the bubble black)
            let whiteVotes = ordered.filter { !$0.isFloatingText && $0.bgHex.uppercased() == "#FFFFFF" }.count
            let chosenBG: String
            let chosenFG: String
            if whiteVotes * 2 >= ordered.count {
                chosenBG = "#FFFFFF"
                chosenFG = "#111111"
            } else {
                let byLum = ordered.sorted { hexLuminance($0.bgHex) < hexLuminance($1.bgHex) }
                let mid = byLum[byLum.count / 2]
                chosenBG = mid.bgHex
                chosenFG = mid.fgHex
            }
            return OCRTextBlock(
                text: mergedText,
                boundingBox: unionBox,
                bgHex: chosenBG,
                fgHex: chosenFG,
                isFloatingText: ordered.allSatisfy(\.isFloatingText),
                avgLineHeight: medianH,
                lineCount: ordered.count,
                lineBoxes: collectedLines
            )
        }
    }

    private final class PixelColorSampler {
        let width: Int
        let height: Int
        private var bytes: [UInt8]

        init?(cgImage: CGImage) {
            let maxSide = 400
            let scale = min(1.0, Double(maxSide) / Double(max(cgImage.width, cgImage.height)))
            let w = max(16, Int(Double(cgImage.width) * scale))
            let h = max(16, Int(Double(cgImage.height) * scale))
            var data = [UInt8](repeating: 255, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            let drawn = data.withUnsafeMutableBytes { rawBuf -> Bool in
                guard let base = rawBuf.baseAddress,
                      let ctx = CGContext(
                          data: base,
                          width: w,
                          height: h,
                          bitsPerComponent: 8,
                          bytesPerRow: w * 4,
                          space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                      ) else { return false }
                ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard drawn else { return nil }
            self.width = w
            self.height = h
            self.bytes = data
        }

        func sampleBubbleColors(boundingBox b: CGRect) -> (String, String, Bool) {
            // Sample interior grid (between glyphs) so tight black comic ink borders never pollute speech bubble color
            let x0 = max(0, min(width - 1, Int(b.minX * CGFloat(width))))
            let x1 = max(x0, min(width - 1, Int(b.maxX * CGFloat(width))))
            let y0 = max(0, min(height - 1, Int((1.0 - b.maxY) * CGFloat(height))))
            let y1 = max(y0, min(height - 1, Int((1.0 - b.minY) * CGFloat(height))))

            var rs: [Double] = [], gs: [Double] = [], bs: [Double] = []
            var lums: [Double] = [], sats: [Double] = []

            let xSteps = 6
            let ySteps = 5
            for iy in 0...ySteps {
                let fy = Double(iy) / Double(ySteps)
                let y = y0 + Int(Double(y1 - y0) * fy)
                for ix in 0...xSteps {
                    let fx = Double(ix) / Double(xSteps)
                    let x = x0 + Int(Double(x1 - x0) * fx)
                    let offset = (y * width + x) * 4
                    guard offset + 2 < bytes.count else { continue }
                    let r = Double(bytes[offset])
                    let g = Double(bytes[offset + 1])
                    let bl = Double(bytes[offset + 2])
                    let lum = 0.299 * r + 0.587 * g + 0.114 * bl
                    let mx = max(r, g, bl)
                    let mn = min(r, g, bl)
                    let sat = mx > 0 ? (mx - mn) / mx : 0
                    rs.append(r); gs.append(g); bs.append(bl)
                    lums.append(lum); sats.append(sat)
                }
            }
            guard !rs.isEmpty else { return ("#FFFFFF", "#111111", false) }

            var brightNeutral = 0
            var brightPastel = 0
            var darkNeutral = 0
            var coloredSamples = 0
            var pR: [Double] = [], pG: [Double] = [], pB: [Double] = []
            for i in 0..<rs.count {
                if lums[i] >= 195 && sats[i] < 0.16 {
                    brightNeutral += 1
                } else if lums[i] >= 185 && sats[i] < 0.42 {
                    brightPastel += 1
                    pR.append(rs[i]); pG.append(gs[i]); pB.append(bs[i])
                } else if lums[i] <= 48 && sats[i] < 0.18 {
                    darkNeutral += 1
                } else if sats[i] >= 0.28 {
                    coloredSamples += 1
                }
            }
            let total = Double(rs.count)
            if Double(brightNeutral) / total >= 0.28 {
                return ("#FFFFFF", "#111111", false)
            }
            if Double(brightNeutral + brightPastel) / total >= 0.36, !pR.isEmpty {
                let sR = pR.sorted(), sG = pG.sorted(), sB = pB.sorted()
                let bgHex = String(format: "#%02X%02X%02X", Int(sR[sR.count / 2]), Int(sG[sG.count / 2]), Int(sB[sB.count / 2]))
                return (bgHex, "#111111", false)
            }

            let sortedR = rs.sorted(), sortedG = gs.sorted(), sortedB = bs.sorted()
            let rMed = sortedR[sortedR.count / 2]
            let gMed = sortedG[sortedG.count / 2]
            let bMed = sortedB[sortedB.count / 2]
            var totalDev = 0.0
            for i in 0..<rs.count {
                totalDev += abs(rs[i] - rMed) + abs(gs[i] - gMed) + abs(bs[i] - bMed)
            }
            let meanAbsDev = totalDev / (total * 3.0)

            if (Double(coloredSamples) / total >= 0.28) || (meanAbsDev > 34.0 && Double(darkNeutral) / total < 0.65) {
                return ("rgba(12,12,16,0.82)", "#FFFFFF", true)
            }
            if Double(darkNeutral) / total >= 0.50 {
                return ("#121216", "#FFFFFF", false)
            }
            let lumMed = 0.299 * rMed + 0.587 * gMed + 0.114 * bMed
            let bgHex = String(format: "#%02X%02X%02X", Int(rMed), Int(gMed), Int(bMed))
            let fgHex = lumMed >= 140 ? "#111111" : "#FFFFFF"
            return (bgHex, fgHex, false)
        }
    }

    static func recognizeText(from image: UIImage) async -> String {
        let blocks = await recognizeBlocks(from: image)
        return blocks.map(\.text).joined(separator: "\n")
    }

    private static func normalizedCGImage(_ image: UIImage, maxDimension: CGFloat = 1800) -> CGImage? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image.cgImage }
        let longest = max(size.width, size.height)
        let ratio = longest > maxDimension ? (maxDimension / longest) : 1.0
        // If already upright and within bounds, reuse cgImage directly to save memory.
        if ratio == 1.0 && image.imageOrientation == .up, let cg = image.cgImage {
            return cg
        }
        let targetSize = CGSize(width: max(1, (size.width * ratio).rounded()), height: max(1, (size.height * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
        return rendered.cgImage ?? image.cgImage
    }

    static func downloadImageData(from url: URL, usingTor: Bool, referer: String? = nil, cookieHeader: String? = nil, userAgent: String? = nil, allowedLocalHost: String? = nil) async -> Data? {
        await ImageSaveService.downloadOriginalImageData(from: url, usingTor: usingTor, referer: referer, cookieHeader: cookieHeader, userAgent: userAgent, allowedLocalHost: allowedLocalHost)?.0
    }
}
