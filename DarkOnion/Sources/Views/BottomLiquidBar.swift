import SwiftUI

struct BottomLiquidBar: View {
    let metrics: DeviceMetrics
    @ObservedObject var store: BrowserStore
    @ObservedObject var tor: TorManager
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    let onVoiceTap: () -> Void
    let onOpenTorSheet: () -> Void

    @State private var capsuleDragX: CGFloat = 0
    @State private var capsuleDragY: CGFloat = 0

    private var isLight: Bool { settings.themeMode == .light }
    private var iconTint: Color { isLight ? Color(hex: "1C1C1E") : .white }

    private var statusDotColor: Color {
        if settings.torMode == .customSocks5 {
            return tor.phase.isConnected ? ThemePalette.online : ThemePalette.warning
        }
        switch tor.phase {
        case .connected: return ThemePalette.online
        case .connecting: return ThemePalette.warning
        case .error: return ThemePalette.danger
        case .disconnected: return tor.isExternalVPNActive ? wpTheme.activeAccent : iconTint.opacity(0.35)
        }
    }

    private var displayAddressText: String {
        guard let url = store.activeTab?.url else {
            return ""
        }
        if settings.showFullURLInBar {
            return url.absoluteString
                .replacingOccurrences(of: "^https?://(www\\.)?", with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        return url.host?.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) ?? url.absoluteString
    }

    private var isOnHomePage: Bool { store.activeTab?.url == nil }

    var body: some View {
        let collapsed = store.isBarCollapsed && !isOnHomePage
        Group {
            if store.isHideElementMode && !isOnHomePage {
                hideElementsBar
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)),
                        removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom))
                    ))
            } else {
                normalBar(collapsed: collapsed)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, metrics.horizontalPadding)
        .padding(.bottom, metrics.bottomBarPaddingBottom)
        .animation(Motion.spring(reduced: settings.reducedMotionOverride), value: collapsed)
        .animation(.spring(response: 0.34, dampingFraction: 0.86), value: store.isHideElementMode)
    }

    private var hideElementsBar: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.light()
                store.finishHideElementsCommand?(false)
                withAnimation(Motion.smooth(reduced: settings.reducedMotionOverride)) {
                    store.isHideElementMode = false
                    store.hideElementsHiddenCount = 0
                }
                store.showToast(L10n.t("Скрытия отменены", "Changes reverted"), symbol: "arrow.uturn.backward", style: .info)
            } label: {
                ZStack {
                    LiquidGlassBackground(shape: Circle(), tintOpacity: settings.glassOpacity, interactive: true)
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(iconTint.opacity(0.92))
                }
                .frame(width: metrics.bottomBarButtonSize, height: metrics.bottomBarButtonSize)
            }
            .buttonStyle(LiquidPressStyle())

            HStack(spacing: 7) {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(wpTheme.activeAccent)
                Text(
                    store.hideElementsHiddenCount > 0
                        ? L10n.t("Скрыто: \(store.hideElementsHiddenCount)", "Hidden: \(store.hideElementsHiddenCount)")
                        : L10n.t("Нажмите на элемент", "Tap an element")
                )
                .font(ThemePalette.uiFont(14, weight: .semibold))
                .foregroundStyle(iconTint.opacity(0.92))
                .lineLimit(1)
                .contentTransition(.numericText())
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: metrics.bottomBarCapsuleHeight)
            .background(
                LiquidGlassBackground(shape: Capsule(), tintOpacity: settings.glassOpacity, interactive: false)
                    .overlay(
                        Capsule()
                            .strokeBorder(wpTheme.activeAccent.opacity(0.55), lineWidth: 1.0)
                    )
            )

            Button {
                Haptics.success()
                let hidden = store.hideElementsHiddenCount
                store.finishHideElementsCommand?(true)
                withAnimation(Motion.smooth(reduced: settings.reducedMotionOverride)) {
                    store.isHideElementMode = false
                    store.hideElementsHiddenCount = 0
                }
                if hidden > 0 {
                    store.showToast(L10n.t("Скрыто элементов: \(hidden)", "Hidden items: \(hidden)"), symbol: "checkmark.circle.fill", style: .success)
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [wpTheme.activeAccent.opacity(0.88), wpTheme.activeAccent],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: wpTheme.activeAccent.opacity(0.45), radius: 10, y: 4)
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: metrics.bottomBarButtonSize, height: metrics.bottomBarButtonSize)
            }
            .buttonStyle(LiquidPressStyle())
        }
    }

    private var auraRimColor: Color {
        if tor.phase.isConnected { return ThemePalette.online.opacity(0.58) }
        if tor.phase.isConnecting { return ThemePalette.warning.opacity(0.55) }
        if case .error = tor.phase { return ThemePalette.danger.opacity(0.58) }
        if store.activeScope == .incognito { return Color(hex: "818CF8").opacity(0.60) }
        if tor.isExternalVPNActive { return wpTheme.activeAccent.opacity(0.52) }
        return wpTheme.hasWallpaperTint ? wpTheme.activeAccent.opacity(0.32) : Color.white.opacity(isLight ? 0.0 : 0.14)
    }

    private func normalBar(collapsed: Bool) -> some View {
        HStack(spacing: metrics.isCompact ? 9 : 11) {
            // LEFT: Back Button (non-clickable on Home page)
            Button {
                guard !isOnHomePage else { return }
                Haptics.light()
                if store.canGoBack { store.goBackCommand?() }
                else { store.openHomePage() }
            } label: {
                ZStack {
                    LiquidGlassBackground(shape: Circle(), tintOpacity: settings.glassOpacity, interactive: !isOnHomePage)
                    Image(systemName: "chevron.left")
                        .font(.system(size: metrics.isCompact ? 17 : 19, weight: .medium))
                        .foregroundStyle(iconTint.opacity(isOnHomePage ? 0.22 : (store.canGoBack ? 0.94 : 0.68)))
                }
                .frame(width: collapsed ? 38 : metrics.bottomBarButtonSize, height: collapsed ? 38 : metrics.bottomBarButtonSize)
            }
            .buttonStyle(LiquidPressStyle())
            .disabled(isOnHomePage)
            .contextMenu {
                if !isOnHomePage {
                    if store.canGoForward { Button(L10n.t("Вперёд", "Forward"), systemImage: "chevron.right") { store.goForwardCommand?() } }
                    Button(L10n.t("На главную", "Home"), systemImage: "house") { store.openHomePage() }
                    Button(L10n.t("Настройки сайта", "Site Settings"), systemImage: "slider.horizontal.3") { store.showPerSiteSheet = true }
                    Button(L10n.t("Оффлайн-архив", "Offline Archive"), systemImage: "tray.full") { store.showOfflineArchive = true }
                    Button(L10n.t("История", "History"), systemImage: "clock") { store.showHistorySheet = true }
                    Button(L10n.t("Загрузки", "Downloads"), systemImage: "arrow.down.circle") { store.showDownloadsSheet = true }
                }
            }

            // CENTER: Floating Address & Tor Capsule (Swipe L/R tabs, Up overview, Down tab search!)
            ZStack(alignment: .bottom) {
                LiquidGlassBackground(shape: Capsule(), tintOpacity: settings.glassOpacity, interactive: true)
                    .overlay(
                        Capsule()
                            .strokeBorder(auraRimColor, lineWidth: tor.phase.isConnected || tor.phase.isConnecting ? 1.15 : 0.65)
                            .animation(.easeInOut(duration: 0.45), value: tor.phase.isConnected)
                    )
                    .shadow(
                        color: tor.phase.isConnected ? ThemePalette.online.opacity(0.20) : Color.clear,
                        radius: tor.phase.isConnected ? 10 : 0,
                        y: 2
                    )

                if !isOnHomePage && settings.showLoadingBarOnCapsule && store.isLoading && store.loadProgress > 0.02 && store.loadProgress < 0.99 {
                    GeometryReader { geo in
                        Capsule()
                            .fill(wpTheme.activeAccent.opacity(0.92))
                            .frame(width: max(8, geo.size.width * store.loadProgress), height: 2.2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 2.2)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 1.5)
                    .allowsHitTesting(false)
                }

                HStack(spacing: 4) {
                    Button {
                        Haptics.light()
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                            store.showShieldMenu.toggle()
                        }
                    } label: {
                        OnionShieldGlyph(statusColor: statusDotColor, size: collapsed ? 18 : 21, isLight: isLight, pulsing: tor.phase.isConnecting)
                            .symbolEffect(.bounce, value: store.shieldPulseSeq)
                            .frame(width: 38, height: 42)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(LiquidPressStyle())
                    .contextMenu {
                        Button(tor.phase.isConnected ? L10n.t("Выключить Tor", "Disconnect Tor") : L10n.t("Включить Tor", "Connect Tor"),
                               systemImage: "power") {
                            tor.toggleConnection()
                        }
                        Button(L10n.t("Управление Tor", "Tor Control"), systemImage: "slider.horizontal.3") { onOpenTorSheet() }
                        Button(L10n.t("Мосты и пинг", "Bridges & Ping"), systemImage: "antenna.radiowaves.left.and.right") { store.showBridgesSheet = true }
                    }

                    Button {
                        Haptics.selection()
                        store.showShieldMenu = false
                        store.addressInput = store.activeTab?.urlString ?? ""
                        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: settings.reducedMotionOverride ? 0.12 : 0.28)) {
                            store.isEditingAddress = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if !isOnHomePage, let scheme = store.activeTab?.url?.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                                let isOnion = store.activeTab?.url?.host?.lowercased().hasSuffix(".onion") == true
                                if isOnion {
                                    Image(systemName: "lock.shield.fill")
                                        .font(.system(size: collapsed ? 10 : 11, weight: .semibold))
                                        .foregroundStyle(Color(hex: "9B7BFF"))
                                } else if scheme == "https" && store.activePageHasOnlySecureContent {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: collapsed ? 10 : 11, weight: .semibold))
                                        .foregroundStyle(ThemePalette.secondaryText(highContrast: settings.highContrastText).opacity(0.85))
                                } else {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: collapsed ? 10 : 11, weight: .semibold))
                                        .foregroundStyle(ThemePalette.warning)
                                }
                            }
                            Text(displayAddressText)
                                .font(ThemePalette.uiFont(collapsed ? 13.5 : (metrics.isCompact ? 15 : 16), weight: isOnHomePage ? .regular : .medium))
                                .foregroundStyle(isOnHomePage ? ThemePalette.secondaryText(highContrast: settings.highContrastText) : iconTint)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(L10n.t("Вставить и перейти", "Paste & Go"), systemImage: "doc.on.clipboard") {
                            let raw = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !raw.isEmpty else {
                                store.showToast(L10n.t("Буфер пуст", "Clipboard is empty"), symbol: "doc.on.clipboard", style: .info)
                                return
                            }
                            Haptics.light()
                            store.openInput(raw)
                        }
                        if let rawURL = store.activeTab?.url {
                            Button(L10n.t("Скопировать ссылку", "Copy Clean Link"), systemImage: "doc.on.doc") {
                                let clean = settings.stripTrackingParams ? URLSanitizer.stripTrackingParameters(from: rawURL) : rawURL
                                ClipboardGuard.copySensitive(clean.absoluteString, expiresIn: 60)
                                Haptics.success()
                                store.showToast(L10n.t("Ссылка скопирована", "Link copied"), symbol: "doc.on.doc", style: .success)
                            }
                        }
                        Divider()
                        if let currentTab = store.activeTab {
                            Button(L10n.t("Закрыть вкладку", "Close Tab"), systemImage: "xmark", role: .destructive) {
                                Haptics.medium()
                                store.closeTab(currentTab)
                            }
                        }
                        Button(L10n.t("Закрыть все вкладки", "Close All Tabs"), systemImage: "trash", role: .destructive) {
                            Haptics.warning()
                            store.closeAllTabs(in: store.activeScope)
                        }
                    }

                    if isOnHomePage {
                        Button {
                            Haptics.light()
                            onVoiceTap()
                        } label: {
                            Image(systemName: "mic")
                                .font(.system(size: metrics.isCompact ? 16 : 17.5, weight: .medium))
                                .foregroundStyle(iconTint.opacity(0.86))
                                .frame(width: 40, height: 42)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(LiquidPressStyle())
                    } else if store.isLoading {
                        Button {
                            Haptics.light()
                            store.stopCommand?()
                            store.isLoading = false
                            store.loadProgress = 0
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(iconTint.opacity(0.85))
                                .frame(width: 40, height: 42)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(LiquidPressStyle())
                    } else {
                        Button {
                            Haptics.light()
                            store.showShieldMenu = false
                            store.reloadCommand?()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(iconTint.opacity(0.82))
                                .frame(width: 38, height: 42)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(LiquidPressStyle())
                    }
                }
                .padding(.horizontal, 6)
            }
            .frame(height: collapsed ? 38 : metrics.bottomBarCapsuleHeight)
            .offset(x: capsuleDragX * 0.25, y: capsuleDragY * 0.16)
            .simultaneousGesture(
                DragGesture(minimumDistance: 32)
                    .onChanged { v in
                        guard settings.swipeBarSwitchesTabs else { return }
                        if abs(v.translation.width) > 12 || abs(v.translation.height) > 12 {
                            capsuleDragX = v.translation.width; capsuleDragY = v.translation.height
                        }
                    }
                    .onEnded { v in
                        let dx = v.translation.width, dy = v.translation.height
                        withAnimation(Motion.spring(reduced: settings.reducedMotionOverride)) { capsuleDragX = 0; capsuleDragY = 0 }
                        if dy < -56 && abs(dy) > abs(dx) {
                            Haptics.medium(); store.showTabsOverview = true
                        } else if dy > 52 && abs(dy) > abs(dx) {
                            Haptics.light(); store.showTabSearch = true
                        } else if settings.swipeBarSwitchesTabs && abs(dx) > 64 && abs(dx) > abs(dy) {
                            store.switchTabByOffset(dx < 0 ? 1 : -1)
                        }
                    }
            )

            // RIGHT: Tabs Button (shows count only for real open webpage tabs)
            let realTabCount = store.tabs(for: store.activeScope == .vault ? .regular : store.activeScope).filter { $0.url != nil }.count
            Button {
                Haptics.medium(); store.showTabsOverview = true
            } label: {
                ZStack {
                    LiquidGlassBackground(shape: Circle(), tintOpacity: settings.glassOpacity, interactive: true)
                    Image(systemName: "square.on.square")
                        .font(.system(size: collapsed ? 16 : (metrics.isCompact ? 17 : 18.5), weight: .medium))
                        .foregroundStyle(iconTint.opacity(0.94))
                    if realTabCount > 0 {
                        Text(realTabCount > 99 ? "99+" : "\(realTabCount)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(isLight ? .white : .black)
                            .contentTransition(.numericText())
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(iconTint))
                            .offset(x: collapsed ? 11 : 13, y: collapsed ? -10 : -12)
                            .animation(.spring(response: 0.30, dampingFraction: 0.78), value: realTabCount)
                    }
                }
                .frame(width: collapsed ? 38 : metrics.bottomBarButtonSize, height: collapsed ? 38 : metrics.bottomBarButtonSize)
            }
            .buttonStyle(LiquidPressStyle())
            .contextMenu {
                Button(L10n.t("Новая вкладка", "New Tab"), systemImage: "plus") { store.newTab(scope: .regular) }
                Button(L10n.t("Поиск вкладок", "Search Tabs"), systemImage: "magnifyingglass") { store.showTabSearch = true }
                Button(L10n.t("Частный доступ", "Private"), systemImage: "eyeglasses") { store.newTab(scope: .incognito) }
            }
        }
    }
}

struct LiquidPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.82), value: configuration.isPressed)
    }
}
