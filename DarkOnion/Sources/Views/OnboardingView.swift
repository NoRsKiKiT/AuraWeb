import SwiftUI

struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var browser: BrowserStore

    private let totalSteps = 3
    @State private var step: Int = 0
    @State private var movingForward: Bool = true
    @State private var haloPulse: Bool = false
    @State private var slideReady: Bool = false
    @Namespace private var langPillNS

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var accent: Color { settings.accentPalette.color }

    private var slideTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(x: movingForward ? 30 : -30)).combined(with: .scale(scale: 0.97)),
            removal: .opacity.combined(with: .offset(x: movingForward ? -26 : 26)).combined(with: .scale(scale: 0.98))
        )
    }

    private var stepGlowColor: Color {
        switch step {
        case 0: return Color(hex: "0A84FF")
        case 1: return Color(hex: "34C759")
        default: return accent
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let isShort = h < 700
            let contentMaxW: CGFloat = w >= 700 ? 480 : w

            VStack(spacing: 0) {
                // Top Progress Strip
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(0..<totalSteps, id: \.self) { idx in
                            Capsule()
                                .fill(idx == step ? primary : primary.opacity(idx < step ? 0.45 : 0.16))
                                .frame(width: idx == step ? 30 : 8, height: 6)
                                .shadow(color: idx == step ? stepGlowColor.opacity(0.45) : .clear, radius: 5, y: 0)
                                .onTapGesture {
                                    guard idx != step else { return }
                                    Haptics.selection()
                                    go(to: idx)
                                }
                        }
                    }
                    .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: step)

                    Spacer()

                    if step < totalSteps - 1 {
                        Button {
                            Haptics.soft()
                            finish()
                        } label: {
                            Text(L10n.t("Пропустить", "Skip"))
                                .font(ThemePalette.uiFont(14, weight: .medium))
                                .foregroundStyle(secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(cardBg.opacity(0.75)))
                                .lineLimit(1)
                        }
                        .buttonStyle(LiquidPressStyle())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, isShort ? 10 : 14)
                .frame(maxWidth: contentMaxW)

                // Zero-scroll Adaptive Content
                ZStack {
                    Group {
                        switch step {
                        case 0: welcomeSlide(isShort: isShort)
                        case 1: shieldAndTorSlide(isShort: isShort)
                        default: appearanceSlide(isShort: isShort)
                        }
                    }
                    .frame(maxWidth: contentMaxW)
                    .id(step)
                    .transition(slideTransition)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

                // Bottom Dock
                HStack(spacing: 12) {
                    if step > 0 {
                        Button {
                            Haptics.light()
                            go(to: step - 1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(primary)
                                .frame(width: isShort ? 48 : 52, height: isShort ? 48 : 52)
                                .background(Circle().fill(cardBg))
                                .overlay(Circle().strokeBorder(ThemePalette.hairline(), lineWidth: 0.7))
                        }
                        .buttonStyle(LiquidPressStyle())
                    }

                    Button {
                        if step < totalSteps - 1 {
                            Haptics.medium()
                            go(to: step + 1)
                        } else {
                            finish()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(step < totalSteps - 1
                                 ? L10n.t("Продолжить", "Continue")
                                 : L10n.t("Открыть Aura Web", "Start Aura Web"))
                                .font(ThemePalette.uiFont(isShort ? 15.5 : 16, weight: .bold))
                                .lineLimit(1)
                                .contentTransition(.opacity)
                            Image(systemName: step < totalSteps - 1 ? "arrow.right" : "checkmark")
                                .font(.system(size: 14, weight: .bold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .foregroundStyle(isLight ? .white : .black)
                        .frame(maxWidth: .infinity)
                        .frame(height: isShort ? 48 : 52)
                        .background(Capsule().fill(isLight ? Color.black : Color.white))
                        .shadow(color: stepGlowColor.opacity(isLight ? 0.16 : 0.24), radius: 14, y: 6)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, isShort ? 14 : 20)
                .frame(maxWidth: contentMaxW)
            }
            .frame(width: w, height: h)
            .background {
                ZStack {
                    bg
                    RadialGradient(
                        colors: [stepGlowColor.opacity(isLight ? 0.18 : 0.28), .clear],
                        center: UnitPoint(x: 0.5, y: 0.22),
                        startRadius: 12,
                        endRadius: min(w, h) * 0.76
                    )
                    .animation(.easeInOut(duration: 0.45), value: stepGlowColor)
                }
                .frame(width: w, height: h)
                .clipped()
                .ignoresSafeArea()
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
        .onAppear {
            tor.refreshVPNStatus()
            if !settings.reducedMotionOverride {
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                    haloPulse = true
                }
            }
            triggerSlideReveal()
        }
    }

    // MARK: - Slide 1: Welcome & Language

    private func welcomeSlide(isShort: Bool) -> some View {
        let iconSize: CGFloat = isShort ? 74 : 92
        return VStack(spacing: isShort ? 13 : 19) {
            Spacer(minLength: 2)

            ZStack {
                if !settings.reducedMotionOverride {
                    Circle()
                        .fill(stepGlowColor.opacity(isLight ? 0.12 : 0.22))
                        .frame(width: iconSize + 44, height: iconSize + 44)
                        .scaleEffect(haloPulse ? 1.12 : 0.90)
                        .opacity(haloPulse ? 0.35 : 0.75)
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [Color(hex: "0A84FF"), Color(hex: "34C759"), Color(hex: "A78BFA"), Color(hex: "0A84FF")],
                                center: .center
                            ),
                            lineWidth: 1.5
                        )
                        .frame(width: iconSize + 20, height: iconSize + 20)
                        .scaleEffect(haloPulse ? 1.04 : 0.96)
                        .opacity(haloPulse ? 0.80 : 0.40)
                }
                Image(settings.selectedAppIcon.previewAsset)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: iconSize, height: iconSize)
                    .clipShape(RoundedRectangle(cornerRadius: isShort ? 18 : 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: isShort ? 18 : 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(isLight ? 0.35 : 0.22), lineWidth: 1.0)
                    )
                    .shadow(color: stepGlowColor.opacity(isLight ? 0.22 : 0.42), radius: 18, y: 8)
            }
            .scaleEffect(slideReady ? 1.0 : 0.86)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.46, dampingFraction: 0.78), value: slideReady)

            VStack(spacing: 6) {
                Text("Aura Web")
                    .font(ThemePalette.uiFont(isShort ? 28 : 34, weight: .bold))
                    .foregroundStyle(primary)
                    .tracking(-0.6)
                Text(L10n.t(
                    "Быстрый браузер для iPhone с Tor, щитом Aura Block и шифрованием AES-256.",
                    "Fast iPhone browser with Tor, Aura Block, and AES-256 encryption."
                ))
                .font(ThemePalette.uiFont(isShort ? 13.5 : 14.5))
                .foregroundStyle(secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.88)
                .padding(.horizontal, 12)
            }
            .offset(y: slideReady ? 0 : 12)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.46, dampingFraction: 0.84).delay(0.05), value: slideReady)

            VStack(spacing: 0) {
                featureRow("checkmark.shield.fill", Color(hex: "34C759"),
                           "Aura Block",
                           L10n.t("Блокирует рекламу, баннеры и трекеры", "Blocks ads, popups & trackers"))
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 54)
                featureRow("network", Color(hex: "0A84FF"),
                           L10n.t("Tor и умные мосты", "Tor & smart bridges"),
                           L10n.t("Авто-подбор под ваш VPN или напрямую", "Auto-routes with VPN or bridges"))
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 54)
                featureRow("translate", Color(hex: "5856D6"),
                           L10n.t("Перевод как в Safari", "Safari-style translation"),
                           L10n.t("Сайты и текст на картинках", "Webpages & image text"))
            }
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
            .padding(.horizontal, 20)
            .offset(y: slideReady ? 0 : 18)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.48, dampingFraction: 0.86).delay(0.11), value: slideReady)

            // Smooth Language Pill Switcher
            HStack(spacing: 4) {
                ForEach(AppLanguage.allCases) { lang in
                    let active = settings.language == lang
                    Button {
                        guard !active else { return }
                        Haptics.selection()
                        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                            settings.language = lang
                        }
                    } label: {
                        ZStack {
                            if active {
                                Capsule()
                                    .fill(isLight ? Color.black : Color.white)
                                    .matchedGeometryEffect(id: "langPill", in: langPillNS)
                            }
                            Text(lang.title)
                                .font(ThemePalette.uiFont(14, weight: .semibold))
                                .foregroundStyle(active ? (isLight ? .white : .black) : secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 36)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .frame(height: 44)
            .background(Capsule().fill(cardBg))
            .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
            .padding(.horizontal, 20)
            .offset(y: slideReady ? 0 : 20)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.50, dampingFraction: 0.86).delay(0.16), value: slideReady)

            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Slide 2: Aura Block & Tor Mode

    private func shieldAndTorSlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 13 : 18) {
            Spacer(minLength: 2)

            ZStack {
                if !settings.reducedMotionOverride {
                    Circle()
                        .fill(Color(hex: "34C759").opacity(0.14))
                        .frame(width: isShort ? 78 : 92, height: isShort ? 78 : 92)
                        .scaleEffect(haloPulse ? 1.12 : 0.90)
                        .opacity(haloPulse ? 0.30 : 0.72)
                }
                Circle()
                    .fill(Color(hex: "34C759").opacity(0.18))
                    .frame(width: isShort ? 58 : 68, height: isShort ? 58 : 68)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: isShort ? 26 : 30, weight: .semibold))
                    .foregroundStyle(Color(hex: "34C759"))
                    .symbolEffect(.pulse.byLayer, options: .repeating, isActive: !settings.reducedMotionOverride)
            }
            .scaleEffect(slideReady ? 1.0 : 0.86)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.44, dampingFraction: 0.78), value: slideReady)

            VStack(spacing: 5) {
                Text(L10n.t("Защита и Tor", "Shield & Tor"))
                    .font(ThemePalette.uiFont(isShort ? 24 : 28, weight: .bold))
                    .foregroundStyle(primary)
                Text(L10n.t("Можно изменить в любой момент в щите", "Change anytime from the shield icon"))
                    .font(ThemePalette.uiFont(13.5))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.86)
            }
            .offset(y: slideReady ? 0 : 12)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.45, dampingFraction: 0.85).delay(0.05), value: slideReady)

            VStack(spacing: 0) {
                Toggle(isOn: Binding(
                    get: { settings.adBlockMode != .off },
                    set: { settings.adBlockMode = $0 ? .premium : .off; Haptics.selection() }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Aura Block")
                            .font(ThemePalette.uiFont(15, weight: .semibold))
                            .foregroundStyle(primary)
                        Text(L10n.t("Реклама, баннеры и трекеры", "Ads, popups & trackers"))
                            .font(ThemePalette.uiFont(12))
                            .foregroundStyle(secondary)
                            .lineLimit(1)
                    }
                }
                .tint(Color(hex: "34C759"))
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                Divider().overlay(ThemePalette.hairline()).padding(.leading, 14)

                Toggle(isOn: Binding(
                    get: { settings.autoConnectTor },
                    set: { settings.autoConnectTor = $0; Haptics.selection() }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.t("Запускать Tor при старте", "Connect Tor on launch"))
                            .font(ThemePalette.uiFont(15, weight: .semibold))
                            .foregroundStyle(primary)
                            .lineLimit(1)
                        Text(tor.isExternalVPNActive
                             ? L10n.t("VPN обнаружен • Tor OFF", "VPN detected • Tor OFF")
                             : L10n.t("Tor OFF • ручной запуск", "Tor OFF • manual start"))
                            .font(ThemePalette.uiFont(12))
                            .foregroundStyle(tor.isExternalVPNActive ? Color(hex: "0A84FF") : secondary)
                            .lineLimit(1)
                    }
                }
                .tint(Color(hex: "34C759"))
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
            .padding(.horizontal, 20)
            .offset(y: slideReady ? 0 : 16)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.46, dampingFraction: 0.86).delay(0.10), value: slideReady)

            // 2x2 Compact Tor Mode Selector
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach([TorMode.auto, .vpnDirect, .bridges, .snowflake]) { mode in
                    let active = settings.torMode == mode
                    Button {
                        Haptics.medium()
                        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                            settings.torMode = mode
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: mode.systemImage)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(active ? .white : Color(hex: "0A84FF"))
                            Text(mode.shortLabel)
                                .font(ThemePalette.uiFont(14, weight: .semibold))
                                .foregroundStyle(active ? .white : primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            if active {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, isShort ? 12 : 14)
                        .frame(maxWidth: .infinity)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(active ? Color(hex: "0A84FF") : cardBg))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(active ? .clear : ThemePalette.hairline(), lineWidth: 0.6))
                        .shadow(color: active ? Color(hex: "0A84FF").opacity(0.32) : .clear, radius: 10, y: 4)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.horizontal, 20)
            .offset(y: slideReady ? 0 : 18)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.48, dampingFraction: 0.86).delay(0.15), value: slideReady)

            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Slide 3: Appearance & Ready

    private func appearanceSlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 13 : 17) {
            Spacer(minLength: 2)

            VStack(spacing: 5) {
                Text(L10n.t("Оформление и старт", "Style & Ready"))
                    .font(ThemePalette.uiFont(isShort ? 24 : 28, weight: .bold))
                    .foregroundStyle(primary)
                Text(L10n.t("Выберите тему — обои и иконки есть в Настройках", "Pick a theme — wallpapers & icons are in Settings"))
                    .font(ThemePalette.uiFont(13))
                    .foregroundStyle(secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 16)
            }
            .offset(y: slideReady ? 0 : 12)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.44, dampingFraction: 0.84), value: slideReady)

            // 3 Visual Theme Cards
            HStack(spacing: 10) {
                ForEach(AppThemeMode.allCases) { mode in
                    let active = settings.themeMode == mode
                    let fillCol: Color = mode == .oled ? .black : (mode == .dark ? Color(hex: "1C1C1E") : Color(hex: "F5F5F7"))
                    let fgCol: Color = mode == .light ? .black : .white
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                            settings.themeMode = mode
                        }
                    } label: {
                        VStack(spacing: 7) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(fillCol)
                                    .frame(height: isShort ? 58 : 72)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(active ? accent : Color.primary.opacity(0.14), lineWidth: active ? 2.2 : 0.7)
                                    )
                                    .shadow(color: active ? accent.opacity(0.30) : .clear, radius: 10, y: 4)
                                VStack(spacing: 4) {
                                    RoundedRectangle(cornerRadius: 2).fill(fgCol.opacity(0.8)).frame(width: 30, height: 4)
                                    RoundedRectangle(cornerRadius: 2).fill(fgCol.opacity(0.35)).frame(width: 22, height: 3)
                                    Image(systemName: mode.systemImage)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(active ? accent : fgCol.opacity(0.55))
                                }
                            }
                            Text(mode.title)
                                .font(ThemePalette.uiFont(12.5, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? primary : secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .scaleEffect(active ? 1.02 : 0.98)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.horizontal, 20)
            .offset(y: slideReady ? 0 : 14)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.46, dampingFraction: 0.85).delay(0.06), value: slideReady)

            // Accent Color Dots
            HStack(spacing: 10) {
                ForEach(AppAccentPalette.allCases) { pal in
                    let active = settings.accentPalette == pal
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                            settings.accentPalette = pal
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(pal.color)
                                .frame(width: isShort ? 26 : 28, height: isShort ? 26 : 28)
                                .overlay(
                                    Circle()
                                        .strokeBorder(primary, lineWidth: active ? 2.4 : 0)
                                        .padding(-3)
                                )
                            if active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .black))
                                    .foregroundStyle((pal == .titanium || pal == .amber) ? .black : .white)
                            }
                        }
                        .scaleEffect(active ? 1.08 : 1.0)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .background(Capsule().fill(cardBg))
            .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
            .offset(y: slideReady ? 0 : 16)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.48, dampingFraction: 0.85).delay(0.11), value: slideReady)

            // Quick Security & Search Summary
            VStack(spacing: 0) {
                summaryRow("magnifyingglass", Color(hex: "007AFF"),
                           L10n.t("Поиск по умолчанию", "Default Search"),
                           settings.defaultSearchEngine.title)
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 48)
                summaryRow("lock.fill", Color(hex: "34C759"),
                           L10n.t("Шифрование данных", "Data Encryption"),
                           "AES-256-GCM")
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 48)
                summaryRow("faceid", Color(hex: "FF2D55"),
                           L10n.t("Пароли и приватная папка", "Passwords & Vault"),
                           "Face ID")
            }
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
            .padding(.horizontal, 20)
            .offset(y: slideReady ? 0 : 18)
            .opacity(slideReady ? 1.0 : 0.0)
            .animation(settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.50, dampingFraction: 0.86).delay(0.16), value: slideReady)

            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity)
    }

    private func featureRow(_ symbol: String, _ color: Color, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 30)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(ThemePalette.uiFont(14.5, weight: .semibold))
                    .foregroundStyle(primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(ThemePalette.uiFont(12))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func summaryRow(_ symbol: String, _ color: Color, _ title: String, _ value: String) -> some View {
        HStack(spacing: 11) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 26)
            Text(title)
                .font(ThemePalette.uiFont(14))
                .foregroundStyle(primary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(value)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func triggerSlideReveal() {
        slideReady = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) {
            slideReady = true
        }
    }

    private func go(to next: Int) {
        let clamped = max(0, min(totalSteps - 1, next))
        movingForward = clamped >= step
        slideReady = false
        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
            step = clamped
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            slideReady = true
        }
    }

    private func finish() {
        Haptics.success()
        withAnimation(Motion.spring(reduced: settings.reducedMotionOverride)) {
            settings.hasCompletedOnboarding = true
        }
    }
}
