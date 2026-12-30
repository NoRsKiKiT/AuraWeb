import SwiftUI

/// Bold full-bleed left-aligned editorial 3-screen setup flow.
/// Zero horizontal swipes, zero vertical scrolling, zero shake gestures.
struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var browser: BrowserStore
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    private let totalSteps = 3
    @State private var step: Int = 0
    @State private var forward: Bool = true

    private var isLight: Bool { settings.themeMode == .light }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var accent: Color { wpTheme.activeAccent }
    private var cardFill: Color {
        isLight ? Color.white.opacity(0.84) : Color(hex: "111319").opacity(0.78)
    }
    private var hairline: Color {
        isLight ? Color.black.opacity(0.09) : Color.white.opacity(0.11)
    }

    private var anim: Animation {
        settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.38, dampingFraction: 0.90)
    }

    private var adBlockBinding: Binding<Bool> {
        Binding(
            get: { settings.adBlockMode != .off },
            set: { on in
                Haptics.selection()
                settings.adBlockMode = on ? .premium : .off
            }
        )
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let compact = h < 720
            let contentW = w >= 680 ? 480 : w

            ZStack {
                // Full-bleed atmospheric wallpaper backdrop adapting live to chosen color (Blue default!)
                fullBleedBackdrop(w: w, h: h)

                VStack(alignment: .leading, spacing: 0) {
                    // Top minimal brand tag + Skip
                    HStack {
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(accent)
                                .frame(width: 10, height: 10)
                            Text("AURA WEB")
                                .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                                .foregroundStyle(primary.opacity(0.85))
                                .tracking(1.4)
                        }
                        Spacer()
                        if step < totalSteps - 1 {
                            Button {
                                Haptics.soft()
                                completeSetup()
                            } label: {
                                Text(L10n.t("Пропустить", "Skip"))
                                    .font(ThemePalette.uiFont(13, weight: .semibold))
                                    .foregroundStyle(secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, compact ? 14 : 20)

                    // Active screen content (left-aligned editorial poster — NO centered glowing circles!)
                    ZStack(alignment: .topLeading) {
                        switch step {
                        case 0:
                            welcomePoster(compact: compact)
                                .id("s0")
                                .transition(screenTransition)
                        case 1:
                            protectionAndTorDeck(compact: compact)
                                .id("s1")
                                .transition(screenTransition)
                        default:
                            styleDeck(compact: compact)
                                .id("s2")
                                .transition(screenTransition)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()

                    // Bottom docked controls: dots + full-width primary pill (pure tap buttons)
                    VStack(spacing: compact ? 12 : 16) {
                        HStack(spacing: 6) {
                            ForEach(0..<totalSteps, id: \.self) { idx in
                                Capsule()
                                    .fill(idx == step ? accent : primary.opacity(0.22))
                                    .frame(width: idx == step ? 28 : 8, height: 4)
                            }
                            Spacer()
                            Text("\(step + 1) / \(totalSteps)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(secondary)
                        }
                        .animation(anim, value: step)

                        HStack(spacing: 12) {
                            if step > 0 {
                                Button {
                                    Haptics.light()
                                    navigate(to: step - 1)
                                } label: {
                                    Text(L10n.t("Назад", "Back"))
                                        .font(ThemePalette.uiFont(15, weight: .semibold))
                                        .foregroundStyle(primary)
                                        .padding(.horizontal, 20)
                                        .frame(height: compact ? 48 : 54)
                                        .background(Capsule().fill(cardFill))
                                        .overlay(Capsule().strokeBorder(hairline, lineWidth: 0.7))
                                }
                                .buttonStyle(LiquidPressStyle())
                            }

                            Button {
                                if step < totalSteps - 1 {
                                    Haptics.medium()
                                    navigate(to: step + 1)
                                } else {
                                    completeSetup()
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Text(step == 0
                                         ? L10n.t("Начать настройку", "Set Up")
                                         : (step == 1
                                            ? L10n.t("Далее", "Next")
                                            : L10n.t("Открыть браузер", "Launch Aura Web")))
                                        .font(ThemePalette.uiFont(compact ? 15.5 : 16.5, weight: .bold))
                                        .lineLimit(1)
                                    Image(systemName: step < totalSteps - 1 ? "arrow.right" : "checkmark")
                                        .font(.system(size: 14, weight: .bold))
                                }
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: compact ? 48 : 54)
                                .background(Capsule().fill(accent))
                                .shadow(color: accent.opacity(0.32), radius: 12, y: 5)
                            }
                            .buttonStyle(LiquidPressStyle())
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, compact ? 14 : 24)
                }
                .frame(maxWidth: contentW, maxHeight: .infinity)
            }
            .frame(width: w, height: h)
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    // MARK: - Ambient Wallpaper Background

    private func fullBleedBackdrop(w: CGFloat, h: CGFloat) -> some View {
        ZStack {
            if isLight {
                Color(hex: "F4F6FA")
            } else {
                Color.black
            }
            Image(WallpaperOption.cobaltGlass.rawValue)
                .resizable()
                .scaledToFill()
                .frame(width: w, height: h)
                .clipped()
                .overlay(accent.opacity(isLight ? 0.25 : 0.42).blendMode(.color))
                .opacity(isLight ? 0.24 : 0.62)

            LinearGradient(
                colors: isLight
                    ? [Color(hex: "F4F6FA").opacity(0.50), Color(hex: "F4F6FA").opacity(0.92), Color(hex: "F4F6FA")]
                    : [Color.black.opacity(0.28), Color.black.opacity(0.84), Color.black],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    // MARK: - Screen 1: Bold Left-Aligned Welcome Poster

    private func welcomePoster(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 16 : 22) {
            Spacer(minLength: 10)

            HStack(spacing: 14) {
                Image(settings.selectedAppIcon.previewAsset)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: compact ? 58 : 66, height: compact ? 58 : 66)
                    .clipShape(RoundedRectangle(cornerRadius: compact ? 15 : 17, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: compact ? 15 : 17, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text("V 1.0")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(accent)
                    Text(L10n.t("iPhone • Приватный режим", "iPhone • Private Edition"))
                        .font(ThemePalette.uiFont(12.5, weight: .medium))
                        .foregroundStyle(secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("Свободный\nи тихий веб.", "Quiet, fast,\nprivate web."))
                    .font(ThemePalette.uiFont(compact ? 38 : 44, weight: .bold))
                    .foregroundStyle(primary)
                    .lineSpacing(-2)
                    .tracking(-1.0)

                Text(L10n.t(
                    "Tor с автоподбором мостов, защита Aura Block и шифрование данных на устройстве.",
                    "Tor with smart bridges, Aura Block ad filtering, and local on-device encryption."
                ))
                .font(ThemePalette.uiFont(compact ? 14.5 : 15.5, weight: .medium))
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            // Clean 2-Card Language Selector
            HStack(spacing: 10) {
                ForEach(AppLanguage.allCases) { lang in
                    let active = settings.language == lang
                    Button {
                        Haptics.selection()
                        withAnimation(anim) { settings.language = lang }
                    } label: {
                        HStack(spacing: 8) {
                            Text(lang == .ru ? "RU" : "EN")
                                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                                .foregroundStyle(active ? .white : accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(active ? Color.white.opacity(0.22) : accent.opacity(0.14)))
                            Text(lang.title)
                                .font(ThemePalette.uiFont(15, weight: active ? .bold : .semibold))
                                .foregroundStyle(active ? .white : primary)
                            Spacer(minLength: 0)
                            if active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(active ? accent : cardFill))
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(active ? accent : hairline, lineWidth: 0.7))
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }

            // Minimal inline feature tags (zero heavy boxes)
            VStack(alignment: .leading, spacing: 9) {
                compactPoint("checkmark.shield.fill", L10n.t("Блокировка рекламы, попапов и редиректов", "Blocks ads, popups & redirects"))
                compactPoint("antenna.radiowaves.left.and.right", L10n.t("Стабильный Tor поверх VPN и без него", "Stable Tor with or without VPN"))
                compactPoint("faceid", L10n.t("Приватные вкладки и папка под Face ID", "Private tabs & folder under Face ID"))
            }
            .padding(.top, 2)

            Spacer(minLength: 10)
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Screen 2: Unified Protection & Network Deck

    private func protectionAndTorDeck(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 18) {
            Spacer(minLength: 6)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("Защита и сеть", "Shield & Network"))
                    .font(ThemePalette.uiFont(compact ? 30 : 34, weight: .bold))
                    .foregroundStyle(primary)
                    .tracking(-0.7)
                Text(L10n.t("Все параметры можно изменить позже в настройках.", "You can fine-tune everything anytime in Settings."))
                    .font(ThemePalette.uiFont(14, weight: .medium))
                    .foregroundStyle(secondary)
            }

            // Shield Controls Card
            VStack(spacing: 0) {
                deckToggle("shield.checkered", L10n.t("Aura Block Premium", "Aura Block Premium"), L10n.t("Реклама и трекеры", "Ads & trackers"), adBlockBinding)
                Divider().overlay(hairline).padding(.leading, 48)
                deckToggle("arrow.uturn.left.circle.fill", L10n.t("Анти-редирект", "Anti-Redirect"), L10n.t("Запрет рекламных вкладок", "Stops rogue tabs"), $settings.antiRedirectEnabled)
                Divider().overlay(hairline).padding(.leading, 48)
                deckToggle("hand.raised.fill", L10n.t("Анти-фингерпринт", "Anti-Fingerprinting"), L10n.t("Canvas, WebGL и GPC", "Canvas, WebGL & GPC"), $settings.blockFingerprinting)
            }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            // Tor Routing Card
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text(L10n.t("РЕЖИМ TOR", "TOR ROUTING"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(secondary)
                        .tracking(0.6)
                    Spacer()
                    HStack(spacing: 5) {
                        Circle()
                            .fill(tor.isExternalVPNActive ? ThemePalette.online : secondary.opacity(0.5))
                            .frame(width: 6, height: 6)
                        Text(tor.isExternalVPNActive ? L10n.t("VPN активен", "VPN active") : L10n.t("Без VPN", "No VPN"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(tor.isExternalVPNActive ? ThemePalette.online : secondary)
                    }
                }

                HStack(spacing: 6) {
                    let modes: [(TorMode, String)] = [
                        (.auto, L10n.t("Авто", "Auto")),
                        (.vpnDirect, "VPN"),
                        (.bridges, L10n.t("Мосты", "Bridges")),
                        (.snowflake, "Snow")
                    ]
                    ForEach(modes, id: \.0.rawValue) { m, label in
                        let active = settings.torMode == m
                        Button {
                            Haptics.selection()
                            withAnimation(anim) { settings.torMode = m }
                        } label: {
                            Text(label)
                                .font(ThemePalette.uiFont(12.5, weight: active ? .bold : .semibold))
                                .foregroundStyle(active ? .white : primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(active ? accent : primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().overlay(hairline)

                Toggle(isOn: $settings.autoConnectTor) {
                    Text(L10n.t("Подключать Tor при запуске", "Connect Tor on launch"))
                        .font(ThemePalette.uiFont(14, weight: .medium))
                        .foregroundStyle(primary)
                }
                .tint(accent)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            Spacer(minLength: 6)
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Screen 3: Style & Color Deck (Default Blue)

    private func styleDeck(compact: Bool) -> some View {
        let paletteRow: [AppAccentPalette] = [.iosBlue, .crimson, .emerald, .amethyst, .orange]

        return VStack(alignment: .leading, spacing: compact ? 14 : 20) {
            Spacer(minLength: 6)

            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t("Оформление", "Style"))
                    .font(ThemePalette.uiFont(compact ? 30 : 34, weight: .bold))
                    .foregroundStyle(primary)
                    .tracking(-0.7)
                Text(L10n.t("Синий стоит по умолчанию. Меняется сразу по всему браузеру.", "Blue is set by default. Updates every screen instantly."))
                    .font(ThemePalette.uiFont(14, weight: .medium))
                    .foregroundStyle(secondary)
            }

            // Theme Cards
            HStack(spacing: 10) {
                ForEach(AppThemeMode.allCases) { mode in
                    let active = settings.themeMode == mode
                    Button {
                        Haptics.selection()
                        withAnimation(anim) { settings.themeMode = mode }
                    } label: {
                        VStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(mode == .light ? Color(hex: "F2F2F7") : (mode == .dark ? Color(hex: "1C1C24") : Color.black))
                                .frame(height: compact ? 64 : 78)
                                .overlay(
                                    VStack(spacing: 5) {
                                        Capsule().fill(accent).frame(width: 26, height: 6)
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(mode == .light ? Color.black.opacity(0.14) : Color.white.opacity(0.22))
                                            .frame(width: 42, height: 6)
                                    }
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(active ? accent : hairline, lineWidth: active ? 2.2 : 0.7)
                                )
                            Text(mode.title)
                                .font(ThemePalette.uiFont(13, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? accent : primary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }

            // Accent Strip
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.t("ЦВЕТ АКЦЕНТА", "ACCENT COLOR"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(secondary)
                        .tracking(0.6)
                    Spacer()
                    Text(settings.accentPalette.title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(accent)
                }
                HStack(spacing: 0) {
                    ForEach(paletteRow) { pal in
                        let active = settings.accentPalette == pal
                        Button {
                            Haptics.selection()
                            withAnimation(anim) {
                                settings.selectAccentPalette(pal)
                                wpTheme.refresh(for: settings.wallpaper, customPath: settings.customWallpaperPath, fallbackAccent: pal, useWallpaperHue: false)
                            }
                        } label: {
                            ZStack {
                                Circle().fill(pal.color).frame(width: 38, height: 38)
                                if active {
                                    Circle().strokeBorder(primary, lineWidth: 2.5).frame(width: 46, height: 46)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 50)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            // Haptics Row
            HStack(spacing: 8) {
                Text(L10n.t("Отклик", "Haptics"))
                    .font(ThemePalette.uiFont(14.5, weight: .semibold))
                    .foregroundStyle(primary)
                Spacer()
                ForEach(HapticsStrength.allCases) { hs in
                    let active = settings.hapticsStrength == hs
                    Button {
                        settings.hapticsStrength = hs
                        if hs != .off { Haptics.medium() }
                    } label: {
                        Text(hs.title)
                            .font(ThemePalette.uiFont(12.5, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? .white : secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(active ? accent : primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            Spacer(minLength: 6)
        }
        .padding(.horizontal, 24)
    }

    // MARK: - Helpers

    private var screenTransition: AnyTransition {
        if settings.reducedMotionOverride { return .opacity }
        return .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    private func compactPoint(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 22)
            Text(text)
                .font(ThemePalette.uiFont(13.5, weight: .medium))
                .foregroundStyle(primary.opacity(0.92))
        }
    }

    private func deckToggle(_ symbol: String, _ title: String, _ sub: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(ThemePalette.uiFont(14.5, weight: .semibold)).foregroundStyle(primary)
                    Text(sub).font(ThemePalette.uiFont(11.5)).foregroundStyle(secondary)
                }
            }
        }
        .tint(accent)
        .padding(.vertical, 11)
    }

    private func navigate(to target: Int) {
        let clamped = max(0, min(totalSteps - 1, target))
        guard clamped != step else { return }
        forward = clamped > step
        withAnimation(anim) { step = clamped }
    }

    private func completeSetup() {
        Haptics.success()
        wpTheme.refresh(
            for: settings.wallpaper,
            customPath: settings.customWallpaperPath,
            fallbackAccent: settings.accentPalette,
            useWallpaperHue: settings.autoAccentFromWallpaper
        )
        withAnimation(.easeInOut(duration: 0.26)) {
            settings.hasCompletedOnboarding = true
        }
        if settings.autoConnectTor && !tor.phase.isConnected {
            tor.connect()
        }
    }
}
