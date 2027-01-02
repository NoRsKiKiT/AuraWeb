import SwiftUI
import PhotosUI

struct PersonalizationView: View {
    @ObservedObject var settings: AppSettings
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
            // 1. Live Preview (scrolls naturally inside List, never sticky)
            Section {
                LiveBrowserPreviewCard(settings: settings, accent: accent)
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
            }

            // 2. Appearance (System / Light / Dark / OLED + macOS circular accent swatches)
            Section {
                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "circle.lefthalf.filled", colors: [Color(hex: "5856D6")], size: 29)
                    Picker(selection: Binding(
                        get: { settings.themeMode },
                        set: { mode in
                            Haptics.selection()
                            withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                settings.themeMode = mode
                            }
                        }
                    )) {
                        ForEach(AppThemeMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    } label: {
                        Text(L10n.t("Тема", "Appearance"))
                            .font(ThemePalette.uiFont(16, weight: .regular))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(L10n.t("Цвет акцента", "Accent Color"))
                            .font(ThemePalette.uiFont(16, weight: .regular))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(settings.autoAccentFromWallpaper ? L10n.t("Авто", "Auto") : settings.accentPalette.title)
                            .font(ThemePalette.uiFont(14))
                            .foregroundStyle(secondary)
                            .lineLimit(1)
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 10) {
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
                                        .frame(width: active ? 24 : 28, height: active ? 24 : 28)
                                    if active {
                                        Circle()
                                            .strokeBorder(pal.color, lineWidth: 2.2)
                                            .frame(width: 34, height: 34)
                                    }
                                }
                                .frame(height: 36)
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

            // 3. Bottom Bar & Tabs (clean single-line native pickers — zero word wrapping on 390pt)
            Section {
                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "dock.rectangle", colors: [Color(hex: "007AFF")], size: 29)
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
                            .font(ThemePalette.uiFont(16, weight: .regular))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .layoutPriority(1)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                toggleRow("arrow.up.and.down", Color(hex: "32ADE6"),
                          L10n.t("Сворачивать панель при скролле", "Collapse Bar on Scroll"),
                          isOn: $settings.autoHideBarOnScroll)

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "slider.horizontal.3", colors: [Color(hex: "5856D6")], size: 29)
                    Picker(selection: $settings.bottomBarSize) {
                        ForEach(BottomBarSize.allCases) { sz in
                            Text(sz.title).tag(sz)
                        }
                    } label: {
                        Text(L10n.t("Размер панели", "Bar Size"))
                            .font(ThemePalette.uiFont(16, weight: .regular))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .layoutPriority(1)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)

                toggleRow("arrow.left.and.right", Color(hex: "FF9500"),
                          L10n.t("Свайп панели меняет вкладки", "Swipe Bar Switches Tabs"),
                          isOn: $settings.swipeBarSwitchesTabs)

                toggleRow("chevron.left.to.line", Color(hex: "00C7BE"),
                          L10n.t("Свайп от края Назад/Вперёд", "Edge Swipe Navigation"),
                          isOn: $settings.edgeSwipeNavigation)

                HStack(spacing: 12) {
                    TelegramSquircleIcon(symbol: "waveform", colors: [Color(hex: "FF2D55")], size: 29)
                    Picker(selection: $settings.hapticsStrength) {
                        ForEach(HapticsStrength.allCases) { hs in
                            Text(hs.title).tag(hs)
                        }
                    } label: {
                        Text(L10n.t("Тактильный отклик", "Haptics"))
                            .font(ThemePalette.uiFont(16, weight: .regular))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                            .layoutPriority(1)
                    }
                    .pickerStyle(.menu)
                    .tint(secondary)
                }
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ПАНЕЛЬ И ВКЛАДКИ", "BAR & TABS"))
            }

            // 4. Native Settings Subscreens (no duplicated wallpaper picker on main screen!)
            Section {
                NavigationLink {
                    WallpaperPickerSubView(settings: settings)
                } label: {
                    navRow("photo.fill", Color(hex: "007AFF"),
                           L10n.t("Обои стартовой страницы", "Start Page Wallpaper"),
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
                           L10n.t("Стартовая страница и сетка", "Start Page & Grid"),
                           L10n.t("\(settings.favoriteColumns) кол.", "\(settings.favoriteColumns) col"))
                }
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("НАСТРОЙКА", "CUSTOMIZE"))
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
        .background(bg.ignoresSafeArea())
        .tint(accent)
        .navigationTitle(L10n.t("Персонализация", "Personalization"))
        .navigationBarTitleDisplayMode(.large)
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
                                    if wp == .pureBlack { Color.black }
                                    else { Image(wp.rawValue).resizable().scaledToFill() }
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

// MARK: - Live Interactive Mini-Browser Preview Card (scrolls naturally inside List)

private struct LiveBrowserPreviewCard: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    let accent: Color

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var isCompactBar: Bool { settings.bottomBarSize == .compact }
    private var cardBg: Color {
        switch settings.themeMode {
        case .system: return isLight ? Color(hex: "F5F5F7") : Color(hex: "141720")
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
                HStack(alignment: .center) {
                    Text(settings.effectiveDisguiseLabel)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(fg)
                    Spacer()
                    Circle()
                        .fill(isLight ? Color.white.opacity(0.78) : Color.white.opacity(0.16))
                        .frame(width: 20, height: 20)
                        .overlay(
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(fg.opacity(0.85))
                        )
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)

                Spacer(minLength: 4)

                HStack(spacing: cols == 3 ? 16 : 12) {
                    ForEach(0..<min(cols, demoIcons.count), id: \.self) { idx in
                        let item = demoIcons[idx]
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: iconCorner, style: .continuous)
                                .fill(item.1.opacity(isLight ? 0.90 : 0.86))
                                .frame(width: tileSize, height: tileSize)
                                .overlay(
                                    Image(systemName: item.0)
                                        .font(.system(size: tileSize * 0.44, weight: .semibold))
                                        .foregroundStyle(.white)
                                )
                            if settings.showFavoriteLabels {
                                Text(item.2)
                                    .font(.system(size: 8.5, weight: .medium))
                                    .foregroundStyle(fg.opacity(0.78))
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Spacer(minLength: 6)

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
                .padding(.bottom, 11)
            }
        }
        .frame(height: 144)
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
