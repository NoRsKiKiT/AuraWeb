import SwiftUI

struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var browser: BrowserStore
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    private let totalSteps = 4
    @State private var step: Int = 0
    @State private var goingForward: Bool = true
    @State private var haloPulse: Bool = false
    @Namespace private var langPillNS

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var borderCol: Color { ThemePalette.cardBorder(mode: settings.themeMode) }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var accent: Color { wpTheme.activeAccent }

    private var stepGlowColor: Color {
        switch step {
        case 0: return accent
        case 1: return wpTheme.hasWallpaperTint ? accent : Color(hex: "34C759")
        case 2: return accent
        default: return accent
        }
    }

    private var stepAnimation: Animation {
        settings.reducedMotionOverride
            ? .easeOut(duration: 0.16)
            : .spring(response: 0.44, dampingFraction: 0.88)
    }

    private var slideTransition: AnyTransition {
        if settings.reducedMotionOverride { return .opacity }
        let insertionEdge: Edge = goingForward ? .trailing : .leading
        let removalEdge: Edge = goingForward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity).combined(with: .scale(scale: 0.96)),
            removal: .move(edge: removalEdge).combined(with: .opacity).combined(with: .scale(scale: 0.96))
        )
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let isShort = h < 720
            let contentMaxW: CGFloat = w >= 700 ? 500 : w

            VStack(spacing: 0) {
                // Top Progress Bar (tap-free display + skip button; strictly no horizontal swipes!)
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        ForEach(0..<totalSteps, id: \.self) { idx in
                            Capsule()
                                .fill(idx == step ? accent : primary.opacity(idx < step ? 0.50 : 0.16))
                                .frame(width: idx == step ? 32 : 9, height: 6)
                                .shadow(color: idx == step ? accent.opacity(0.45) : .clear, radius: 5)
                        }
                    }
                    .animation(stepAnimation, value: step)

                    Text("\(step + 1) / \(totalSteps)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(secondary)

                    Spacer()

                    if step < totalSteps - 1 {
                        Button {
                            Haptics.soft()
                            finish()
                        } label: {
                            Text(L10n.t("Пропустить", "Skip"))
                                .font(ThemePalette.uiFont(13, weight: .medium))
                                .foregroundStyle(secondary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(cardBg.opacity(0.85)))
                                .overlay(Capsule().strokeBorder(borderCol, lineWidth: 0.6))
                        }
                        .buttonStyle(LiquidPressStyle())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, isShort ? 10 : 16)
                .frame(maxWidth: contentMaxW)

                // Pure button-driven slide stage: NO TabView page gestures, NO swipes, NO scrolling!
                ZStack {
                    switch step {
                    case 0:
                        welcomeSlide(isShort: isShort)
                            .id("step-0")
                            .transition(slideTransition)
                    case 1:
                        privacySlide(isShort: isShort)
                            .id("step-1")
                            .transition(slideTransition)
                    case 2:
                        torSlide(isShort: isShort)
                            .id("step-2")
                            .transition(slideTransition)
                    default:
                        appearanceSlide(isShort: isShort)
                            .id("step-3")
                            .transition(slideTransition)
                    }
                }
                .frame(maxWidth: contentMaxW, maxHeight: .infinity)
                .clipped()

                // Bottom Navigation Dock (only buttons move between steps)
                HStack(spacing: 12) {
                    if step > 0 {
                        Button {
                            Haptics.light()
                            go(to: step - 1)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(primary)
                                .frame(width: isShort ? 48 : 54, height: isShort ? 48 : 54)
                                .background(Circle().fill(cardBg))
                                .overlay(Circle().strokeBorder(borderCol, lineWidth: 0.8))
                        }
                        .buttonStyle(LiquidPressStyle())
                        .transition(.scale(scale: 0.82).combined(with: .opacity))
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
                                 : L10n.t("Начать работу", "Get Started"))
                                .font(ThemePalette.uiFont(isShort ? 15.5 : 16.5, weight: .bold))
                                .lineLimit(1)
                                .contentTransition(.opacity)
                            Image(systemName: step < totalSteps - 1 ? "arrow.right" : "checkmark")
                                .font(.system(size: 14.5, weight: .bold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: isShort ? 48 : 54)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            settings.accentPalette == .titanium ? (isLight ? Color(hex: "1C1C1E") : Color(hex: "3A3A44")) : accent,
                                            settings.accentPalette == .titanium ? (isLight ? Color(hex: "3A3A3C") : Color(hex: "24242A")) : accent.opacity(0.82)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .shadow(color: (settings.accentPalette == .titanium ? Color.black : accent).opacity(0.32), radius: 12, y: 6)
                        )
                    }
                    .buttonStyle(LiquidPressStyle())
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, isShort ? 14 : 22)
                .frame(maxWidth: contentMaxW)
                .animation(stepAnimation, value: step)
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .background {
                ZStack {
                    bg
                    RadialGradient(
                        colors: [stepGlowColor.opacity(isLight ? 0.16 : 0.30), .clear],
                        center: UnitPoint(x: 0.5, y: 0.16),
                        startRadius: 12,
                        endRadius: min(w, h) * 0.78
                    )
                    .animation(.easeInOut(duration: 0.45), value: stepGlowColor)

                    if !settings.reducedMotionOverride {
                        RadialGradient(
                            colors: [accent.opacity(isLight ? 0.08 : 0.14), .clear],
                            center: UnitPoint(x: 0.85, y: 0.82),
                            startRadius: 10,
                            endRadius: min(w, h) * 0.52
                        )
                    }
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

    // MARK: - Step 1: Flagship Welcome & Language

    private func welcomeSlide(isShort: Bool) -> some View {
        let iconSize: CGFloat = isShort ? 82 : 104
        return VStack(spacing: isShort ? 14 : 20) {
            Spacer(minLength: 4)

            ZStack {
                if !settings.reducedMotionOverride {
                    Circle()
                        .fill(accent.opacity(isLight ? 0.14 : 0.24))
                        .frame(width: iconSize + 52, height: iconSize + 52)
                        .scaleEffect(haloPulse ? 1.12 : 0.90)
                        .opacity(haloPulse ? 0.28 : 0.72)
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [accent, accent.opacity(0.35), Color.white.opacity(isLight ? 0.2 : 0.5), accent],
                                center: .center
                            ),
                            lineWidth: 1.8
                        )
                        .frame(width: iconSize + 24, height: iconSize + 24)
                        .scaleEffect(haloPulse ? 1.05 : 0.96)
                        .opacity(haloPulse ? 0.9 : 0.45)
                }
                Image(settings.selectedAppIcon.previewAsset)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: iconSize, height: iconSize)
                    .clipShape(RoundedRectangle(cornerRadius: isShort ? 20 : 25, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: isShort ? 20 : 25, style: .continuous)
                            .strokeBorder(Color.white.opacity(isLight ? 0.40 : 0.26), lineWidth: 1.0)
                    )
                    .shadow(color: accent.opacity(isLight ? 0.22 : 0.40), radius: 20, y: 10)
            }

            VStack(spacing: 7) {
                HStack(spacing: 8) {
                    Text("Aura Web")
                        .font(ThemePalette.uiFont(isShort ? 31 : 38, weight: .bold))
                        .foregroundStyle(primary)
                        .tracking(-0.8)
                    Text("V 1.0")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(accent.opacity(isLight ? 0.12 : 0.18)))
                        .overlay(Capsule().strokeBorder(accent.opacity(0.28), lineWidth: 0.7))
                }
                Text(L10n.t(
                    "Быстрый личный браузер для iPhone: встроенный Tor, мощная блокировка рекламы Aura Block, живой перевод страниц и шифрование данных.",
                    "Fast private iPhone browser with built-in Tor, Aura Block ad protection, live translation, and AES-256 encryption."
                ))
                .font(ThemePalette.uiFont(isShort ? 13.5 : 14.5))
                .foregroundStyle(secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .padding(.horizontal, 22)
            }

            VStack(spacing: 0) {
                featureRow("checkmark.shield.fill", accent,
                           "Aura Block",
                           L10n.t("Режет рекламу, попапы, баннеры и трекеры", "Blocks ads, popups, banners & trackers"))
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 56)
                featureRow("network", accent,
                           L10n.t("Tor и мосты РФ", "Tor & smart bridges"),
                           L10n.t("Прямое подключение, мосты obfs4 и работа через VPN", "Direct, obfs4 bridges, or seamless over VPN"))
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 56)
                featureRow("translate", accent,
                           L10n.t("Перевод сайтов и фото", "Page & image translation"),
                           L10n.t("Русский и английский с авто-определением языка", "Russian & English with auto language detection"))
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 56)
                featureRow("faceid", accent,
                           L10n.t("Face ID и AES-256", "Face ID & AES-256"),
                           L10n.t("Защищённые пароли, вкладки и приватная папка", "Encrypted passwords, tabs & private media vault"))
            }
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(borderCol, lineWidth: 0.8))
            .padding(.horizontal, 20)

            // Language Switcher (Tap-only, silky matched-geometry capsule)
            HStack(spacing: 4) {
                ForEach(AppLanguage.allCases) { lang in
                    let active = settings.language == lang
                    Button {
                        guard !active else { return }
                        Haptics.selection()
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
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
            .overlay(Capsule().strokeBorder(borderCol, lineWidth: 0.8))
            .padding(.horizontal, 20)

            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Step 2: Privacy & Aura Block

    private func privacySlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 13 : 17) {
            Spacer(minLength: 4)

            ZStack {
                Circle()
                    .fill(accent.opacity(isLight ? 0.12 : 0.20))
                    .frame(width: isShort ? 78 : 96, height: isShort ? 78 : 96)
                Image(systemName: "shield.checkered")
                    .font(.system(size: isShort ? 36 : 44, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(spacing: 6) {
                Text(L10n.t("Максимум защиты сразу", "Built-in Protection"))
                    .font(ThemePalette.uiFont(isShort ? 25 : 29, weight: .bold))
                    .foregroundStyle(primary)
                    .multilineTextAlignment(.center)
                Text(L10n.t(
                    "Aura Block останавливает рекламные вкладки, скрытые редиректы, cookie-баннеры и сбор цифрового отпечатка.",
                    "Aura Block stops ad tabs, hidden redirects, cookie popups, and browser fingerprinting."
                ))
                .font(ThemePalette.uiFont(isShort ? 13 : 14))
                .foregroundStyle(secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 22)
            }

            VStack(spacing: 0) {
                onbToggleRow(
                    symbol: "checkmark.shield.fill",
                    title: "Aura Block",
                    sub: L10n.t("Реклама, баннеры, майнеры и трекеры", "Ads, banners, miners & trackers"),
                    isOn: Binding(
                        get: { settings.adBlockMode != .off },
                        set: { settings.adBlockMode = $0 ? .premium : .off; Haptics.selection() }
                    )
                )
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 56)
                onbToggleRow(
                    symbol: "arrow.uturn.backward.circle.fill",
                    title: L10n.t("Анти-редирект и попапы", "Anti-redirect & popups"),
                    sub: L10n.t("Блокирует открытие рекламных вкладок", "Prevents forced ad tabs from opening"),
                    isOn: $settings.antiRedirectEnabled
                )
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 56)
                onbToggleRow(
                    symbol: "eye.slash.fill",
                    title: L10n.t("Скрытие баннеров и cookie", "Hide cookie & promo banners"),
                    sub: L10n.t("Убирает окна согласий и «Открыть в приложении»", "Removes consent & app promo overlays"),
                    isOn: $settings.blockAnnoyances
                )
                Divider().overlay(ThemePalette.hairline()).padding(.leading, 56)
                onbToggleRow(
                    symbol: "hand.raised.fingers.spread.fill",
                    title: L10n.t("Анти-отпечаток и WebRTC", "Anti-fingerprint & WebRTC"),
                    sub: L10n.t("Скрывает реальный IP и параметры устройства", "Protects IP and device signature"),
                    isOn: $settings.blockFingerprinting
                )
            }
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(borderCol, lineWidth: 0.8))
            .padding(.horizontal, 20)

            HStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                Text(L10n.t("Все параметры всегда доступны в Настройках", "All options can be changed anytime in Settings"))
                    .font(ThemePalette.uiFont(12, weight: .medium))
                    .foregroundStyle(secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(cardBg))
            .overlay(Capsule().strokeBorder(borderCol, lineWidth: 0.6))

            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Step 3: Tor & VPN Routing

    private func torSlide(isShort: Bool) -> some View {
        let modes: [(TorMode, String)] = [
            (.auto, L10n.t("Сам выбирает лучший маршрут", "Picks best route automatically")),
            (.vpnDirect, L10n.t("Быстро поверх вашего VPN", "Fast routing over your VPN")),
            (.bridges, L10n.t("Обход блокировок (obfs4)", "Circumvention bridges (obfs4)")),
            (.snowflake, L10n.t("Резерв через WebRTC", "WebRTC fallback relay"))
        ]

        return VStack(spacing: isShort ? 13 : 16) {
            Spacer(minLength: 4)

            ZStack {
                Circle()
                    .fill(accent.opacity(isLight ? 0.12 : 0.20))
                    .frame(width: isShort ? 78 : 94, height: isShort ? 78 : 94)
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: isShort ? 34 : 40, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(spacing: 6) {
                Text(L10n.t("Настройка сети Tor", "Tor Network Mode"))
                    .font(ThemePalette.uiFont(isShort ? 25 : 29, weight: .bold))
                    .foregroundStyle(primary)
                HStack(spacing: 6) {
                    Circle()
                        .fill(tor.isExternalVPNActive ? Color(hex: "34C759") : accent)
                        .frame(width: 7, height: 7)
                    Text(tor.isExternalVPNActive
                         ? L10n.t("VPN обнаружен — готов к работе в связке", "VPN detected — ready to route together")
                         : L10n.t("Сейчас прямой интернет • VPN не найден", "Direct internet • no active VPN detected"))
                        .font(ThemePalette.uiFont(12.2, weight: .medium))
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(cardBg))
                .overlay(Capsule().strokeBorder(borderCol, lineWidth: 0.7))
            }

            VStack(spacing: 9) {
                ForEach(modes, id: \.0.id) { mode, desc in
                    let active = settings.torMode == mode
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                            settings.torMode = mode
                        }
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(active ? Color.white.opacity(0.22) : accent.opacity(isLight ? 0.12 : 0.18))
                                    .frame(width: 38, height: 38)
                                Image(systemName: mode.systemImage)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(active ? .white : accent)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(mode.title)
                                    .font(ThemePalette.uiFont(14.5, weight: .semibold))
                                    .foregroundStyle(active ? .white : primary)
                                    .lineLimit(1)
                                Text(desc)
                                    .font(ThemePalette.uiFont(11.8))
                                    .foregroundStyle(active ? .white.opacity(0.85) : secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 19))
                                .foregroundStyle(active ? .white : secondary.opacity(0.35))
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, isShort ? 9 : 11)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(active ? (settings.accentPalette == .titanium ? Color(hex: "3A3A44") : accent) : cardBg)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(active ? Color.clear : borderCol, lineWidth: 0.7)
                        )
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.horizontal, 20)

            HStack(spacing: 12) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(accent)
                Toggle(L10n.t("Запускать Tor при открытии браузера", "Auto-connect Tor on launch"), isOn: $settings.autoConnectTor)
                    .font(ThemePalette.uiFont(14, weight: .medium))
                    .foregroundStyle(primary)
                    .tint(accent)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))
            .padding(.horizontal, 20)

            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Step 4: Theme, Color Accent & Haptics

    private func appearanceSlide(isShort: Bool) -> some View {
        VStack(spacing: isShort ? 11 : 14) {
            Spacer(minLength: 4)

            VStack(spacing: 4) {
                Text(L10n.t("Ваш стиль", "Personalize Style"))
                    .font(ThemePalette.uiFont(isShort ? 25 : 29, weight: .bold))
                    .foregroundStyle(primary)
                Text(L10n.t("Цвет применяется сразу ко всем меню, иконкам и Tor", "Accent applies everywhere: menus, icons, and Tor"))
                    .font(ThemePalette.uiFont(12.5))
                    .foregroundStyle(secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }

            // Live Mini Preview (Home + Tor Capsule + Wallpaper Harmony)
            ZStack {
                if settings.wallpaper != .pureBlack {
                    Image(settings.wallpaper.rawValue)
                        .resizable()
                        .scaledToFill()
                        .opacity(0.85)
                    if settings.harmonizeWallpaperTint && wpTheme.hasWallpaperTint {
                        accent.opacity(0.32).blendMode(.color)
                    }
                } else {
                    bg
                }
                LinearGradient(
                    colors: isLight ? [Color.white.opacity(0.38), Color.white.opacity(0.20)] : [Color.black.opacity(0.25), Color.black.opacity(0.55)],
                    startPoint: .top, endPoint: .bottom
                )
                VStack(spacing: 10) {
                    HStack {
                        Text("Aura Web")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(isLight ? .black : .white)
                        Spacer()
                        HStack(spacing: 4) {
                            Circle().fill(accent).frame(width: 6, height: 6)
                            Text("Tor")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(accent)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill((isLight ? Color.white : Color.black).opacity(0.65)))
                    }
                    HStack(spacing: 9) {
                        ForEach(["flame.fill", "circle.circle", "square.stack.3d.up.fill", "play.fill"], id: \.self) { sym in
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(accent.opacity(isLight ? 0.88 : 0.84))
                                .frame(height: isShort ? 36 : 42)
                                .overlay(Image(systemName: sym).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white))
                        }
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "shield.lefthalf.filled").font(.system(size: 11)).foregroundStyle(accent)
                        Text("auraweb.onion")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(isLight ? Color.black.opacity(0.7) : Color.white.opacity(0.8))
                        Spacer()
                        Image(systemName: "square.on.square").font(.system(size: 10.5)).foregroundStyle(isLight ? .black : .white)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Capsule().fill((isLight ? Color.white : Color.black).opacity(0.62)))
                    .overlay(Capsule().strokeBorder(accent.opacity(0.45), lineWidth: 0.9))
                }
                .padding(14)
            }
            .frame(height: isShort ? 124 : 144)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(accent.opacity(0.45), lineWidth: 1.2))
            .padding(.horizontal, 20)

            // 3 Theme Mode Cards
            HStack(spacing: 9) {
                ForEach(AppThemeMode.allCases) { mode in
                    let active = settings.themeMode == mode
                    let fillCol: Color = mode == .oled ? .black : (mode == .dark ? Color(hex: "1C1C22") : Color(hex: "F5F5F7"))
                    let fgCol: Color = mode == .light ? .black : .white
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.85)) {
                            settings.themeMode = mode
                        }
                    } label: {
                        VStack(spacing: 5) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(fillCol)
                                    .frame(height: isShort ? 44 : 50)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(active ? accent : Color.primary.opacity(0.14), lineWidth: active ? 2.2 : 0.7)
                                    )
                                Image(systemName: mode.systemImage)
                                    .font(.system(size: 14.5, weight: .semibold))
                                    .foregroundStyle(active ? accent : fgCol.opacity(0.65))
                            }
                            Text(mode.title)
                                .font(ThemePalette.uiFont(12, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? primary : secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.horizontal, 20)

            // 5x2 Accent Palette Grid (Includes true Red!)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 10) {
                ForEach(AppAccentPalette.allCases) { pal in
                    let active = !settings.autoAccentFromWallpaper && settings.accentPalette == pal
                    Button {
                        Haptics.selection()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                            settings.selectAccentPalette(pal)
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(pal.color)
                                .frame(width: isShort ? 28 : 32, height: isShort ? 28 : 32)
                                .overlay(
                                    Circle()
                                        .strokeBorder(primary, lineWidth: active ? 2.2 : 0)
                                        .padding(-3)
                                )
                            if active {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .black))
                                    .foregroundStyle((pal == .titanium || pal == .amber) ? .black : .white)
                            }
                        }
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))
            .padding(.horizontal, 20)

            // Haptics Strength
            VStack(spacing: 7) {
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
                .onChange(of: settings.hapticsStrength) { _, _ in Haptics.medium() }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))
            .padding(.horizontal, 20)

            Spacer(minLength: 4)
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
                    .font(ThemePalette.uiFont(11.8))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func onbToggleRow(symbol: String, title: String, sub: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: [accent], size: 29)
            Toggle(isOn: isOn) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(ThemePalette.uiFont(14.2, weight: .semibold))
                        .foregroundStyle(primary)
                        .lineLimit(1)
                    Text(sub)
                        .font(ThemePalette.uiFont(11.5))
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)
                }
            }
            .tint(accent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func go(to next: Int) {
        let clamped = max(0, min(totalSteps - 1, next))
        goingForward = clamped > step
        withAnimation(stepAnimation) {
            step = clamped
        }
    }

    private func finish() {
        Haptics.success()
        withAnimation(.easeInOut(duration: 0.34)) {
            settings.hasCompletedOnboarding = true
        }
    }
}
