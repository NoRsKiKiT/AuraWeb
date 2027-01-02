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
            // Interactive live mini-browser preview reflecting theme, accent, wallpaper, bar style & favorites grid
            LiveBrowserPreviewCard(settings: settings, accent: accent)
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 10)
                .background(bg)

            // Compact macOS/iOS segmented tab strip
            styledTabBar
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .background(bg)

            Group {
                switch selectedTab {
                case .appearance: appearanceList
                case .wallpaper: wallpaperList
                case .icons: iconsList
                case .layout: layoutList
                }
            }
            .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: selectedTab)
        }
        .background(bg.ignoresSafeArea())
        .tint(accent)
        .navigationTitle(L10n.t("Персонализация", "Personalization"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: selectedPhotoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
                    let dir = appSupport.appendingPathComponent("AuraWallpapers", isDirectory: true)
                    FileProtectionHelper.hardenDirectory(dir, excludeFromBackup: true, protection: .complete)
                    let oldPath = settings.customWallpaperPath
                    let dest = dir.appendingPathComponent("custom_wallpaper_\(UUID().uuidString).jpg")
                    try? data.write(to: dest, options: [.atomic, .completeFileProtection])
                    await MainActor.run {
                        if !oldPath.isEmpty && oldPath != dest.path {
                            try? FileManager.default.removeItem(atPath: oldPath)
                        }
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

    // MARK: - Compact Tab Strip

    private var styledTabBar: some View {
        HStack(spacing: 3) {
            ForEach(Tab.allCases) { tab in
                let active = selectedTab == tab
                Button {
                    Haptics.selection()
                    withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(active ? accent : secondary)
                        Text(tab.title)
                            .font(ThemePalette.uiFont(12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? primary : secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7.5)
                    .padding(.horizontal, 4)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isLight ? Color.white : Color.white.opacity(0.14))
                                .shadow(color: Color.black.opacity(isLight ? 0.08 : 0.24), radius: 3, y: 1)
                                .matchedGeometryEffect(id: "persTabActive", in: tabNS)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.07))
        )
    }

    // MARK: - 1. Оформление (Native macOS System Settings Appearance)

    private var appearanceList: some View {
        let swatchCols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)
        let quickWallpapers = Array(WallpaperOption.allCases.filter { $0 != .customPhoto }.prefix(10))
        let harmony = settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0

        return List {
            // Theme Mode (Светлая / Тёмная / OLED)
            Section {
                HStack(spacing: 10) {
                    ForEach(AppThemeMode.allCases) { mode in
                        let active = settings.themeMode == mode
                        Button {
                            Haptics.selection()
                            withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                settings.themeMode = mode
                            }
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(themeCanvas(mode))
                                    .frame(height: 44)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.2 : 0.8)
                                    )
                                    .overlay(alignment: .topLeading) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            RoundedRectangle(cornerRadius: 2.5)
                                                .fill(mode == .light ? Color.black.opacity(0.14) : Color.white.opacity(0.22))
                                                .frame(width: 28, height: 5.5)
                                            RoundedRectangle(cornerRadius: 2.5)
                                                .fill(accent.opacity(0.9))
                                                .frame(width: 40, height: 5.5)
                                        }
                                        .padding(8)
                                    }
                                    .scaleEffect(active ? 1.02 : 1.0)
                                Text(mode.title)
                                    .font(ThemePalette.uiFont(12.5, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? accent : primary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ТЕМА", "APPEARANCE"))
            }

            // Accent Color — macOS circular swatches
            Section {
                LazyVGrid(columns: swatchCols, spacing: 12) {
                    ForEach(orderedPalettes) { pal in
                        let active = settings.accentPalette == pal && !settings.autoAccentFromWallpaper
                        Button {
                            Haptics.selection()
                            withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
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
                                    .frame(width: active ? 26 : 30, height: active ? 26 : 30)
                                if active {
                                    Circle()
                                        .strokeBorder(pal.color, lineWidth: 2.2)
                                        .frame(width: 36, height: 36)
                                }
                            }
                            .frame(width: 40, height: 40)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .listRowBackground(rowBg)
            } header: {
                HStack {
                    Text(L10n.t("ЦВЕТ АКЦЕНТА", "ACCENT COLOR"))
                    Spacer()
                    Text(settings.autoAccentFromWallpaper ? L10n.t("Авто", "Auto") : settings.accentPalette.title)
                        .foregroundStyle(accent)
                }
            }

            // Bottom Bar Style (Liquid Glass / Компактная)
            Section {
                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "dock.rectangle", colors: [Color(hex: "007AFF")], size: 28)
                    Text(L10n.t("Стиль панели", "Bar Style"))
                        .font(ThemePalette.uiFont(15))
                        .foregroundStyle(primary)
                    Spacer(minLength: 8)
                    Picker("", selection: Binding(
                        get: { settings.bottomBarSize == .compact ? BottomBarSize.compact : .standard },
                        set: { newVal in
                            Haptics.selection()
                            withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                settings.bottomBarSize = newVal
                            }
                        }
                    )) {
                        Text("Liquid Glass").tag(BottomBarSize.standard)
                        Text(L10n.t("Компактная", "Compact")).tag(BottomBarSize.compact)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 196)
                }
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("НИЖНЯЯ ПАНЕЛЬ", "BOTTOM BAR"))
            }

            // Quick Horizontal Wallpaper Carousel (live updates preview card!)
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(quickWallpapers) { wp in
                            let active = settings.wallpaper == wp
                            Button {
                                Haptics.selection()
                                withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                    settings.wallpaper = wp
                                    wpTheme.refresh(
                                        for: wp,
                                        customPath: settings.customWallpaperPath,
                                        fallbackAccent: settings.accentPalette,
                                        useWallpaperHue: settings.autoAccentFromWallpaper
                                    )
                                }
                            } label: {
                                ZStack(alignment: .bottomTrailing) {
                                    Group {
                                        if wp == .pureBlack { Color.black }
                                        else { Image(wp.rawValue).resizable().scaledToFill() }
                                    }
                                    .frame(width: 58, height: 84)
                                    .clipped()
                                    .overlay {
                                        if harmony > 0.01 && wp != .pureBlack {
                                            accent.opacity(harmony * 0.56).blendMode(.color)
                                        }
                                    }
                                    if active {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(accent)
                                            .background(Circle().fill(.white).padding(1))
                                            .padding(4)
                                    }
                                }
                                .frame(width: 58, height: 84)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.2 : 0.6)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ОБОИ СТАРТОВОГО ЭКРАНА", "START PAGE WALLPAPER"))
            }

            // Text & Wallpaper Harmonization
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.t("Размер текста", "Text size"))
                            .font(ThemePalette.uiFont(14.5))
                            .foregroundStyle(primary)
                        Spacer()
                        Text("\(Int((settings.uiFontScale * 100).rounded()))%")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                    }
                    HStack(spacing: 10) {
                        Text("A")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(secondary)
                        Slider(value: $settings.uiFontScale, in: 0.85...1.20, step: 0.05)
                            .tint(accent)
                        Text("A")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(primary)
                    }
                }
                .padding(.vertical, 2)
                .listRowBackground(rowBg)

                HStack(spacing: 11) {
                    TelegramSquircleIcon(symbol: "textformat", colors: [Color(hex: "5856D6")], size: 28)
                    Picker("", selection: $settings.uiFontWeightLevel) {
                        Text(L10n.t("Лёгкий", "Light")).tag(0)
                        Text(L10n.t("Обычный", "Regular")).tag(1)
                        Text(L10n.t("Жирный", "Bold")).tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(rowBg)

                iconToggleRow("wand.and.stars", [Color(hex: "FF2D55")],
                              L10n.t("Тонировать обои", "Harmonize wallpaper"),
                              isOn: $settings.harmonizeWallpaperTint)
            } header: {
                Text(L10n.t("ТЕКСТ И ГАРМОНИЯ", "TEXT & HARMONY"))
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
                    .padding(.vertical, 11)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(rowBg))
                }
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

    // MARK: - 4. Сетка (Compact Essentials Only)

    private var layoutList: some View {
        List {
            Section(L10n.t("ГЛАВНАЯ", "START PAGE")) {
                HStack(spacing: 11) {
                    TelegramSquircleIcon(symbol: "square.grid.3x2.fill", colors: [Color(hex: "007AFF"), Color(hex: "38BDF8")], size: 26)
                    Text(L10n.t("Колонок", "Columns"))
                        .font(ThemePalette.uiFont(14.5))
                        .foregroundStyle(primary)
                    Spacer()
                    Picker("", selection: $settings.favoriteColumns) {
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 110)
                }
                .listRowBackground(rowBg)

                HStack(spacing: 11) {
                    TelegramSquircleIcon(symbol: "app.fill", colors: [Color(hex: "7C3AED"), Color(hex: "A855F7")], size: 26)
                    Picker(selection: $settings.favoriteIconShape) {
                        ForEach(FavoriteIconShape.allCases) { sh in
                            Text(sh.title).tag(sh)
                        }
                    } label: {
                        Text(L10n.t("Форма иконок", "Icon shape"))
                            .font(ThemePalette.uiFont(14.5))
                            .foregroundStyle(primary)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                iconToggleRow("tag.fill", [Color(hex: "0EA5E9"), Color(hex: "22D3EE")],
                              L10n.t("Подписи под иконками", "Icon labels"), isOn: $settings.showFavoriteLabels)
                iconToggleRow("plus.square.fill", [Color(hex: "28CD41"), Color(hex: "34C759")],
                              L10n.t("Кнопка «+ Добавить»", "Show Add tile"), isOn: $settings.showAddFavoriteTile)
            }

            Section(L10n.t("ПАНЕЛЬ И ЖЕСТЫ", "BAR & GESTURES")) {
                HStack(spacing: 11) {
                    TelegramSquircleIcon(symbol: "dock.rectangle", colors: [Color(hex: "2563EB"), Color(hex: "60A5FA")], size: 26)
                    Picker(selection: $settings.bottomBarSize) {
                        ForEach(BottomBarSize.allCases) { sz in Text(sz.title).tag(sz) }
                    } label: {
                        Text(L10n.t("Размер панели", "Bottom bar size"))
                            .font(ThemePalette.uiFont(14.5))
                            .foregroundStyle(primary)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                HStack(spacing: 11) {
                    TelegramSquircleIcon(symbol: "waveform", colors: [Color(hex: "EC4899"), Color(hex: "F43F5E")], size: 26)
                    Picker(selection: $settings.hapticsStrength) {
                        ForEach(HapticsStrength.allCases) { hs in Text(hs.title).tag(hs) }
                    } label: {
                        Text(L10n.t("Тактильный отклик", "Haptics"))
                            .font(ThemePalette.uiFont(14.5))
                            .foregroundStyle(primary)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                iconToggleRow("arrow.left.and.right", [Color(hex: "F97316"), Color(hex: "FB923C")],
                              L10n.t("Свайп панели меняет вкладки", "Swipe bar switches tabs"), isOn: $settings.swipeBarSwitchesTabs)
                iconToggleRow("chevron.left.to.line", [Color(hex: "4F46E5"), Color(hex: "818CF8")],
                              L10n.t("Свайп от края Назад/Вперёд", "Edge swipe navigation"), isOn: $settings.edgeSwipeNavigation)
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

// MARK: - Live Interactive Mini-Browser Preview Card

private struct LiveBrowserPreviewCard: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    let accent: Color

    private var isLight: Bool { settings.themeMode == .light }
    private var isCompactBar: Bool { settings.bottomBarSize == .compact }
    private var cardBg: Color {
        switch settings.themeMode {
        case .light: return Color(hex: "F5F5F7")
        case .dark: return Color(hex: "141720")
        case .oled: return Color.black
        }
    }
    private var fg: Color { isLight ? Color(hex: "1C1C1E") : .white }
    private var harmony: Double {
        settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0
    }
    private let demoIcons: [(String, Color, String)] = [
        ("safari.fill", Color(hex: "007AFF"), "Apple"),
        ("play.rectangle.fill", Color(hex: "FF3B30"), "YouTube"),
        ("book.fill", Color(hex: "5856D6"), "Wiki"),
        ("magnifyingglass", Color(hex: "34C759"), "Search")
    ]

    var body: some View {
        let cols = settings.favoriteColumns
        let tileSize: CGFloat = cols == 3 ? 28 : 24
        let iconCorner = settings.favoriteIconShape.cornerRadius(for: tileSize)
        let showBarHeight: CGFloat = isCompactBar ? 22 : 28

        ZStack {
            cardBg
            previewWallpaperLayer

            VStack(spacing: 0) {
                // Mini header bar
                HStack(alignment: .center) {
                    Text(settings.effectiveDisguiseLabel)
                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                        .foregroundStyle(fg)
                    Spacer()
                    Circle()
                        .fill(isLight ? Color.white.opacity(0.75) : Color.white.opacity(0.16))
                        .frame(width: 18, height: 18)
                        .overlay(
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(fg.opacity(0.85))
                        )
                }
                .padding(.horizontal, 14)
                .padding(.top, 11)

                Spacer(minLength: 4)

                // Mini live favorites grid
                HStack(spacing: cols == 3 ? 16 : 12) {
                    ForEach(0..<min(cols, demoIcons.count), id: \.self) { idx in
                        let item = demoIcons[idx]
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: iconCorner, style: .continuous)
                                .fill(item.1.opacity(isLight ? 0.90 : 0.85))
                                .frame(width: tileSize, height: tileSize)
                                .overlay(
                                    Image(systemName: item.0)
                                        .font(.system(size: tileSize * 0.44, weight: .semibold))
                                        .foregroundStyle(.white)
                                )
                            if settings.showFavoriteLabels {
                                Text(item.2)
                                    .font(.system(size: 8, weight: .medium))
                                    .foregroundStyle(fg.opacity(0.76))
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Spacer(minLength: 6)

                // Mini bottom floating address capsule reflecting style & accent
                HStack(spacing: 6) {
                    if !isCompactBar {
                        Circle()
                            .fill(isLight ? Color.white.opacity(0.78) : Color.white.opacity(0.14))
                            .frame(width: showBarHeight, height: showBarHeight)
                            .overlay(
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(fg.opacity(0.45))
                            )
                    }

                    HStack(spacing: 5) {
                        Circle()
                            .fill(ThemePalette.online)
                            .frame(width: 6, height: 6)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(fg.opacity(0.30))
                            .frame(width: 58, height: 4.5)
                        Spacer()
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: showBarHeight)
                    .background(
                        Capsule()
                            .fill(isLight ? Color.white.opacity(0.84) : Color.white.opacity(0.14))
                            .overlay(
                                Capsule()
                                    .strokeBorder(accent.opacity(0.55), lineWidth: 0.9)
                            )
                    )

                    if !isCompactBar {
                        Circle()
                            .fill(isLight ? Color.white.opacity(0.78) : Color.white.opacity(0.14))
                            .frame(width: showBarHeight, height: showBarHeight)
                            .overlay(
                                Image(systemName: "square.on.square")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(fg.opacity(0.75))
                            )
                    }
                }
                .padding(.horizontal, isCompactBar ? 28 : 14)
                .padding(.bottom, 10)
            }
        }
        .frame(height: 138)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.12), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(isLight ? 0.08 : 0.34), radius: 10, y: 4)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.themeMode)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.accentPalette)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.wallpaper)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.bottomBarSize)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.favoriteColumns)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.favoriteIconShape)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.showFavoriteLabels)
    }

    @ViewBuilder
    private var previewWallpaperLayer: some View {
        let wp = settings.wallpaper
        if wp == .pureBlack {
            Color.black.opacity(0.95)
        } else if wp == .customPhoto, let custom = WallpaperImageCache.shared.cachedImage {
            Image(uiImage: custom)
                .resizable()
                .scaledToFill()
                .opacity(isLight ? 0.36 : 0.62)
                .overlay {
                    if harmony > 0.01 {
                        accent.opacity(harmony * 0.45).blendMode(.color)
                    }
                }
        } else if wp != .customPhoto {
            Image(wp.rawValue)
                .resizable()
                .scaledToFill()
                .opacity(isLight ? 0.34 : 0.66)
                .overlay {
                    if harmony > 0.01 {
                        accent.opacity(harmony * 0.48).blendMode(.color)
                    }
                }
        }
    }
}

