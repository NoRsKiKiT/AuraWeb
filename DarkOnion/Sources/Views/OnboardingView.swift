import SwiftUI

struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var browser: BrowserStore

    private let totalSteps = 4
    @State private var step: Int = 0
    @State private var movingForward: Bool = true
    @State private var orbBreath: Bool = false
    @Namespace private var langPillNS

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var accent: Color { settings.accentPalette.color }

    private var slideTransition: AnyTransition {
        .asymmetric(
            insertion: .move(edge: movingForward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: movingForward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    var body: some View {
        GeometryReader { geo in
            let isShort = geo.size.height < 700
            let maxW: CGFloat = geo.size.width >= 700 ? 500 : .infinity

            ZStack {
                // Clean Ambient Aura Glow Background (Zero jank, 120 Hz pure GPU gradient)
                bg.ignoresSafeArea()
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [stepGlowColor.opacity(isLight ? 0.20 : 0.28), .clear],
                            center: .center,
                            startRadius: 20,
                            endRadius: 260
                        )
                    )
                    .frame(width: 480, height: 480)
                    .offset(y: -geo.size.height * 0.22)
                    .scaleEffect(orbBreath ? 1.06 : 0.96)
                    .animation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true), value: orbBreath)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    // Top Progress Strip
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            ForEach(0..<totalSteps, id: \.self) { idx in
                                Capsule()
                                    .fill(idx == step ? primary : primary.opacity(idx < step ? 0.48 : 0.16))
                                    .frame(width: idx == step ? 28 : 8, height: 6)
                                    .onTapGesture {
                                        guard idx != step else { return }
                                        Haptics.selection()
                                        go(to: idx)
                                    }
                            }
                        }
                        .animation(Motion.spring(reduced: settings.reducedMotionOverride), value: step)

                        Spacer()

                        if step < totalSteps - 1 {
                            Button(L10n.t("Пропустить", "Skip")) {
                                finish()
                            }
                            .font(ThemePalette.uiFont(14, weight: .medium))
                            .foregroundStyle(secondary)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, isShort ? 8 : 14)
                    .frame(maxWidth: maxW)

                    // Fixed-viewport Content (No Scrolling Needed on Any iPhone 12–17!)
                    ZStack {
                        Group {
                            switch step {
                            case 0: welcomeSlide(isShort: isShort)
                            case 1: shieldAndTorSlide(isShort: isShort)
                            case 2: appearanceSlide(isShort: isShort)
                            default: readySlide(isShort: isShort)
                            }
                        }
                        .id(step)
                        .transition(slideTransition)
                    }
                    .frame(maxWidth: maxW, maxHeight: .infinity)
                    .clipped()

                    // Bottom Action Dock
                    HStack(spacing: 12) {
                        if step > 0 {
                            Button {
                                Haptics.light()
                                go(to: step - 1)
                            } label: {
                                Image(systemName: "chevron.left")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(primary)
                                    .frame(width: isShort ? 48 : 54, height: isShort ? 48 : 54)
                                    .background(Circle().fill(cardBg))
                                    .overlay(Circle().strokeBorder(ThemePalette.hairline(), lineWidth: 0.7))
                            }
                            .buttonStyle(LiquidPressStyle())
                        }

                        Button {
                            Haptics.medium()
                            if step < totalSteps - 1 {
                                go(to: step + 1)
                            } else {
                                finish()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(step < totalSteps - 1
                                     ? L10n.t("Продолжить", "Continue")
                                     : L10n.t("Открыть Aura Web", "Start Aura Web"))
                                    .font(ThemePalette.uiFont(isShort ? 15.5 : 16.5, weight: .bold))
                                Image(systemName: step < totalSteps - 1 ? "arrow.right" : "checkmark")
                                    .font(.system(size: 14.5, weight: .bold))
                            }
                            .foregroundStyle(isLight ? .white : .black)
                            .frame(maxWidth: .infinity)
                            .frame(height: isShort ? 48 : 54)
                            .background(Capsule().fill(isLight ? Color.black : Color.white))
                        }
                        .buttonStyle(LiquidPressStyle())
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
                    .padding(.bottom, isShort ? 14 : 22)
                    .frame(maxWidth: maxW)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
        .onAppear {
            tor.refreshVPNStatus()
            orbBreath = true
        }
    }

    private var stepGlowColor: Color {
        switch step {
        case 0: return Color(hex: "0A84FF")
        case 1: return Color(hex: "34C759")
        case 2: return accent
        default: return Color(hex: "5856D6")
        }
    }

    private func go(to target: Int) {
        movingForward = target >= step
        withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
            step = max(0, min(totalSteps - 1, target))
        }
    }

    private func finish() {
        Haptics.success()
        if settings.autoConnectTor && tor.phase == .disconnected {
            tor.connect()
        }
        withAnimation(.easeOut(duration: 0.25)) {
            settings.hasCompletedOnboarding = true
        }
    }

    // MARK: - Slide 1: Aura Web Hero + Smooth Language Switcher

    private func welcomeSlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 14 : 22) {
            Spacer(minLength: 8)

            ZStack {
                RoundedRectangle(cornerRadius: isShort ? 22 : 26, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: "1B1D29"), Color(hex: "0E0F14")],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: isShort ? 82 : 98, height: isShort ? 82 : 98)
                    .overlay(
                        RoundedRectangle(cornerRadius: isShort ? 22 : 26, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    )
                    .shadow(color: Color(hex: "0A84FF").opacity(0.32), radius: 22, y: 10)

                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: isShort ? 38 : 46, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(colors: [.white, Color(hex: "93C5FD")], startPoint: .top, endPoint: .bottom)
                    )
            }

            VStack(spacing: 8) {
                Text("Aura Web")
                    .font(ThemePalette.uiFont(isShort ? 30 : 35, weight: .bold))
                    .foregroundStyle(primary)
                    .tracking(-0.8)
                Text(L10n.t(
                    "Быстрый мобильный браузер для iPhone с защитой Aura Block, сетью Tor и приватными вкладками.",
                    "Fast mobile iPhone browser with Aura Block protection, built-in Tor, and Face ID private tabs."
                ))
                .font(ThemePalette.uiFont(isShort ? 14 : 15.5))
                .foregroundStyle(secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
            }

            // 3 Compact Feature Pills
            VStack(spacing: 8) {
                featureRow("checkmark.shield.fill", Color(hex: "34C759"),
                           L10n.t("Aura Block", "Aura Block"),
                           L10n.t("Блокирует рекламу, окна, баннеры и трекеры", "Blocks ads, popups, banners & trackers"))
                featureRow("network", Color(hex: "0A84FF"),
                           L10n.t("Tor и умные мосты", "Tor & Smart Bridges"),
                           L10n.t("Работает напрямую, поверх VPN или через Snowflake", "Works direct, over VPN, or via Snowflake"))
                featureRow("translate", Color(hex: "5856D6"),
                           L10n.t("Живой перевод страниц и фото", "Live Page & Photo Translate"),
                           L10n.t("Подстраивается под текст в реальном времени", "Real-time overlays sized to original text"))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))

            // Smooth Sliding Language Selector
            HStack(spacing: 4) {
                ForEach(AppLanguage.allCases) { lang in
                    let active = settings.language == lang
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            settings.language = lang
                        }
                    } label: {
                        Text(lang.title)
                            .font(ThemePalette.uiFont(14, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? (isLight ? .white : .black) : primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background {
                                if active {
                                    Capsule()
                                        .fill(isLight ? Color.black : Color.white)
                                        .matchedGeometryEffect(id: "onboardLang", in: langPillNS)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(Capsule().fill(cardBg))
            .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Slide 2: Aura Block & Tor Mode

    private func shieldAndTorSlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 12 : 18) {
            Spacer(minLength: 6)

            slideTitle(
                symbol: "checkmark.shield.fill",
                color: Color(hex: "34C759"),
                title: L10n.t("Защита и Tor", "Protection & Tor"),
                subtitle: L10n.t("Настройте как удобно — всё можно менять в щите снизу", "Configure defaults — switch anytime via the shield button"),
                isShort: isShort
            )

            // Aura Block Card
            VStack(spacing: 10) {
                Toggle(isOn: Binding(
                    get: { settings.adBlockMode != .off },
                    set: { settings.adBlockMode = $0 ? .premium : .off }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Aura Block")
                            .font(ThemePalette.uiFont(15.5, weight: .semibold))
                            .foregroundStyle(primary)
                        Text(L10n.t("Режет рекламу, попандеры и баннеры", "Blocks ads, popunders & banners"))
                            .font(ThemePalette.uiFont(12))
                            .foregroundStyle(secondary)
                    }
                }
                .tint(Color(hex: "34C759"))

                Divider().overlay(ThemePalette.hairline())

                Toggle(isOn: $settings.autoConnectTor) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("Запускать Tor при открытии", "Auto-connect Tor on launch"))
                            .font(ThemePalette.uiFont(15, weight: .semibold))
                            .foregroundStyle(primary)
                        Text(tor.isExternalVPNActive
                             ? L10n.t("Внешний VPN обнаружен", "External VPN detected")
                             : L10n.t("Можно включать вручную когда нужно", "Or turn on manually anytime"))
                            .font(ThemePalette.uiFont(12))
                            .foregroundStyle(tor.isExternalVPNActive ? Color(hex: "0A84FF") : secondary)
                    }
                }
                .tint(Color(hex: "34C759"))
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))

            // 4 Tor Modes 2x2 Grid
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)], spacing: 9) {
                ForEach([TorMode.auto, .vpnDirect, .bridges, .snowflake]) { mode in
                    let active = settings.torMode == mode
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                            settings.torMode = mode
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: mode.systemImage)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(active ? .white : Color(hex: "0A84FF"))
                            Text(mode.shortLabel)
                                .font(ThemePalette.uiFont(14, weight: .semibold))
                                .foregroundStyle(active ? .white : primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(active ? Color(hex: "0A84FF") : cardBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .strokeBorder(active ? .clear : ThemePalette.hairline(), lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Slide 3: Theme (Light / Dark / OLED) & Accent

    private func appearanceSlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 12 : 18) {
            Spacer(minLength: 6)

            slideTitle(
                symbol: "paintbrush.fill",
                color: accent,
                title: L10n.t("Оформление", "Appearance"),
                subtitle: L10n.t("Выберите тему и цвет акцента. Обои и иконки — в Персонализации", "Pick theme and accent. Wallpapers & icons live in Personalization"),
                isShort: isShort
            )

            // 3 Large Visual Theme Cards
            HStack(spacing: 10) {
                ForEach(AppThemeMode.allCases) { mode in
                    let active = settings.themeMode == mode
                    let fillCol: Color = mode == .light ? Color(hex: "F5F5F7") : (mode == .dark ? Color(hex: "1C1C22") : .black)
                    let fgCol: Color = mode == .light ? Color(hex: "1C1C1E") : .white
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.spring(reduced: settings.reducedMotionOverride)) {
                            settings.themeMode = mode
                        }
                    } label: {
                        VStack(spacing: 8) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(fillCol)
                                    .frame(height: isShort ? 86 : 108)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(active ? accent : ThemePalette.hairline(), lineWidth: active ? 2.4 : 0.8)
                                    )
                                VStack(spacing: 6) {
                                    HStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 3).fill(fgCol.opacity(0.22)).frame(width: 24, height: 12)
                                        RoundedRectangle(cornerRadius: 3).fill(fgCol.opacity(0.12)).frame(width: 24, height: 12)
                                    }
                                    Capsule().fill(accent.opacity(0.8)).frame(width: 48, height: 8)
                                    Image(systemName: mode.systemImage)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(active ? accent : fgCol.opacity(0.55))
                                }
                            }
                            Text(mode.title)
                                .font(ThemePalette.uiFont(13, weight: active ? .semibold : .medium))
                                .foregroundStyle(primary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))

            // Accent Color Strip
            VStack(alignment: .leading, spacing: 10) {
                Text(L10n.t("ЦВЕТ АКЦЕНТА", "ACCENT"))
                    .font(ThemePalette.uiFont(11, weight: .semibold))
                    .foregroundStyle(secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                    ForEach(AppAccentPalette.allCases) { pal in
                        let active = settings.accentPalette == pal
                        Button {
                            Haptics.selection()
                            withAnimation(.easeInOut(duration: 0.18)) {
                                settings.accentPalette = pal
                            }
                        } label: {
                            Circle()
                                .fill(pal.color)
                                .frame(width: 32, height: 32)
                                .overlay(
                                    Circle()
                                        .strokeBorder(active ? primary : .clear, lineWidth: 2.4)
                                        .padding(-3.5)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Slide 4: Search Engine (Google Default) & Privacy Ready

    private func readySlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 12 : 18) {
            Spacer(minLength: 6)

            slideTitle(
                symbol: "sparkles",
                color: Color(hex: "5856D6"),
                title: L10n.t("Всё готово", "All Set"),
                subtitle: L10n.t("Поисковик по умолчанию и быстрая защита", "Default search engine and privacy toggles"),
                isShort: isShort
            )

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach([SearchEngine.google, .duckDuckGoOnion, .torch, .brave]) { engine in
                    let active = settings.defaultSearchEngine == engine
                    Button {
                        Haptics.selection()
                        settings.defaultSearchEngine = engine
                    } label: {
                        HStack(spacing: 6) {
                            if engine.isOnion {
                                Circle().fill(ThemePalette.online).frame(width: 6, height: 6)
                            }
                            Text(engine.title)
                                .font(ThemePalette.uiFont(14, weight: .semibold))
                                .foregroundStyle(active ? (isLight ? .white : .black) : primary)
                            Spacer(minLength: 0)
                            if active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(isLight ? .white : .black)
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, isShort ? 10 : 12)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(active ? (isLight ? Color.black : Color.white) : cardBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(active ? .clear : ThemePalette.hairline(), lineWidth: 0.6)
                        )
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }

            VStack(spacing: 10) {
                Toggle(L10n.t("Face ID для приватной папки", "Face ID for Private Folder"), isOn: $settings.vaultFaceIDEnabled)
                    .font(ThemePalette.uiFont(14.5, weight: .medium))
                    .foregroundStyle(primary)
                Divider().overlay(ThemePalette.hairline())
                Toggle(L10n.t("Скрывать экран при сворачивании", "Blur in App Switcher"), isOn: $settings.appSwitcherPrivacyBlur)
                    .font(ThemePalette.uiFont(14.5, weight: .medium))
                    .foregroundStyle(primary)
                Divider().overlay(ThemePalette.hairline())
                Toggle(L10n.t("Жест паники встряхиванием", "Shake panic gesture"), isOn: $settings.panicShakeEnabled)
                    .font(ThemePalette.uiFont(14.5, weight: .medium))
                    .foregroundStyle(primary)
            }
            .padding(14)
            .tint(Color(hex: "34C759"))
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))

            HStack(spacing: 6) {
                summaryChip(settings.themeMode.title)
                summaryChip(settings.defaultSearchEngine.title)
                summaryChip(settings.adBlockMode == .off ? L10n.t("Щит выкл", "Shield off") : "Aura Block")
            }

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Helper Subviews

    private func slideTitle(symbol: String, color: Color, title: String, subtitle: String, isShort: Bool) -> some View {
        VStack(spacing: 7) {
            ZStack {
                Circle()
                    .fill(color.opacity(isLight ? 0.14 : 0.18))
                    .frame(width: isShort ? 50 : 60, height: isShort ? 50 : 60)
                Image(systemName: symbol)
                    .font(.system(size: isShort ? 23 : 27, weight: .semibold))
                    .foregroundStyle(color)
            }
            Text(title)
                .font(ThemePalette.uiFont(isShort ? 24 : 28, weight: .bold))
                .foregroundStyle(primary)
                .tracking(-0.5)
            Text(subtitle)
                .font(ThemePalette.uiFont(isShort ? 12.5 : 13.5))
                .foregroundStyle(secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
        }
    }

    private func featureRow(_ symbol: String, _ color: Color, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(ThemePalette.uiFont(14, weight: .semibold))
                    .foregroundStyle(primary)
                Text(subtitle)
                    .font(ThemePalette.uiFont(11.8))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func summaryChip(_ text: String) -> some View {
        Text(text)
            .font(ThemePalette.uiFont(11.5, weight: .semibold))
            .foregroundStyle(primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(cardBg))
            .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
    }
}
