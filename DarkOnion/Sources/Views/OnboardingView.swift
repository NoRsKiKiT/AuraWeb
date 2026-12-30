import SwiftUI

/// 5-stage product showcase onboarding highlighting Aura Web's core strengths & features.
/// Pure button-driven: zero horizontal swipes, zero vertical scroll, zero shake gestures.
struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var browser: BrowserStore
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared

    private let totalSteps = 5
    @State private var step: Int = 0
    @State private var forward: Bool = true

    private var isLight: Bool { settings.themeMode == .light }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var accent: Color { wpTheme.activeAccent }
    private var cardFill: Color {
        isLight ? Color.white.opacity(0.86) : Color(hex: "111319").opacity(0.82)
    }
    private var hairline: Color {
        isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.10)
    }

    private var anim: Animation {
        settings.reducedMotionOverride ? .easeOut(duration: 0.14) : .spring(response: 0.36, dampingFraction: 0.90)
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
                stageBackdrop(w: w, h: h)

                VStack(alignment: .leading, spacing: 0) {
                    // Top header: step counter + Skip
                    HStack(spacing: 12) {
                        HStack(spacing: 5) {
                            ForEach(0..<totalSteps, id: \.self) { idx in
                                Capsule()
                                    .fill(idx <= step ? stepAccentColor(idx) : primary.opacity(0.18))
                                    .frame(width: idx == step ? 24 : 7, height: 4)
                            }
                        }
                        .animation(anim, value: step)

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
                        } else {
                            Text("5 / 5")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(secondary)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, compact ? 12 : 18)

                    // 5-Step Feature Showcase Stage
                    ZStack(alignment: .topLeading) {
                        switch step {
                        case 0: stage1Welcome(compact: compact).id("st0").transition(screenTransition)
                        case 1: stage2AuraBlock(compact: compact).id("st1").transition(screenTransition)
                        case 2: stage3TorNetwork(compact: compact).id("st2").transition(screenTransition)
                        case 3: stage4SmartFeatures(compact: compact).id("st3").transition(screenTransition)
                        default: stage5Style(compact: compact).id("st4").transition(screenTransition)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()

                    // Bottom Action Bar
                    HStack(spacing: 10) {
                        if step > 0 {
                            Button {
                                Haptics.light()
                                navigate(to: step - 1)
                            } label: {
                                Text(L10n.t("Назад", "Back"))
                                    .font(ThemePalette.uiFont(14.5, weight: .semibold))
                                    .foregroundStyle(primary)
                                    .padding(.horizontal, 18)
                                    .frame(height: compact ? 48 : 52)
                                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(cardFill))
                                    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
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
                                Text(ctaTitle)
                                    .font(ThemePalette.uiFont(compact ? 15 : 16, weight: .bold))
                                    .lineLimit(1)
                                Image(systemName: step < totalSteps - 1 ? "arrow.right" : "checkmark")
                                    .font(.system(size: 13.5, weight: .bold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: compact ? 48 : 52)
                            .background(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .fill(stepAccentColor(step))
                            )
                            .shadow(color: stepAccentColor(step).opacity(0.32), radius: 10, y: 4)
                        }
                        .buttonStyle(LiquidPressStyle())
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
                    .padding(.bottom, compact ? 14 : 22)
                }
                .frame(maxWidth: contentW, maxHeight: .infinity)
            }
            .frame(width: w, height: h)
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    private var ctaTitle: String {
        switch step {
        case 0: return L10n.t("Посмотреть фишки", "Explore Features")
        case 4: return L10n.t("Открыть Aura Web", "Launch Aura Web")
        default: return L10n.t("Далее", "Continue")
        }
    }

    private func stepAccentColor(_ idx: Int) -> Color {
        switch idx {
        case 0: return accent
        case 1: return Color(hex: "28CD41")
        case 2: return Color(hex: "7C3AED")
        case 3: return Color(hex: "0EA5E9")
        default: return accent
        }
    }

    private func stageBackdrop(w: CGFloat, h: CGFloat) -> some View {
        let tint = stepAccentColor(step)
        return ZStack {
            (isLight ? Color(hex: "F3F5FA") : Color.black)
            RadialGradient(
                colors: [tint.opacity(isLight ? 0.14 : 0.28), .clear],
                center: UnitPoint(x: 0.15, y: 0.10),
                startRadius: 20,
                endRadius: max(w, h) * 0.72
            )
            .animation(.easeInOut(duration: 0.35), value: step)
            Image(WallpaperOption.cobaltGlass.rawValue)
                .resizable()
                .scaledToFill()
                .frame(width: w, height: h)
                .clipped()
                .overlay(tint.opacity(isLight ? 0.20 : 0.45).blendMode(.color))
                .opacity(isLight ? 0.14 : 0.24)
        }
        .ignoresSafeArea()
    }

    // MARK: - Stage 1: Welcome & Language

    private func stage1Welcome(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 16 : 22) {
            Spacer(minLength: 8)

            HStack(spacing: 14) {
                Image(settings.selectedAppIcon.previewAsset)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: compact ? 62 : 72, height: compact ? 62 : 72)
                    .clipShape(RoundedRectangle(cornerRadius: compact ? 16 : 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: compact ? 16 : 18, style: .continuous).strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8))
                VStack(alignment: .leading, spacing: 3) {
                    Text("AURA WEB")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundStyle(accent)
                        .tracking(1.3)
                    Text("V 1.0 • iPhone")
                        .font(ThemePalette.uiFont(12.5, weight: .medium))
                        .foregroundStyle(secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.t("Браузер без\nрекламы и слежки.", "Private browsing,\nrebuilt for iPhone."))
                    .font(ThemePalette.uiFont(compact ? 33 : 38, weight: .bold))
                    .foregroundStyle(primary)
                    .lineSpacing(-1)
                    .tracking(-0.8)
                Text(L10n.t(
                    "Всё в одном: блокировка Aura Block, стабильный Tor с VPN и мостами, мгновенный перевод и защита Face ID.",
                    "All in one: Aura Block filtering, Tor with VPN & bridges, instant translation, and Face ID security."
                ))
                .font(ThemePalette.uiFont(compact ? 14 : 15, weight: .medium))
                .foregroundStyle(secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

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
                                .font(ThemePalette.uiFont(14.5, weight: active ? .bold : .semibold))
                                .foregroundStyle(active ? .white : primary)
                            Spacer(minLength: 0)
                            if active {
                                Image(systemName: "checkmark").font(.system(size: 11.5, weight: .bold)).foregroundStyle(.white)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(active ? accent : cardFill))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(active ? accent : hairline, lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Stage 2: Aura Block Showcase

    private func stage2AuraBlock(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 18) {
            Spacer(minLength: 6)

            stageTag("SHIELD", Color(hex: "28CD41"))
            Text(L10n.t("Aura Block режет\nлишнее мгновенно.", "Aura Block stops\nclutter at the source."))
                .font(ThemePalette.uiFont(compact ? 29 : 33, weight: .bold))
                .foregroundStyle(primary)
                .tracking(-0.7)

            // Feature Pill Showcase Grid
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                featureBadge("nosign", [Color(hex: "FF3B30"), Color(hex: "FF6B4A")], L10n.t("Баннеры и реклама", "Ads & Banners"))
                featureBadge("rectangle.on.rectangle.slash", [Color(hex: "F97316"), Color(hex: "FB923C")], L10n.t("Попап-вкладки", "Popup Tabs"))
                featureBadge("eye.slash.fill", [Color(hex: "5856D6"), Color(hex: "8B5CF6")], L10n.t("Трекеры и куки", "Trackers"))
                featureBadge("cpu.fill", [Color(hex: "28CD41"), Color(hex: "34C759")], L10n.t("Криптомайнеры", "Crypto Miners"))
            }

            VStack(spacing: 0) {
                toggleRow("checkmark.shield.fill", [Color(hex: "28CD41"), Color(hex: "34C759")],
                          L10n.t("Aura Block Premium", "Aura Block Premium"), adBlockBinding)
                Divider().overlay(hairline).padding(.leading, 52)
                toggleRow("arrow.uturn.left.circle.fill", [Color(hex: "F97316"), Color(hex: "FB923C")],
                          L10n.t("Анти-редирект вкладок", "Anti-redirect tabs"), $settings.antiRedirectEnabled)
                Divider().overlay(hairline).padding(.leading, 52)
                toggleRow("hand.raised.fill", [Color(hex: "5856D6"), Color(hex: "8B5CF6")],
                          L10n.t("Анти-фингерпринт и GPC", "Anti-fingerprint & GPC"), $settings.blockFingerprinting)
            }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            Spacer(minLength: 6)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Stage 3: Tor + VPN & Smart Bridges

    private func stage3TorNetwork(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 18) {
            Spacer(minLength: 6)

            stageTag("TOR NETWORK", Color(hex: "7C3AED"))
            Text(L10n.t("Tor работает с VPN\nи без него.", "Tor adapts to VPN\nand direct networks."))
                .font(ThemePalette.uiFont(compact ? 29 : 33, weight: .bold))
                .foregroundStyle(primary)
                .tracking(-0.7)

            // Visual Hop Chain Diagram
            HStack(spacing: 6) {
                hopNode("iphone", L10n.t("iPhone", "iPhone"), Color(hex: "007AFF"))
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(secondary)
                hopNode(tor.isExternalVPNActive ? "shield.fill" : "antenna.radiowaves.left.and.right",
                        tor.isExternalVPNActive ? "VPN" : L10n.t("Мост", "Bridge"),
                        Color(hex: "7C3AED"))
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(secondary)
                hopNode("network", "Tor", Color(hex: "A855F7"))
                Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(secondary)
                hopNode("globe", ".onion", Color(hex: "28CD41"))
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            // Mode Picker Card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.t("РЕЖИМ ПОДКЛЮЧЕНИЯ", "CONNECTION MODE"))
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(secondary)
                        .tracking(0.6)
                    Spacer()
                    Text(tor.isExternalVPNActive ? L10n.t("VPN активен", "VPN active") : L10n.t("Без VPN", "No VPN"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(tor.isExternalVPNActive ? Color(hex: "28CD41") : secondary)
                }

                let modes: [(TorMode, String)] = [
                    (.auto, L10n.t("Авто", "Auto")),
                    (.vpnDirect, "VPN"),
                    (.bridges, L10n.t("Мосты", "Bridges")),
                    (.snowflake, "Snow")
                ]
                HStack(spacing: 6) {
                    ForEach(modes, id: \.0.rawValue) { m, title in
                        let active = settings.torMode == m
                        Button {
                            Haptics.selection()
                            withAnimation(anim) { settings.torMode = m }
                        } label: {
                            Text(title)
                                .font(ThemePalette.uiFont(12.5, weight: active ? .bold : .semibold))
                                .foregroundStyle(active ? .white : primary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(active ? Color(hex: "7C3AED") : primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Divider().overlay(hairline)
                Toggle(L10n.t("Автоподключение Tor при запуске", "Connect Tor on launch"), isOn: $settings.autoConnectTor)
                    .font(ThemePalette.uiFont(14, weight: .medium))
                    .tint(Color(hex: "7C3AED"))
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            Spacer(minLength: 6)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Stage 4: Standout Features Showcase

    private func stage4SmartFeatures(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 14 : 18) {
            Spacer(minLength: 6)

            stageTag("FEATURES", Color(hex: "0EA5E9"))
            Text(L10n.t("Всё нужное —\nпрямо под рукой.", "Power tools,\nbuilt right in."))
                .font(ThemePalette.uiFont(compact ? 29 : 33, weight: .bold))
                .foregroundStyle(primary)
                .tracking(-0.7)

            VStack(spacing: 0) {
                showcaseRow("translate", [Color(hex: "5856D6"), Color(hex: "8B5CF6")],
                            L10n.t("Перевод в 1 тап", "1-Tap Translation"),
                            L10n.t("Переводит сайты и комиксы прямо на фото", "Translates sites & comic speech bubbles"))
                Divider().overlay(hairline).padding(.leading, 56)
                showcaseRow("arrow.down.circle.fill", [Color(hex: "0284C7"), Color(hex: "38BDF8")],
                            L10n.t("Скачивание в оригинале", "Original Quality Downloads"),
                            L10n.t("Видео из плеера и фото по удержанию", "Videos from player & long-press photos"))
                Divider().overlay(hairline).padding(.leading, 56)
                showcaseRow("faceid", [Color(hex: "EC4899"), Color(hex: "F43F5E")],
                            L10n.t("Частные вкладки и папка", "Private Tabs & Vault"),
                            L10n.t("Локальное шифрование AES-256 и Face ID", "AES-256 encrypted storage under Face ID"))
                Divider().overlay(hairline).padding(.leading, 56)
                showcaseRow("eye.slash.circle.fill", [Color(hex: "F59E0B"), Color(hex: "FBBF24")],
                            L10n.t("Скрыть элементы", "Hide Elements"),
                            L10n.t("Убирай мешающие блоки в два нажатия", "Remove distracting banners on any page"))
            }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            Spacer(minLength: 6)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Stage 5: Style & Ready

    private func stage5Style(compact: Bool) -> some View {
        let paletteRow: [AppAccentPalette] = [.iosBlue, .crimson, .emerald, .amethyst, .orange]

        return VStack(alignment: .leading, spacing: compact ? 14 : 18) {
            Spacer(minLength: 6)

            stageTag("APPEARANCE", accent)
            Text(L10n.t("Выбери свой стиль\nи запускай.", "Pick your look\nand launch."))
                .font(ThemePalette.uiFont(compact ? 29 : 33, weight: .bold))
                .foregroundStyle(primary)
                .tracking(-0.7)

            HStack(spacing: 10) {
                ForEach(AppThemeMode.allCases) { mode in
                    let active = settings.themeMode == mode
                    Button {
                        Haptics.selection()
                        withAnimation(anim) { settings.themeMode = mode }
                    } label: {
                        VStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(mode == .light ? Color(hex: "F2F2F7") : (mode == .dark ? Color(hex: "1C1C24") : Color.black))
                                .frame(height: compact ? 58 : 70)
                                .overlay(
                                    VStack(spacing: 5) {
                                        Capsule().fill(accent).frame(width: 24, height: 5)
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(mode == .light ? Color.black.opacity(0.14) : Color.white.opacity(0.22))
                                            .frame(width: 38, height: 5)
                                    }
                                )
                                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(active ? accent : hairline, lineWidth: active ? 2.2 : 0.7))
                            Text(mode.title)
                                .font(ThemePalette.uiFont(12.5, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? accent : primary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(L10n.t("АКЦЕНТ (СИНИЙ ПО УМОЛЧАНИЮ)", "ACCENT (BLUE DEFAULT)"))
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(secondary)
                        .tracking(0.5)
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
                                Circle().fill(pal.color).frame(width: 36, height: 36)
                                if active {
                                    Circle().strokeBorder(primary, lineWidth: 2.3).frame(width: 44, height: 44)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            HStack(spacing: 8) {
                Text(L10n.t("Отклик", "Haptics"))
                    .font(ThemePalette.uiFont(14, weight: .semibold))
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
                            .background(Capsule().fill(active ? accent : primary.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(13)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardFill))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))

            Spacer(minLength: 6)
        }
        .padding(.horizontal, 22)
    }

    // MARK: - Helpers

    private var screenTransition: AnyTransition {
        if settings.reducedMotionOverride { return .opacity }
        return .asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)
        )
    }

    private func stageTag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .heavy, design: .monospaced))
            .foregroundStyle(color)
            .tracking(1.1)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(isLight ? 0.12 : 0.20)))
    }

    private func featureBadge(_ symbol: String, _ colors: [Color], _ title: String) -> some View {
        HStack(spacing: 8) {
            TelegramSquircleIcon(symbol: symbol, colors: colors, size: 28, preserveOriginalColor: true)
            Text(title)
                .font(ThemePalette.uiFont(12.5, weight: .semibold))
                .foregroundStyle(primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(cardFill))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(hairline, lineWidth: 0.7))
    }

    private func hopNode(_ symbol: String, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 4) {
            ZStack {
                Circle().fill(color.opacity(isLight ? 0.14 : 0.22)).frame(width: 34, height: 34)
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
            }
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(primary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func toggleRow(_ symbol: String, _ colors: [Color], _ title: String, _ binding: Binding<Bool>) -> some View {
        HStack(spacing: 11) {
            TelegramSquircleIcon(symbol: symbol, colors: colors, size: 28, preserveOriginalColor: true)
            Toggle(title, isOn: binding)
                .font(ThemePalette.uiFont(14, weight: .semibold))
                .tint(Color(hex: "28CD41"))
        }
        .padding(.vertical, 10)
    }

    private func showcaseRow(_ symbol: String, _ colors: [Color], _ title: String, _ sub: String) -> some View {
        HStack(spacing: 12) {
            TelegramSquircleIcon(symbol: symbol, colors: colors, size: 32, preserveOriginalColor: true)
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title).font(ThemePalette.uiFont(14.5, weight: .bold)).foregroundStyle(primary)
                Text(sub).font(ThemePalette.uiFont(12)).foregroundStyle(secondary).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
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
