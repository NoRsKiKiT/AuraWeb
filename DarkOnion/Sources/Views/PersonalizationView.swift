import SwiftUI
import PhotosUI

struct PersonalizationView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpCache = WallpaperImageCache.shared
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    @State private var selectedDeck: StudioDeck = .appearance
    @State private var wpCategory: WallpaperCategory = .all
    @State private var selectedPhotoItem: PhotosPickerItem?
    @Namespace private var deckNS

    private enum StudioDeck: String, CaseIterable, Identifiable {
        case appearance, wallpaper, icons, layout
        var id: String { rawValue }
        @MainActor var title: String {
            switch self {
            case .appearance: return L10n.t("Оформление", "Style")
            case .wallpaper: return L10n.t("Обои", "Walls")
            case .icons: return L10n.t("Иконки", "Icons")
            case .layout: return L10n.t("Сетка", "Layout")
            }
        }
        var symbol: String {
            switch self {
            case .appearance: return "sparkles"
            case .wallpaper: return "photo.on.rectangle.angled"
            case .icons: return "app.badge.fill"
            case .layout: return "square.grid.2x2.fill"
            }
        }
    }

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var hairline: Color { isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.09) }
    private var primary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    private var orderedPalettes: [AppAccentPalette] {
        // Blue first as the flagship default, followed by full spectrum
        [.iosBlue, .crimson, .rose, .orange, .amber, .emerald, .cyan, .iceBlue, .amethyst, .titanium]
    }

    private var filteredWallpapers: [WallpaperOption] {
        WallpaperOption.allCases.filter { wp in
            guard wp != .customPhoto else { return false }
            if wpCategory == .all { return true }
            return wp.category == wpCategory
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Centered Editorial Device Stage (pinned outside ScrollView for crisp instant response)
            studioStage
                .padding(.horizontal, 16)
                .padding(.top, 8)

            // Smooth Studio Deck Switcher
            deckSwitcher
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)

            // Editor Deck
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 16) {
                    switch selectedDeck {
                    case .appearance: appearanceDeck
                    case .wallpaper: wallpaperDeck
                    case .icons: iconsDeck
                    case .layout: layoutDeck
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 34)
            }
        }
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Персонализация", "Personalization"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                    let dest = docs.appendingPathComponent("custom_wallpaper.jpg")
                    try? data.write(to: dest)
                    await MainActor.run {
                        settings.customWallpaperPath = dest.path
                        settings.wallpaper = .customPhoto
                        wpTheme.refresh(
                            for: .customPhoto,
                            customPath: dest.path,
                            fallbackAccent: settings.accentPalette,
                            useWallpaperHue: settings.autoAccentFromWallpaper
                        )
                        Haptics.success()
                    }
                }
            }
        }
    }

    // MARK: - Centered Live Studio Stage

    private var studioStage: some View {
        let fg: Color = isLight ? Color(hex: "111114") : .white
        let sub: Color = isLight ? Color.black.opacity(0.55) : Color.white.opacity(0.65)
        let glassFill: Color = isLight
            ? Color.white.opacity(0.76)
            : Color.black.opacity(max(0.32, settings.glassOpacity * 0.72))
        let harmony = settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0

        return ZStack {
            // Ambient background matching live wallpaper + accent harmony
            stageWallpaperLayer(harmony: harmony, blurFactor: 0.55)
                .opacity(isLight ? 0.52 : 0.42)
                .blur(radius: 18)
                .overlay(isLight ? Color.white.opacity(0.45) : Color.black.opacity(0.42))

            HStack(spacing: 18) {
                // Floating Mini iPhone Viewport
                ZStack {
                    stageWallpaperLayer(harmony: harmony, blurFactor: 0.30)

                    LinearGradient(
                        colors: isLight
                            ? [Color.white.opacity(0.22), Color.white.opacity(0.08)]
                            : [Color.black.opacity(0.18), Color.black.opacity(0.44)],
                        startPoint: .top,
                        endPoint: .bottom
                    )

                    VStack(spacing: 7) {
                        // Mini Dynamic Island + Time
                        HStack {
                            Text("9:41")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(fg.opacity(0.85))
                            Spacer()
                            Capsule().fill(Color.black.opacity(0.88)).frame(width: 26, height: 7)
                            Spacer()
                            Image(systemName: "wifi")
                                .font(.system(size: 6.5, weight: .bold))
                                .foregroundStyle(fg.opacity(0.85))
                        }

                        // Brand Header
                        HStack {
                            if settings.homeHeaderCentered { Spacer(minLength: 0) }
                            Text(settings.effectiveDisguiseLabel)
                                .font(ThemePalette.uiFont(10.5, weight: .bold))
                                .foregroundStyle(fg)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            if !settings.homeHeaderCentered {
                                Circle().fill(accent).frame(width: 6, height: 6)
                            }
                        }

                        // Tile Grid Preview
                        let count = settings.favoriteColumns == 3 ? 3 : 4
                        let tileSize: CGFloat = 17 * CGFloat(settings.favoriteIconScale)
                        let corner = settings.favoriteIconShape.cornerRadius(for: tileSize)
                        let tileColors: [Color] = settings.tintedSettingsIcons
                            ? [accent, accent.opacity(0.82), accent.opacity(0.65), accent.opacity(0.92)]
                            : [Color(hex: "0A84FF"), Color(hex: "34C759"), Color(hex: "FF9500"), Color(hex: "FF2D55")]

                        HStack(spacing: settings.favoriteColumns == 3 ? 7 : 5) {
                            ForEach(0..<count, id: \.self) { i in
                                VStack(spacing: 2) {
                                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                                        .fill(tileColors[i % tileColors.count])
                                        .frame(width: tileSize, height: tileSize)
                                    if settings.showFavoriteLabels {
                                        Capsule()
                                            .fill(fg.opacity(0.45))
                                            .frame(width: tileSize * 0.72, height: 2)
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 2)

                        Spacer(minLength: 0)

                        // Mini Floating Glass Address Pill
                        HStack(spacing: 4) {
                            Circle().fill(accent).frame(width: 5, height: 5)
                            Text("auraweb.app")
                                .font(.system(size: 7.5, weight: .medium))
                                .foregroundStyle(sub)
                            Spacer()
                            Image(systemName: "square.on.square")
                                .font(.system(size: 6.5))
                                .foregroundStyle(fg.opacity(0.75))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4.5)
                        .background(Capsule().fill(glassFill))
                        .overlay(Capsule().strokeBorder(accent.opacity(0.55), lineWidth: 0.7))
                    }
                    .padding(9)
                }
                .frame(width: 112, height: 158)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.white.opacity(isLight ? 0.55 : 0.24), lineWidth: 1.2)
                )
                .shadow(color: Color.black.opacity(isLight ? 0.14 : 0.5), radius: 16, y: 8)

                // Live Telemetry Summary Column
                VStack(alignment: .leading, spacing: 8) {
                    Text(settings.themeMode.title)
                        .font(ThemePalette.uiFont(21, weight: .bold))
                        .foregroundStyle(fg)

                    HStack(spacing: 6) {
                        Circle().fill(accent).frame(width: 9, height: 9)
                        Text(settings.accentPalette.title)
                            .font(ThemePalette.uiFont(13.5, weight: .semibold))
                            .foregroundStyle(fg.opacity(0.92))
                    }

                    Text(settings.wallpaper.title)
                        .font(ThemePalette.uiFont(12.5, weight: .medium))
                        .foregroundStyle(sub)
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    HStack(spacing: 6) {
                        Text("\(Int((settings.uiFontScale * 100).rounded()))%")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(fg)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(glassFill))

                        Text(settings.uiFontWeightTitle)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(glassFill))
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
        }
        .frame(height: 186)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(hairline, lineWidth: 0.7)
        )
    }

    @ViewBuilder
    private func stageWallpaperLayer(harmony: Double, blurFactor: Double) -> some View {
        let imgView: AnyView = {
            if settings.wallpaper == .customPhoto,
               !settings.customWallpaperPath.isEmpty,
               let img = wpCache.image(forPath: settings.customWallpaperPath) {
                return AnyView(
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: settings.wallpaperBlur * blurFactor)
                        .opacity(settings.wallpaperOpacity)
                )
            } else if settings.wallpaper != .pureBlack {
                return AnyView(
                    Image(settings.wallpaper.rawValue)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: settings.wallpaperBlur * blurFactor)
                        .opacity(settings.wallpaperOpacity)
                )
            } else {
                return AnyView(bg)
            }
        }()

        ZStack {
            imgView
            if harmony > 0.01 {
                accent.opacity(harmony * (isLight ? 0.36 : 0.68)).blendMode(.color)
            }
        }
    }

    // MARK: - Studio Deck Switcher

    private var deckSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(StudioDeck.allCases) { deck in
                let active = selectedDeck == deck
                Button {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        selectedDeck = deck
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: deck.symbol)
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(deck.title)
                            .font(ThemePalette.uiFont(11, weight: active ? .bold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(active ? .white : secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(accent)
                                .matchedGeometryEffect(id: "studioDeckPill", in: deckNS)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 17, style: .continuous).fill(surface))
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
    }

    // MARK: - Deck 1: Appearance (Theme + 10-Color Spectrum + Harmony + Typography)

    private var appearanceDeck: some View {
        VStack(spacing: 14) {
            // 3 Tall Visual Theme Cards
            HStack(spacing: 10) {
                ForEach(AppThemeMode.allCases) { mode in
                    let active = settings.themeMode == mode
                    Button {
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            settings.themeMode = mode
                        }
                    } label: {
                        VStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(themeMiniCanvas(mode))
                                .frame(height: 62)
                                .overlay(
                                    VStack(spacing: 5) {
                                        Capsule().fill(accent).frame(width: 24, height: 5)
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(mode == .light ? Color.black.opacity(0.14) : Color.white.opacity(0.18))
                                            .frame(width: 40, height: 6)
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(mode == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.10))
                                            .frame(width: 30, height: 5)
                                    }
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(active ? accent : hairline, lineWidth: active ? 2 : 0.7)
                                )
                            Text(mode.title)
                                .font(ThemePalette.uiFont(12.5, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? accent : primary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }

            // Full 10-Color Accent Spectrum (Blue First)
            studioCard(title: L10n.t("АКЦЕНТ", "ACCENT"), trailing: settings.accentPalette.title) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 14) {
                    ForEach(orderedPalettes) { pal in
                        let active = settings.accentPalette == pal && !settings.autoAccentFromWallpaper
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.22)) {
                                settings.selectAccentPalette(pal)
                                wpTheme.refresh(
                                    for: settings.wallpaper,
                                    customPath: settings.customWallpaperPath,
                                    fallbackAccent: pal,
                                    useWallpaperHue: false
                                )
                            }
                        } label: {
                            VStack(spacing: 5) {
                                ZStack {
                                    Circle()
                                        .fill(pal.color)
                                        .frame(width: 36, height: 36)
                                        .shadow(color: active ? pal.color.opacity(0.55) : .clear, radius: 7)
                                    if active {
                                        Circle()
                                            .strokeBorder(primary, lineWidth: 2.2)
                                            .frame(width: 44, height: 44)
                                    }
                                }
                                Text(pal.title)
                                    .font(.system(size: 10, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? primary : secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Wallpaper Color Harmony
            studioCard(title: L10n.t("ГАРМОНИЯ С ОБОЯМИ", "WALLPAPER HARMONY")) {
                Toggle(L10n.t("Брать цвет из обоев", "Sample color from wallpaper"), isOn: $settings.autoAccentFromWallpaper)
                    .font(ThemePalette.uiFont(14.5))
                    .tint(accent)
                    .onChange(of: settings.autoAccentFromWallpaper) { _, auto in
                        wpTheme.refresh(for: settings.wallpaper, customPath: settings.customWallpaperPath, fallbackAccent: settings.accentPalette, useWallpaperHue: auto)
                    }
                Divider().overlay(hairline)
                Toggle(L10n.t("Тонировать обои под цвет", "Harmonize wallpaper tint"), isOn: $settings.harmonizeWallpaperTint)
                    .font(ThemePalette.uiFont(14.5))
                    .tint(accent)
                if settings.harmonizeWallpaperTint {
                    studioSlider(
                        label: L10n.t("Сила оттенка", "Tint strength"),
                        value: $settings.wallpaperTintStrength,
                        range: 0.05...0.55,
                        step: 0.02,
                        formatted: "\(Int((settings.wallpaperTintStrength * 100).rounded()))%"
                    )
                }
            }

            // Typography & Glass
            studioCard(title: L10n.t("ШРИФТ И СТЕКЛО", "TYPOGRAPHY & GLASS")) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("Жирность интерфейса", "Font weight"))
                        .font(ThemePalette.uiFont(13.5))
                        .foregroundStyle(secondary)
                    Picker("", selection: $settings.uiFontWeightLevel) {
                        Text(L10n.t("Лёгкий", "Light")).tag(0)
                        Text(L10n.t("Обычный", "Regular")).tag(1)
                        Text(L10n.t("Жирный", "Bold")).tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                Divider().overlay(hairline)
                studioSlider(
                    label: L10n.t("Размер текста", "Text size"),
                    value: $settings.uiFontScale,
                    range: 0.85...1.20,
                    step: 0.05,
                    formatted: "\(Int((settings.uiFontScale * 100).rounded()))%"
                )
                Divider().overlay(hairline)
                studioSlider(
                    label: L10n.t("Плотность стекла", "Glass density"),
                    value: $settings.glassOpacity,
                    range: 0.25...0.95,
                    step: 0.05,
                    formatted: "\(Int((settings.glassOpacity * 100).rounded()))%"
                )
                Divider().overlay(hairline)
                Toggle(L10n.t("Высокая контрастность текста", "High contrast text"), isOn: $settings.highContrastText)
                    .font(ThemePalette.uiFont(14.5))
                    .tint(accent)
            }
        }
    }

    // MARK: - Deck 2: Wallpapers Gallery (3-Column Editorial Portrait Grid)

    private var wallpaperDeck: some View {
        let harmony = settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0

        return VStack(spacing: 14) {
            // Horizontal Filter Chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(WallpaperCategory.allCases) { cat in
                        let active = wpCategory == cat
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                wpCategory = cat
                            }
                        } label: {
                            Text(cat.title)
                                .font(ThemePalette.uiFont(13, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? .white : primary)
                                .padding(.horizontal, 15)
                                .padding(.vertical, 8)
                                .background(Capsule().fill(active ? accent : surface))
                                .overlay(Capsule().strokeBorder(active ? accent : hairline, lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 3-Column Portrait Wallpaper Cards
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(filteredWallpapers) { wp in
                    let active = settings.wallpaper == wp
                    Button {
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.24)) {
                            settings.wallpaper = wp
                            wpTheme.refresh(for: wp, customPath: settings.customWallpaperPath, fallbackAccent: settings.accentPalette, useWallpaperHue: settings.autoAccentFromWallpaper)
                        }
                    } label: {
                        ZStack(alignment: .bottomLeading) {
                            Group {
                                if wp == .pureBlack {
                                    Color.black
                                } else {
                                    Image(wp.rawValue)
                                        .resizable()
                                        .scaledToFill()
                                }
                            }
                            .overlay {
                                if harmony > 0.01 && wp != .pureBlack {
                                    accent.opacity(harmony * 0.62).blendMode(.color)
                                }
                            }
                            .frame(height: 156)
                            .clipped()

                            LinearGradient(
                                colors: [.clear, Color.black.opacity(0.65)],
                                startPoint: .center,
                                endPoint: .bottom
                            )

                            HStack {
                                Text(wp.title)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                                if active {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(accent)
                                        .background(Circle().fill(.white).padding(1))
                                }
                            }
                            .padding(8)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.4 : 0.7)
                        )
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }

            // Custom Photo Picker
            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                HStack(spacing: 12) {
                    Image(systemName: "photo.badge.plus.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.t("Выбрать фото из галереи", "Pick Photo from Library"))
                            .font(ThemePalette.uiFont(14.5, weight: .semibold))
                            .foregroundStyle(primary)
                        Text(L10n.t("Используется как фон главной страницы", "Sets start page background"))
                            .font(ThemePalette.uiFont(11.5))
                            .foregroundStyle(secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(secondary)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(surface))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
            }

            studioCard(title: L10n.t("НАСТРОЙКА ФОНА", "BACKGROUND TUNING")) {
                studioSlider(
                    label: L10n.t("Яркость обоев", "Brightness"),
                    value: $settings.wallpaperOpacity,
                    range: 0.25...1.0,
                    step: 0.05,
                    formatted: "\(Int((settings.wallpaperOpacity * 100).rounded()))%"
                )
                Divider().overlay(hairline)
                studioSlider(
                    label: L10n.t("Размытие", "Blur"),
                    value: $settings.wallpaperBlur,
                    range: 0...24,
                    step: 1,
                    formatted: "\(Int(settings.wallpaperBlur.rounded()))"
                )
            }
        }
    }

    // MARK: - Deck 3: App Icon Spotlight & Menu Icons

    private var iconsDeck: some View {
        VStack(spacing: 14) {
            // Centered App Icon Spotlight
            VStack(spacing: 10) {
                Image(settings.selectedAppIcon.previewAsset)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: 86, height: 86)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(accent.opacity(0.45), lineWidth: 1.5)
                    )
                    .shadow(color: Color.black.opacity(isLight ? 0.14 : 0.45), radius: 14, y: 6)

                Text(settings.selectedAppIcon.title)
                    .font(ThemePalette.uiFont(17, weight: .bold))
                    .foregroundStyle(primary)
                Text(settings.selectedAppIcon.isDisguise
                     ? L10n.t("Режим маскировки", "Disguise Mode")
                     : L10n.t("Активная иконка Aura Web", "Active Aura Web Icon"))
                    .font(ThemePalette.uiFont(12, weight: .medium))
                    .foregroundStyle(secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            // 3x2 Icon Selector Grid
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(AlternateIconChoice.allCases) { choice in
                    let active = settings.selectedAppIcon == choice
                    Button {
                        Haptics.selection()
                        settings.applyAlternateIcon(choice)
                    } label: {
                        VStack(spacing: 8) {
                            Image(choice.previewAsset)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.2 : 0.7)
                                )
                            Text(choice.title)
                                .font(ThemePalette.uiFont(12, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? accent : primary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(surface))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(active ? accent : hairline, lineWidth: active ? 1.2 : 0.7))
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }

            studioCard(title: L10n.t("ИКОНКИ И НАЗВАНИЕ", "ICONS & LABEL")) {
                Toggle(L10n.t("Окрашивать иконки меню под цвет", "Tint menu icons to accent"), isOn: $settings.tintedSettingsIcons)
                    .font(ThemePalette.uiFont(14.5))
                    .tint(accent)
                Divider().overlay(hairline)
                HStack {
                    Text(L10n.t("Заголовок", "Display label"))
                        .font(ThemePalette.uiFont(14.5))
                        .foregroundStyle(primary)
                    Spacer()
                    TextField("Aura Web", text: $settings.disguiseLabel)
                        .font(ThemePalette.uiFont(14.5))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(secondary)
                }
            }
        }
    }

    // MARK: - Deck 4: Layout, Comic Dimmer & Gestures

    private var layoutDeck: some View {
        VStack(spacing: 14) {
            studioCard(title: L10n.t("ГЛАВНАЯ И ПАНЕЛЬ", "START PAGE & BAR")) {
                HStack {
                    Text(L10n.t("Колонок в ряду", "Grid columns"))
                        .font(ThemePalette.uiFont(14.5))
                    Spacer()
                    Picker("", selection: $settings.favoriteColumns) {
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                }
                Divider().overlay(hairline)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.t("Форма иконок", "Icon shape"))
                        .font(ThemePalette.uiFont(13.5))
                        .foregroundStyle(secondary)
                    Picker("", selection: $settings.favoriteIconShape) {
                        ForEach(FavoriteIconShape.allCases) { sh in
                            Text(sh.title).tag(sh)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Divider().overlay(hairline)
                studioSlider(
                    label: L10n.t("Размер плиток", "Tile scale"),
                    value: $settings.favoriteIconScale,
                    range: 0.85...1.15,
                    step: 0.05,
                    formatted: "\(Int((settings.favoriteIconScale * 100).rounded()))%"
                )
                Divider().overlay(hairline)
                Picker(L10n.t("Размер нижней панели", "Bottom bar size"), selection: $settings.bottomBarSize) {
                    ForEach(BottomBarSize.allCases) { sz in
                        Text(sz.title).tag(sz)
                    }
                }
                Divider().overlay(hairline)
                Toggle(L10n.t("Подписи иконок", "Icon labels"), isOn: $settings.showFavoriteLabels)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
                Toggle(L10n.t("Заголовок по центру", "Centered header"), isOn: $settings.homeHeaderCentered)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
                Toggle(L10n.t("Кнопка «+ Добавить»", "Show Add tile"), isOn: $settings.showAddFavoriteTile)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
            }

            studioCard(title: L10n.t("ЧТЕНИЕ И ЭКРАН", "READING & DISPLAY")) {
                studioSlider(
                    label: L10n.t("Затемнение OLED", "OLED dimmer"),
                    value: $settings.comicBrightnessDimmer,
                    range: 0...0.75,
                    step: 0.05,
                    formatted: "\(Int((settings.comicBrightnessDimmer * 100).rounded()))%"
                )
                Divider().overlay(hairline)
                Toggle(L10n.t("Перелистывать нажатием по краю фото", "Tap image edges to turn page"), isOn: $settings.comicTapTurnPages)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
            }

            studioCard(title: L10n.t("ОТКЛИК И ЖЕСТЫ", "HAPTICS & GESTURES")) {
                Picker(L10n.t("Тактильный отклик", "Haptics"), selection: $settings.hapticsStrength) {
                    ForEach(HapticsStrength.allCases) { hs in
                        Text(hs.title).tag(hs)
                    }
                }
                Divider().overlay(hairline)
                Toggle(L10n.t("Звуки интерфейса", "UI sounds"), isOn: $settings.uiSoundEnabled)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
                Toggle(L10n.t("Уменьшить движение", "Reduce motion"), isOn: $settings.reducedMotionOverride)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
                Divider().overlay(hairline)
                Toggle(L10n.t("Свайп по панели меняет вкладки", "Swipe bar switches tabs"), isOn: $settings.swipeBarSwitchesTabs)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
                Toggle(L10n.t("Свайп от края Назад / Вперёд", "Edge swipe Back / Forward"), isOn: $settings.edgeSwipeNavigation)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
                Toggle(L10n.t("Встряхнуть — экстренно скрыть", "Shake to panic-hide"), isOn: $settings.panicShakeEnabled)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
                Toggle(L10n.t("Двойной тап — новая вкладка", "Double tap for action"), isOn: $settings.doubleTapPanicAction)
                    .font(ThemePalette.uiFont(14.5)).tint(accent)
            }
        }
    }

    // MARK: - Helpers

    private func themeMiniCanvas(_ mode: AppThemeMode) -> Color {
        switch mode {
        case .light: return Color(hex: "F2F2F7")
        case .dark: return Color(hex: "1C1C22")
        case .oled: return Color.black
        }
    }

    private func studioCard<Content: View>(title: String, trailing: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(secondary)
                    .tracking(0.6)
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
            }
            content()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
    }

    private func studioSlider(label: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, formatted: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                    .font(ThemePalette.uiFont(14.5))
                    .foregroundStyle(primary)
                Spacer()
                Text(formatted)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
            }
            Slider(value: value, in: range, step: step)
                .tint(accent)
        }
    }
}
