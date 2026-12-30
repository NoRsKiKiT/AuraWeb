import SwiftUI

struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var browser: BrowserStore
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    private let totalSteps = 4
    @State private var step: Int = 0
    @State private var goingForward: Bool = true
    @State private var ambientBreath: Bool = false
    @Namespace private var langNS

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var hairline: Color { isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.09) }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var accent: Color { wpTheme.activeAccent }

    private var transitionAnim: Animation {
        settings.reducedMotionOverride
            ? .easeOut(duration: 0.16)
            : .spring(response: 0.42, dampingFraction: 0.88)
    }

    private var stepTransition: AnyTransition {
        if settings.reducedMotionOverride { return .opacity }
        return .asymmetric(
            insertion: .move(edge: goingForward ? .trailing : .leading)
                .combined(with: .opacity),
            removal: .move(edge: goingForward ? .leading : .trailing)
                .combined(with: .opacity)
        )
    }

    private var adBlockEnabledBinding: Binding<Bool> {
        Binding(
            get: { settings.adBlockMode != .off },
            set: { enabled in
                Haptics.selection()
                settings.adBlockMode = enabled ? .premium : .off
            }
        )
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let isCompact = h < 720
            let maxW: CGFloat = w >= 680 ? 480 : w

            VStack(spacing: 0) {
                // Ultra-clean Editorial Progress Rail (NO swipes, pure button control)
                HStack(spacing: 14) {
                    Text(String(format: "%02d", step + 1))
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(accent)
                        .contentTransition(.numericText())

                    GeometryReader { barGeo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(isLight ? Color.black.opacity(0.09) : Color.white.opacity(0.12))
                                .frame(height: 3)
                            Capsule()
                                .fill(accent)
                                .frame(
                                    width: max(12, barGeo.size.width * CGFloat(step + 1) / CGFloat(totalSteps)),
                                    height: 3
                                )
                        }
                    }
                    .frame(height: 3)
                    .animation(transitionAnim, value: step)

                    if step < totalSteps - 1 {
                        Button {
                            Haptics.soft()
                            finish()
                        } label: {
                            Text(L10n.t("Пропустить", "Skip"))
                                .font(ThemePalette.uiFont(13, weight: .medium))
                                .foregroundStyle(secondary)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Text(String(format: "%02d", totalSteps))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(secondary)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, isCompact ? 12 : 18)
                .frame(maxWidth: maxW)

                // Pure button-driven stage: ZERO TabView, ZERO swipes, ZERO vertical scroll
                ZStack {
                    switch step {
                    case 0:
                        posterWelcomeStage(isCompact: isCompact)
                            .id("onb-0")
                            .transition(stepTransition)
                    case 1:
                        shieldProtectionStage(isCompact: isCompact)
                            .id("onb-1")
                            .transition(stepTransition)
                    case 2:
                        routingNetworkStage(isCompact: isCompact)
                            .id("onb-2")
                            .transition(stepTransition)
                    default:
                        personalStyleStage(isCompact: isCompact)
                            .id("onb-3")
                            .transition(stepTransition)
                    }
                }
                .frame(maxWidth: maxW, maxHeight: .infinity)
                .clipped()

                // Anchored Footer Action Bar
                HStack(spacing: 12) {
                    if step > 0 {
                        Button {
                            Haptics.light()
                            go(to: step - 1)
                        } label: {
                            Image(systemName: "arrow.left")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(primary)
                                .frame(width: isCompact ? 50 : 56, height: isCompact ? 50 : 56)
                                .background(Circle().fill(surface))
                                .overlay(Circle().strokeBorder(hairline, lineWidth: 0.8))
                        }
                        .buttonStyle(LiquidPressStyle())
                        .transition(.scale(scale: 0.86).combined(with: .opacity))
                    }

                    Button {
                        if step < totalSteps - 1 {
                            Haptics.medium()
                            go(to: step + 1)
                        } else {
                            finish()
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Text(step < totalSteps - 1
                                 ? L10n.t("Далее", "Continue")
                                 : L10n.t("Открыть Aura Web", "Open Aura Web"))
                                .font(ThemePalette.uiFont(isCompact ? 15.5 : 16.5, weight: .bold))
                                .contentTransition(.opacity)
                            Image(systemName: step < totalSteps - 1 ? "arrow.right" : "checkmark")
                                .font(.system(size: 14.5, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: isCompact ? 50 : 56)
                        .background(
                            Capsule()
                                .fill(settings.accentPalette == .titanium
                                      ? (isLight ? Color(hex: "1C1C1E") : Color(hex: "3A3A44"))
                                      : accent)
                                .shadow(color: accent.opacity(isLight ? 0.24 : 0.36), radius: 14, y: 6)
                        )
                    }
                    .buttonStyle(LiquidPressStyle())
                }
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, isCompact ? 14 : 24)
                .frame(maxWidth: maxW)
                .animation(transitionAnim, value: step)
            }
            .frame(width: w, height: h)
            .background {
                ZStack {
                    bg
                    // Sculptural ambient radial wash tuned to active accent (defaults to iOS Blue)
                    RadialGradient(
                        colors: [accent.opacity(isLight ? 0.14 : 0.26), .clear],
                        center: UnitPoint(x: 0.5, y: ambientBreath ? 0.22 : 0.16),
                        startRadius: 10,
                        endRadius: min(w, h) * 0.85
                    )
                    .animation(.easeInOut(duration: 0.45), value: accent)
                }
                .ignoresSafeArea()
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
        .onAppear {
            if !settings.reducedMotionOverride {
                withAnimation(.easeInOut(duration: 3.4).repeatForever(autoreverses: true)) {
                    ambientBreath = true
                }
            }
        }
    }

    // MARK: - Step 0: Editorial Welcome Poster

    private func posterWelcomeStage(isCompact: Bool) -> some View {
        VStack(spacing: isCompact ? 16 : 24) {
            Spacer(minLength: 4)

            // Luminous App Icon Medallion
            ZStack {
                Circle()
                    .strokeBorder(accent.opacity(isLight ? 0.16 : 0.24), lineWidth: 1)
                    .frame(width: isCompact ? 132 : 162, height: isCompact ? 132 : 162)
                    .scaleEffect(ambientBreath ? 1.04 : 0.96)
                Circle()
                    .fill(accent.opacity(isLight ? 0.10 : 0.18))
                    .frame(width: isCompact ? 104 : 128, height: isCompact ? 104 : 128)
                    .blur(radius: 22)

                Image(settings.selectedAppIcon.previewAsset)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: isCompact ? 80 : 96, height: isCompact ? 80 : 96)
                    .clipShape(RoundedRectangle(cornerRadius: isCompact ? 21 : 25, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: isCompact ? 21 : 25, style: .continuous)
                            .strokeBorder(Color.white.opacity(isLight ? 0.55 : 0.20), lineWidth: 0.9)
                    )
                    .shadow(color: Color.black.opacity(isLight ? 0.14 : 0.48), radius: 22, y: 10)
            }

            VStack(spacing: 8) {
                Text("Aura Web")
                    .font(ThemePalette.uiFont(isCompact ? 34 : 40, weight: .bold))
                    .foregroundStyle(primary)
                    .tracking(-0.8)

                Text(L10n.t("Быстрый приватный браузер с Tor и Aura Block.", "Fast private browser with Tor and Aura Block."))
                    .font(ThemePalette.uiFont(isCompact ? 14.5 : 15.5, weight: .medium))
                    .foregroundStyle(secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            // Minimalist Language Segmented Pill
            HStack(spacing: 4) {
                ForEach(AppLanguage.allCases) { lang in
                    let active = settings.language == lang
                    Button {
                        Haptics.selection()
                        withAnimation(transitionAnim) {
                            settings.language = lang
                        }
                    } label: {
                        Text(lang.title)
                            .font(ThemePalette.uiFont(14, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? .white : primary.opacity(0.75))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background {
                                if active {
                                    Capsule()
                                        .fill(accent)
                                        .matchedGeometryEffect(id: "langActive", in: langNS)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(Capsule().fill(surface))
            .overlay(Capsule().strokeBorder(hairline, lineWidth: 0.7))
            .frame(maxWidth: 260)

            // Clean Hairline Editorial Summary (NO heavy nested boxes!)
            VStack(spacing: 0) {
                editorialRow("shield.checkered", accent,
                             L10n.t("Aura Block без рекламы и окон", "Aura Block against ads & popups"))
                Divider().overlay(hairline).padding(.leading, 56)
                editorialRow("network", accent,
                             L10n.t("Tor с авто-подбором мостов и VPN", "Tor with smart bridges & VPN"))
                Divider().overlay(hairline).padding(.leading, 56)
                editorialRow("lock.fill", accent,
                             L10n.t("Локальное шифрование и Face ID", "Local encryption & Face ID"))
            }
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
            .padding(.horizontal, 24)

            Spacer(minLength: 4)
        }
    }

    // MARK: - Step 1: Aura Block Protection

    private func shieldProtectionStage(isCompact: Bool) -> some View {
        VStack(spacing: isCompact ? 18 : 26) {
            Spacer(minLength: 4)

            ZStack {
                Circle()
                    .fill(accent.opacity(isLight ? 0.10 : 0.20))
                    .frame(width: isCompact ? 116 : 142, height: isCompact ? 116 : 142)
                    .blur(radius: 26)
                Circle()
                    .fill(surface)
                    .frame(width: isCompact ? 86 : 104, height: isCompact ? 86 : 104)
                    .overlay(Circle().strokeBorder(accent.opacity(0.35), lineWidth: 1.2))
                Image(systemName: settings.adBlockMode == .off ? "shield.slash.fill" : "checkmark.shield.fill")
                    .font(.system(size: isCompact ? 38 : 46, weight: .semibold))
                    .foregroundStyle(settings.adBlockMode == .off ? secondary : accent)
                    .contentTransition(.symbolEffect(.replace))
            }

            VStack(spacing: 8) {
                Text(L10n.t("Чистый веб без слежки", "Clean Web, Zero Trackers"))
                    .font(ThemePalette.uiFont(isCompact ? 27 : 31, weight: .bold))
                    .foregroundStyle(primary)
                    .multilineTextAlignment(.center)
                    .tracking(-0.5)

                Text(L10n.t("Настрой защиту сейчас — любой пункт можно поменять позже.", "Pick your protection defaults now and adjust anytime."))
                    .font(ThemePalette.uiFont(14, weight: .medium))
                    .foregroundStyle(secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            VStack(spacing: 0) {
                onboardingToggleRow(
                    symbol: "shield.lefthalf.filled",
                    title: L10n.t("Реклама и трекеры", "Ads & Trackers"),
                    subtitle: "Aura Block Premium",
                    isOn: adBlockEnabledBinding
                )
                Divider().overlay(hairline).padding(.leading, 56)
                onboardingToggleRow(
                    symbol: "arrow.uturn.left.circle.fill",
                    title: L10n.t("Анти-редирект", "Anti-Redirect"),
                    subtitle: L10n.t("Блокирует левые вкладки", "Stops unwanted tabs"),
                    isOn: $settings.antiRedirectEnabled
                )
                Divider().overlay(hairline).padding(.leading, 56)
                onboardingToggleRow(
                    symbol: "hand.raised.fill",
                    title: L10n.t("Анти-фингерпринт", "Anti-Fingerprinting"),
                    subtitle: L10n.t("Защита Canvas, WebGL и куки", "Protects Canvas, WebGL & cookies"),
                    isOn: $settings.blockFingerprinting
                )
            }
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(surface))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
            .padding(.horizontal, 24)

            Spacer(minLength: 4)
        }
    }

    // MARK: - Step 2: Tor & VPN Routing

    private func routingNetworkStage(isCompact: Bool) -> some View {
        VStack(spacing: isCompact ? 16 : 22) {
            Spacer(minLength: 4)

            ZStack {
                ForEach(0..<2, id: \.self) { idx in
                    Circle()
                        .strokeBorder(accent.opacity(idx == 0 ? 0.25 : 0.14), lineWidth: 1)
                        .frame(width: (isCompact ? 96 : 114) + CGFloat(idx * 34),
                               height: (isCompact ? 96 : 114) + CGFloat(idx * 34))
                        .scaleEffect(ambientBreath ? 1.03 : 0.97)
                }
                Circle()
                    .fill(surface)
                    .frame(width: isCompact ? 76 : 90, height: isCompact ? 76 : 90)
                    .overlay(Circle().strokeBorder(accent.opacity(0.4), lineWidth: 1.2))
                Image(systemName: "network")
                    .font(.system(size: isCompact ? 34 : 40, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(spacing: 8) {
                Text(L10n.t("Маршрут Tor и VPN", "Tor & VPN Routing"))
                    .font(ThemePalette.uiFont(isCompact ? 27 : 31, weight: .bold))
                    .foregroundStyle(primary)
                    .tracking(-0.5)

                HStack(spacing: 6) {
                    Circle()
                        .fill(tor.isExternalVPNActive ? ThemePalette.online : secondary.opacity(0.5))
                        .frame(width: 7, height: 7)
                    Text(tor.isExternalVPNActive
                         ? L10n.t("VPN обнаружен — режим «Авто» подстроится", "VPN detected — Auto mode adapts")
                         : L10n.t("Прямое соединение — Tor включается по запросу", "Direct network — Tor starts on demand"))
                        .font(ThemePalette.uiFont(12.5, weight: .medium))
                        .foregroundStyle(secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(surface))
                .overlay(Capsule().strokeBorder(hairline, lineWidth: 0.6))
            }

            // Clean 2x2 Mode Tile Grid
            let modeOptions: [(TorMode, String, String)] = [
                (.auto, L10n.t("Авто", "Auto"), "sparkles"),
                (.vpnDirect, "VPN + Tor", "shield.fill"),
                (.bridges, L10n.t("Мосты", "Bridges"), "antenna.radiowaves.left.and.right"),
                (.snowflake, "Snowflake", "snowflake")
            ]

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(modeOptions, id: \.0.rawValue) { mode, label, sym in
                    let active = settings.torMode == mode
                    Button {
                        Haptics.selection()
                        withAnimation(transitionAnim) {
                            settings.torMode = mode
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: sym)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(active ? .white : accent)
                                .frame(width: 34, height: 34)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(active ? accent : accent.opacity(isLight ? 0.12 : 0.18))
                                )
                            Text(label)
                                .font(ThemePalette.uiFont(14, weight: active ? .bold : .semibold))
                                .foregroundStyle(primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(active ? accent.opacity(isLight ? 0.10 : 0.18) : surface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(active ? accent : hairline, lineWidth: active ? 1.2 : 0.7)
                        )
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.horizontal, 24)

            Toggle(isOn: $settings.autoConnectTor) {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(L10n.t("Автоподключение Tor при запуске", "Auto-connect Tor on launch"))
                        .font(ThemePalette.uiFont(14, weight: .medium))
                        .foregroundStyle(primary)
                }
            }
            .tint(accent)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
            .padding(.horizontal, 24)

            Spacer(minLength: 4)
        }
    }

    // MARK: - Step 3: Personal Style & Default Blue

    private func personalStyleStage(isCompact: Bool) -> some View {
        let previewPalettes: [AppAccentPalette] = [.iosBlue, .crimson, .emerald, .amethyst, .orange, .titanium]

        return VStack(spacing: isCompact ? 14 : 20) {
            Spacer(minLength: 2)

            VStack(spacing: 6) {
                Text(L10n.t("Твой стиль", "Your Style"))
                    .font(ThemePalette.uiFont(isCompact ? 27 : 31, weight: .bold))
                    .foregroundStyle(primary)
                    .tracking(-0.5)
                Text(L10n.t("Синий стоит по умолчанию — можно выбрать любой.", "Blue is set by default — pick any color you like."))
                    .font(ThemePalette.uiFont(13.5, weight: .medium))
                    .foregroundStyle(secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }

            // Live Mini Viewport Card
            VStack(spacing: 10) {
                HStack {
                    Text("Aura Web")
                        .font(ThemePalette.uiFont(13, weight: .bold))
                        .foregroundStyle(primary)
                    Spacer()
                    HStack(spacing: 4) {
                        Circle().fill(accent).frame(width: 6, height: 6)
                        Text(settings.accentPalette.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(accent.opacity(isLight ? 0.12 : 0.20)))
                }

                HStack(spacing: 8) {
                    ForEach(0..<4, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(i == 0 ? accent : (isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.09)))
                            .frame(height: 36)
                            .overlay(
                                Image(systemName: ["magnifyingglass", "shield.fill", "network", "lock.fill"][i])
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(i == 0 ? .white : secondary)
                            )
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(accent)
                    Text("auraweb.app")
                        .font(ThemePalette.uiFont(12, weight: .medium))
                        .foregroundStyle(secondary)
                    Spacer()
                    Image(systemName: "square.on.square")
                        .font(.system(size: 11))
                        .foregroundStyle(secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Capsule().fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.08)))
                .overlay(Capsule().strokeBorder(accent.opacity(0.45), lineWidth: 0.7))
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
            .padding(.horizontal, 24)

            // 3 Theme Chips
            HStack(spacing: 10) {
                ForEach(AppThemeMode.allCases) { mode in
                    let active = settings.themeMode == mode
                    Button {
                        Haptics.selection()
                        withAnimation(transitionAnim) {
                            settings.themeMode = mode
                        }
                    } label: {
                        Text(mode.title)
                            .font(ThemePalette.uiFont(13.5, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? .white : primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(active ? accent : surface))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(active ? accent : hairline, lineWidth: 0.7))
                    }
                    .buttonStyle(LiquidPressStyle())
                }
            }
            .padding(.horizontal, 24)

            // Accent Color Circles (Blue first!)
            HStack(spacing: 0) {
                ForEach(previewPalettes) { pal in
                    let active = settings.accentPalette == pal
                    Button {
                        Haptics.selection()
                        withAnimation(transitionAnim) {
                            settings.selectAccentPalette(pal)
                            wpTheme.refresh(for: settings.wallpaper, customPath: settings.customWallpaperPath, fallbackAccent: pal, useWallpaperHue: false)
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(pal.color)
                                .frame(width: 34, height: 34)
                            if active {
                                Circle()
                                    .strokeBorder(primary, lineWidth: 2.2)
                                    .frame(width: 42, height: 42)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 24)

            // Compact Haptics Row
            HStack(spacing: 6) {
                Image(systemName: "waveform")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(accent)
                Text(L10n.t("Отклик", "Haptics"))
                    .font(ThemePalette.uiFont(13.5, weight: .medium))
                    .foregroundStyle(primary)
                Spacer()
                ForEach(HapticsStrength.allCases) { hs in
                    let active = settings.hapticsStrength == hs
                    Button {
                        settings.hapticsStrength = hs
                        if hs != .off { Haptics.medium() }
                    } label: {
                        Text(hs.title)
                            .font(ThemePalette.uiFont(12, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? .white : secondary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(active ? accent : (isLight ? Color.black.opacity(0.06) : Color.white.opacity(0.09))))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(surface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
            .padding(.horizontal, 24)

            Spacer(minLength: 2)
        }
    }

    // MARK: - Helpers

    private func editorialRow(_ symbol: String, _ color: Color, _ title: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
            Text(title)
                .font(ThemePalette.uiFont(14.5, weight: .medium))
                .foregroundStyle(primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 13)
    }

    private func onboardingToggleRow(symbol: String, title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(ThemePalette.uiFont(14.5, weight: .semibold))
                        .foregroundStyle(primary)
                    Text(subtitle)
                        .font(ThemePalette.uiFont(11.5))
                        .foregroundStyle(secondary)
                }
            }
        }
        .tint(accent)
        .padding(.vertical, 12)
    }

    private func go(to target: Int) {
        let clamped = max(0, min(totalSteps - 1, target))
        guard clamped != step else { return }
        goingForward = clamped > step
        withAnimation(transitionAnim) {
            step = clamped
        }
    }

    private func finish() {
        Haptics.success()
        wpTheme.refresh(
            for: settings.wallpaper,
            customPath: settings.customWallpaperPath,
            fallbackAccent: settings.accentPalette,
            useWallpaperHue: settings.autoAccentFromWallpaper
        )
        withAnimation(.easeInOut(duration: 0.28)) {
            settings.hasCompletedOnboarding = true
        }
        if settings.autoConnectTor && !tor.phase.isConnected {
            tor.connect()
        }
    }
}
