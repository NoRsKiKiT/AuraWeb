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
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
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
        userAgent: String? = nil
    ) async -> (Data, String)? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        let (proxy, blockClearnet) = await MainActor.run {
            (TorManager.shared.activeProxyConfiguration, TorManager.shared.shouldBlockClearnetRequests)
        }
        if blockClearnet && !usingTor { return nil }
        if usingTor && proxy == nil { return nil }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 25
        if usingTor, let proxy {
            cfg.proxyConfigurations = [proxy]
        }
        let session = URLSession(configuration: cfg)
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

    static func recognizeBlocks(from image: UIImage, sourceLanguageRaw: String = "auto", accurate: Bool? = nil) async -> [OCRTextBlock] {
        let useAccurate: Bool
        if let accurate {
            useAccurate = accurate
        } else {
            useAccurate = await MainActor.run { AppSettings.shared.ocrQualityAccurate }
        }
        let maxDim: CGFloat = useAccurate ? 2048 : 920
        guard let baseCG = normalizedCGImage(image, maxDimension: maxDim),
              baseCG.width > 12, baseCG.height > 12 else { return [] }
        let targetLevel: VNRequestTextRecognitionLevel = useAccurate ? .accurate : .fast
        let minConfidence: Float = useAccurate ? 0.28 : 0.16
        let minHeight: Float = useAccurate ? 0.008 : 0.017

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

            DispatchQueue.global(qos: .userInitiated).async {
                autoreleasepool {
                    let ocrCG = useAccurate ? Self.preprocessForAccurateOCR(baseCG) : baseCG
                    let sampler = PixelColorSampler(cgImage: baseCG)

                    func runPass(languages: [String], level: VNRequestTextRecognitionLevel, autoLang: Bool) -> [OCRTextBlock] {
                        var captured: [OCRTextBlock] = []
                        let request = VNRecognizeTextRequest { req, _ in
                            let observations = (req.results as? [VNRecognizedTextObservation]) ?? []
                            guard !observations.isEmpty else { return }
                            let rawBlocks = observations.compactMap { obs -> OCRTextBlock? in
                                guard let best = obs.topCandidates(1).first,
                                      best.confidence >= minConfidence else { return nil }
                                let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard Self.isMeaningfulDialogue(text) else { return nil }
                                let colors = sampler?.sampleBubbleColors(boundingBox: obs.boundingBox) ?? ("#FFFFFF", "#111111", false)
                                return OCRTextBlock(
                                    text: text,
                                    boundingBox: obs.boundingBox,
                                    bgHex: colors.0,
                                    fgHex: colors.1,
                                    isFloatingText: colors.2,
                                    avgLineHeight: obs.boundingBox.height,
                                    lineCount: 1
                                )
                            }
                            captured = Self.mergeComicBubbles(rawBlocks)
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
                        return captured
                    }

                    if sourceLanguageRaw != "auto" && !sourceLanguageRaw.isEmpty {
                        finish(runPass(languages: [sourceLanguageRaw], level: targetLevel, autoLang: false))
                        return
                    }

                    if useAccurate {
                        // Include Romance/Germanic languages alongside EN/CJK/RU so Spanish/French/German comics read accurately
                        let mixed = runPass(
                            languages: ["en-US", "es-ES", "fr-FR", "de-DE", "pt-BR", "it-IT", "ja-JP", "ko-KR", "zh-Hans", "ru-RU"],
                            level: .accurate,
                            autoLang: true
                        )
                        finish(mixed)
                        return
                    }

                    let latinBlocks = runPass(languages: ["en-US", "es-ES"], level: .fast, autoLang: false)
                    let totalLatinLetters = latinBlocks.reduce(0) { acc, blk in
                        acc + blk.text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
                    }
                    if totalLatinLetters >= 4 {
                        finish(latinBlocks)
                        return
                    }
                    let extraBlocks = runPass(languages: ["ja-JP", "ko-KR", "zh-Hans", "ru-RU"], level: .accurate, autoLang: false)
                    finish(extraBlocks.isEmpty ? latinBlocks : extraBlocks)
                }
            }
        }
    }

    private static func isMeaningfulDialogue(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard letters.count >= 2 else { return false }
        // Skip pure @handle / URL watermarks so credits don't get mangled
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("http") || trimmed.hasPrefix("www.") { return false }
        return true
    }

    private static func hexLuminance(_ hex: String) -> Double {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return 0.5 }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return 0.299 * r + 0.587 * g + 0.114 * b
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
        for block in sorted {
            var placed = false
            let bb = block.boundingBox
            let lum = hexLuminance(block.bgHex)
            for idx in groups.indices {
                guard let last = groups[idx].last else { continue }
                let lb = last.boundingBox
                // Never merge floating title art with uniform speech bubbles or dramatically different font sizes
                if block.isFloatingText != last.isFloatingText { continue }
                let heightRatio = max(bb.height, lb.height) / max(0.005, min(bb.height, lb.height))
                if heightRatio > 1.85 { continue }

                let avgH = max(0.012, (bb.height + lb.height) * 0.5)
                let verticalGap = lb.minY - bb.maxY
                let xOverlap = min(bb.maxX, lb.maxX) - max(bb.minX, lb.minX)
                let minW = max(0.01, min(bb.width, lb.width))
                let centerDelta = abs(bb.midX - lb.midX)
                let maxCenterDelta = max(bb.width, lb.width) * 0.36
                let sameTone = abs(lum - hexLuminance(last.bgHex)) < 0.18

                if sameTone &&
                    verticalGap >= -avgH * 0.38 &&
                    verticalGap <= avgH * 0.92 &&
                    (xOverlap / minW >= 0.30 || centerDelta <= maxCenterDelta) {
                    groups[idx].append(block)
                    placed = true
                    break
                }
            }
            if !placed {
                groups.append([block])
            }
        }

        return groups.map { group in
            guard group.count > 1 else { return group[0] }
            let ordered = group.sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
            var mergedText = ""
            var unionBox = ordered[0].boundingBox
            for item in ordered {
                unionBox = unionBox.union(item.boundingBox)
                let piece = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if mergedText.isEmpty {
                    mergedText = piece
                } else if mergedText.hasSuffix("-") && piece.first?.isLetter == true {
                    mergedText.removeLast()
                    mergedText += piece
                } else {
                    mergedText += " " + piece
                }
            }
            let heights = ordered.map { $0.boundingBox.height }.sorted()
            let medianH = heights[heights.count / 2]
            return OCRTextBlock(
                text: mergedText,
                boundingBox: unionBox,
                bgHex: ordered[0].bgHex,
                fgHex: ordered[0].fgHex,
                isFloatingText: ordered.contains(where: \.isFloatingText),
                avgLineHeight: medianH,
                lineCount: ordered.count
            )
        }
    }

    private final class PixelColorSampler {
        let width: Int
        let height: Int
        private var bytes: [UInt8]

        init?(cgImage: CGImage) {
            let maxSide = 360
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
            // Sample perimeter just inside/around text region to determine whether it's a uniform speech bubble or textured art
            let minX = max(0, Int((b.minX - 0.006) * CGFloat(width)))
            let maxX = min(width - 1, Int((b.maxX + 0.006) * CGFloat(width)))
            let minY = max(0, Int((1.0 - (b.maxY + 0.006)) * CGFloat(height)))
            let maxY = min(height - 1, Int((1.0 - (b.minY - 0.006)) * CGFloat(height)))
            let midX = (minX + maxX) / 2
            let midY = (minY + maxY) / 2
            let q1X = (minX + midX) / 2
            let q3X = (midX + maxX) / 2
            let q1Y = (minY + midY) / 2
            let q3Y = (midY + maxY) / 2
            let points: [(Int, Int)] = [
                (minX, minY), (q1X, minY), (midX, minY), (q3X, minY), (maxX, minY),
                (minX, maxY), (q1X, maxY), (midX, maxY), (q3X, maxY), (maxX, maxY),
                (minX, q1Y), (minX, midY), (minX, q3Y),
                (maxX, q1Y), (maxX, midY), (maxX, q3Y)
            ]
            var rs: [Double] = [], gs: [Double] = [], bs: [Double] = []
            for (x, y) in points {
                let offset = (y * width + x) * 4
                guard offset + 2 < bytes.count else { continue }
                rs.append(Double(bytes[offset]))
                gs.append(Double(bytes[offset + 1]))
                bs.append(Double(bytes[offset + 2]))
            }
            guard !rs.isEmpty else { return ("#FFFFFF", "#111111", false) }
            let sortedR = rs.sorted(), sortedG = gs.sorted(), sortedB = bs.sorted()
            let rMed = sortedR[sortedR.count / 2]
            let gMed = sortedG[sortedG.count / 2]
            let bMed = sortedB[sortedB.count / 2]

            // Measure RGB spread (MAD) across perimeter: high spread = stylized title over wood/skin/artwork!
            var totalDev = 0.0
            for i in 0..<rs.count {
                totalDev += abs(rs[i] - rMed) + abs(gs[i] - gMed) + abs(bs[i] - bMed)
            }
            let meanAbsDev = totalDev / Double(rs.count * 3)
            let isTexturedArt = meanAbsDev > 28.0

            let luminance = 0.299 * rMed + 0.587 * gMed + 0.114 * bMed
            let maxC = max(rMed, gMed, bMed)
            let minC = min(rMed, gMed, bMed)
            let sat = maxC > 0 ? (maxC - minC) / maxC : 0

            // Large/outlined titles on colored textured backgrounds should render cleanly as floating pill text, never flat brown boxes
            let isLargeFloating = isTexturedArt || (sat > 0.26 && luminance > 55 && luminance < 220 && b.height > 0.032)

            if isLargeFloating {
                return ("rgba(14,14,18,0.82)", "#FFFFFF", true)
            }

            let bgHex: String
            let fgHex: String
            if luminance >= 210 && sat < 0.14 {
                // Crisp comic speech bubble white
                bgHex = "#FFFFFF"
                fgHex = "#111111"
            } else {
                bgHex = String(format: "#%02X%02X%02X", Int(rMed), Int(gMed), Int(bMed))
                fgHex = luminance >= 145 ? "#111111" : "#FFFFFF"
            }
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

    static func downloadImageData(from url: URL, usingTor: Bool, referer: String? = nil, cookieHeader: String? = nil, userAgent: String? = nil) async -> Data? {
        await ImageSaveService.downloadOriginalImageData(from: url, usingTor: usingTor, referer: referer, cookieHeader: cookieHeader, userAgent: userAgent)?.0
    }
}
