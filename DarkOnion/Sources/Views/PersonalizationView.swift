import SwiftUI
import PhotosUI

struct PersonalizationView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    @State private var selectedTab: Tab = .appearance
    @State private var wpCategory: WallpaperCategory = .all
    @State private var selectedPhotoItem: PhotosPickerItem?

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
            // Compact pinned segmented switcher (no preview card!)
            Picker("", selection: $selectedTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(bg)

            // Compact native inset-grouped lists matching Settings density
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

    // MARK: - 1. Оформление (Compact)

    private var appearanceList: some View {
        List {
            Section {
                HStack(spacing: 10) {
                    ForEach(AppThemeMode.allCases) { mode in
                        let active = settings.themeMode == mode
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                settings.themeMode = mode
                            }
                        } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(themeCanvas(mode))
                                    .frame(height: 44)
                                    .overlay(
                                        HStack(spacing: 4) {
                                            Circle().fill(accent).frame(width: 8, height: 8)
                                            Capsule()
                                                .fill(mode == .light ? Color.black.opacity(0.18) : Color.white.opacity(0.24))
                                                .frame(width: 26, height: 6)
                                        }
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(active ? accent : hairline, lineWidth: active ? 2 : 0.7)
                                    )
                                Text(mode.title)
                                    .font(ThemePalette.uiFont(12, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? accent : primary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ТЕМА", "THEME"))
            }

            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 12) {
                    ForEach(orderedPalettes) { pal in
                        let active = settings.accentPalette == pal && !settings.autoAccentFromWallpaper
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                settings.selectAccentPalette(pal)
                                wpTheme.refresh(
                                    for: settings.wallpaper,
                                    customPath: settings.customWallpaperPath,
                                    fallbackAccent: pal,
                                    useWallpaperHue: false
                                )
                            }
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    Circle()
                                        .fill(pal.color)
                                        .frame(width: 30, height: 30)
                                    if active {
                                        Circle()
                                            .strokeBorder(primary, lineWidth: 2)
                                            .frame(width: 38, height: 38)
                                    }
                                }
                                .frame(height: 40)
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
                .padding(.vertical, 4)
                .listRowBackground(rowBg)
            } header: {
                HStack {
                    Text(L10n.t("АКЦЕНТ", "ACCENT"))
                    Spacer()
                    Text(settings.autoAccentFromWallpaper ? L10n.t("Авто (обои)", "Auto") : settings.accentPalette.title)
                        .foregroundStyle(accent)
                }
            }

            Section {
                Toggle(L10n.t("Брать цвет из обоев", "Sample from wallpaper"), isOn: $settings.autoAccentFromWallpaper)
                    .font(ThemePalette.uiFont(15))
                    .tint(accent)
                    .onChange(of: settings.autoAccentFromWallpaper) { _, auto in
                        wpTheme.refresh(for: settings.wallpaper, customPath: settings.customWallpaperPath, fallbackAccent: settings.accentPalette, useWallpaperHue: auto)
                    }
                    .listRowBackground(rowBg)

                Toggle(L10n.t("Тонировать обои под цвет", "Harmonize wallpaper"), isOn: $settings.harmonizeWallpaperTint)
                    .font(ThemePalette.uiFont(15))
                    .tint(accent)
                    .listRowBackground(rowBg)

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

            Section {
                Picker(L10n.t("Жирность шрифта", "Font weight"), selection: $settings.uiFontWeightLevel) {
                    Text(L10n.t("Лёгкий", "Light")).tag(0)
                    Text(L10n.t("Обычный", "Regular")).tag(1)
                    Text(L10n.t("Жирный", "Bold")).tag(2)
                }
                .pickerStyle(.segmented)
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

                Toggle(L10n.t("Высокий контраст текста", "High contrast"), isOn: $settings.highContrastText)
                    .font(ThemePalette.uiFont(15))
                    .tint(accent)
                    .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ШРИФТ И СТЕКЛО", "TYPOGRAPHY & GLASS"))
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
    }

    // MARK: - 2. Обои (Compact 3-Column Gallery)

    private var wallpaperList: some View {
        let harmony = settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint ? settings.wallpaperTintStrength : 0

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(WallpaperCategory.allCases) { cat in
                            let active = wpCategory == cat
                            Button {
                                Haptics.selection()
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    wpCategory = cat
                                }
                            } label: {
                                Text(cat.title)
                                    .font(ThemePalette.uiFont(12.5, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? .white : primary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 6.5)
                                    .background(Capsule().fill(active ? accent : rowBg))
                                    .overlay(Capsule().strokeBorder(active ? accent : hairline, lineWidth: 0.6))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 3), spacing: 9) {
                    ForEach(filteredWallpapers) { wp in
                        let active = settings.wallpaper == wp
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.22)) {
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

                // Compact controls card
                VStack(spacing: 0) {
                    PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                        HStack(spacing: 12) {
                            Image(systemName: "photo.badge.plus.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(accent)
                            Text(L10n.t("Выбрать фото из галереи", "Photo from Library"))
                                .font(ThemePalette.uiFont(15, weight: .medium))
                                .foregroundStyle(primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(secondary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    }
                    Divider().overlay(hairline).padding(.leading, 42)
                    compactSlider(
                        title: L10n.t("Яркость обоев", "Brightness"),
                        value: $settings.wallpaperOpacity,
                        range: 0.25...1.0,
                        step: 0.05,
                        text: "\(Int((settings.wallpaperOpacity * 100).rounded()))%"
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    Divider().overlay(hairline).padding(.leading, 14)
                    compactSlider(
                        title: L10n.t("Размытие", "Blur"),
                        value: $settings.wallpaperBlur,
                        range: 0...24,
                        step: 1,
                        text: "\(Int(settings.wallpaperBlur.rounded()))"
                    )
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(rowBg))
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 28)
        }
    }

    // MARK: - 3. Иконки (Compact)

    private var iconsList: some View {
        List {
            Section {
                HStack(spacing: 14) {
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
                            .font(ThemePalette.uiFont(16, weight: .bold))
                            .foregroundStyle(primary)
                        Text(settings.selectedAppIcon.isDisguise
                             ? L10n.t("Режим маскировки", "Disguise mode")
                             : L10n.t("Текущая иконка приложения", "Active app icon"))
                            .font(ThemePalette.uiFont(12.5))
                            .foregroundStyle(secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 2)
                .listRowBackground(rowBg)
            }

            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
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
                                    .frame(width: 52, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.2 : 0.6)
                                    )
                                Text(choice.title)
                                    .font(.system(size: 11.5, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? accent : primary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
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
            } header: {
                Text(L10n.t("ВЫБОР ИКОНКИ", "ICON STYLE"))
            }

            Section {
                Toggle(L10n.t("Окрашивать иконки меню", "Tint menu icons"), isOn: $settings.tintedSettingsIcons)
                    .font(ThemePalette.uiFont(15))
                    .tint(accent)
                    .listRowBackground(rowBg)

                HStack {
                    Text(L10n.t("Название", "Label"))
                        .font(ThemePalette.uiFont(15))
                        .foregroundStyle(primary)
                    Spacer()
                    TextField("Aura Web", text: $settings.disguiseLabel)
                        .font(ThemePalette.uiFont(15))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(secondary)
                }
                .listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ПАРАМЕТРЫ", "OPTIONS"))
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
    }

    // MARK: - 4. Сетка (Compact)

    private var layoutList: some View {
        List {
            Section {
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

                Toggle(L10n.t("Подписи под иконками", "Icon labels"), isOn: $settings.showFavoriteLabels)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
                Toggle(L10n.t("Заголовок по центру", "Centered header"), isOn: $settings.homeHeaderCentered)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
                Toggle(L10n.t("Кнопка «+ Добавить»", "Show Add tile"), isOn: $settings.showAddFavoriteTile)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ГЛАВНАЯ СТРАНИЦА", "START PAGE"))
            }

            Section {
                Picker(L10n.t("Размер панели", "Bottom bar size"), selection: $settings.bottomBarSize) {
                    ForEach(BottomBarSize.allCases) { sz in
                        Text(sz.title).tag(sz)
                    }
                }
                .pickerStyle(.menu)
                .tint(secondary)
                .listRowBackground(rowBg)

                compactSlider(
                    title: L10n.t("Затемнение OLED", "OLED dimmer"),
                    value: $settings.comicBrightnessDimmer,
                    range: 0...0.75,
                    step: 0.05,
                    text: "\(Int((settings.comicBrightnessDimmer * 100).rounded()))%"
                )
                .listRowBackground(rowBg)

                Toggle(L10n.t("Листать нажатием по краю фото", "Tap image edge to turn page"), isOn: $settings.comicTapTurnPages)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ПАНЕЛЬ И ЧТЕНИЕ", "BAR & READING"))
            }

            Section {
                Picker(L10n.t("Тактильный отклик", "Haptics"), selection: $settings.hapticsStrength) {
                    ForEach(HapticsStrength.allCases) { hs in
                        Text(hs.title).tag(hs)
                    }
                }
                .pickerStyle(.menu)
                .tint(secondary)
                .listRowBackground(rowBg)

                Toggle(L10n.t("Звуки интерфейса", "UI sounds"), isOn: $settings.uiSoundEnabled)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
                Toggle(L10n.t("Уменьшить движение", "Reduce motion"), isOn: $settings.reducedMotionOverride)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
                Toggle(L10n.t("Свайп панели меняет вкладки", "Swipe bar switches tabs"), isOn: $settings.swipeBarSwitchesTabs)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
                Toggle(L10n.t("Свайп от края Назад / Вперёд", "Edge swipe navigation"), isOn: $settings.edgeSwipeNavigation)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
                Toggle(L10n.t("Встряхнуть — скрыть всё", "Shake to hide"), isOn: $settings.panicShakeEnabled)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
                Toggle(L10n.t("Двойной тап — действие", "Double tap action"), isOn: $settings.doubleTapPanicAction)
                    .font(ThemePalette.uiFont(15)).tint(accent).listRowBackground(rowBg)
            } header: {
                Text(L10n.t("ОТКЛИК И ЖЕСТЫ", "HAPTICS & GESTURES"))
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(.compact)
        .scrollContentBackground(.hidden)
    }

    // MARK: - Helpers

    private func themeCanvas(_ mode: AppThemeMode) -> Color {
        switch mode {
        case .light: return Color(hex: "F2F2F7")
        case .dark: return Color(hex: "1C1C22")
        case .oled: return Color.black
        }
    }

    private func compactSlider(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(ThemePalette.uiFont(14.5))
                    .foregroundStyle(primary)
                Spacer()
                Text(text)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(accent)
            }
            Slider(value: value, in: range, step: step)
                .tint(accent)
        }
    }
}
