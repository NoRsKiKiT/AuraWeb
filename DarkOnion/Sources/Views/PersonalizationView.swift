import SwiftUI
import PhotosUI

struct PersonalizationView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: BrowserStore
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var primary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    private var orderedPalettes: [AppAccentPalette] {
        [.iosBlue, .crimson, .rose, .orange, .amber, .emerald, .cyan, .iceBlue, .amethyst, .titanium]
    }

    var body: some View {
        List {
            // 1. Real Live Start Page Preview (scrolls naturally, exact 12pt spacing below title, zero giant gap)
            Section {
                LiveBrowserPreviewCard(settings: settings, store: store, accent: accent)
                    .frame(maxWidth: .infinity)
                    .frame(height: 238)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
            }

            // 2. macOS System Settings Appearance (visual mini-window cards + compact accent dots)
            Section {
                HStack(spacing: 10) {
                    ForEach(AppThemeMode.allCases) { mode in
                        macOSThemeCard(mode)
                    }
                }
                .padding(.vertical, 6)
                .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                .listRowBackground(rowBg)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L10n.t("Цвет акцента", "Accent Color"))
                            .font(ThemePalette.uiFont(15.5, weight: .regular))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(settings.autoAccentFromWallpaper ? L10n.t("Авто", "Auto") : settings.accentPalette.title)
                            .font(ThemePalette.uiFont(13.5))
                            .foregroundStyle(secondary)
                            .lineLimit(1)
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 8) {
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
                                        .frame(width: active ? 22 : 26, height: active ? 22 : 26)
                                    if active {
                                        Circle()
                                            .strokeBorder(pal.color, lineWidth: 2.0)
                                            .frame(width: 31, height: 31)
                                    }
                                }
                                .frame(height: 32)
                                .frame(maxWidth: .infinity)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ОФОРМЛЕНИЕ", "APPEARANCE"))
            }

            // 3. Essentials only: Panel & Gestures (no duplicate Size picker!)
            Section {
                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "dock.rectangle", colors: [Color(hex: "007AFF")], size: 28)
                    Picker(selection: Binding(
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
                    } label: {
                        Text(L10n.t("Стиль панели", "Bar Style"))
                            .font(ThemePalette.uiFont(15.5, weight: .regular))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.84)
                            .layoutPriority(1)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                toggleRow("arrow.up.and.down", Color(hex: "32ADE6"),
                          L10n.t("Сворачивать при скролле", "Collapse on Scroll"),
                          isOn: $settings.autoHideBarOnScroll)

                toggleRow("arrow.left.and.right", Color(hex: "FF9500"),
                          L10n.t("Свайп между вкладками", "Swipe Switches Tabs"),
                          isOn: $settings.swipeBarSwitchesTabs)

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "waveform", colors: [Color(hex: "FF2D55")], size: 28)
                    Picker(selection: $settings.hapticsStrength) {
                        ForEach(HapticsStrength.allCases) { hs in
                            Text(hs.title).tag(hs)
                        }
                    } label: {
                        Text(L10n.t("Тактильный отклик", "Haptics"))
                            .font(ThemePalette.uiFont(15.5, weight: .regular))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.84)
                            .layoutPriority(1)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ПАНЕЛЬ И ЖЕСТЫ", "BAR & GESTURES"))
            }

            // 4. Clean macOS subscreens (single place each, zero duplication)
            Section {
                NavigationLink {
                    WallpaperPickerSubView(settings: settings)
                } label: {
                    navRow("photo.fill", Color(hex: "007AFF"),
                           L10n.t("Обои", "Wallpaper"),
                           settings.wallpaper.title)
                }
                .listRowBackground(rowBg)

                NavigationLink {
                    AppIconSubView(settings: settings)
                } label: {
                    navRow("app.fill", Color(hex: "AF52DE"),
                           L10n.t("Иконка приложения", "App Icon"),
                           settings.selectedAppIcon.title)
                }
                .listRowBackground(rowBg)

                NavigationLink {
                    StartPageGridSubView(settings: settings)
                } label: {
                    navRow("square.grid.2x2.fill", Color(hex: "34C759"),
                           L10n.t("Сетка и текст", "Grid & Text"),
                           L10n.t("\(settings.favoriteColumns) кол.", "\(settings.favoriteColumns) col"))
                }
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("СТАРТОВАЯ И ИКОНКА", "START PAGE & ICON"))
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(14)
        .contentMargins(.top, 10, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .tint(accent)
        .navigationTitle(L10n.t("Персонализация", "Personalization"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func macOSThemeCard(_ mode: AppThemeMode) -> some View {
        let active = settings.themeMode == mode
        let topColor: Color = {
            switch mode {
            case .system: return Color(hex: "E5E5EA")
            case .light: return Color(hex: "F5F5F7")
            case .dark: return Color(hex: "2C2C32")
            case .oled: return Color.black
            }
        }()
        let bottomColor: Color = {
            switch mode {
            case .system: return Color(hex: "1C1C22")
            case .light: return Color.white
            case .dark: return Color(hex: "1A1A20")
            case .oled: return Color.black
            }
        }()

        return Button {
            Haptics.selection()
            withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                settings.themeMode = mode
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    if mode == .system {
                        HStack(spacing: 0) {
                            topColor
                            bottomColor
                        }
                    } else {
                        bottomColor
                    }
                    // Tiny macOS window bar dots
                    VStack(spacing: 0) {
                        HStack(spacing: 2.5) {
                            Circle().fill(Color(hex: "FF5F57")).frame(width: 4.5, height: 4.5)
                            Circle().fill(Color(hex: "FEBC2E")).frame(width: 4.5, height: 4.5)
                            Circle().fill(Color(hex: "28C840")).frame(width: 4.5, height: 4.5)
                            Spacer()
                        }
                        .padding(.horizontal, 6)
                        .padding(.top, 5)
                        Spacer()
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(accent.opacity(0.85))
                            .frame(height: 5)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 7)
                    }
                }
                .frame(height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(active ? accent : (isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.16)), lineWidth: active ? 2.2 : 0.7)
                )

                Text(mode.title)
                    .font(ThemePalette.uiFont(11.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? accent : primary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggleRow(_ symbol: String, _ color: Color, _ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 29)
            Toggle(isOn: isOn) {
                Text(title)
                    .font(ThemePalette.uiFont(16, weight: .regular))
                    .foregroundStyle(primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)
            }
            .tint(accent)
        }
        .listRowBackground(rowBg)
    }

    private func navRow(_ symbol: String, _ color: Color, _ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 29)
            Text(title)
                .font(ThemePalette.uiFont(16, weight: .regular))
                .foregroundStyle(primary)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .layoutPriority(1)
            Spacer(minLength: 6)
            Text(value)
                .font(ThemePalette.uiFont(14))
                .foregroundStyle(secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.80)
        }
    }
}

// MARK: - Subscreen 1: Обои стартовой страницы (single source of truth)

private struct WallpaperPickerSubView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @ObservedObject private var wpCache = WallpaperImageCache.shared

    @State private var wpCategory: WallpaperCategory = .all
    @State private var selectedPhotoItem: PhotosPickerItem?

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var hairline: Color { isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.10) }
    private var primary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    private var filteredWallpapers: [WallpaperOption] {
        WallpaperOption.allCases.filter { wp in
            guard wp != .customPhoto else { return false }
            return wpCategory == .all || wp.category == wpCategory
        }
    }

    var body: some View {
        let harmony = settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0

        List {
            Section {
                HStack(spacing: 7) {
                    ForEach(WallpaperCategory.allCases) { cat in
                        let active = wpCategory == cat
                        Button {
                            Haptics.selection()
                            withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                wpCategory = cat
                            }
                        } label: {
                            Text(cat.title)
                                .font(ThemePalette.uiFont(12.5, weight: active ? .semibold : .medium))
                                .foregroundStyle(active ? .white : primary)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(active ? accent : Color.clear))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(active ? accent : hairline, lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                .listRowBackground(rowBg)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(filteredWallpapers) { wp in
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
                            ZStack(alignment: .bottom) {
                                Group {
                                    if wp == .pureBlack {
                                        Color.black
                                    } else if let thumb = wpCache.assetImage(named: wp.rawValue, blurRadius: 0, maxDimension: 360) {
                                        Image(uiImage: thumb).resizable().scaledToFill()
                                    } else {
                                        Color(hex: "1C1C22")
                                    }
                                }
                                .frame(height: 130)
                                .clipped()
                                .overlay {
                                    if harmony > 0.01 && wp != .pureBlack {
                                        accent.opacity(harmony * 0.56).blendMode(.color)
                                    }
                                }

                                LinearGradient(
                                    colors: [.clear, Color.black.opacity(0.66)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )
                                .frame(height: 40)

                                HStack(spacing: 4) {
                                    Text(wp.title)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                    if active {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 13.5))
                                            .foregroundStyle(accent)
                                            .background(Circle().fill(.white).padding(1))
                                    }
                                }
                                .padding(.horizontal, 7)
                                .padding(.bottom, 6)
                            }
                            .frame(height: 130)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.2 : 0.6)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                .listRowBackground(rowBg)
            }

            Section {
                PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "photo.badge.plus.fill", colors: [Color(hex: "007AFF")], size: 29)
                        Text(L10n.t("Выбрать фото из галереи", "Photo from Library"))
                            .font(ThemePalette.uiFont(16))
                            .foregroundStyle(primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(secondary.opacity(0.5))
                    }
                }
                .listRowBackground(rowBg)

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "wand.and.stars", colors: [Color(hex: "FF2D55")], size: 29)
                    Toggle(L10n.t("Тонировать обои", "Harmonize wallpaper"), isOn: $settings.harmonizeWallpaperTint)
                        .font(ThemePalette.uiFont(16))
                        .tint(accent)
                }
                .listRowBackground(rowBg)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Обои стартовой страницы", "Wallpaper"))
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
}

// MARK: - Subscreen 2: Иконка приложения

private struct AppIconSubView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var hairline: Color { isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.10) }
    private var primary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    var body: some View {
        List {
            Section {
                HStack(spacing: 13) {
                    Image(settings.selectedAppIcon.previewAsset)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: 54, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(hairline, lineWidth: 0.7)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settings.selectedAppIcon.title)
                            .font(ThemePalette.uiFont(16, weight: .semibold))
                            .foregroundStyle(primary)
                        Text(settings.selectedAppIcon.isDisguise
                             ? L10n.t("Режим маскировки", "Disguise mode")
                             : L10n.t("Активная иконка", "Active app icon"))
                            .font(ThemePalette.uiFont(13))
                            .foregroundStyle(secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 3)
                .listRowBackground(rowBg)
            }

            Section(L10n.t("СТИЛЬ ИКОНКИ", "ICON STYLE")) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
                    ForEach(AlternateIconChoice.allCases) { choice in
                        let active = settings.selectedAppIcon == choice
                        Button {
                            Haptics.selection()
                            settings.applyAlternateIcon(choice)
                        } label: {
                            VStack(spacing: 6) {
                                Image(choice.previewAsset)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFill()
                                    .frame(width: 54, height: 54)
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.4 : 0.6)
                                    )
                                Text(choice.title)
                                    .font(ThemePalette.uiFont(12, weight: active ? .semibold : .regular))
                                    .foregroundStyle(active ? accent : primary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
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
                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "paintbrush.pointed.fill", colors: [Color(hex: "FF2D55")], size: 29)
                    Toggle(L10n.t("Красить иконки меню", "Tint menu icons"), isOn: $settings.tintedSettingsIcons)
                        .font(ThemePalette.uiFont(16))
                        .tint(accent)
                }
                .listRowBackground(rowBg)

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "character.cursor.ibeam", colors: [Color(hex: "5856D6")], size: 29)
                    Text(L10n.t("Название", "Label"))
                        .font(ThemePalette.uiFont(16))
                        .foregroundStyle(primary)
                    Spacer()
                    TextField("Aura Web", text: $settings.disguiseLabel)
                        .font(ThemePalette.uiFont(15.5))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(secondary)
                }
                .listRowBackground(rowBg)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Иконка приложения", "App Icon"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Subscreen 3: Стартовая страница и сетка

private struct StartPageGridSubView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var primary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    var body: some View {
        List {
            Section(L10n.t("СЕТКА ИЗБРАННОГО", "FAVORITES GRID")) {
                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "square.grid.3x2.fill", colors: [Color(hex: "007AFF")], size: 29)
                    Text(L10n.t("Колонок", "Columns"))
                        .font(ThemePalette.uiFont(16))
                        .foregroundStyle(primary)
                    Spacer()
                    Picker("", selection: $settings.favoriteColumns) {
                        Text("3").tag(3)
                        Text("4").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 112)
                }
                .listRowBackground(rowBg)

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "app.fill", colors: [Color(hex: "AF52DE")], size: 29)
                    Picker(selection: $settings.favoriteIconShape) {
                        ForEach(FavoriteIconShape.allCases) { sh in
                            Text(sh.title).tag(sh)
                        }
                    } label: {
                        Text(L10n.t("Форма иконок", "Icon Shape"))
                            .font(ThemePalette.uiFont(16))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "tag.fill", colors: [Color(hex: "32ADE6")], size: 29)
                    Toggle(L10n.t("Подписи под иконками", "Icon Labels"), isOn: $settings.showFavoriteLabels)
                        .font(ThemePalette.uiFont(16))
                        .tint(accent)
                }
                .listRowBackground(rowBg)

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "plus.square.fill", colors: [Color(hex: "34C759")], size: 29)
                    Toggle(L10n.t("Кнопка «+ Добавить»", "Show Add Tile"), isOn: $settings.showAddFavoriteTile)
                        .font(ThemePalette.uiFont(16))
                        .tint(accent)
                }
                .listRowBackground(rowBg)
            }

            Section(L10n.t("ТЕКСТ ИНТЕРФЕЙСА", "TYPOGRAPHY")) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.t("Размер текста", "Text Size"))
                            .font(ThemePalette.uiFont(16))
                            .foregroundStyle(primary)
                        Spacer()
                        Text("\(Int((settings.uiFontScale * 100).rounded()))%")
                            .font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .foregroundStyle(accent)
                    }
                    HStack(spacing: 10) {
                        Text("A")
                            .font(.system(size: 13, weight: .medium))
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

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "textformat", colors: [Color(hex: "5856D6")], size: 29)
                    Picker("", selection: $settings.uiFontWeightLevel) {
                        Text(L10n.t("Лёгкий", "Light")).tag(0)
                        Text(L10n.t("Обычный", "Regular")).tag(1)
                        Text(L10n.t("Жирный", "Bold")).tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(rowBg)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Стартовая страница", "Start Page"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Real Live Start Page Miniature Preview (actual wallpaper, favorites, grid, font & bar)

private struct LiveBrowserPreviewCard: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: BrowserStore
    @ObservedObject private var wpCache = WallpaperImageCache.shared
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    let accent: Color

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var isCompactBar: Bool { settings.bottomBarSize == .compact }
    private var cardBg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var fg: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var harmony: Double {
        settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0
    }

    private var previewFavorites: [FavoriteItem] {
        let maxCount = settings.showAddFavoriteTile ? (settings.favoriteColumns == 3 ? 5 : 7) : (settings.favoriteColumns == 3 ? 6 : 8)
        return Array(store.favorites.prefix(maxCount))
    }

    var body: some View {
        let cols = settings.favoriteColumns == 3 ? 3 : 4
        let iconScale = CGFloat(max(0.85, min(1.15, settings.favoriteIconScale)))
        let tileSize: CGFloat = (cols == 3 ? 30 : 25) * iconScale
        let barHeight: CGFloat = isCompactBar ? 20 : 25
        let addCorner = settings.favoriteIconShape.cornerRadius(for: tileSize)
        let titleWeight: Font.Weight = settings.uiFontWeightLevel == 0 ? .medium : (settings.uiFontWeightLevel == 2 ? .heavy : .bold)
        let labelWeight: Font.Weight = settings.uiFontWeightLevel == 0 ? .regular : (settings.uiFontWeightLevel == 2 ? .semibold : .medium)
        let labelSize: CGFloat = 7.4 * CGFloat(max(0.85, min(1.20, settings.uiFontScale)))

        HStack {
            Spacer(minLength: 0)
            // Sleek thin iPhone bezel with soft wallpaper-tinted glow
            VStack(spacing: 0) {
                // Mini Dynamic Island
                Capsule()
                    .fill(Color.black.opacity(isLight ? 0.88 : 0.96))
                    .frame(width: 44, height: 11)
                    .padding(.top, 7)

                // Real Header (centered or left-aligned)
                ZStack {
                    if settings.homeHeaderCentered {
                        Text(settings.effectiveDisguiseLabel)
                            .font(.system(size: 13 * CGFloat(max(0.9, min(1.15, settings.uiFontScale))), weight: titleWeight, design: .rounded))
                            .foregroundStyle(fg)
                            .lineLimit(1)
                    }
                    HStack {
                        if !settings.homeHeaderCentered {
                            Text(settings.effectiveDisguiseLabel)
                                .font(.system(size: 13 * CGFloat(max(0.9, min(1.15, settings.uiFontScale))), weight: titleWeight, design: .rounded))
                                .foregroundStyle(fg)
                                .lineLimit(1)
                        }
                        Spacer()
                        Circle()
                            .fill(isLight ? Color.white.opacity(0.76) : Color.white.opacity(0.16))
                            .frame(width: 18, height: 18)
                            .overlay(
                                Image(systemName: "gearshape")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(fg.opacity(0.88))
                            )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)

                // Real Favorites Grid from BrowserStore (exact columns, shape, labels, + Add tile)
                let items = previewFavorites
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: cols == 3 ? 10 : 7), count: cols),
                    spacing: settings.showFavoriteLabels ? 9 : 7
                ) {
                    ForEach(items) { fav in
                        VStack(spacing: 2.5) {
                            FavoriteBrandIcon(item: fav, size: tileSize, iconShape: settings.favoriteIconShape)
                            if settings.showFavoriteLabels {
                                Text(fav.title)
                                    .font(.system(size: labelSize, weight: labelWeight))
                                    .foregroundStyle(fg.opacity(0.90))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.75)
                            }
                        }
                    }
                    if settings.showAddFavoriteTile {
                        VStack(spacing: 2.5) {
                            ZStack {
                                RoundedRectangle(cornerRadius: addCorner, style: .continuous)
                                    .fill(isLight ? Color(hex: "E8E8ED").opacity(0.92) : (settings.themeMode == .dark ? Color(hex: "1E1E24").opacity(0.92) : Color(hex: "141418").opacity(0.92)))
                                RoundedRectangle(cornerRadius: addCorner, style: .continuous)
                                    .strokeBorder(isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.16), lineWidth: 0.6)
                                Image(systemName: "plus")
                                    .font(.system(size: tileSize * 0.36, weight: .medium))
                                    .foregroundStyle(fg.opacity(0.68))
                            }
                            .frame(width: tileSize, height: tileSize)
                            if settings.showFavoriteLabels {
                                Text(L10n.t("Добавить", "Add"))
                                    .font(.system(size: labelSize, weight: labelWeight))
                                    .foregroundStyle(fg.opacity(0.78))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)

                Spacer(minLength: 4)

                // Real Bottom Bar Miniature (Liquid Glass 3-piece vs Compact)
                HStack(spacing: 5) {
                    if !isCompactBar {
                        Circle()
                            .fill(isLight ? Color.white.opacity(0.78) : Color.white.opacity(0.16))
                            .frame(width: barHeight, height: barHeight)
                            .overlay(
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(fg.opacity(0.45))
                            )
                    }

                    HStack(spacing: 4) {
                        Circle()
                            .fill(ThemePalette.online)
                            .frame(width: 5.5, height: 5.5)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(fg.opacity(0.28))
                            .frame(maxWidth: 68)
                            .frame(height: 4)
                        Spacer(minLength: 0)
                        Image(systemName: "mic")
                            .font(.system(size: 7.5, weight: .semibold))
                            .foregroundStyle(fg.opacity(0.72))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: barHeight)
                    .background(
                        Capsule()
                            .fill(isLight ? Color.white.opacity(0.84) : Color.white.opacity(0.16))
                            .overlay(
                                Capsule()
                                    .strokeBorder(accent.opacity(0.58), lineWidth: 0.85)
                            )
                    )

                    if !isCompactBar {
                        Circle()
                            .fill(isLight ? Color.white.opacity(0.78) : Color.white.opacity(0.16))
                            .frame(width: barHeight, height: barHeight)
                            .overlay(
                                Image(systemName: "square.on.square")
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(fg.opacity(0.78))
                            )
                    }
                }
                .padding(.horizontal, isCompactBar ? 26 : 11)
                .padding(.bottom, 9)
            }
            .frame(width: 248, height: 226)
            .background {
                GeometryReader { g in
                    ZStack {
                        cardBg
                        previewWallpaperLayer(width: g.size.width, height: g.size.height)
                    }
                    .frame(width: g.size.width, height: g.size.height)
                    .clipped()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                accent.opacity(isLight ? 0.42 : 0.62),
                                (isLight ? Color.black : Color.white).opacity(isLight ? 0.14 : 0.22),
                                accent.opacity(isLight ? 0.24 : 0.36)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2.0
                    )
            )
            .shadow(color: accent.opacity(isLight ? 0.16 : 0.28), radius: 14, y: 6)
            Spacer(minLength: 0)
        }
        .frame(height: 238)
        .environment(\.colorScheme, isLight ? .light : .dark)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.themeMode)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.accentPalette)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.wallpaper)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.customWallpaperPath)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.harmonizeWallpaperTint)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.bottomBarSize)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.favoriteColumns)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.favoriteIconShape)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.showFavoriteLabels)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.showAddFavoriteTile)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.uiFontWeightLevel)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: settings.uiFontScale)
    }

    @ViewBuilder
    private func previewWallpaperLayer(width: CGFloat, height: CGFloat) -> some View {
        let wp = settings.wallpaper
        if wp == .pureBlack {
            Color.black
        } else if wp == .customPhoto,
                  !settings.customWallpaperPath.isEmpty,
                  let custom = wpCache.image(forPath: settings.customWallpaperPath, blurRadius: 0, maxDimension: 500) {
            Image(uiImage: custom)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .opacity(settings.wallpaperOpacity)
                .clipped()
                .overlay {
                    if harmony > 0.01 {
                        accent.opacity(harmony * (isLight ? 0.40 : 0.62)).blendMode(.color)
                    }
                }
                .overlay(Color(isLight ? .white : .black).opacity(isLight ? 0.24 : 0.38))
        } else if wp != .customPhoto,
                  let preset = wpCache.assetImage(named: wp.rawValue, blurRadius: 0, maxDimension: 500) {
            Image(uiImage: preset)
                .resizable()
                .scaledToFill()
                .frame(width: width, height: height)
                .opacity(settings.wallpaperOpacity)
                .clipped()
                .overlay {
                    if harmony > 0.01 {
                        accent.opacity(harmony * (isLight ? 0.38 : 0.66)).blendMode(.color)
                    }
                }
                .overlay(
                    LinearGradient(
                        colors: isLight
                            ? [Color.white.opacity(0.42), Color.white.opacity(0.24), Color.white.opacity(0.48)]
                            : [Color.black.opacity(0.28), Color.black.opacity(0.12), Color.black.opacity(0.42)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        }
    }
}
