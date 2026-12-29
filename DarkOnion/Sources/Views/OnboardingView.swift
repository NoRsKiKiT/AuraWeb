import SwiftUI

struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var browser: BrowserStore

    private let totalSteps = 3
    @State private var step: Int = 0
    @State private var movingForward: Bool = true
    @State private var dragX: CGFloat = 0
    @State private var haloPulse: Bool = false
    @Namespace private var langPillNS

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var accent: Color { settings.accentPalette.color }

    private var slideTransition: AnyTransition {
        .asymmetric(
            insertion: .offset(x: movingForward ? 36 : -36).combined(with: .opacity),
            removal: .offset(x: movingForward ? -36 : 36).combined(with: .opacity)
        )
    }

    private var stepGlowColor: Color {
        switch step {
        case 0: return Color(hex: "0A84FF")
        case 1: return Color(hex: "34C759")
        default: return accent
        }
    }

    private var stepAnimation: Animation {
        settings.reducedMotionOverride
            ? .easeOut(duration: 0.14)
            : .spring(response: 0.40, dampingFraction: 0.86)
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
                                .shadow(color: idx == step ? stepGlowColor.opacity(0.45) : .clear, radius: 5)
                                .contentShape(Rectangle().inset(by: -8))
                                .onTapGesture {
                                    guard idx != step else { return }
                                    Haptics.selection()
                                    go(to: idx)
                                }
                        }
                    }
                    .animation(stepAnimation, value: step)

                    Spacer()

                    if step < totalSteps - 1 {
                        Button {
                            Haptics.soft()
                            finish()
                        } label: {
                            Text(L10n.t("Пропустить", "Skip"))
                                .font(ThemePalette.uiFont(13.5, weight: .medium))
                                .foregroundStyle(secondary)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(cardBg.opacity(0.8)))
                                .lineLimit(1)
                        }
                        .buttonStyle(LiquidPressStyle())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, isShort ? 10 : 14)
                .frame(maxWidth: contentMaxW)

                // Single-Phase Silky Swipeable Content (Zero Double-Animation Stutter!)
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
                .offset(x: dragX * 0.25)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .clipped()
                .gesture(
                    DragGesture(minimumDistance: 18)
                        .onChanged { value in
                            guard abs(value.translation.width) > abs(value.translation.height) * 1.15 else { return }
                            let dx = value.translation.width
                            if (step == 0 && dx > 0) || (step == totalSteps - 1 && dx < 0) {
                                dragX = dx * 0.25
                            } else {
                                dragX = dx
                            }
                        }
                        .onEnded { value in
                            let dx = value.translation.width
                            let pred = value.predictedEndTranslation.width
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                                dragX = 0
                            }
                            if dx < -55 || pred < -140 {
                                if step < totalSteps - 1 {
                                    Haptics.medium()
                                    go(to: step + 1)
                                }
                            } else if dx > 55 || pred > 140 {
                                if step > 0 {
                                    Haptics.light()
                                    go(to: step - 1)
                                }
                            }
                        }
                )

                // Bottom Action Dock
                HStack(spacing: 11) {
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
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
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
                    }
                    .buttonStyle(LiquidPressStyle())
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, isShort ? 14 : 20)
                .frame(maxWidth: contentMaxW)
                .animation(stepAnimation, value: step)
            }
            .frame(width: w, height: h)
            .background {
                ZStack {
                    bg
                    RadialGradient(
                        colors: [stepGlowColor.opacity(isLight ? 0.16 : 0.28), .clear],
                        center: UnitPoint(x: 0.5, y: 0.20),
                        startRadius: 10,
                        endRadius: min(w, h) * 0.74
                    )
                    .animation(.easeInOut(duration: 0.36), value: stepGlowColor)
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
                withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) {
                    haloPulse = true
                }
            }
        }
    }

    // MARK: - Slide 1: Welcome & Language

    private func welcomeSlide(isShort: Bool) -> some View {
        let iconSize: CGFloat = isShort ? 74 : 92
        return VStack(spacing: isShort ? 14 : 20) {
            Spacer(minLength: 2)

            ZStack {
                if !settings.reducedMotionOverride {
                    Circle()
                        .fill(Color(hex: "0A84FF").opacity(isLight ? 0.12 : 0.20))
                        .frame(width: iconSize + 42, height: iconSize + 42)
                        .scaleEffect(haloPulse ? 1.12 : 0.90)
                        .opacity(haloPulse ? 0.30 : 0.72)
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [Color(hex: "0A84FF"), Color(hex: "34C759"), Color(hex: "A78BFA"), Color(hex: "0A84FF")],
                                center: .center
                            ),
                            lineWidth: 1.5
                        )
                        .frame(width: iconSize + 18, height: iconSize + 18)
                        .scaleEffect(haloPulse ? 1.04 : 0.96)
                        .opacity(haloPulse ? 0.85 : 0.42)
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
                    .shadow(color: Color(hex: "0A84FF").opacity(isLight ? 0.20 : 0.38), radius: 16, y: 8)
            }

            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Text("Aura Web")
                        .font(ThemePalette.uiFont(isShort ? 28 : 34, weight: .bold))
                        .foregroundStyle(primary)
                        .tracking(-0.6)
                    Text("V 1.0")
                        .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
                        .foregroundStyle(primary.opacity(0.85))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(cardBg))
                        .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 0.7))
                }
                Text(L10n.t(
                    "Быстрый приватный браузер для iPhone с Tor, Aura Block и шифрованием.",
                    "Fast private iPhone browser with Tor, Aura Block, and encryption."
                ))
                .font(ThemePalette.uiFont(isShort ? 13.5 : 14.5))
                .foregroundStyle(secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.88)
                .padding(.horizontal, 16)
            }

            VStack(spacing: 0) {
                featureRow("checkmark.shield.fill", Color(hex: "34C759"),
                           "Aura Block",
                           L10n.t("Режет рекламу, баннеры и трекеры", "Blocks ads, popups & trackers"))
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 52)
                featureRow("network", Color(hex: "0A84FF"),
                           L10n.t("Tor и быстрые мосты", "Tor & smart bridges"),
                           L10n.t("Работает напрямую и поверх VPN", "Works direct or over VPN"))
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 52)
                featureRow("faceid", Color(hex: "5856D6"),
                           L10n.t("Face ID хранилище", "Face ID protection"),
                           L10n.t("Пароли, частный доступ и 18+", "Passwords, private tabs & vault"))
            }
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
            .padding(.horizontal, 20)

            // Smooth Language Pill Switcher
            HStack(spacing: 4) {
                ForEach(AppLanguage.allCases) { lang in
                    let active = settings.language == lang
                    Button {
                        guard !active else { return }
                        Haptics.selection()
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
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

            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Slide 2: Aura Block & Tor Mode

    private func shieldAndTorSlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 13 : 17) {
            Spacer(minLength: 2)

            ZStack {
                if !settings.reducedMotionOverride {
                    Circle()
                        .fill(Color(hex: "34C759").opacity(0.14))
                        .frame(width: isShort ? 78 : 90, height: isShort ? 78 : 90)
                        .scaleEffect(haloPulse ? 1.12 : 0.90)
                        .opacity(haloPulse ? 0.30 : 0.72)
                }
                Circle()
                    .fill(Color(hex: "34C759").opacity(0.18))
                    .frame(width: isShort ? 58 : 66, height: isShort ? 58 : 66)
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: isShort ? 26 : 30, weight: .semibold))
                    .foregroundStyle(Color(hex: "34C759"))
                    .symbolEffect(.pulse.byLayer, options: .repeating, isActive: !settings.reducedMotionOverride)
            }

            VStack(spacing: 5) {
                Text(L10n.t("Защита и Tor", "Shield & Tor"))
                    .font(ThemePalette.uiFont(isShort ? 24 : 28, weight: .bold))
                    .foregroundStyle(primary)
                HStack(spacing: 6) {
                    Circle()
                        .fill(tor.isExternalVPNActive ? Color(hex: "0A84FF") : Color(hex: "34C759"))
                        .frame(width: 6.5, height: 6.5)
                    Text(tor.isExternalVPNActive
                         ? L10n.t("VPN обнаружен • готов к запуску", "VPN detected • ready to route")
                         : L10n.t("Tor OFF • меняется в щите на сайте", "Tor OFF • switch anytime in shield"))
                        .font(ThemePalette.uiFont(12.5, weight: .medium))
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(cardBg))
                .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
            }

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
                        Text(L10n.t("Можно включать вручную когда нужно", "Or connect manually anytime"))
                            .font(ThemePalette.uiFont(12))
                            .foregroundStyle(secondary)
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

            // 2x2 Compact Tor Mode Selector
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach([TorMode.auto, .vpnDirect, .bridges, .snowflake]) { mode in
                    let active = settings.torMode == mode
                    Button {
                        Haptics.medium()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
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
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.horizontal, 20)

            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Slide 3: Live Preview, Theme, Accent & Tactile Haptics

    private func appearanceSlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 11 : 15) {
            Spacer(minLength: 2)

            VStack(spacing: 4) {
                Text(L10n.t("Оформление и отклик", "Style & Haptics"))
                    .font(ThemePalette.uiFont(isShort ? 23 : 27, weight: .bold))
                    .foregroundStyle(primary)
                Text(L10n.t("Обои и иконки — в Персонализации", "More wallpapers & icons in Settings"))
                    .font(ThemePalette.uiFont(12.5))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
            }

            // Live Mini Browser Preview reacting at 120Hz!
            VStack(spacing: 8) {
                HStack {
                    Text("Aura Web")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(primary)
                    Spacer()
                    Circle().fill(accent).frame(width: 8, height: 8)
                }
                HStack(spacing: 8) {
                    ForEach([("FF5E3A", "flame.fill"), ("3B82F6", "circle.circle"), ("22C55E", "square.stack.3d.up.fill"), ("E11D48", "play.fill")], id: \.0) { hex, sym in
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(hex: hex))
                            .frame(height: isShort ? 34 : 40)
                            .overlay(Image(systemName: sym).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white))
                    }
                }
                HStack(spacing: 6) {
                    Circle().fill(Color(hex: "34C759")).frame(width: 6, height: 6)
                    Text("google.com")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(secondary)
                    Spacer()
                    Image(systemName: "square.on.square")
                        .font(.system(size: 10.5))
                        .foregroundStyle(secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.09)))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(accent.opacity(0.45), lineWidth: 1.2))
            .padding(.horizontal, 20)

            // 3 Visual Theme Cards
            HStack(spacing: 9) {
                ForEach(AppThemeMode.allCases) { mode in
                    let active = settings.themeMode == mode
                    let fillCol: Color = mode == .oled ? .black : (mode == .dark ? Color(hex: "1C1C1E") : Color(hex: "F5F5F7"))
                    let fgCol: Color = mode == .light ? .black : .white
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            settings.themeMode = mode
                        }
                    } label: {
                        VStack(spacing: 5) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(fillCol)
                                    .frame(height: isShort ? 44 : 52)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(active ? accent : Color.primary.opacity(0.14), lineWidth: active ? 2 : 0.7)
                                    )
                                Image(systemName: mode.systemImage)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(active ? accent : fgCol.opacity(0.65))
                            }
                            Text(mode.title)
                                .font(ThemePalette.uiFont(12, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? primary : secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.horizontal, 20)

            // Accent Color Dots
            HStack(spacing: 10) {
                ForEach(AppAccentPalette.allCases) { pal in
                    let active = settings.accentPalette == pal
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.26, dampingFraction: 0.80)) {
                            settings.accentPalette = pal
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(pal.color)
                                .frame(width: isShort ? 25 : 27, height: isShort ? 25 : 27)
                                .overlay(
                                    Circle()
                                        .strokeBorder(primary, lineWidth: active ? 2.2 : 0)
                                        .padding(-3)
                                )
                            if active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9.5, weight: .black))
                                    .foregroundStyle((pal == .titanium || pal == .amber) ? .black : .white)
                            }
                        }
                        .scaleEffect(active ? 1.08 : 1.0)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 14)
            .background(Capsule().fill(cardBg))
            .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))

            // Tactile Haptic Strength Selector (feel the feedback immediately!)
            VStack(spacing: 6) {
                HStack {
                    Image(systemName: "iphone.radiowaves.left.and.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(L10n.t("Тактильный отклик", "Haptic Feedback"))
                        .font(ThemePalette.uiFont(13.5, weight: .semibold))
                        .foregroundStyle(primary)
                    Spacer()
                }
                Picker("", selection: $settings.hapticsStrength) {
                    ForEach(HapticsStrength.allCases) { hs in
                        Text(hs.title).tag(hs)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: settings.hapticsStrength) { _, _ in
                    Haptics.medium()
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
            .padding(.horizontal, 20)

            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity)
    }

    private func featureRow(_ symbol: String, _ color: Color, _ title: String, _ subtitle: String) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 29)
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
        .padding(.horizontal, 13)
        .padding(.vertical, 9.5)
    }

    private func go(to next: Int) {
        let clamped = max(0, min(totalSteps - 1, next))
        movingForward = clamped >= step
        withAnimation(stepAnimation) {
            step = clamped
        }
    }

    private func finish() {
        Haptics.success()
        withAnimation(Motion.spring(reduced: settings.reducedMotionOverride)) {
            settings.hasCompletedOnboarding = true
        }
    }
}
