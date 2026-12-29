import SwiftUI
import PhotosUI

struct PersonalizationView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpCache = WallpaperImageCache.shared
    @State private var selectedTab: PersonalizationTab = .theme
    @State private var selectedPhotoItem: PhotosPickerItem?
    @Namespace private var tabNamespace

    private enum PersonalizationTab: String, CaseIterable, Identifiable {
        case theme, wallpaper, icon, style
        var id: String { rawValue }
        @MainActor var title: String {
            switch self {
            case .theme: return L10n.t("Тема", "Theme")
            case .wallpaper: return L10n.t("Обои", "Wall")
            case .icon: return L10n.t("Иконка", "Icon")
            case .style: return L10n.t("Стиль", "Style")
            }
        }
    }

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { settings.accentPalette.color }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                // Compact Live Interactive Preview Banner
                compactLivePreview

                // Single-Tap 4-Tab Pill Switcher (reliable full-area hits + sliding pill)
                tabSwitcher

                // Dynamic Active Panel
                ZStack(alignment: .top) {
                    switch selectedTab {
                    case .theme:
                        themePanel
                    case .wallpaper:
                        wallpaperPanel
                    case .icon:
                        iconPanel
                    case .style:
                        stylePanel
                    }
                }
                .id(selectedTab)
                .transition(.opacity)
                .animation(Motion.smooth(reduced: settings.reducedMotionOverride), value: selectedTab)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 32)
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
                        Haptics.success()
                    }
                }
            }
        }
    }

    // MARK: - Compact Live Preview Header

    private var compactLivePreview: some View {
        let fg: Color = isLight ? .black : .white
        let sub: Color = isLight ? Color.black.opacity(0.55) : Color.white.opacity(0.65)
        let glassFill: Color = isLight ? Color.white.opacity(0.76) : Color.black.opacity(max(0.28, settings.glassOpacity * 0.72))

        return HStack(spacing: 14) {
            // Mini Screen Frame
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

                LinearGradient(
                    colors: isLight
                        ? [Color.white.opacity(0.24), Color.white.opacity(0.08)]
                        : [Color.black.opacity(0.22), Color.black.opacity(0.42)],
                    startPoint: .top, endPoint: .bottom
                )

                VStack(alignment: settings.homeHeaderCentered ? .center : .leading, spacing: 7) {
                    ZStack {
                        if settings.homeHeaderCentered {
                            Text(settings.effectiveDisguiseLabel)
                                .font(ThemePalette.uiFont(11.0, weight: .bold))
                                .foregroundStyle(fg)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                        }
                        HStack {
                            if !settings.homeHeaderCentered {
                                Text(settings.effectiveDisguiseLabel)
                                    .font(ThemePalette.uiFont(11.0, weight: .bold))
                                    .foregroundStyle(fg)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Circle().fill(accent).frame(width: 6, height: 6)
                        }
                    }

                    let previewTileH: CGFloat = 17 * CGFloat(settings.favoriteIconScale)
                    let previewCorner = settings.favoriteIconShape.cornerRadius(for: previewTileH)
                    HStack(spacing: settings.favoriteColumns == 3 ? 6 : 4) {
                        let count = settings.favoriteColumns == 3 ? 3 : 4
                        let palette: [Color] = [Color(hex: "FF5E3A"), Color(hex: "3B82F6"), Color(hex: "22C55E"), Color(hex: "E11D48")]
                        ForEach(0..<count, id: \.self) { i in
                            VStack(spacing: 2.5) {
                                RoundedRectangle(cornerRadius: previewCorner, style: .continuous)
                                    .fill(palette[i].opacity(isLight ? 0.92 : 0.86))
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

                    HStack(spacing: 4) {
                        Circle().fill(ThemePalette.online).frame(width: 5, height: 5)
                        Text("google.com")
                            .font(ThemePalette.uiFont(8.5, weight: .medium))
                            .foregroundStyle(sub)
                        Spacer()
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4.5)
                    .background(Capsule().fill(glassFill))
                    .overlay(Capsule().strokeBorder(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.18), lineWidth: 0.5))
                }
                .padding(9)
            }
            .frame(width: 112, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(accent.opacity(0.55), lineWidth: 1.4)
            )
            .shadow(color: .black.opacity(isLight ? 0.12 : 0.42), radius: 10, y: 5)

            // Current Active Summary
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    Image(settings.selectedAppIcon.previewAsset)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(settings.effectiveDisguiseLabel)
                            .font(ThemePalette.uiFont(15.5, weight: .semibold))
                            .foregroundStyle(textPrimary)
                            .lineLimit(1)
                        Text("\(settings.themeMode.title) • \(settings.accentPalette.title)")
                            .font(ThemePalette.uiFont(12))
                            .foregroundStyle(textSecondary)
                            .lineLimit(1)
                    }
                }

                Divider().overlay(ThemePalette.hairline())

                VStack(alignment: .leading, spacing: 4) {
                    previewStatRow(L10n.t("Обои", "Wallpaper"), settings.wallpaper.title)
                    previewStatRow(L10n.t("Иконки", "Icons"), "\(settings.favoriteColumns)× • \(settings.favoriteIconShape.title)")
                    previewStatRow(L10n.t("Шрифт", "Font"), "\(settings.uiFontWeightTitle) • \(Int((settings.uiFontScale * 100).rounded()))%")
                    previewStatRow(L10n.t("Стекло", "Glass"), "\(Int((settings.glassOpacity * 100).rounded()))%")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(13)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
        .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: settings.themeMode)
        .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: settings.wallpaper)
        .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: settings.accentPalette)
        .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: settings.favoriteIconShape)
        .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: settings.favoriteColumns)
        .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: settings.showFavoriteLabels)
        .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: settings.homeHeaderCentered)
    }

    private func previewStatRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k)
                .font(ThemePalette.uiFont(12))
                .foregroundStyle(textSecondary)
            Spacer()
            Text(v)
                .font(ThemePalette.uiFont(12, weight: .medium))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
        }
    }

    // MARK: - 4-Tab Pill Bar (Deterministic Full-Area Hit Testing + Silky Sliding Pill)

    private var tabSwitcher: some View {
        let tabs = PersonalizationTab.allCases
        let activeIdx = tabs.firstIndex(of: selectedTab) ?? 0
        return GeometryReader { geo in
            let inset: CGFloat = 4
            let segW = max(1, (geo.size.width - inset * 2) / CGFloat(tabs.count))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(isLight ? Color(hex: "1C1C1E") : Color.white)
                    .frame(width: segW, height: geo.size.height - inset * 2)
                    .offset(x: inset + CGFloat(activeIdx) * segW)
                    .animation(Motion.spring(reduced: settings.reducedMotionOverride), value: selectedTab)

                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        let active = selectedTab == tab
                        Button {
                            guard selectedTab != tab else { return }
                            Haptics.selection()
                            selectedTab = tab
                        } label: {
                            Text(tab.title)
                                .font(ThemePalette.uiFont(13.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? (isLight ? .white : .black) : textPrimary.opacity(0.86))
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
        .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
    }

    // MARK: - Tab 1: Theme & Accent

    private var themePanel: some View {
        VStack(spacing: 14) {
            // 3 Visual Theme Cards
            HStack(spacing: 10) {
                ForEach(AppThemeMode.allCases) { mode in
                    let active = settings.themeMode == mode
                    let cardFill: Color = switch mode {
                    case .light: Color(hex: "F5F5F7")
                    case .dark: Color(hex: "1C1C22")
                    case .oled: Color.black
                    }
                    let lineFg: Color = mode == .light ? Color(hex: "1C1C1E") : .white
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                            settings.themeMode = mode
                        }
                    } label: {
                        VStack(spacing: 8) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(cardFill)
                                    .frame(height: 82)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(active ? accent : ThemePalette.hairline(), lineWidth: active ? 2.2 : 0.8)
                                    )
                                VStack(spacing: 5) {
                                    HStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 3).fill(lineFg.opacity(0.18)).frame(width: 24, height: 10)
                                        RoundedRectangle(cornerRadius: 3).fill(lineFg.opacity(0.10)).frame(width: 24, height: 10)
                                    }
                                    Capsule().fill(lineFg.opacity(0.16)).frame(width: 52, height: 8)
                                    Image(systemName: mode.systemImage)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(active ? accent : lineFg.opacity(0.55))
                                }
                            }
                            Text(mode.title)
                                .font(ThemePalette.uiFont(12.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(textPrimary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))

            // Accent Color Swatches
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.t("ЦВЕТ АКЦЕНТА", "ACCENT COLOR"))
                    .font(ThemePalette.uiFont(11, weight: .semibold))
                    .foregroundStyle(textSecondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                    ForEach(AppAccentPalette.allCases) { pal in
                        let active = settings.accentPalette == pal
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                settings.accentPalette = pal
                            }
                        } label: {
                            VStack(spacing: 5) {
                                Circle()
                                    .fill(pal.color)
                                    .frame(width: 30, height: 30)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(active ? textPrimary : Color.clear, lineWidth: 2.2)
                                            .padding(-3.5)
                                    )
                                Text(pal.title)
                                    .font(ThemePalette.uiFont(10.5, weight: active ? .semibold : .regular))
                                    .foregroundStyle(textPrimary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))

            // Contrast Toggle
            VStack(spacing: 0) {
                Toggle(L10n.t("Высококонтрастный текст", "High-contrast text"), isOn: $settings.highContrastText)
                    .font(ThemePalette.uiFont(15))
                    .foregroundStyle(textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))

            // 1-Tap Style Presets
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("ГОТОВЫЕ ПРЕСЕТЫ", "QUICK PRESETS"))
                    .font(ThemePalette.uiFont(11, weight: .semibold))
                    .foregroundStyle(textSecondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 9) {
                        presetChip(L10n.t("OLED Титан", "OLED Titanium"), mode: .oled, accentPal: .titanium, wp: .titanium, glass: 0.56, swatch: [Color(hex: "09090B"), Color(hex: "D1D5DB")])
                        presetChip(L10n.t("Кобальт", "Cobalt"), mode: .oled, accentPal: .iosBlue, wp: .cobaltGlass, glass: 0.52, swatch: [Color(hex: "0A2540"), Color(hex: "0A84FF")])
                        presetChip(L10n.t("Изумруд", "Emerald"), mode: .oled, accentPal: .emerald, wp: .deepEmerald, glass: 0.54, swatch: [Color(hex: "062820"), Color(hex: "34D399")])
                        presetChip(L10n.t("Аметист", "Amethyst"), mode: .dark, accentPal: .amethyst, wp: .velvetAmethyst, glass: 0.55, swatch: [Color(hex: "241336"), Color(hex: "A78BFA")])
                        presetChip(L10n.t("Светлый", "Silver Light"), mode: .light, accentPal: .iosBlue, wp: .silverMist, glass: 0.62, swatch: [Color(hex: "E5E7EB"), Color(hex: "0A84FF")])
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
        }
    }

    private func presetChip(
        _ title: String,
        mode: AppThemeMode,
        accentPal: AppAccentPalette,
        wp: WallpaperOption,
        glass: Double,
        swatch: [Color]
    ) -> some View {
        let isMatch = settings.themeMode == mode && settings.accentPalette == accentPal && settings.wallpaper == wp
        return Button {
            Haptics.medium()
            withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                settings.themeMode = mode
                settings.accentPalette = accentPal
                settings.wallpaper = wp
                settings.glassOpacity = glass
            }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(LinearGradient(colors: swatch, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.7))
                Text(title)
                    .font(ThemePalette.uiFont(12.5, weight: isMatch ? .semibold : .medium))
                    .foregroundStyle(textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Capsule().fill(isLight ? Color.black.opacity(isMatch ? 0.10 : 0.05) : Color.white.opacity(isMatch ? 0.16 : 0.08)))
            .overlay(Capsule().strokeBorder(isMatch ? accent : ThemePalette.hairline(), lineWidth: isMatch ? 1.5 : 0.6))
        }
        .buttonStyle(LiquidPressStyle())
    }

    // MARK: - Tab 2: Wallpapers (Inline Grid, Zero Extra Screen)

    private var wallpaperPanel: some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(spacing: 14) {
            LazyVGrid(columns: cols, spacing: 10) {
                // Slot 1: Custom Photo Picker
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    VStack(spacing: 5) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.08))
                                .frame(height: 112)
                            if settings.wallpaper == .customPhoto,
                               !settings.customWallpaperPath.isEmpty,
                               let img = wpCache.image(forPath: settings.customWallpaperPath) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(height: 112)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            } else {
                                VStack(spacing: 5) {
                                    Image(systemName: "photo.badge.plus")
                                        .font(.system(size: 22, weight: .medium))
                                        .foregroundStyle(accent)
                                    Text(L10n.t("Из Фото", "Photos"))
                                        .font(ThemePalette.uiFont(11, weight: .semibold))
                                        .foregroundStyle(textPrimary)
                                }
                            }
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(settings.wallpaper == .customPhoto ? accent : ThemePalette.hairline(), lineWidth: settings.wallpaper == .customPhoto ? 2.2 : 0.7)
                        )
                        Text(L10n.t("Своё фото", "Custom"))
                            .font(ThemePalette.uiFont(11, weight: settings.wallpaper == .customPhoto ? .semibold : .regular))
                            .foregroundStyle(textPrimary)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(LiquidPressStyle())

                ForEach(WallpaperOption.allCases.filter { $0 != .customPhoto }) { wp in
                    let active = settings.wallpaper == wp
                    Button {
                        Haptics.selection()
                        settings.wallpaper = wp
                    } label: {
                        VStack(spacing: 5) {
                            ZStack(alignment: .topTrailing) {
                                Group {
                                    if wp == .pureBlack {
                                        ThemePalette.background(mode: settings.themeMode)
                                    } else {
                                        WallpaperThumbView(assetName: wp.rawValue)
                                    }
                                }
                                .frame(height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(active ? accent : ThemePalette.hairline(), lineWidth: active ? 2.2 : 0.7)
                                )
                                if active {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 16))
                                        .foregroundStyle(.white, accent)
                                        .padding(6)
                                }
                            }
                            Text(wp.title)
                                .font(ThemePalette.uiFont(11, weight: active ? .semibold : .regular))
                                .foregroundStyle(textPrimary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))

            // Compact Wallpaper Sliders (No Parallax!)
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
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
        }
    }

    // MARK: - Tab 3: App Icon & Disguise

    private var iconPanel: some View {
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return VStack(spacing: 14) {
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
                                    .frame(width: 66, height: 66)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(active ? accent : ThemePalette.hairline(), lineWidth: active ? 2.4 : 0.7)
                                    )
                                    .shadow(color: .black.opacity(isLight ? 0.12 : 0.35), radius: 6, y: 3)
                                if active {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 17))
                                        .foregroundStyle(.white, accent)
                                        .offset(x: 5, y: -5)
                                }
                            }
                            Text(choice.title)
                                .font(ThemePalette.uiFont(11.5, weight: active ? .semibold : .regular))
                                .foregroundStyle(textPrimary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("НАЗВАНИЕ НА ГЛАВНОЙ", "HOME TITLE"))
                    .font(ThemePalette.uiFont(11, weight: .semibold))
                    .foregroundStyle(textSecondary)
                TextField(L10n.t("Например: Aura Web или Заметки", "e.g. Aura Web or Notes"), text: $settings.disguiseLabel)
                    .font(ThemePalette.uiFont(15))
                    .foregroundStyle(textPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.07)))
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
        }
    }

    // MARK: - Tab 4: Typography, Glass & Feel

    private var stylePanel: some View {
        VStack(spacing: 14) {
            // Home Screen Icons & Layout
            VStack(spacing: 12) {
                HStack {
                    Text(L10n.t("ГЛАВНЫЙ ЭКРАН", "HOME SCREEN"))
                        .font(ThemePalette.uiFont(11, weight: .semibold))
                        .foregroundStyle(textSecondary)
                    Spacer()
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Форма иконок", "Icon Shape"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium))
                        .foregroundStyle(textPrimary)
                    Picker("", selection: $settings.favoriteIconShape) {
                        ForEach(FavoriteIconShape.allCases) { shape in
                            Text(shape.title).tag(shape)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Divider().overlay(ThemePalette.hairline())
                sliderRow(
                    title: L10n.t("Размер иконок", "Icon Size"),
                    valueText: "\(Int((settings.favoriteIconScale * 100).rounded()))%",
                    value: $settings.favoriteIconScale,
                    range: 0.85...1.15,
                    step: 0.05
                )
                Divider().overlay(ThemePalette.hairline())
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Сетка избранного", "Favorites Grid"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium))
                        .foregroundStyle(textPrimary)
                    Picker("", selection: $settings.favoriteColumns) {
                        Text(L10n.t("3 в ряд", "3 columns")).tag(3)
                        Text(L10n.t("4 в ряд", "4 columns")).tag(4)
                    }
                    .pickerStyle(.segmented)
                }
                Divider().overlay(ThemePalette.hairline())
                Toggle(L10n.t("Подписи под иконками", "Show icon labels"), isOn: $settings.showFavoriteLabels)
                    .font(ThemePalette.uiFont(14.5))
                    .foregroundStyle(textPrimary)
                Divider().overlay(ThemePalette.hairline())
                Toggle(L10n.t("Кнопка «+ Добавить»", "Show Add button"), isOn: $settings.showAddFavoriteTile)
                    .font(ThemePalette.uiFont(14.5))
                    .foregroundStyle(textPrimary)
                Divider().overlay(ThemePalette.hairline())
                Toggle(L10n.t("Заголовок по центру", "Center home title"), isOn: $settings.homeHeaderCentered)
                    .font(ThemePalette.uiFont(14.5))
                    .foregroundStyle(textPrimary)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))

            // Typography & Glass
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Толщина шрифта", "Font Weight"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium))
                        .foregroundStyle(textPrimary)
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
                    range: 0.90...1.20,
                    step: 0.05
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
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))

            // Controls & Feedback
            VStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Размер нижней панели", "Bottom Bar Size"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium))
                        .foregroundStyle(textPrimary)
                    Picker("", selection: $settings.bottomBarSize) {
                        ForEach(BottomBarSize.allCases) { sz in
                            Text(sz.title).tag(sz)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Divider().overlay(ThemePalette.hairline())
                VStack(alignment: .leading, spacing: 7) {
                    Text(L10n.t("Тактильный отклик (Haptics)", "Haptics Strength"))
                        .font(ThemePalette.uiFont(13.5, weight: .medium))
                        .foregroundStyle(textPrimary)
                    Picker("", selection: $settings.hapticsStrength) {
                        ForEach(HapticsStrength.allCases) { hs in
                            Text(hs.title).tag(hs)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))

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
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
        }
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
                Text(title)
                    .font(ThemePalette.uiFont(14))
                    .foregroundStyle(textPrimary)
                Spacer()
                Text(valueText)
                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
            }
            if let step {
                Slider(value: value, in: range, step: step).tint(accent)
            } else {
                Slider(value: value, in: range).tint(accent)
            }
        }
    }

    private func compactToggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .font(ThemePalette.uiFont(14.5))
            .foregroundStyle(textPrimary)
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
                return full.preparingThumbnail(of: CGSize(width: 220, height: 340)) ?? full
            }.value
            if let generated {
                WallpaperThumbCache.shared.store(generated, for: name)
                thumb = generated
            }
        }
    }
}
