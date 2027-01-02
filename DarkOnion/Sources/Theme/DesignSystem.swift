import SwiftUI
import UIKit
import CoreImage
import AudioToolbox

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6: (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        case 3: (r, g, b) = (((int >> 8) & 0xF) * 17, ((int >> 4) & 0xF) * 17, (int & 0xF) * 17)
        default: (r, g, b) = (255, 255, 255)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: 1)
    }
}

// MARK: - Dynamic Wallpaper Adaptive Color Engine

@MainActor
final class WallpaperThemeEngine: ObservableObject {
    static let shared = WallpaperThemeEngine()

    @Published private(set) var adaptiveAccentDark: Color = Color(hex: "0A84FF")
    @Published private(set) var adaptiveAccentLight: Color = Color(hex: "007AFF")
    @Published private(set) var adaptiveAccentHexDark: String = "0A84FF"
    @Published private(set) var adaptiveDarkBg: Color = Color(hex: "0B0D14")
    @Published private(set) var adaptiveDarkSurface: Color = Color(hex: "141722")
    @Published private(set) var adaptiveDarkElevated: Color = Color(hex: "1E2231")
    @Published private(set) var adaptiveOLEDSurface: Color = Color(hex: "0D1018")
    @Published private(set) var adaptiveOLEDElevated: Color = Color(hex: "161A26")
    @Published private(set) var hasWallpaperTint: Bool = true

    private var lastKey: String = ""
    private var cachedTokens: [String: ExtractedPalette] = [:]

    private struct ExtractedPalette {
        let hasTint: Bool
        let accentDark: Color
        let accentLight: Color
        let accentHexDark: String
        let darkBg: Color
        let darkSurface: Color
        let darkElevated: Color
        let oledSurface: Color
        let oledElevated: Color
    }

    private init() {}

    var activeAccent: Color {
        if AppSettings.shared.themeMode.resolvedIsLight {
            return adaptiveAccentLight
        }
        return adaptiveAccentDark
    }

    var activeAccentHex: String {
        adaptiveAccentHexDark
    }

    func refresh(
        for wallpaper: WallpaperOption,
        customPath: String,
        fallbackAccent: AppAccentPalette,
        useWallpaperHue: Bool? = nil
    ) {
        let sampleWallpaper = useWallpaperHue ?? AppSettings.shared.autoAccentFromWallpaper
        let key: String
        if sampleWallpaper {
            key = wallpaper == .customPhoto
                ? "auto:custom:\(customPath)|fb:\(fallbackAccent.rawValue)"
                : "auto:wp:\(wallpaper.rawValue)|fb:\(fallbackAccent.rawValue)"
        } else {
            key = "manual:\(fallbackAccent.rawValue)"
        }
        guard key != lastKey else { return }
        lastKey = key

        if !sampleWallpaper {
            let derived = Self.derivePalette(from: fallbackAccent)
            withAnimation(.easeInOut(duration: 0.56)) {
                self.apply(derived)
            }
            return
        }

        if wallpaper == .pureBlack {
            let derived = Self.derivePalette(from: fallbackAccent)
            withAnimation(.easeInOut(duration: 0.56)) {
                self.apply(derived)
            }
            return
        }
        if let hit = cachedTokens[key] {
            withAnimation(.easeInOut(duration: 0.58)) {
                apply(hit)
            }
            return
        }

        let path = (wallpaper == .customPhoto) ? customPath : ""
        let asset = (wallpaper == .customPhoto) ? "" : wallpaper.rawValue
        let fbPalette = fallbackAccent

        DispatchQueue.global(qos: .userInitiated).async {
            let img: UIImage? = !path.isEmpty ? UIImage(contentsOfFile: path) : UIImage(named: asset)
            let extracted = Self.extractPalette(from: img, fallback: fbPalette)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.cachedTokens[key] = extracted
                if self.lastKey == key {
                    withAnimation(.easeInOut(duration: 0.62)) {
                        self.apply(extracted)
                    }
                }
            }
        }
    }

    private func apply(_ p: ExtractedPalette) {
        hasWallpaperTint = p.hasTint
        adaptiveAccentDark = p.accentDark
        adaptiveAccentLight = p.accentLight
        adaptiveAccentHexDark = p.accentHexDark
        adaptiveDarkBg = p.darkBg
        adaptiveDarkSurface = p.darkSurface
        adaptiveDarkElevated = p.darkElevated
        adaptiveOLEDSurface = p.oledSurface
        adaptiveOLEDElevated = p.oledElevated
    }

    private nonisolated static func uiColorHex(_ uic: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        uic.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    private nonisolated static func derivePalette(from palette: AppAccentPalette) -> ExtractedPalette {
        let baseDarkBg = (12.0 / 255.0, 13.0 / 255.0, 16.0 / 255.0)
        let baseDarkSurf = (21.0 / 255.0, 22.0 / 255.0, 28.0 / 255.0)
        let baseDarkElev = (31.0 / 255.0, 33.0 / 255.0, 41.0 / 255.0)
        let baseOledSurf = (15.0 / 255.0, 16.0 / 255.0, 20.0 / 255.0)
        let baseOledElev = (24.0 / 255.0, 25.0 / 255.0, 31.0 / 255.0)

        if palette == .titanium {
            return ExtractedPalette(
                hasTint: false,
                accentDark: Color(hex: "D1D5DB"),
                accentLight: Color(hex: "3A3A3C"),
                accentHexDark: "8E8E93",
                darkBg: Color(.sRGB, red: baseDarkBg.0, green: baseDarkBg.1, blue: baseDarkBg.2, opacity: 1),
                darkSurface: Color(.sRGB, red: baseDarkSurf.0, green: baseDarkSurf.1, blue: baseDarkSurf.2, opacity: 1),
                darkElevated: Color(.sRGB, red: baseDarkElev.0, green: baseDarkElev.1, blue: baseDarkElev.2, opacity: 1),
                oledSurface: Color(.sRGB, red: baseOledSurf.0, green: baseOledSurf.1, blue: baseOledSurf.2, opacity: 1),
                oledElevated: Color(.sRGB, red: baseOledElev.0, green: baseOledElev.1, blue: baseOledElev.2, opacity: 1)
            )
        }

        let hexStr = palette.hex
        var int: UInt64 = 0
        Scanner(string: hexStr).scanHexInt64(&int)
        let r = CGFloat((int >> 16) & 0xFF) / 255.0
        let g = CGFloat((int >> 8) & 0xFF) / 255.0
        let b = CGFloat(int & 0xFF) / 255.0
        let baseUIC = UIColor(red: r, green: g, blue: b, alpha: 1.0)
        var hue: CGFloat = 0, sat: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        baseUIC.getHue(&hue, saturation: &sat, brightness: &bri, alpha: &alpha)

        let darkAccentUIC = baseUIC
        let lightAccentUIC = UIColor(hue: hue, saturation: min(0.95, max(0.65, sat)), brightness: min(0.76, bri * 0.85), alpha: 1.0)
        let tintUIC = UIColor(hue: hue, saturation: min(0.62, max(0.32, sat * 0.75)), brightness: 0.22, alpha: 1.0)
        var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0
        tintUIC.getRed(&tr, green: &tg, blue: &tb, alpha: &alpha)

        func blend(_ base: (Double, Double, Double), _ amount: Double) -> Color {
            Color(
                .sRGB,
                red: min(1, base.0 * (1 - amount) + Double(tr) * amount),
                green: min(1, base.1 * (1 - amount) + Double(tg) * amount),
                blue: min(1, base.2 * (1 - amount) + Double(tb) * amount),
                opacity: 1
            )
        }

        return ExtractedPalette(
            hasTint: true,
            accentDark: Color(uiColor: darkAccentUIC),
            accentLight: Color(uiColor: lightAccentUIC),
            accentHexDark: hexStr,
            darkBg: blend(baseDarkBg, 0.26),
            darkSurface: blend(baseDarkSurf, 0.22),
            darkElevated: blend(baseDarkElev, 0.20),
            oledSurface: blend(baseOledSurf, 0.18),
            oledElevated: blend(baseOledElev, 0.18)
        )
    }

    private nonisolated static func extractPalette(from image: UIImage?, fallback: AppAccentPalette) -> ExtractedPalette {
        let baseDarkBg = (12.0 / 255.0, 13.0 / 255.0, 16.0 / 255.0)
        let baseDarkSurf = (21.0 / 255.0, 22.0 / 255.0, 28.0 / 255.0)
        let baseDarkElev = (31.0 / 255.0, 33.0 / 255.0, 41.0 / 255.0)
        let baseOledSurf = (15.0 / 255.0, 16.0 / 255.0, 20.0 / 255.0)
        let baseOledElev = (24.0 / 255.0, 25.0 / 255.0, 31.0 / 255.0)

        let neutral = derivePalette(from: fallback)
        guard let cg = image?.cgImage else { return neutral }
        let side = 24
        var raw = [UInt8](repeating: 0, count: side * side * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &raw,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return neutral }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))

        var sumCos = 0.0
        var sumSin = 0.0
        var sumSat = 0.0
        var weight = 0.0

        for i in stride(from: 0, to: raw.count, by: 4) {
            let r = Double(raw[i]) / 255.0
            let g = Double(raw[i + 1]) / 255.0
            let b = Double(raw[i + 2]) / 255.0
            let maxC = max(r, g, b)
            let minC = min(r, g, b)
            let delta = maxC - minC
            let sat = maxC > 0 ? delta / maxC : 0
            guard sat > 0.16, maxC > 0.14, maxC < 0.96 else { continue }
            var hue = 0.0
            if maxC == r { hue = ((g - b) / delta).truncatingRemainder(dividingBy: 6) }
            else if maxC == g { hue = ((b - r) / delta) + 2 }
            else { hue = ((r - g) / delta) + 4 }
            if hue < 0 { hue += 6 }
            let rad = (hue / 6.0) * 2.0 * Double.pi
            let w = sat * (0.4 + maxC * 0.6)
            sumCos += cos(rad) * w
            sumSin += sin(rad) * w
            sumSat += sat * w
            weight += w
        }

        let totalPixels = Double(side * side)
        guard weight > totalPixels * 0.025 else { return neutral }
        let vectorLen = hypot(sumCos, sumSin) / weight
        guard vectorLen >= 0.30 else { return neutral }

        var avgHue = atan2(sumSin, sumCos) / (2.0 * Double.pi)
        if avgHue < 0 { avgHue += 1.0 }
        let avgSat = sumSat / weight

        let darkAccentUIC = UIColor(hue: avgHue, saturation: min(0.84, max(0.56, avgSat * 1.15)), brightness: 0.95, alpha: 1.0)
        let lightAccentUIC = UIColor(hue: avgHue, saturation: min(0.88, max(0.64, avgSat * 1.25)), brightness: 0.72, alpha: 1.0)
        let tintUIC = UIColor(hue: avgHue, saturation: min(0.68, max(0.36, avgSat)), brightness: 0.24, alpha: 1.0)

        var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
        tintUIC.getRed(&tr, green: &tg, blue: &tb, alpha: &ta)

        func blend(_ base: (Double, Double, Double), _ amount: Double) -> Color {
            Color(
                .sRGB,
                red: min(1, base.0 * (1 - amount) + Double(tr) * amount),
                green: min(1, base.1 * (1 - amount) + Double(tg) * amount),
                blue: min(1, base.2 * (1 - amount) + Double(tb) * amount),
                opacity: 1
            )
        }

        return ExtractedPalette(
            hasTint: true,
            accentDark: Color(uiColor: darkAccentUIC),
            accentLight: Color(uiColor: lightAccentUIC),
            accentHexDark: uiColorHex(darkAccentUIC),
            darkBg: blend(baseDarkBg, 0.28),
            darkSurface: blend(baseDarkSurf, 0.24),
            darkElevated: blend(baseDarkElev, 0.22),
            oledSurface: blend(baseOledSurf, 0.18),
            oledElevated: blend(baseOledElev, 0.18)
        )
    }
}

// MARK: - 3-Mode Adaptive Theme Palette (Light / Dark / OLED Pure Black)

@MainActor
enum ThemePalette {
    static var currentMode: AppThemeMode { AppSettings.shared.themeMode }
    static var isLight: Bool { currentMode.resolvedIsLight }
    static var accent: Color { WallpaperThemeEngine.shared.activeAccent }

    static func background(mode: AppThemeMode? = nil) -> Color {
        let m = mode ?? currentMode
        switch m {
        case .system: return m.resolvedIsLight ? Color(hex: "F5F5F7") : WallpaperThemeEngine.shared.adaptiveDarkBg
        case .light: return Color(hex: "F5F5F7")
        case .dark: return WallpaperThemeEngine.shared.adaptiveDarkBg
        case .oled: return Color.black
        }
    }

    static func background(pureOLED: Bool) -> Color {
        if isLight { return Color(hex: "F5F5F7") }
        return pureOLED ? Color.black : WallpaperThemeEngine.shared.adaptiveDarkBg
    }

    static func surface(mode: AppThemeMode? = nil) -> Color {
        let m = mode ?? currentMode
        switch m {
        case .system: return m.resolvedIsLight ? Color.white.opacity(0.92) : WallpaperThemeEngine.shared.adaptiveDarkSurface
        case .light: return Color.white.opacity(0.92)
        case .dark: return WallpaperThemeEngine.shared.adaptiveDarkSurface
        case .oled: return WallpaperThemeEngine.shared.adaptiveOLEDSurface
        }
    }

    static func surface(pureOLED: Bool) -> Color {
        if isLight { return Color.white.opacity(0.92) }
        return pureOLED ? WallpaperThemeEngine.shared.adaptiveOLEDSurface : WallpaperThemeEngine.shared.adaptiveDarkSurface
    }

    static func surfaceElevated(pureOLED: Bool) -> Color {
        if isLight { return Color(hex: "E9EBF0") }
        return pureOLED ? WallpaperThemeEngine.shared.adaptiveOLEDElevated : WallpaperThemeEngine.shared.adaptiveDarkElevated
    }

    static func hairline() -> Color {
        isLight ? Color.black.opacity(0.10) : accent.opacity(0.22)
    }

    static func cardBorder(mode: AppThemeMode? = nil) -> Color {
        let m = mode ?? currentMode
        switch m {
        case .system: return m.resolvedIsLight ? Color.black.opacity(0.08) : accent.opacity(0.22)
        case .light: return Color.black.opacity(0.08)
        case .dark: return accent.opacity(0.22)
        case .oled: return accent.opacity(0.24)
        }
    }

    static func primaryText(highContrast: Bool) -> Color {
        if isLight { return highContrast ? Color.black : Color(hex: "1C1C1E") }
        return highContrast ? Color.white : Color(hex: "F3F6FA")
    }

    static func secondaryText(highContrast: Bool) -> Color {
        if isLight { return highContrast ? Color(hex: "4B5563") : Color(hex: "6B7280") }
        return highContrast ? Color(hex: "9AA6B8") : Color(hex: "8390A3")
    }

    static let online = Color(hex: "34D399")
    static let warning = Color(hex: "FBBF24")
    static let danger = Color(hex: "F87171")

    static var colorScheme: ColorScheme? {
        switch currentMode {
        case .system: return nil
        case .light: return .light
        case .dark, .oled: return .dark
        }
    }

    static func uiWeight(base: Font.Weight = .regular) -> Font.Weight {
        let level = AppSettings.shared.uiFontWeightLevel
        switch level {
        case 0:
            switch base {
            case .bold, .heavy, .black: return .semibold
            case .semibold: return .medium
            case .medium: return .regular
            default: return .light
            }
        case 2:
            switch base {
            case .ultraLight, .thin, .light: return .regular
            case .regular: return .medium
            case .medium: return .semibold
            case .semibold: return .bold
            default: return base
            }
        default:
            return base
        }
    }

    static func uiFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: AppSettings.shared.scaledUIFontSize(size), weight: uiWeight(base: weight), design: design)
    }
}

// MARK: - In-Memory Custom Wallpaper Cache (Eliminates 30fps Disk Decode Jank)

@MainActor
final class WallpaperImageCache: ObservableObject {
    static let shared = WallpaperImageCache()
    @Published private(set) var cachedImage: UIImage?
    @Published private(set) var cacheVersion: Int = 0
    private let memoryCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 18
        return c
    }()
    private var inFlightKeys: Set<String> = []
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private nonisolated(unsafe) var memoryWarningObserver: NSObjectProtocol?

    private init() {
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.memoryCache.removeAllObjects()
                self?.cachedImage = nil
            }
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    func image(forPath path: String, blurRadius: Double = 0, maxDimension: CGFloat = 1280) -> UIImage? {
        guard !path.isEmpty else {
            cachedImage = nil
            return nil
        }
        let roundedBlur = (blurRadius * 2).rounded() / 2
        let bucket = Int(max(200, (maxDimension / 100).rounded() * 100))
        let key = "file:\(path)|w:\(bucket)|b:\(roundedBlur)"
        return resolve(key: key, sourcePath: path, assetName: nil, blurRadius: roundedBlur, maxDimension: CGFloat(bucket), updatePrimary: maxDimension >= 900)
    }

    func assetImage(named name: String, blurRadius: Double = 0, maxDimension: CGFloat = 1280) -> UIImage? {
        guard !name.isEmpty else { return nil }
        let roundedBlur = (blurRadius * 2).rounded() / 2
        let bucket = Int(max(200, (maxDimension / 100).rounded() * 100))
        let key = "asset:\(name)|w:\(bucket)|b:\(roundedBlur)"
        return resolve(key: key, sourcePath: nil, assetName: name, blurRadius: roundedBlur, maxDimension: CGFloat(bucket), updatePrimary: false)
    }

    private static func downscaleOffMain(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let maxSide = max(size.width, size.height)
        guard maxSide > maxDimension, maxSide > 1 else {
            return image.preparingForDisplay() ?? image
        }
        let scale = maxDimension / maxSide
        let target = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        if let thumb = image.preparingThumbnail(of: target) {
            return thumb
        }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: target, format: fmt)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private func resolve(key: String, sourcePath: String?, assetName: String?, blurRadius: Double, maxDimension: CGFloat, updatePrimary: Bool) -> UIImage? {
        let nsKey = key as NSString
        if let hit = memoryCache.object(forKey: nsKey) {
            return hit
        }
        if !inFlightKeys.contains(key) {
            inFlightKeys.insert(key)
            DispatchQueue.global(qos: .userInitiated).async {
                let raw: UIImage? = sourcePath.flatMap { UIImage(contentsOfFile: $0) }
                    ?? assetName.flatMap { UIImage(named: $0) }
                guard let base = raw else {
                    DispatchQueue.main.async { [weak self] in
                        self?.inFlightKeys.remove(key)
                    }
                    return
                }
                let scaled = Self.downscaleOffMain(base, maxDimension: maxDimension)
                let output: UIImage
                if blurRadius >= 0.5, let ci = CIImage(image: scaled) {
                    let clamped = ci.clampedToExtent()
                    if let filter = CIFilter(name: "CIGaussianBlur") {
                        filter.setValue(clamped, forKey: kCIInputImageKey)
                        filter.setValue(blurRadius * 1.4, forKey: kCIInputRadiusKey)
                        if let outCI = filter.outputImage?.cropped(to: ci.extent),
                           let cg = Self.ciContext.createCGImage(outCI, from: ci.extent) {
                            output = UIImage(cgImage: cg, scale: scaled.scale, orientation: scaled.imageOrientation)
                        } else {
                            output = scaled
                        }
                    } else {
                        output = scaled
                    }
                } else {
                    output = scaled
                }
                let prepared = output.preparingForDisplay() ?? output
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.inFlightKeys.remove(key)
                    self.memoryCache.setObject(prepared, forKey: nsKey)
                    if updatePrimary {
                        self.cachedImage = prepared
                    }
                    self.cacheVersion &+= 1
                }
            }
        }
        return nil
    }
}

// MARK: - Adaptive Device Metrics (iPhone 12 mini -> 17 Pro Max & iPad)

struct DeviceMetrics {
    let width: CGFloat
    let height: CGFloat

    var isCompact: Bool { width <= 378 }
    var isMax: Bool { width >= 425 && width < 700 }
    var isPad: Bool { width >= 700 }

    var horizontalPadding: CGFloat { isPad ? 36 : (isCompact ? 16 : (isMax ? 24 : 20)) }
    @MainActor var favoriteColumns: Int {
        if isPad { return 6 }
        return AppSettings.shared.favoriteColumns == 3 ? 3 : 4
    }
    @MainActor var favoriteIconSize: CGFloat {
        let scale = CGFloat(max(0.85, min(1.15, AppSettings.shared.favoriteIconScale)))
        if isPad { return 74 * scale }
        let cols = AppSettings.shared.favoriteColumns
        let base: CGFloat = isCompact ? 62 : (isMax ? 72 : 68)
        return (cols == 3 ? base + 8 : base) * scale
    }
    var favoriteSpacing: CGFloat { isPad ? 26 : (isCompact ? 12 : 16) }
    @MainActor var bottomBarButtonSize: CGFloat {
        let base: CGFloat = isCompact ? 46 : 50
        return max(40, min(58, base + AppSettings.shared.bottomBarSize.heightDelta))
    }
    @MainActor var bottomBarCapsuleHeight: CGFloat {
        let base: CGFloat = isCompact ? 46 : 50
        return max(40, min(58, base + AppSettings.shared.bottomBarSize.heightDelta))
    }
    var bottomBarPaddingBottom: CGFloat { isCompact ? 6 : 8 }
    var titleFontSize: CGFloat { isPad ? 38 : (isCompact ? 29 : 33) }
}

// MARK: - Haptics & Motion (Cached Generators for Zero Tap Overhead)

@MainActor
enum Haptics {
    private static let lightGen = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGen = UIImpactFeedbackGenerator(style: .medium)
    private static let softGen = UIImpactFeedbackGenerator(style: .soft)
    private static let selectGen = UISelectionFeedbackGenerator()
    private static let notifyGen = UINotificationFeedbackGenerator()

    private static func playClickIfEnabled() {
        if AppSettings.shared.uiSoundEnabled {
            AudioServicesPlaySystemSound(1104)
        }
    }

    static func light() {
        playClickIfEnabled()
        let s = AppSettings.shared.hapticsStrength
        guard s != .off else { return }
        if s == .soft { softGen.impactOccurred(intensity: 0.55) }
        else { lightGen.impactOccurred(intensity: 0.85) }
    }
    static func medium() {
        playClickIfEnabled()
        let s = AppSettings.shared.hapticsStrength
        guard s != .off else { return }
        if s == .soft { lightGen.impactOccurred(intensity: 0.65) }
        else { mediumGen.impactOccurred(intensity: 0.95) }
    }
    static func soft() {
        let s = AppSettings.shared.hapticsStrength
        guard s != .off else { return }
        softGen.impactOccurred(intensity: s == .soft ? 0.45 : 0.75)
    }
    static func selection() {
        guard AppSettings.shared.hapticsStrength != .off else { return }
        selectGen.selectionChanged()
    }
    static func success() { guard AppSettings.shared.hapticsStrength != .off else { return }; notifyGen.notificationOccurred(.success) }
    static func warning() { guard AppSettings.shared.hapticsStrength != .off else { return }; notifyGen.notificationOccurred(.warning) }
    static func error() { guard AppSettings.shared.hapticsStrength != .off else { return }; notifyGen.notificationOccurred(.error) }
}

enum Motion {
    private static func isReduced(_ override: Bool) -> Bool {
        override || UIAccessibility.isReduceMotionEnabled
    }
    static func spring(reduced: Bool = false) -> Animation {
        isReduced(reduced) ? .easeOut(duration: 0.16) : .spring(response: 0.66, dampingFraction: 0.94)
    }
    static func switcher(reduced: Bool = false) -> Animation {
        isReduced(reduced) ? .easeOut(duration: 0.18) : .spring(response: 0.72, dampingFraction: 0.94)
    }
    static func interactive(reduced: Bool = false) -> Animation {
        isReduced(reduced) ? .easeOut(duration: 0.12) : .interactiveSpring(response: 0.56, dampingFraction: 0.93)
    }
    static func snappy(reduced: Bool = false) -> Animation {
        isReduced(reduced) ? .easeOut(duration: 0.12) : .spring(response: 0.54, dampingFraction: 0.93)
    }
    static func smooth(reduced: Bool = false) -> Animation {
        isReduced(reduced) ? .easeOut(duration: 0.16) : .smooth(duration: 0.64)
    }
    static func popover(reduced: Bool = false) -> Animation {
        isReduced(reduced) ? .easeOut(duration: 0.14) : .spring(response: 0.60, dampingFraction: 0.93)
    }
    static func progress(reduced: Bool = false) -> Animation {
        isReduced(reduced) ? .linear(duration: 0.10) : .easeInOut(duration: 0.36)
    }
    static func press(reduced: Bool = false) -> Animation {
        isReduced(reduced) ? .easeOut(duration: 0.10) : .spring(response: 0.36, dampingFraction: 0.88)
    }
}

// MARK: - Adaptive Liquid Glass Surface (Light / Dark / OLED, iOS 17–26+)

struct LiquidGlassBackground<S: InsettableShape>: View {
    let shape: S
    let tintOpacity: Double
    let interactive: Bool
    var specularStrength: Double = 1.0
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    var body: some View {
        let light = colorScheme == .light
        let isOLED = !light && AppSettings.shared.themeMode == .oled
        let darkSurface = isOLED ? wpTheme.adaptiveOLEDSurface : Color(hex: "1C1C1F")
        let tintAccent = wpTheme.hasWallpaperTint ? (light ? wpTheme.adaptiveAccentLight : wpTheme.adaptiveAccentDark) : (light ? Color(hex: "1C1C1E") : .white)
        if #available(iOS 26.0, *) {
            let fillColor: Color = light
                ? Color.white.opacity(max(0.30, tintOpacity * 0.60))
                : darkSurface.opacity(max(0.28, tintOpacity * 0.62))
            let tintColor: Color = light
                ? tintAccent.opacity(interactive ? 0.14 : 0.07)
                : tintAccent.opacity(interactive ? 0.12 : 0.06)
            let baseGlass: Glass = interactive ? .regular.tint(tintColor).interactive() : .regular.tint(tintColor)
            shape
                .fill(fillColor)
                .glassEffect(baseGlass, in: shape)
                .overlay { specularBorder(light: light, accent: tintAccent) }
        } else {
            let overlayColor: Color = light
                ? Color.white.opacity(max(0.50, tintOpacity * 0.80))
                : darkSurface.opacity(max(0.52, tintOpacity))
            let shadowColor: Color = light ? Color.black.opacity(0.06) : Color.black.opacity(0.36)
            shape
                .fill(.ultraThinMaterial)
                .overlay { shape.fill(overlayColor) }
                .overlay { specularBorder(light: light, accent: tintAccent) }
                .shadow(color: shadowColor, radius: 8, x: 0, y: 3)
        }
    }

    private func specularBorder(light: Bool, accent: Color) -> some View {
        let colors: [Color] = light
            ? [Color.white.opacity(0.88), accent.opacity(wpTheme.hasWallpaperTint ? 0.24 : 0.14), Color.white.opacity(0.45)]
            : [accent.opacity((wpTheme.hasWallpaperTint ? 0.44 : 0.30) * specularStrength), Color.white.opacity(0.06), accent.opacity((wpTheme.hasWallpaperTint ? 0.24 : 0.16) * specularStrength)]
        return shape.strokeBorder(
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing),
            lineWidth: 0.78
        )
    }
}

// MARK: - Theme-Adaptive macOS / iOS Squircle Icon (Zero Per-Row Redraw Overhead)

struct TelegramSquircleIcon: View {
    let symbol: String
    let colors: [Color]
    var size: CGFloat = 29
    var preserveOriginalColor: Bool = false
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    var body: some View {
        let corner = size * 0.23
        let useAccentTint = settings.tintedSettingsIcons && !preserveOriginalColor && wpTheme.hasWallpaperTint
        let base = useAccentTint ? wpTheme.activeAccent : (colors.first ?? wpTheme.activeAccent)
        let end = useAccentTint ? wpTheme.activeAccent.opacity(0.76) : (colors.count > 1 ? colors[1] : base)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)

        ZStack {
            if useAccentTint || colors.count > 1 {
                shape.fill(
                    LinearGradient(
                        colors: [base, end],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            } else {
                shape.fill(base)
            }
            Image(systemName: symbol)
                .font(.system(size: size * 0.50, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.12 : 0.0), lineWidth: 0.5)
        )
    }
}

// MARK: - Breathing Onion Shield Glyph

struct OnionShieldGlyph: View {
    var statusColor: Color? = nil
    var size: CGFloat = 22
    var isLight: Bool = false
    var pulsing: Bool = false

    @State private var pulse = false

    var body: some View {
        let fg: Color = isLight ? Color(hex: "1C1C1E") : .white
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Image(systemName: "shield")
                    .font(.system(size: size, weight: .regular))
                    .foregroundStyle(fg.opacity(0.92))
                Canvas { ctx, canvasSize in
                    let w = canvasSize.width, h = canvasSize.height
                    let cx = w / 2, cy = h * 0.53
                    for scale in [0.92, 0.56] {
                        var path = Path()
                        let rw = w * 0.23 * scale
                        let topY = cy - h * 0.22 * scale
                        let botY = cy + h * 0.19 * scale
                        path.move(to: CGPoint(x: cx, y: topY))
                        path.addCurve(to: CGPoint(x: cx, y: botY), control1: CGPoint(x: cx + rw * 1.4, y: cy - h * 0.04 * scale), control2: CGPoint(x: cx + rw * 1.2, y: botY))
                        path.addCurve(to: CGPoint(x: cx, y: topY), control1: CGPoint(x: cx - rw * 1.2, y: botY), control2: CGPoint(x: cx - rw * 1.4, y: cy - h * 0.04 * scale))
                        ctx.stroke(path, with: .color(fg.opacity(scale > 0.7 ? 0.90 : 0.65)), lineWidth: max(0.85, size * 0.052))
                    }
                }
                .frame(width: size * 0.9, height: size * 0.9)
            }
            if let statusColor {
                ZStack {
                    if pulsing && !AppSettings.shared.reducedMotionOverride {
                        Circle()
                            .fill(statusColor.opacity(0.42))
                            .frame(width: max(10, size * 0.52), height: max(10, size * 0.52))
                            .scaleEffect(pulse ? 1.42 : 0.85)
                            .opacity(pulse ? 0.0 : 0.75)
                            .animation(.easeOut(duration: 1.4).repeatForever(autoreverses: false), value: pulse)
                    }
                    Circle()
                        .fill(statusColor)
                        .frame(width: max(6, size * 0.30), height: max(6, size * 0.30))
                        .overlay(Circle().stroke(isLight ? Color.white : Color.black, lineWidth: 1.2))
                }
                .offset(x: 2, y: 2)
                .onAppear { pulse = pulsing }
                .onChange(of: pulsing) { _, v in pulse = v }
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Theme-Adaptive Minimalist Start Page Icons (Light / Dark / OLED)

struct FavoriteBrandIcon: View {
    let item: FavoriteItem
    let size: CGFloat
    var iconShape: FavoriteIconShape = .squircle
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isLight = colorScheme == .light
        let corner = iconShape.cornerRadius(for: size)
        Group {
            switch item.engineKey {
            case SearchEngine.torch.rawValue:
                richTile(
                    colors: [Color(hex: "FFAD29"), Color(hex: "FF521B"), Color(hex: "9D174D")],
                    corner: corner
                ) {
                    ZStack {
                        Image(systemName: "flame.fill")
                            .font(.system(size: size * 0.52, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: Color(hex: "5C0A0A").opacity(0.32), radius: 3, y: 2)
                        Image(systemName: "flame.fill")
                            .font(.system(size: size * 0.27, weight: .bold))
                            .foregroundStyle(Color(hex: "FFE66D"))
                            .offset(y: size * 0.088)
                    }
                }
            case SearchEngine.ahmia.rawValue:
                richTile(
                    colors: [Color(hex: "4F8CFF"), Color(hex: "1D4ED8"), Color(hex: "0F172A")],
                    corner: corner
                ) {
                    Canvas { ctx, s in
                        let c = CGPoint(x: s.width / 2, y: s.height / 2)
                        let r1 = min(s.width, s.height) * 0.32
                        let r2 = r1 * 0.58
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r1, y: c.y - r1, width: r1 * 2, height: r1 * 2)),
                                   with: .color(.white.opacity(0.95)), lineWidth: max(1.1, size * 0.046))
                        ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r2, y: c.y - r2, width: r2 * 2, height: r2 * 2)),
                                   with: .color(Color(hex: "93C5FD").opacity(0.88)), lineWidth: max(0.9, size * 0.038))
                        let core = size * 0.145
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - core / 2, y: c.y - core / 2, width: core, height: core)),
                                 with: .color(.white))
                        let ping = size * 0.125
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x + r1 * 0.68 - ping / 2, y: c.y - r1 * 0.68 - ping / 2, width: ping, height: ping)),
                                 with: .color(Color(hex: "34D399")))
                    }
                    .frame(width: size, height: size)
                }
            case SearchEngine.haystak.rawValue:
                richTile(
                    colors: [Color(hex: "22C55E"), Color(hex: "059669"), Color(hex: "064E3B")],
                    corner: corner
                ) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .font(.system(size: size * 0.48, weight: .semibold))
                        .foregroundStyle(
                            LinearGradient(colors: [.white, Color(hex: "D1FAE5")], startPoint: .top, endPoint: .bottom)
                        )
                        .shadow(color: .black.opacity(0.28), radius: 3, y: 2)
                }
            case SearchEngine.youtube.rawValue:
                richTile(
                    colors: [Color(hex: "FF2442"), Color(hex: "DC0026"), Color(hex: "9E001A")],
                    corner: corner
                ) {
                    ZStack {
                        RoundedRectangle(cornerRadius: size * 0.125, style: .continuous)
                            .fill(Color.white)
                            .frame(width: size * 0.64, height: size * 0.45)
                            .shadow(color: .black.opacity(0.25), radius: 3, y: 1.5)
                        Image(systemName: "play.fill")
                            .font(.system(size: size * 0.22, weight: .bold))
                            .foregroundStyle(Color(hex: "E1062C"))
                            .offset(x: size * 0.015)
                    }
                }
            case SearchEngine.apple.rawValue:
                richTile(
                    colors: isLight
                        ? [Color(hex: "FFFFFF"), Color(hex: "ECEEF2"), Color(hex: "D5D9E0")]
                        : [Color(hex: "43434A"), Color(hex: "1E1E24"), Color(hex: "0C0C0F")],
                    corner: corner,
                    rimColor: isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.26)
                ) {
                    Image(systemName: "applelogo")
                        .font(.system(size: size * 0.50, weight: .medium))
                        .foregroundStyle(
                            isLight
                                ? LinearGradient(colors: [Color(hex: "111114"), Color(hex: "3A3A3E")], startPoint: .top, endPoint: .bottom)
                                : LinearGradient(colors: [.white, Color(hex: "D4D4D8")], startPoint: .top, endPoint: .bottom)
                        )
                        .offset(y: -size * 0.018)
                }
            case SearchEngine.wikipedia.rawValue:
                richTile(
                    colors: [Color(hex: "FFFFFF"), Color(hex: "EAECF0"), Color(hex: "CBD5E1")],
                    corner: corner,
                    rimColor: Color.black.opacity(0.10)
                ) {
                    ZStack {
                        if iconShape == .circle {
                            Circle()
                                .strokeBorder(Color(hex: "64748B").opacity(0.24), lineWidth: 1)
                                .padding(size * 0.11)
                        } else {
                            RoundedRectangle(cornerRadius: corner * 0.72, style: .continuous)
                                .strokeBorder(Color(hex: "64748B").opacity(0.24), lineWidth: 1)
                                .padding(size * 0.11)
                        }
                        Text("W")
                            .font(.system(size: size * 0.52, weight: .medium, design: .serif))
                            .foregroundStyle(Color(hex: "0F172A"))
                            .shadow(color: .white.opacity(0.85), radius: 0, y: 1)
                    }
                }
            case SearchEngine.duckDuckGoOnion.rawValue:
                richTile(
                    colors: [Color(hex: "FF7B50"), Color(hex: "DE5833"), Color(hex: "B83B1D")],
                    corner: corner
                ) {
                    Canvas { ctx, s in
                        let w = s.width, h = s.height
                        var duck = Path()
                        duck.move(to: CGPoint(x: w * 0.32, y: h * 0.70))
                        duck.addCurve(to: CGPoint(x: w * 0.52, y: h * 0.28), control1: CGPoint(x: w * 0.28, y: h * 0.48), control2: CGPoint(x: w * 0.36, y: h * 0.28))
                        duck.addCurve(to: CGPoint(x: w * 0.65, y: h * 0.43), control1: CGPoint(x: w * 0.62, y: h * 0.28), control2: CGPoint(x: w * 0.66, y: h * 0.36))
                        duck.addCurve(to: CGPoint(x: w * 0.59, y: h * 0.70), control1: CGPoint(x: w * 0.58, y: h * 0.49), control2: CGPoint(x: w * 0.60, y: h * 0.60))
                        duck.closeSubpath()
                        ctx.fill(duck, with: .color(.white))
                        var beak = Path()
                        beak.move(to: CGPoint(x: w * 0.60, y: h * 0.40))
                        beak.addLine(to: CGPoint(x: w * 0.77, y: h * 0.43))
                        beak.addCurve(to: CGPoint(x: w * 0.59, y: h * 0.48), control1: CGPoint(x: w * 0.75, y: h * 0.49), control2: CGPoint(x: w * 0.64, y: h * 0.49))
                        beak.closeSubpath()
                        ctx.fill(beak, with: .color(Color(hex: "FFD166")))
                        ctx.fill(Path(ellipseIn: CGRect(x: w * 0.51, y: h * 0.355, width: w * 0.055, height: w * 0.055)), with: .color(Color(hex: "1C1C1E")))
                    }
                    .frame(width: size, height: size)
                }
            case SearchEngine.google.rawValue:
                richTile(
                    colors: [Color(hex: "FFFFFF"), Color(hex: "F1F5F9"), Color(hex: "E2E8F0")],
                    corner: corner,
                    rimColor: Color.black.opacity(0.10)
                ) {
                    Canvas { ctx, s in
                        let c = CGPoint(x: s.width / 2, y: s.height / 2)
                        let r = min(s.width, s.height) * 0.25
                        let lw = max(1.8, size * 0.115)
                        let segs: [(Double, Double, String)] = [
                            (-45, 45, "4285F4"),
                            (45, 145, "34A853"),
                            (145, 225, "FBBC05"),
                            (225, 315, "EA4335")
                        ]
                        for (a0, a1, hex) in segs {
                            var p = Path()
                            p.addArc(center: c, radius: r, startAngle: .degrees(a0), endAngle: .degrees(a1), clockwise: false)
                            ctx.stroke(p, with: .color(Color(hex: hex)), style: StrokeStyle(lineWidth: lw, lineCap: .butt))
                        }
                        var bar = Path()
                        bar.move(to: CGPoint(x: c.x - r * 0.05, y: c.y))
                        bar.addLine(to: CGPoint(x: c.x + r + lw * 0.45, y: c.y))
                        ctx.stroke(bar, with: .color(Color(hex: "4285F4")), style: StrokeStyle(lineWidth: lw, lineCap: .butt))
                    }
                    .frame(width: size, height: size)
                }
            case SearchEngine.brave.rawValue:
                richTile(
                    colors: [Color(hex: "FF6348"), Color(hex: "E11D48"), Color(hex: "881337")],
                    corner: corner
                ) {
                    Image(systemName: "shield.fill")
                        .font(.system(size: size * 0.48, weight: .semibold))
                        .foregroundStyle(.white)
                }
            default:
                let base = Color(hex: item.accentHex)
                richTile(colors: [base.opacity(0.95), base, Color.black.opacity(0.55)], corner: corner) {
                    if item.iconSymbol == "globe" {
                        let initial = String(item.title.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
                        Text(initial.isEmpty ? "D" : initial)
                            .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: item.iconSymbol)
                            .font(.system(size: size * 0.44, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .shadow(color: .black.opacity(isLight ? 0.14 : 0.44), radius: isLight ? 7 : 9, x: 0, y: 4)
    }

    private func richTile<Content: View>(
        colors: [Color],
        corner: CGFloat,
        rimColor: Color = Color.white.opacity(0.32),
        @ViewBuilder content: () -> Content
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            shape.fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.30), Color.white.opacity(0.05), .clear],
                    startPoint: .top,
                    endPoint: .center
                )
            )
            content()
            shape.strokeBorder(
                LinearGradient(colors: [rimColor, rimColor.opacity(0.18), Color.black.opacity(0.20)], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.8
            )
        }
        .frame(width: size, height: size)
        .clipShape(shape)
    }
}

// MARK: - Smooth 120 Hz Sparkline

struct LatencySparkline: View {
    let samples: [Double]
    var strokeColor: Color = .white.opacity(0.75)

    var body: some View {
        Canvas { ctx, size in
            let data = samples.count >= 2 ? samples : [48, 52, 46, 55, 42, 44, 41]
            let minVal = max(0, (data.min() ?? 0) * 0.75)
            let maxVal = max(minVal + 10, (data.max() ?? 100) * 1.12)
            let stepX = size.width / CGFloat(max(1, data.count - 1))
            func point(at i: Int) -> CGPoint {
                let norm = (data[i] - minVal) / (maxVal - minVal)
                return CGPoint(x: CGFloat(i) * stepX, y: size.height - CGFloat(norm) * (size.height - 6) - 3)
            }
            var path = Path()
            path.move(to: point(at: 0))
            for idx in 1..<data.count {
                let p = point(at: idx - 1), c = point(at: idx)
                let mid = (p.x + c.x) / 2
                path.addCurve(to: c, control1: CGPoint(x: mid, y: p.y), control2: CGPoint(x: mid, y: c.y))
            }
            var fill = path
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            ctx.fill(fill, with: .linearGradient(Gradient(colors: [strokeColor.opacity(0.22), Color.clear]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(path, with: .color(strokeColor), style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
        }
    }
}

// MARK: - Wallpaper Backdrop (Custom Photos + Built-in + Light/Dark/OLED)

struct WallpaperBackdrop: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpCache = WallpaperImageCache.shared
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    var body: some View {
        let isLight = settings.themeMode.resolvedIsLight
        let harmonyStrength = settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0.0
        GeometryReader { proxy in
            ZStack {
                ThemePalette.background(mode: settings.themeMode)
                if settings.wallpaper == .customPhoto,
                   !settings.customWallpaperPath.isEmpty,
                   let uiImg = wpCache.image(forPath: settings.customWallpaperPath, blurRadius: settings.wallpaperBlur, maxDimension: 1280) {
                    Image(uiImage: uiImg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .opacity(settings.wallpaperOpacity)
                        .clipped()
                    if harmonyStrength > 0.01 {
                        wpTheme.activeAccent
                            .opacity(harmonyStrength * (isLight ? 0.42 : 0.65))
                            .blendMode(.color)
                        RadialGradient(
                            colors: [wpTheme.activeAccent.opacity(harmonyStrength * (isLight ? 0.25 : 0.45)), .clear],
                            center: .top,
                            startRadius: 20,
                            endRadius: max(proxy.size.width, proxy.size.height) * 0.85
                        )
                    }
                    Color(isLight ? .white : .black).opacity(isLight ? 0.24 : 0.42)
                } else if settings.wallpaper != .pureBlack {
                    if let assetImg = wpCache.assetImage(named: settings.wallpaper.rawValue, blurRadius: settings.wallpaperBlur, maxDimension: 1280) {
                        Image(uiImage: assetImg)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .opacity(settings.wallpaperOpacity)
                            .clipped()
                    }
                    if harmonyStrength > 0.01 {
                        wpTheme.activeAccent
                            .opacity(harmonyStrength * (isLight ? 0.40 : 0.72))
                            .blendMode(.color)
                        RadialGradient(
                            colors: [wpTheme.activeAccent.opacity(harmonyStrength * (isLight ? 0.24 : 0.48)), .clear],
                            center: UnitPoint(x: 0.5, y: 0.18),
                            startRadius: 16,
                            endRadius: max(proxy.size.width, proxy.size.height) * 0.88
                        )
                    }
                    LinearGradient(
                        colors: isLight
                            ? [Color.white.opacity(0.46), Color.white.opacity(0.28), Color.white.opacity(0.52)]
                            : [Color.black.opacity(0.32), Color.black.opacity(0.14), Color.black.opacity(0.46)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else if harmonyStrength > 0.01 {
                    RadialGradient(
                        colors: [wpTheme.activeAccent.opacity(harmonyStrength * (isLight ? 0.22 : 0.40)), .clear],
                        center: UnitPoint(x: 0.5, y: 0.14),
                        startRadius: 10,
                        endRadius: max(proxy.size.width, proxy.size.height) * 0.8
                    )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: - Screenshot & Screen-Recording Shield (iOS Secure TextField Canvas)

struct SecureScreenshotProtectedView<Content: View>: View {
    let enabled: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        if enabled {
            SecureCanvasRepresentable(content: content())
        } else {
            content()
        }
    }
}

private final class SecureContainerView: UIView {
    let secureField = UITextField()
    private weak var currentHostParent: UIView?
    private var hostConstraints: [NSLayoutConstraint] = []
    private var isAttaching = false
    private var pendingAttachScheduled = false

    var hostedView: UIView? {
        didSet {
            if oldValue !== hostedView {
                detachHost(oldValue)
                scheduleAttachIfReady()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        secureField.isSecureTextEntry = true
        secureField.isUserInteractionEnabled = false
        secureField.backgroundColor = .clear
        secureField.borderStyle = .none
        secureField.translatesAutoresizingMaskIntoConstraints = false
        addSubview(secureField)
        NSLayoutConstraint.activate([
            secureField.topAnchor.constraint(equalTo: topAnchor),
            secureField.bottomAnchor.constraint(equalTo: bottomAnchor),
            secureField.leadingAnchor.constraint(equalTo: leadingAnchor),
            secureField.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        scheduleAttachIfReady()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if let target = currentHostParent, target !== self {
            let desired = secureField.bounds.width > 0 ? secureField.bounds : bounds
            if target.frame != desired {
                target.frame = desired
            }
        }
    }

    func scheduleAttachIfReady() {
        guard !pendingAttachScheduled else { return }
        pendingAttachScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingAttachScheduled = false
            self.attachHostIfReady()
        }
    }

    func attachHostIfReady() {
        guard !isAttaching, let hostedView else { return }
        isAttaching = true
        defer { isAttaching = false }

        let target: UIView = secureCanvasView(excluding: hostedView) ?? self
        guard target !== hostedView, !target.isDescendant(of: hostedView) else { return }

        if target !== self {
            target.isUserInteractionEnabled = true
            target.backgroundColor = .clear
            let desired = secureField.bounds.width > 0 ? secureField.bounds : bounds
            if desired.width > 0 && desired.height > 0 && target.frame != desired {
                target.frame = desired
            }
        }

        if hostedView.superview !== target || currentHostParent !== target {
            NSLayoutConstraint.deactivate(hostConstraints)
            hostConstraints.removeAll()
            hostedView.removeFromSuperview()
            hostedView.translatesAutoresizingMaskIntoConstraints = false
            target.addSubview(hostedView)
            let constraints = [
                hostedView.topAnchor.constraint(equalTo: target.topAnchor),
                hostedView.bottomAnchor.constraint(equalTo: target.bottomAnchor),
                hostedView.leadingAnchor.constraint(equalTo: target.leadingAnchor),
                hostedView.trailingAnchor.constraint(equalTo: target.trailingAnchor)
            ]
            NSLayoutConstraint.activate(constraints)
            hostConstraints = constraints
            currentHostParent = target
        }
    }

    func detachHost(_ view: UIView? = nil) {
        NSLayoutConstraint.deactivate(hostConstraints)
        hostConstraints.removeAll()
        let target = view ?? hostedView
        target?.removeFromSuperview()
        currentHostParent = nil
        if view == nil {
            hostedView = nil
        }
    }

    private func secureCanvasView(excluding excluded: UIView) -> UIView? {
        for sub in secureField.subviews where sub !== excluded && !sub.isDescendant(of: excluded) {
            let name = String(describing: type(of: sub))
            if name.contains("Canvas") || name.contains("TextLayout") {
                return sub
            }
            for nested in sub.subviews where nested !== excluded && !nested.isDescendant(of: excluded) {
                let nestedName = String(describing: type(of: nested))
                if nestedName.contains("Canvas") || nestedName.contains("TextLayout") {
                    return nested
                }
            }
        }
        return nil
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled, bounds.contains(point) else { return nil }
        if let hostedView, hostedView.window === window, hostedView.superview != nil {
            let converted = convert(point, to: hostedView)
            if let hit = hostedView.hitTest(converted, with: event) {
                return hit
            }
        }
        return nil
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.contains(point)
    }
}

private struct SecureCanvasRepresentable<Content: View>: UIViewRepresentable {
    let content: Content

    func makeCoordinator() -> Coordinator { Coordinator(content: content) }

    func makeUIView(context: Context) -> SecureContainerView {
        let container = SecureContainerView()
        let host = context.coordinator.hostingController
        host.view.backgroundColor = .clear
        container.hostedView = host.view
        container.attachHostIfReady()
        return container
    }

    func updateUIView(_ uiView: SecureContainerView, context: Context) {
        context.coordinator.hostingController.rootView = content
        if uiView.hostedView !== context.coordinator.hostingController.view {
            uiView.hostedView = context.coordinator.hostingController.view
        }
        uiView.scheduleAttachIfReady()
    }

    static func dismantleUIView(_ uiView: SecureContainerView, coordinator: Coordinator) {
        uiView.detachHost(coordinator.hostingController.view)
    }

    final class Coordinator {
        let hostingController: UIHostingController<Content>
        init(content: Content) {
            let hc = UIHostingController(rootView: content)
            hc.safeAreaRegions = []
            hc.view.backgroundColor = .clear
            self.hostingController = hc
        }
    }
}
