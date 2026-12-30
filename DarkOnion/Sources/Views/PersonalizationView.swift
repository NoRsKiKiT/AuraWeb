import SwiftUI
import PhotosUI

struct PersonalizationView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpCache = WallpaperImageCache.shared
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @State private var selectedTab: PersonalizationTab = .theme
    @State private var wpCategory: WallpaperCategory = .all
    @State private var selectedPhotoItem: PhotosPickerItem?

    private enum PersonalizationTab: String, CaseIterable, Identifiable {
        case theme, wallpaper, icon, interface
        var id: String { rawValue }
        @MainActor var title: String {
            switch self {
            case .theme: return L10n.t("Тема", "Theme")
            case .wallpaper: return L10n.t("Обои", "Walls")
            case .icon: return L10n.t("Иконки", "Icons")
            case .interface: return L10n.t("Вид", "Layout")
            }
        }
        var symbol: String {
            switch self {
            case .theme: return "paintpalette.fill"
            case .wallpaper: return "photo.fill"
            case .icon: return "app.fill"
            case .interface: return "slider.horizontal.3"
            }
        }
    }

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var borderCol: Color { ThemePalette.cardBorder(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    private var filteredWallpapers: [WallpaperOption] {
        WallpaperOption.allCases.filter { wp in
            guard wp != .customPhoto else { return false }
            if wpCategory == .all { return true }
            return wp.category == wpCategory
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            // Pinned Grand Live Preview & 4-Tab Bar OUTSIDE ScrollView -> instant 100% first-tap response!
            VStack(spacing: 12) {
                grandLivePreview
                tabSwitcher
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)

            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    switch selectedTab {
                    case .theme: themePanel
                    case .wallpaper: wallpaperPanel
                    case .icon: iconPanel
                    case .interface: interfacePanel
                    }
                }
                .padding(.horizontal, 16)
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
                        wpTheme.refresh(for: .customPhoto, customPath: dest.path, fallbackAccent: settings.accentPalette, useWallpaperHue: settings.autoAccentFromWallpaper)
                        Haptics.success()
                    }
                }
            }
        }
    }

    // MARK: - Grand Interactive Live Preview (Home + Tor Pill + Wallpaper Harmony)

    private var grandLivePreview: some View {
        let fg: Color = isLight ? .black : .white
        let sub: Color = isLight ? Color.black.opacity(0.55) : Color.white.opacity(0.68)
        let glassFill: Color = isLight ? Color.white.opacity(0.76) : Color.black.opacity(max(0.28, settings.glassOpacity * 0.72))
        let harmony = settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0

        return HStack(spacing: 14) {
            // Live Mini iPhone Screen
            ZStack {
                if settings.wallpaper == .customPhoto,
                   !settings.customWallpaperPath.isEmpty,
                   let img = wpCache.image(forPath: settings.customWallpaperPath) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: settings.wallpaperBlur * 0.35)
                        .opacity(settings.wallpaperOpacity)
                } else if settings.wallpaper != .pureBlack {
                    Image(settings.wallpaper.rawValue)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: settings.wallpaperBlur * 0.35)
                        .opacity(settings.wallpaperOpacity)
                } else {
                    bg
                }

                if harmony > 0.01 {
                    accent.opacity(harmony * (isLight ? 0.42 : 0.72)).blendMode(.color)
                    RadialGradient(
                        colors: [accent.opacity(harmony * 0.45), .clear],
                        center: .top, startRadius: 4, endRadius: 110
                    )
                }

                LinearGradient(
                    colors: isLight
                        ? [Color.white.opacity(0.24), Color.white.opacity(0.10)]
                        : [Color.black.opacity(0.22), Color.black.opacity(0.46)],
                    startPoint: .top, endPoint: .bottom
                )

                VStack(alignment: settings.homeHeaderCentered ? .center : .leading, spacing: 8) {
                    ZStack {
                        if settings.homeHeaderCentered {
                            Text(settings.effectiveDisguiseLabel)
                                .font(ThemePalette.uiFont(11.5, weight: .bold))
                                .foregroundStyle(fg)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                        }
                        HStack {
                            if !settings.homeHeaderCentered {
                                Text(settings.effectiveDisguiseLabel)
                                    .font(ThemePalette.uiFont(11.5, weight: .bold))
                                    .foregroundStyle(fg)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(accent)
                        }
                    }

                    // Mini Tor Mode Pill demonstrating global accent sync
                    HStack(spacing: 4) {
                        Circle().fill(accent).frame(width: 5, height: 5)
                        Text("Tor • \(settings.accentPalette.title)")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(accent)
                        Spacer()
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Capsule().fill(glassFill))

                    let previewTileH: CGFloat = 19 * CGFloat(settings.favoriteIconScale)
                    let previewCorner = settings.favoriteIconShape.cornerRadius(for: previewTileH)
                    HStack(spacing: settings.favoriteColumns == 3 ? 7 : 5) {
                        let count = settings.favoriteColumns == 3 ? 3 : 4
                        let palette: [Color] = settings.tintedSettingsIcons
                            ? [accent, accent.opacity(0.84), accent.opacity(0.68), accent.opacity(0.92)]
                            : [Color(hex: "FF5E3A"), accent, Color(hex: "34C759"), Color(hex: "FF2D55")]
                        ForEach(0..<count, id: \.self) { i in
                            VStack(spacing: 2.5) {
                                RoundedRectangle(cornerRadius: previewCorner, style: .continuous)
                                    .fill(palette[i])
                                    .frame(width: previewTileH, height: previewTileH)
                                if settings.showFavoriteLabels {
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(fg.opacity(0.45))
                                        .frame(width: previewTileH * 0.72, height: 2.5)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)

                    Spacer(minLength: 0)

                    // Floating Mini Address Capsule
                    HStack(spacing: 4) {
                        Circle().fill(ThemePalette.online).frame(width: 5, height: 5)
                        Text("auraweb.app")
                            .font(ThemePalette.uiFont(8.5, weight: .medium))
                            .foregroundStyle(sub)
                        Spacer()
                        Image(systemName: "square.on.square")
                            .font(.system(size: 8))
                            .foregroundStyle(fg.opacity(0.8))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(glassFill))
                    .overlay(Capsule().strokeBorder(accent.opacity(0.55), lineWidth: 0.7))
                }
                .padding(10)
            }
            .frame(width: 128, height: 152)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(accent.opacity(0.58), lineWidth: 1.6)
            )
            .shadow(color: accent.opacity(isLight ? 0.16 : 0.28), radius: 12, y: 6)

            // Active Summary & Quick Theme Chips
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(settings.selectedAppIcon.previewAsset)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 38, height: 38)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(accent.opacity(0.4), lineWidth: 0.8))
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(settings.effectiveDisguiseLabel)
                            .font(ThemePalette.uiFont(16, weight: .bold))
                            .foregroundStyle(textPrimary)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Circle().fill(accent).frame(width: 7, height: 7)
                            Text(settings.autoAccentFromWallpaper ? L10n.t("Авто-цвет", "Auto hue") : settings.accentPalette.title)
                                .font(ThemePalette.uiFont(12, weight: .medium))
                                .foregroundStyle(accent)
                                .lineLimit(1)
                        }
                    }
                }

                Divider().overlay(ThemePalette.hairline())

                VStack(alignment: .leading, spacing: 4.5) {
                    previewStatRow(L10n.t("Тема", "Theme"), settings.themeMode.title)
                    previewStatRow(L10n.t("Обои", "Wallpaper"), settings.wallpaper.title)
                    previewStatRow(L10n.t("Иконки", "Icons"), settings.tintedSettingsIcons ? L10n.t("В цвет темы", "Accent") : L10n.t("Цветные", "Colored"))
                    previewStatRow(L10n.t("Сетка", "Grid"), "\(settings.favoriteColumns)× • \(settings.favoriteIconShape.title)")
                    previewStatRow(L10n.t("Шрифт", "Font"), "\(settings.uiFontWeightTitle) • \(Int((settings.uiFontScale * 100).rounded()))%")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(colors: [accent.opacity(isLight ? 0.05 : 0.10), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
                )
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(borderCol, lineWidth: 0.8))
    }

    private func previewStatRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
                .font(ThemePalette.uiFont(11.8))
                .foregroundStyle(textSecondary)
            Spacer()
            Text(v)
                .font(ThemePalette.uiFont(11.8, weight: .semibold))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
        }
    }

    // MARK: - 4-Tab Pill Bar

    private var tabSwitcher: some View {
        let tabs = PersonalizationTab.allCases
        let activeIdx = tabs.firstIndex(of: selectedTab) ?? 0
        return GeometryReader { geo in
            let inset: CGFloat = 4
            let segW = max(1, (geo.size.width - inset * 2) / CGFloat(tabs.count))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(settings.accentPalette == .titanium && !settings.autoAccentFromWallpaper ? (isLight ? Color(hex: "1C1C1E") : Color.white) : accent)
                    .frame(width: segW, height: geo.size.height - inset * 2)
                    .offset(x: inset + CGFloat(activeIdx) * segW)
                    .animation(.spring(response: 0.28, dampingFraction: 0.86), value: activeIdx)

                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        let active = selectedTab == tab
                        let activeFg: Color = (settings.accentPalette == .titanium && !settings.autoAccentFromWallpaper)
                            ? (isLight ? .white : .black)
                            : .white
                        Button {
                            guard selectedTab != tab else { return }
                            Haptics.selection()
                            selectedTab = tab
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: tab.symbol)
                                    .font(.system(size: 11, weight: .semibold))
                                Text(tab.title)
                                    .font(ThemePalette.uiFont(12.5, weight: active ? .semibold : .medium))
                            }
                            .foregroundStyle(active ? activeFg : textPrimary.opacity(0.86))
                            .frame(width: segW, height: geo.size.height)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, inset)
            }
        }
        .frame(height: 44)
        .background(Capsule().fill(cardBg))
        .overlay(Capsule().strokeBorder(borderCol, lineWidth: 0.8))
    }

    // MARK: - Tab 1: Theme, 10-Color Accent & Wallpaper Harmony

    private var themePanel: some View {
        VStack(spacing: 14) {
            // 3 Visual Theme Mode Cards
            VStack(alignment: .leading, spacing: 10) {
                sectionHeader(L10n.t("РЕЖИМ ОФОРМЛЕНИЯ", "APPEARANCE"))
                HStack(spacing: 10) {
                    ForEach(AppThemeMode.allCases) { mode in
                        let active = settings.themeMode == mode
                        let cardFill: Color = switch mode {
                        case .light: Color(hex: "F5F5F7")
                        case .dark: Color(hex: "16181F")
                        case .oled: Color.black
                        }
                        let lineFg: Color = mode == .light ? Color(hex: "1C1C1E") : .white
                        Button {
                            Haptics.selection()
                            settings.themeMode = mode
                        } label: {
                            VStack(spacing: 7) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                                        .fill(cardFill)
                                        .frame(height: 82)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                                .strokeBorder(active ? accent : borderCol, lineWidth: active ? 2.4 : 0.8)
                                        )
                                    VStack(spacing: 5) {
                                        HStack(spacing: 4) {
                                            RoundedRectangle(cornerRadius: 3).fill(lineFg.opacity(0.20)).frame(width: 24, height: 10)
                                            RoundedRectangle(cornerRadius: 3).fill(active ? accent.opacity(0.7) : lineFg.opacity(0.10)).frame(width: 24, height: 10)
                                        }
                                        Capsule().fill(lineFg.opacity(0.16)).frame(width: 52, height: 8)
                                        Image(systemName: mode.systemImage)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(active ? accent : lineFg.opacity(0.55))
                                    }
                                }
                                Text(mode.title)
                                    .font(ThemePalette.uiFont(12.5, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? accent : textPrimary)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(FastCardPressStyle())
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))

            // 5x2 Accent Color Swatches (Includes True Red!)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    sectionHeader(L10n.t("ЦВЕТ ВСЕГО ПРИЛОЖЕНИЯ", "GLOBAL ACCENT COLOR"))
                    Spacer()
                    Text(L10n.t("Tor • Меню • Иконки", "Tor • Menus • Icons"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(textSecondary)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 14) {
                    ForEach(AppAccentPalette.allCases) { pal in
                        let active = !settings.autoAccentFromWallpaper && settings.accentPalette == pal
                        Button {
                            Haptics.selection()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                settings.selectAccentPalette(pal)
                            }
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .fill(pal.color)
                                        .frame(width: 34, height: 34)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(active ? textPrimary : Color.clear, lineWidth: 2.4)
                                                .padding(-3.5)
                                        )
                                        .shadow(color: active ? pal.color.opacity(0.45) : .clear, radius: 6)
                                    if active {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .black))
                                            .foregroundStyle((pal == .titanium || pal == .amber) ? .black : .white)
                                    }
                                }
                                Text(pal.title)
                                    .font(ThemePalette.uiFont(10.5, weight: active ? .bold : .regular))
                                    .foregroundStyle(active ? textPrimary : textSecondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(FastCardPressStyle())
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))

            // Color Harmony & Readability Controls
            VStack(spacing: 0) {
                compactToggleRow(
                    L10n.t("Авто-цвет из обоев", "Match accent to wallpaper"),
                    subtitle: L10n.t("Берёт основной оттенок из выбранного фона", "Extracts dominant hue from active wallpaper"),
                    isOn: $settings.autoAccentFromWallpaper
                )
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
                compactToggleRow(
                    L10n.t("Подстраивать обои под цвет", "Harmonize wallpaper tint"),
                    subtitle: L10n.t("Мягко окрашивает любые обои под выбранный цвет", "Blends every wallpaper with your accent color"),
                    isOn: $settings.harmonizeWallpaperTint
                )
                if settings.harmonizeWallpaperTint {
                    Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
                    sliderRow(
                        title: L10n.t("Сила тонировки обоев", "Harmony Strength"),
                        valueText: "\(Int((settings.wallpaperTintStrength * 100).rounded()))%",
                        value: $settings.wallpaperTintStrength,
                        range: 0.05...0.60,
                        step: 0.05
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
                compactToggleRow(
                    L10n.t("Высококонтрастный текст", "High-contrast text"),
                    isOn: $settings.highContrastText
                )
            }
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))
        }
    }

    // MARK: - Tab 2: Spacious iOS / macOS Wallpaper Gallery

    private var wallpaperPanel: some View {
        let cols = [GridItem(.flexible(), spacing: 11), GridItem(.flexible(), spacing: 11)]
        let harmony = settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0

        return VStack(spacing: 14) {
            // Category Filter Pills
            HStack(spacing: 7) {
                ForEach(WallpaperCategory.allCases) { cat in
                    let active = wpCategory == cat
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                            wpCategory = cat
                        }
                    } label: {
                        Text(cat.title)
                            .font(ThemePalette.uiFont(12.5, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : textPrimary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity)
                            .background(Capsule().fill(active ? accent : cardBg))
                            .overlay(Capsule().strokeBorder(active ? Color.clear : borderCol, lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }

            // 2-Column High-Res Gallery
            LazyVGrid(columns: cols, spacing: 12) {
                if wpCategory == .all {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        ZStack(alignment: .bottomLeading) {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.07))
                                .frame(height: 158)
                            if settings.wallpaper == .customPhoto,
                               !settings.customWallpaperPath.isEmpty,
                               let img = wpCache.image(forPath: settings.customWallpaperPath) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(height: 158)
                                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            } else {
                                VStack(spacing: 8) {
                                    Image(systemName: "photo.badge.plus")
                                        .font(.system(size: 28, weight: .medium))
                                        .foregroundStyle(accent)
                                    Text(L10n.t("Своё фото", "From Photos"))
                                        .font(ThemePalette.uiFont(13, weight: .semibold))
                                        .foregroundStyle(textPrimary)
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            Text(L10n.t("Галерея", "Custom"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(Capsule().fill(Color.black.opacity(0.55)))
                                .padding(9)
                        }
                        .frame(height: 158)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(settings.wallpaper == .customPhoto ? accent : borderCol, lineWidth: settings.wallpaper == .customPhoto ? 2.5 : 0.7)
                        )
                    }
                    .buttonStyle(FastCardPressStyle())
                }

                ForEach(filteredWallpapers) { wp in
                    let active = settings.wallpaper == wp
                    Button {
                        Haptics.selection()
                        settings.wallpaper = wp
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            ZStack(alignment: .bottomLeading) {
                                Group {
                                    if wp == .pureBlack {
                                        ThemePalette.background(mode: settings.themeMode)
                                    } else {
                                        WallpaperThumbView(assetName: wp.rawValue)
                                    }
                                }
                                .frame(height: 158)
                                .frame(maxWidth: .infinity)
                                .clipped()

                                if wp != .pureBlack && harmony > 0.01 {
                                    accent.opacity(harmony * 0.65).blendMode(.color)
                                }

                                LinearGradient(
                                    colors: [.clear, Color.black.opacity(0.52)],
                                    startPoint: .center, endPoint: .bottom
                                )

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(wp.title)
                                        .font(ThemePalette.uiFont(12.5, weight: .bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(wp.subtitle)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.white.opacity(0.78))
                                        .lineLimit(1)
                                }
                                .padding(10)
                            }
                            .frame(height: 158)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(active ? accent : borderCol, lineWidth: active ? 2.6 : 0.7)
                            )

                            if active {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 19))
                                    .foregroundStyle(.white, accent)
                                    .padding(9)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(FastCardPressStyle())
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))

            // Wallpaper Tuning Card
            VStack(spacing: 12) {
                sliderRow(
                    title: L10n.t("Яркость обоев", "Wallpaper Opacity"),
                    valueText: "\(Int((settings.wallpaperOpacity * 100).rounded()))%",
                    value: $settings.wallpaperOpacity,
                    range: 0.25...1.0
                )
                Divider().overlay(ThemePalette.hairline())
                sliderRow(
                    title: L10n.t("Размытие", "Blur"),
                    valueText: "\(Int(settings.wallpaperBlur.rounded())) pt",
                    value: $settings.wallpaperBlur,
                    range: 0...22,
                    step: 1
                )
                Divider().overlay(ThemePalette.hairline())
                sliderRow(
                    title: L10n.t("Тонировка под цвет", "Color Harmony"),
                    valueText: settings.harmonizeWallpaperTint ? "\(Int((settings.wallpaperTintStrength * 100).rounded()))%" : L10n.t("Выкл", "Off"),
                    value: $settings.wallpaperTintStrength,
                    range: 0.0...0.60,
                    step: 0.05
                )
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))
        }
    }

    // MARK: - Tab 3: App Icons, Menu Icon Tinting & Disguise

    private var iconPanel: some View {
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader(L10n.t("ИКОНКА ПРИЛОЖЕНИЯ", "APP ICON"))
                LazyVGrid(columns: cols, spacing: 14) {
                    ForEach(AlternateIconChoice.allCases) { choice in
                        let active = settings.selectedAppIcon == choice
                        Button {
                            Haptics.selection()
                            settings.applyAlternateIcon(choice)
                        } label: {
                            VStack(spacing: 7) {
                                ZStack(alignment: .topTrailing) {
                                    Image(choice.previewAsset)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 72, height: 72)
                                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 17, style: .continuous)
                                                .strokeBorder(active ? accent : borderCol, lineWidth: active ? 2.6 : 0.7)
                                        )
                                        .shadow(color: active ? accent.opacity(0.35) : .black.opacity(0.18), radius: 8, y: 4)
                                    if active {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 18))
                                            .foregroundStyle(.white, accent)
                                            .offset(x: 5, y: -5)
                                    }
                                }
                                Text(choice.title)
                                    .font(ThemePalette.uiFont(11.5, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? accent : textPrimary)
                                    .lineLimit(1)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(FastCardPressStyle())
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))

            // Unified Icon Style for Settings & Menus
            VStack(spacing: 0) {
                compactToggleRow(
                    L10n.t("Иконки меню в цвет темы", "Tint menu icons to accent"),
                    subtitle: L10n.t("Перекрашивает иконки настроек, Tor и разделов под выбранный цвет", "Colors all settings & Tor icons with your active accent"),
                    isOn: $settings.tintedSettingsIcons
                )
            }
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))

            // Custom Title on Home Screen
            VStack(alignment: .leading, spacing: 9) {
                sectionHeader(L10n.t("НАЗВАНИЕ НА ГЛАВНОЙ", "HOME SCREEN TITLE"))
                HStack(spacing: 8) {
                    TextField(L10n.t("Например: Aura Web или Заметки", "e.g. Aura Web or Notes"), text: $settings.disguiseLabel)
                        .font(ThemePalette.uiFont(15))
                        .foregroundStyle(textPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.07)))
                    Button {
                        Haptics.light()
                        settings.disguiseLabel = "Aura Web"
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 40, height: 40)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(isLight ? 0.10 : 0.16)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))
        }
    }

    // MARK: - Tab 4: Interface, Typography, Liquid Glass & Gestures

    private var interfacePanel: some View {
        VStack(spacing: 14) {
            VStack(spacing: 12) {
                HStack { sectionHeader(L10n.t("ГЛАВНЫЙ ЭКРАН", "HOME SCREEN")); Spacer() }
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Форма иконок", "Icon Shape"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium)).foregroundStyle(textPrimary)
                    Picker("", selection: $settings.favoriteIconShape) {
                        ForEach(FavoriteIconShape.allCases) { shape in Text(shape.title).tag(shape) }
                    }
                    .pickerStyle(.segmented)
                }
                Divider().overlay(ThemePalette.hairline())
                sliderRow(
                    title: L10n.t("Размер иконок", "Icon Size"),
                    valueText: "\(Int((settings.favoriteIconScale * 100).rounded()))%",
                    value: $settings.favoriteIconScale,
                    range: 0.85...1.15, step: 0.05
                )
                Divider().overlay(ThemePalette.hairline())
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Сетка избранного", "Favorites Grid"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium)).foregroundStyle(textPrimary)
                    Picker("", selection: $settings.favoriteColumns) {
                        Text(L10n.t("3 в ряд", "3 columns")).tag(3)
                        Text(L10n.t("4 в ряд", "4 columns")).tag(4)
                    }
                    .pickerStyle(.segmented)
                }
                Divider().overlay(ThemePalette.hairline())
                compactToggleRow(L10n.t("Подписи под иконками", "Show icon labels"), isOn: $settings.showFavoriteLabels)
                Divider().overlay(ThemePalette.hairline())
                compactToggleRow(L10n.t("Кнопка «+ Добавить»", "Show Add button"), isOn: $settings.showAddFavoriteTile)
                Divider().overlay(ThemePalette.hairline())
                compactToggleRow(L10n.t("Заголовок по центру", "Center home title"), isOn: $settings.homeHeaderCentered)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))

            VStack(spacing: 12) {
                HStack { sectionHeader(L10n.t("ШРИФТ И СТЕКЛО", "TYPOGRAPHY & GLASS")); Spacer() }
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Толщина шрифта", "Font Weight"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium)).foregroundStyle(textPrimary)
                    Picker("", selection: $settings.uiFontWeightLevel) {
                        Text(L10n.t("Тонкий", "Light")).tag(0)
                        Text(L10n.t("Обычный", "Regular")).tag(1)
                        Text(L10n.t("Жирный", "Bold")).tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                Divider().overlay(ThemePalette.hairline())
                sliderRow(
                    title: L10n.t("Масштаб текста", "Text Scale"),
                    valueText: "\(Int((settings.uiFontScale * 100).rounded()))%",
                    value: $settings.uiFontScale,
                    range: 0.90...1.20, step: 0.05
                )
                Divider().overlay(ThemePalette.hairline())
                sliderRow(
                    title: L10n.t("Плотность стекла", "Glass Tint"),
                    valueText: "\(Int((settings.glassOpacity * 100).rounded()))%",
                    value: $settings.glassOpacity,
                    range: 0.25...0.92
                )
                Divider().overlay(ThemePalette.hairline())
                sliderRow(
                    title: L10n.t("Затемнение страниц", "Page Dimmer"),
                    valueText: "\(Int((settings.comicBrightnessDimmer * 100).rounded()))%",
                    value: $settings.comicBrightnessDimmer,
                    range: 0...0.6
                )
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))

            VStack(spacing: 12) {
                HStack { sectionHeader(L10n.t("ПАНЕЛЬ И ОТКЛИК", "BAR & FEEDBACK")); Spacer() }
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Размер нижней панели", "Bottom Bar Size"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium)).foregroundStyle(textPrimary)
                    Picker("", selection: $settings.bottomBarSize) {
                        ForEach(BottomBarSize.allCases) { sz in Text(sz.title).tag(sz) }
                    }
                    .pickerStyle(.segmented)
                }
                Divider().overlay(ThemePalette.hairline())
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Тактильный отклик", "Haptics Strength"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium)).foregroundStyle(textPrimary)
                    Picker("", selection: $settings.hapticsStrength) {
                        ForEach(HapticsStrength.allCases) { hs in Text(hs.title).tag(hs) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))

            VStack(spacing: 0) {
                compactToggleRow(L10n.t("Звук нажатий интерфейса", "UI tap sounds"), isOn: $settings.uiSoundEnabled)
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
                compactToggleRow(L10n.t("Свайп по краю назад / вперёд", "Edge swipe back / forward"), isOn: $settings.edgeSwipeNavigation)
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
                compactToggleRow(L10n.t("Свайп по строке меняет вкладки", "Swipe bar switches tabs"), isOn: $settings.swipeBarSwitchesTabs)
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
                compactToggleRow(L10n.t("Тап по краям листает страницы", "Tap edges to scroll"), isOn: $settings.comicTapTurnPages)
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
                compactToggleRow(L10n.t("Встряхнуть iPhone → паника", "Shake → panic shield"), isOn: $settings.panicShakeEnabled)
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
                compactToggleRow(L10n.t("Двойной тап по шапке → паника", "Double-tap header → panic"), isOn: $settings.doubleTapPanicAction)
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)
                compactToggleRow(L10n.t("Быстрые анимации", "Reduced motion"), isOn: $settings.reducedMotionOverride)
            }
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(ThemePalette.uiFont(11, weight: .semibold))
            .foregroundStyle(textSecondary)
    }

    private func sliderRow(
        title: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(ThemePalette.uiFont(14)).foregroundStyle(textPrimary)
                Spacer()
                Text(valueText).font(.system(size: 12.5, weight: .semibold, design: .monospaced)).foregroundStyle(accent)
            }
            if let step {
                Slider(value: value, in: range, step: step).tint(accent)
            } else {
                Slider(value: value, in: range).tint(accent)
            }
        }
    }

    private func compactToggleRow(_ title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(ThemePalette.uiFont(14.5))
                    .foregroundStyle(textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(ThemePalette.uiFont(11.5))
                        .foregroundStyle(textSecondary)
                }
            }
        }
        .tint(accent)
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }
}

@MainActor
private final class WallpaperThumbCache {
    static let shared = WallpaperThumbCache()
    private let cache = NSCache<NSString, UIImage>()

    func cached(_ name: String) -> UIImage? {
        cache.object(forKey: name as NSString)
    }

    func store(_ image: UIImage, for name: String) {
        cache.setObject(image, forKey: name as NSString)
    }
}

private struct WallpaperThumbView: View {
    let assetName: String
    @State private var thumb: UIImage?

    var body: some View {
        Group {
            if let img = thumb ?? WallpaperThumbCache.shared.cached(assetName) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.06)
            }
        }
        .task(id: assetName) {
            if let cached = WallpaperThumbCache.shared.cached(assetName) {
                thumb = cached
                return
            }
            let name = assetName
            let generated: UIImage? = await Task.detached(priority: .userInitiated) {
                guard let full = UIImage(named: name) else { return nil }
                return full.preparingThumbnail(of: CGSize(width: 300, height: 420)) ?? full
            }.value
            if let generated {
                WallpaperThumbCache.shared.store(generated, for: name)
                thumb = generated
            }
        }
    }
}

private struct FastCardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}
