import SwiftUI
import PhotosUI

struct PersonalizationView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    @State private var selectedTab: Tab = .appearance
    @State private var wpCategory: WallpaperCategory = .all
    @State private var selectedPhotoItem: PhotosPickerItem?
    @Namespace private var tabNS

    private enum Tab: String, CaseIterable, Identifiable {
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
            case .appearance: return "paintpalette.fill"
            case .wallpaper: return "photo.fill"
            case .icons: return "app.fill"
            case .layout: return "square.grid.2x2.fill"
            }
        }
        var gradient: [Color] {
            switch self {
            case .appearance: return [Color(hex: "FF3B30"), Color(hex: "FF6B4A")]
            case .wallpaper: return [Color(hex: "007AFF"), Color(hex: "38BDF8")]
            case .icons: return [Color(hex: "7C3AED"), Color(hex: "A855F7")]
            case .layout: return [Color(hex: "10B981"), Color(hex: "34D399")]
            }
        }
    }

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var hairline: Color { isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.09) }
    private var primary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    private var orderedPalettes: [AppAccentPalette] {
        [.iosBlue, .crimson, .rose, .orange, .amber, .emerald, .cyan, .iceBlue, .amethyst, .titanium]
    }

    private var filteredWallpapers: [WallpaperOption] {
        WallpaperOption.allCases.filter { wp in
            guard wp != .customPhoto else { return false }
            return wpCategory == .all || wp.category == wpCategory
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Gorgeous Telegram-style 4-Tile Icon Switcher (replaces plain oval segmented control)
            styledTabBar
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)
                .background(bg)

            Group {
                switch selectedTab {
                case .appearance: appearanceList
                case .wallpaper: wallpaperList
                case .icons: iconsList
                case .layout: layoutList
                }
            }
            .animation(.easeInOut(duration: 0.18), value: selectedTab)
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

    // MARK: - Rich 4-Tile Icon Tab Bar

    private var styledTabBar: some View {
        HStack(spacing: 8) {
            ForEach(Tab.allCases) { tab in
                let active = selectedTab == tab
                Button {
                    Haptics.selection()
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 5) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: active ? tab.gradient : [isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.09)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(width: 30, height: 30)
                            Image(systemName: tab.symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(active ? .white : secondary)
                        }
                        Text(tab.title)
                            .font(.system(size: 10.5, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? primary : secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(rowBg)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder((tab.gradient.first ?? accent).opacity(0.42), lineWidth: 1.0)
                                )
                                .matchedGeometryEffect(id: "persTabActive", in: tabNS)
                        } else {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(rowBg.opacity(0.55))
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 1. Оформление (Telegram-Compact!)

    private var appearanceList: some View {
        List {
            // Compact Theme Row + Single-Row Scrollable Accent Strip (Telegram style!)
            Section {
                HStack(spacing: 8) {
                    ForEach(AppThemeMode.allCases) { mode in
                        let active = settings.themeMode == mode
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                settings.themeMode = mode
                            }
                        } label: {
                            HStack(spacing: 7) {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(themeCanvas(mode))
                                    .frame(width: 22, height: 22)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(active ? accent : hairline, lineWidth: active ? 1.8 : 0.7)
                                    )
                                Text(mode.title)
                                    .font(ThemePalette.uiFont(12.5, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? accent : primary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(active ? accent.opacity(isLight ? 0.10 : 0.16) : (isLight ? Color.black.opacity(0.03) : Color.white.opacity(0.05)))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(active ? accent.opacity(0.6) : .clear, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .listRowBackground(rowBg)

                // Single-row Telegram horizontal color swatch strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(orderedPalettes) { pal in
                            let active = settings.accentPalette == pal && !settings.autoAccentFromWallpaper
                            Button {
                                Haptics.selection()
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    settings.selectAccentPalette(pal)
                                    wpTheme.refresh(
                                        for: settings.wallpaper,
                                        customPath: settings.customWallpaperPath,
                                        fallbackAccent: pal,
                                        useWallpaperHue: false
                                    )
                                }
                            } label: {
                                ZStack {
                                    Circle()
                                        .fill(pal.color)
                                        .frame(width: 29, height: 29)
                                    if active {
                                        Circle()
                                            .strokeBorder(primary, lineWidth: 2)
                                            .frame(width: 37, height: 37)
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(pal == .titanium || pal == .amber ? .black : .white)
                                    }
                                }
                                .frame(width: 38, height: 38)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .listRowBackground(rowBg)
            } header: {
                HStack {
                    Text(L10n.t("ТЕМА И ЦВЕТ", "THEME & COLOR"))
                    Spacer()
                    Text(settings.autoAccentFromWallpaper ? L10n.t("Из обоев", "Wallpaper") : settings.accentPalette.title)
                        .foregroundStyle(accent)
                }
            }

            // Compact Wallpaper Harmony
            Section {
                iconToggleRow("eyedropper.halffull", [Color(hex: "0EA5E9"), Color(hex: "38BDF8")],
                              L10n.t("Брать цвет из обоев", "Sample from wallpaper"),
                              isOn: $settings.autoAccentFromWallpaper)
                    .onChange(of: settings.autoAccentFromWallpaper) { _, auto in
                        wpTheme.refresh(for: settings.wallpaper, customPath: settings.customWallpaperPath, fallbackAccent: settings.accentPalette, useWallpaperHue: auto)
                    }

                iconToggleRow("wand.and.stars", [Color(hex: "EC4899"), Color(hex: "F43F5E")],
                              L10n.t("Тонировать обои", "Harmonize wallpaper"),
                              isOn: $settings.harmonizeWallpaperTint)

                if settings.harmonizeWallpaperTint {
                    compactSlider(
                        title: L10n.t("Сила оттенка", "Tint strength"),
                        value: $settings.wallpaperTintStrength,
                        range: 0.05...0.55,
                        step: 0.02,
                        text: "\(Int((settings.wallpaperTintStrength * 100).rounded()))%"
                    )
                    .listRowBackground(rowBg)
                }
            } header: {
                Text(L10n.t("ГАРМОНИЯ", "HARMONY"))
            }

            // Compact Typography & Glass
            Section {
                HStack(spacing: 11) {
                    TelegramSquircleIcon(symbol: "textformat", colors: [Color(hex: "5856D6"), Color(hex: "8B5CF6")], size: 26)
                    Picker("", selection: $settings.uiFontWeightLevel) {
                        Text(L10n.t("Лёгкий", "Light")).tag(0)
                        Text(L10n.t("Обычный", "Regular")).tag(1)
                        Text(L10n.t("Жирный", "Bold")).tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(rowBg)

                compactSlider(
                    title: L10n.t("Размер текста", "Text size"),
                    value: $settings.uiFontScale,
                    range: 0.85...1.20,
                    step: 0.05,
                    text: "\(Int((settings.uiFontScale * 100).rounded()))%"
                )
                .listRowBackground(rowBg)

                compactSlider(
                    title: L10n.t("Плотность стекла", "Glass density"),
                    value: $settings.glassOpacity,
                    range: 0.25...0.95,
                    step: 0.05,
                    text: "\(Int((settings.glassOpacity * 100).rounded()))%"
                )
                .listRowBackground(rowBg)

                iconToggleRow("circle.lefthalf.filled", [Color(hex: "F59E0B"), Color(hex: "FBBF24")],
                              L10n.t("Высокий контраст текста", "High contrast text"),
                              isOn: $settings.highContrastText)
            } header: {
                Text(L10n.t("ШРИФТ И СТЕКЛО", "TYPOGRAPHY & GLASS"))
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
    }

    // MARK: - 2. Обои

    private var wallpaperList: some View {
        let harmony = settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 10) {
                HStack(spacing: 7) {
                    ForEach(WallpaperCategory.allCases) { cat in
                        let active = wpCategory == cat
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.18)) { wpCategory = cat }
                        } label: {
                            Text(cat.title)
                                .font(ThemePalette.uiFont(12, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? .white : primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(active ? accent : rowBg))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(active ? accent : hairline, lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 9) {
                    ForEach(filteredWallpapers) { wp in
                        let active = settings.wallpaper == wp
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                settings.wallpaper = wp
                                wpTheme.refresh(for: wp, customPath: settings.customWallpaperPath, fallbackAccent: settings.accentPalette, useWallpaperHue: settings.autoAccentFromWallpaper)
                            }
                        } label: {
                            ZStack(alignment: .bottom) {
                                Group {
                                    if wp == .pureBlack {
                                        Color.black
                                    } else {
                                        Image(wp.rawValue)
                                            .resizable()
                                            .scaledToFill()
                                    }
                                }
                                .frame(height: 132)
                                .clipped()
                                .overlay {
                                    if harmony > 0.01 && wp != .pureBlack {
                                        accent.opacity(harmony * 0.56).blendMode(.color)
                                    }
                                }

                                LinearGradient(
                                    colors: [.clear, Color.black.opacity(0.68)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )
                                .frame(height: 44)

                                HStack(spacing: 4) {
                                    Text(wp.title)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if active {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 13))
                                            .foregroundStyle(accent)
                                            .background(Circle().fill(.white).padding(1))
                                    }
                                }
                                .padding(.horizontal, 7)
                                .padding(.bottom, 6)
                            }
                            .frame(height: 132)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.2 : 0.6)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(spacing: 0) {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "photo.badge.plus.fill", colors: [Color(hex: "007AFF"), Color(hex: "38BDF8")], size: 26)
                            Text(L10n.t("Выбрать фото из галереи", "Photo from Library"))
                                .font(ThemePalette.uiFont(14.5, weight: .medium))
                                .foregroundStyle(primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    Divider().overlay(hairline).padding(.leading, 50)
                    compactSlider(
                        title: L10n.t("Яркость обоев", "Brightness"),
                        value: $settings.wallpaperOpacity,
                        range: 0.25...1.0,
                        step: 0.05,
                        text: "\(Int((settings.wallpaperOpacity * 100).rounded()))%"
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    Divider().overlay(hairline).padding(.leading, 14)
                    compactSlider(
                        title: L10n.t("Размытие", "Blur"),
                        value: $settings.wallpaperBlur,
                        range: 0...24,
                        step: 1,
                        text: "\(Int(settings.wallpaperBlur.rounded()))"
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(rowBg))
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 26)
        }
    }

    // MARK: - 3. Иконки

    private var iconsList: some View {
        List {
            Section {
                HStack(spacing: 13) {
                    Image(settings.selectedAppIcon.previewAsset)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: 50, height: 50)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(hairline, lineWidth: 0.7)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settings.selectedAppIcon.title)
                            .font(ThemePalette.uiFont(15.5, weight: .bold))
                            .foregroundStyle(primary)
                        Text(settings.selectedAppIcon.isDisguise
                             ? L10n.t("Режим маскировки", "Disguise mode")
                             : L10n.t("Активная иконка", "Active app icon"))
                            .font(ThemePalette.uiFont(12))
                            .foregroundStyle(secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 2)
                .listRowBackground(rowBg)
            }

            Section(L10n.t("ВЫБОР ИКОНКИ", "ICON STYLE")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(AlternateIconChoice.allCases) { choice in
                        let active = settings.selectedAppIcon == choice
                        Button {
                            Haptics.selection()
                            settings.applyAlternateIcon(choice)
                        } label: {
                            VStack(spacing: 5) {
                                Image(choice.previewAsset)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFill()
                                    .frame(width: 50, height: 50)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.2 : 0.6)
                                    )
                                Text(choice.title)
                                    .font(.system(size: 11, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? accent : primary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(active ? accent.opacity(isLight ? 0.08 : 0.14) : Color.clear)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(rowBg)
            }

            Section(L10n.t("ПАРАМЕТРЫ", "OPTIONS")) {
                iconToggleRow("paintbrush.pointed.fill", [Color(hex: "FF3B30"), Color(hex: "FF6B4A")],
                              L10n.t("Красить иконки меню", "Tint menu icons"),
                              isOn: $settings.tintedSettingsIcons)

                HStack(spacing: 11) {
                    TelegramSquircleIcon(symbol: "character.cursor.ibeam", colors: [Color(hex: "5856D6"), Color(hex: "8B5CF6")], size: 26)
                    Text(L10n.t("Название", "Label"))
                        .font(ThemePalette.uiFont(14.5))
                        .foregroundStyle(primary)
                    Spacer()
                    TextField("Aura Web", text: $settings.disguiseLabel)
                        .font(ThemePalette.uiFont(14.5))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(secondary)
                }
                .listRowBackground(rowBg)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
    }

    // MARK: - 4. Сетка

    private var layoutList: some View {
        List {
            Section(L10n.t("ГЛАВНАЯ СТРАНИЦА", "START PAGE")) {
                Picker(L10n.t("Колонок в ряду", "Columns"), selection: $settings.favoriteColumns) {
                    Text("3").tag(3)
                    Text("4").tag(4)
                }
                .pickerStyle(.segmented)
                .listRowBackground(rowBg)

                Picker(L10n.t("Форма иконок", "Icon shape"), selection: $settings.favoriteIconShape) {
                    ForEach(FavoriteIconShape.allCases) { sh in
                        Text(sh.title).tag(sh)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(rowBg)

                compactSlider(
                    title: L10n.t("Размер иконок", "Icon scale"),
                    value: $settings.favoriteIconScale,
                    range: 0.85...1.15,
                    step: 0.05,
                    text: "\(Int((settings.favoriteIconScale * 100).rounded()))%"
                )
                .listRowBackground(rowBg)

                iconToggleRow("tag.fill", [Color(hex: "0EA5E9"), Color(hex: "38BDF8")],
                              L10n.t("Подписи под иконками", "Icon labels"), isOn: $settings.showFavoriteLabels)
                iconToggleRow("text.aligncenter", [Color(hex: "7C3AED"), Color(hex: "A855F7")],
                              L10n.t("Заголовок по центру", "Centered header"), isOn: $settings.homeHeaderCentered)
                iconToggleRow("plus.square.fill", [Color(hex: "28CD41"), Color(hex: "34C759")],
                              L10n.t("Кнопка «+ Добавить»", "Show Add tile"), isOn: $settings.showAddFavoriteTile)
            }

            Section(L10n.t("ПАНЕЛЬ И ЧТЕНИЕ", "BAR & READING")) {
                HStack(spacing: 11) {
                    TelegramSquircleIcon(symbol: "dock.rectangle", colors: [Color(hex: "2563EB"), Color(hex: "60A5FA")], size: 26)
                    Picker(L10n.t("Размер панели", "Bottom bar size"), selection: $settings.bottomBarSize) {
                        ForEach(BottomBarSize.allCases) { sz in Text(sz.title).tag(sz) }
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                compactSlider(
                    title: L10n.t("Затемнение OLED", "OLED dimmer"),
                    value: $settings.comicBrightnessDimmer,
                    range: 0...0.75,
                    step: 0.05,
                    text: "\(Int((settings.comicBrightnessDimmer * 100).rounded()))%"
                )
                .listRowBackground(rowBg)

                iconToggleRow("hand.tap.fill", [Color(hex: "F97316"), Color(hex: "FB923C")],
                              L10n.t("Листать нажатием по краю", "Tap image edge to turn"), isOn: $settings.comicTapTurnPages)
            }

            Section(L10n.t("ОТКЛИК И ЖЕСТЫ", "HAPTICS & GESTURES")) {
                HStack(spacing: 11) {
                    TelegramSquircleIcon(symbol: "waveform", colors: [Color(hex: "EC4899"), Color(hex: "F43F5E")], size: 26)
                    Picker(L10n.t("Тактильный отклик", "Haptics"), selection: $settings.hapticsStrength) {
                        ForEach(HapticsStrength.allCases) { hs in Text(hs.title).tag(hs) }
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                iconToggleRow("speaker.wave.2.fill", [Color(hex: "0D9488"), Color(hex: "2DD4BF")],
                              L10n.t("Звуки интерфейса", "UI sounds"), isOn: $settings.uiSoundEnabled)
                iconToggleRow("figure.walk", [Color(hex: "636366"), Color(hex: "8E8E93")],
                              L10n.t("Уменьшить движение", "Reduce motion"), isOn: $settings.reducedMotionOverride)
                iconToggleRow("arrow.left.and.right", [Color(hex: "007AFF"), Color(hex: "38BDF8")],
                              L10n.t("Свайп панели меняет вкладки", "Swipe bar switches tabs"), isOn: $settings.swipeBarSwitchesTabs)
                iconToggleRow("chevron.left.to.line", [Color(hex: "4F46E5"), Color(hex: "818CF8")],
                              L10n.t("Свайп от края Назад/Вперёд", "Edge swipe navigation"), isOn: $settings.edgeSwipeNavigation)
                iconToggleRow("iphone.radiowaves.left.and.right", [Color(hex: "FF3B30"), Color(hex: "FF6B4A")],
                              L10n.t("Встряхнуть — скрыть всё", "Shake to hide"), isOn: $settings.panicShakeEnabled)
                iconToggleRow("hand.point.up.left.fill", [Color(hex: "F59E0B"), Color(hex: "FBBF24")],
                              L10n.t("Двойной тап — действие", "Double tap action"), isOn: $settings.doubleTapPanicAction)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Helpers

    private func iconToggleRow(_ symbol: String, _ colors: [Color], _ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 11) {
            TelegramSquircleIcon(symbol: symbol, colors: colors, size: 26)
            Toggle(title, isOn: isOn)
                .font(ThemePalette.uiFont(14.5))
                .tint(accent)
        }
        .listRowBackground(rowBg)
    }

    private func themeCanvas(_ mode: AppThemeMode) -> Color {
        switch mode {
        case .light: return Color(hex: "F2F2F7")
        case .dark: return Color(hex: "1C1C22")
        case .oled: return Color.black
        }
    }

    private func compactSlider(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(ThemePalette.uiFont(14))
                    .foregroundStyle(primary)
                Spacer()
                Text(text)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
            }
            Slider(value: value, in: range, step: step)
                .tint(accent)
        }
    }
}
