import SwiftUI

struct BottomLiquidBar: View {
    let metrics: DeviceMetrics
    @ObservedObject var store: BrowserStore
    @ObservedObject var tor: TorManager
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @ObservedObject private var telemetry = LiveBrowserTelemetry.shared
    let onVoiceTap: () -> Void
    let onOpenTorSheet: () -> Void
    var onSwitcherDragChanged: ((CGFloat) -> Void)? = nil
    var onSwitcherDragEnded: ((CGFloat, CGFloat) -> Void)? = nil
    var onOpenTabsOverview: (() -> Void)? = nil

    @State private var capsuleDragX: CGFloat = 0
    @State private var capsuleDragY: CGFloat = 0
    @State private var dragAxis: Axis? = nil
    @State private var crossedSwipeThreshold = false

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var iconTint: Color { isLight ? Color(hex: "1C1C1E") : .white }
    private var isOnHomePage: Bool { store.activeTab?.url == nil }
    private var isPrivateScope: Bool { store.activeScope == .incognito }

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

    private var auraRimColor: Color {
        if tor.phase.isConnected { return ThemePalette.online.opacity(0.58) }
        if tor.phase.isConnecting { return ThemePalette.warning.opacity(0.55) }
        if case .error = tor.phase { return ThemePalette.danger.opacity(0.58) }
        if isPrivateScope { return Color(hex: "818CF8").opacity(0.60) }
        if tor.isExternalVPNActive { return wpTheme.activeAccent.opacity(0.52) }
        return wpTheme.hasWallpaperTint ? wpTheme.activeAccent.opacity(0.32) : Color.white.opacity(isLight ? 0.0 : 0.14)
    }

    var body: some View {
        let collapsed = settings.autoHideBarOnScroll && telemetry.isBarCollapsed && !isOnHomePage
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
        .padding(.horizontal, collapsed ? max(metrics.horizontalPadding, 76) : metrics.horizontalPadding)
        .padding(.bottom, collapsed ? max(4, metrics.bottomBarPaddingBottom - 10) : metrics.bottomBarPaddingBottom)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: collapsed)
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: store.isHideElementMode)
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
            .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride))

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
            .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride))
        }
    }

    private func normalBar(collapsed: Bool) -> some View {
        let dragScale: CGFloat = collapsed ? 0.99 : max(0.96, 1.0 - abs(capsuleDragY) / 1100.0)
        return HStack(spacing: collapsed ? 0 : (metrics.isCompact ? 9 : 11)) {
            // LEFT: Back Button (smoothly collapses out into mini-capsule mode)
            if !collapsed {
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
                    .frame(width: metrics.bottomBarButtonSize, height: metrics.bottomBarButtonSize)
                }
                .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride))
                .disabled(isOnHomePage)
                .transition(.scale(scale: 0.72).combined(with: .opacity))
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
            }

            // CENTER: Floating Address & Tor Capsule (Mini-capsule on scroll, Rubber-band Swipe L/R tabs, Interactive Up overview, Down search)
            ZStack(alignment: .bottom) {
                LiquidGlassBackground(shape: Capsule(), tintOpacity: settings.glassOpacity, interactive: true)
                    .overlay(
                        Capsule()
                            .strokeBorder(auraRimColor, lineWidth: tor.phase.isConnected || tor.phase.isConnecting ? 1.15 : 0.65)
                            .animation(Motion.smooth(reduced: settings.reducedMotionOverride), value: tor.phase.isConnected)
                            .animation(Motion.smooth(reduced: settings.reducedMotionOverride), value: isPrivateScope)
                    )
                    .shadow(
                        color: tor.phase.isConnected ? ThemePalette.online.opacity(0.20) : Color.clear,
                        radius: tor.phase.isConnected ? 10 : 0,
                        y: 2
                    )

                if !isOnHomePage && settings.showLoadingBarOnCapsule {
                    let showProgress = store.isLoading || (telemetry.loadProgress > 0.02 && telemetry.loadProgress < 1.0)
                    GeometryReader { geo in
                        let clamped = max(0.03, min(1.0, telemetry.loadProgress))
                        Capsule()
                            .fill(wpTheme.activeAccent.opacity(0.92))
                            .frame(width: max(8, geo.size.width * clamped), height: 2.2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 2.2)
                    .padding(.horizontal, collapsed ? 16 : 20)
                    .padding(.bottom, 1.5)
                    .opacity(showProgress ? 1 : 0)
                    .animation(Motion.progress(reduced: settings.reducedMotionOverride), value: telemetry.loadProgress)
                    .animation(Motion.smooth(reduced: settings.reducedMotionOverride), value: showProgress)
                    .allowsHitTesting(false)
                }

                HStack(spacing: collapsed ? 0 : 4) {
                    if !collapsed {
                        Button {
                            Haptics.light()
                            withAnimation(Motion.popover(reduced: settings.reducedMotionOverride)) {
                                store.showShieldMenu.toggle()
                            }
                        } label: {
                            OnionShieldGlyph(statusColor: statusDotColor, size: 21, isLight: isLight, pulsing: tor.phase.isConnecting)
                                .symbolEffect(.bounce, value: store.shieldPulseSeq)
                                .frame(width: 38, height: metrics.bottomBarCapsuleHeight - 4)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride))
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                        .contextMenu {
                            Button(tor.phase.isConnected ? L10n.t("Выключить Tor", "Disconnect Tor") : L10n.t("Включить Tor", "Connect Tor"),
                                   systemImage: "power") {
                                tor.toggleConnection()
                            }
                            Button(L10n.t("Управление Tor", "Tor Control"), systemImage: "slider.horizontal.3") { onOpenTorSheet() }
                            Button(L10n.t("Мосты и пинг", "Bridges & Ping"), systemImage: "antenna.radiowaves.left.and.right") { store.showBridgesSheet = true }
                        }
                    }

                    Button {
                        if collapsed {
                            Haptics.soft()
                            withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                telemetry.isBarCollapsed = false
                            }
                            return
                        }
                        Haptics.selection()
                        store.showShieldMenu = false
                        store.addressInput = store.activeTab?.urlString ?? ""
                        withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                            store.isEditingAddress = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if collapsed {
                                Spacer(minLength: 0)
                                Circle()
                                    .fill(statusDotColor)
                                    .frame(width: 6, height: 6)
                            }
                            if isPrivateScope && !isOnHomePage {
                                Image(systemName: "eyeglasses")
                                    .font(.system(size: collapsed ? 10.5 : 11.5, weight: .semibold))
                                    .foregroundStyle(Color(hex: "818CF8"))
                            }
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
                                .font(ThemePalette.uiFont(collapsed ? 13 : (metrics.isCompact ? 15 : 16), weight: isOnHomePage ? .regular : .medium))
                                .foregroundStyle(isOnHomePage ? ThemePalette.secondaryText(highContrast: settings.highContrastText) : iconTint)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, collapsed ? 14 : 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride, pressedScale: 0.985))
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
                            store.closeAllTabs(in: store.activeScope, groupID: store.activeGroupID)
                        }
                    }

                    // Safari-style A文 translation indicator when active on page
                    if !collapsed && !isOnHomePage && store.isPageTranslated {
                        Menu {
                            Button {
                                Haptics.selection()
                                let code = store.activeTranslatedLanguage.isEmpty ? settings.translationTarget.rawValue : store.activeTranslatedLanguage
                                store.translatePageCommand?(code)
                            } label: {
                                Label(L10n.t("Показать оригинал", "Show Original"), systemImage: "arrow.uturn.backward")
                            }

                            Menu {
                                ForEach(TranslationLanguage.allCases) { lang in
                                    Button {
                                        Haptics.selection()
                                        settings.translationTarget = lang
                                        store.translatePageCommand?(lang.rawValue)
                                    } label: {
                                        if settings.translationTarget == lang {
                                            Label(lang.title, systemImage: "checkmark")
                                        } else {
                                            Text(lang.title)
                                        }
                                    }
                                }
                            } label: {
                                Label(L10n.t("Язык перевода", "Translation Language"), systemImage: "globe")
                            }

                            Button {
                                Haptics.selection()
                                let next = !settings.translateImagesOnPage
                                settings.translateImagesOnPage = next
                                store.setTranslateImagesCommand?(next)
                            } label: {
                                Label(
                                    L10n.t("Переводить картинки", "Translate Images"),
                                    systemImage: settings.translateImagesOnPage ? "checkmark.circle.fill" : "photo"
                                )
                            }
                        } label: {
                            Text("A文")
                                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(wpTheme.activeAccent))
                                .contentShape(Capsule())
                        }
                        .transition(.scale(scale: 0.72).combined(with: .opacity))
                    }

                    if !collapsed {
                        Group {
                            if isOnHomePage {
                                Button {
                                    Haptics.light()
                                    onVoiceTap()
                                } label: {
                                    Image(systemName: "mic")
                                        .font(.system(size: metrics.isCompact ? 16 : 17.5, weight: .medium))
                                        .foregroundStyle(iconTint.opacity(0.86))
                                        .frame(width: 40, height: metrics.bottomBarCapsuleHeight - 4)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride))
                            } else if store.isLoading {
                                Button {
                                    Haptics.light()
                                    store.stopCommand?()
                                    store.isLoading = false
                                    telemetry.loadProgress = 0
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(iconTint.opacity(0.85))
                                        .frame(width: 40, height: metrics.bottomBarCapsuleHeight - 4)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride))
                            } else {
                                Button {
                                    Haptics.light()
                                    store.showShieldMenu = false
                                    store.reloadCommand?()
                                } label: {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 15, weight: .medium))
                                        .foregroundStyle(iconTint.opacity(0.82))
                                        .frame(width: 36, height: metrics.bottomBarCapsuleHeight - 4)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride))
                            }
                        }
                        .transition(.scale(scale: 0.75).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, collapsed ? 2 : 6)
                .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: store.isPageTranslated)
            }
            .frame(height: collapsed ? 36 : metrics.bottomBarCapsuleHeight)
            .scaleEffect(dragScale)
            .offset(x: capsuleDragX, y: dragAxis == .vertical ? max(-24, min(20, capsuleDragY * 0.22)) : 0)
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { v in
                        let dx = v.translation.width
                        let dy = v.translation.height
                        if dragAxis == nil {
                            if abs(dy) > 10 || abs(dx) > 10 {
                                dragAxis = abs(dy) > abs(dx) * 1.1 ? .vertical : .horizontal
                            }
                        }
                        guard let axis = dragAxis else { return }
                        if axis == .vertical {
                            capsuleDragX = 0
                            capsuleDragY = max(-180, min(60, dy))
                            if dy < 0, let onChanged = onSwitcherDragChanged {
                                let p = min(1.0, max(0.0, (-dy) / 165.0))
                                onChanged(p)
                            }
                            let hit = dy < -56 || dy > 44
                            if hit && !crossedSwipeThreshold {
                                crossedSwipeThreshold = true
                                Haptics.soft()
                            } else if !hit && crossedSwipeThreshold {
                                crossedSwipeThreshold = false
                            }
                        } else if settings.swipeBarSwitchesTabs {
                            capsuleDragY = 0
                            let wantsNext = dx < 0
                            let canMove = store.canSwitchTabByOffset(wantsNext ? 1 : -1)
                            // Smooth rubber-band damping at edges (first/last tab)
                            let factor: CGFloat = canMove ? 0.44 : 0.16
                            capsuleDragX = max(-72, min(72, dx * factor))
                            let hit = canMove && abs(dx) > 50
                            if hit && !crossedSwipeThreshold {
                                crossedSwipeThreshold = true
                                Haptics.soft()
                            } else if !hit && crossedSwipeThreshold {
                                crossedSwipeThreshold = false
                            }
                        }
                    }
                    .onEnded { v in
                        let dx = v.translation.width
                        let dy = v.translation.height
                        let pdx = v.predictedEndTranslation.width
                        let pdy = v.predictedEndTranslation.height
                        let finishedAxis = dragAxis
                        dragAxis = nil
                        crossedSwipeThreshold = false

                        withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                            capsuleDragX = 0
                            capsuleDragY = 0
                        }

                        if finishedAxis == .vertical {
                            if dy < 0, let onEnded = onSwitcherDragEnded {
                                let p = min(1.0, max(0.0, (-dy) / 165.0))
                                let predP = min(1.3, max(0.0, (-pdy) / 165.0))
                                onEnded(p, predP)
                            } else if dy < -46 || pdy < -95 {
                                Haptics.medium()
                                if let onOpenTabsOverview {
                                    onOpenTabsOverview()
                                } else {
                                    withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                        store.showTabsOverview = true
                                    }
                                }
                            } else if dy > 44 || pdy > 90 {
                                Haptics.light()
                                store.showTabSearch = true
                            }
                        } else if finishedAxis == .horizontal && settings.swipeBarSwitchesTabs && (abs(dx) > 50 || abs(pdx) > 105) {
                            let goNext = (abs(pdx) > abs(dx) ? pdx : dx) < 0
                            if store.canSwitchTabByOffset(goNext ? 1 : -1) {
                                Haptics.selection()
                                withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                    store.switchTabByOffset(goNext ? 1 : -1)
                                }
                            } else {
                                Haptics.soft()
                            }
                        }
                    }
            )

            // RIGHT: Tabs Button (smoothly collapses out into mini-capsule mode)
            if !collapsed {
                let realTabCount = store.visibleBadgeCount
                Button {
                    Haptics.medium()
                    if let onOpenTabsOverview {
                        onOpenTabsOverview()
                    } else {
                        withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                            store.showTabsOverview = true
                        }
                    }
                } label: {
                    ZStack {
                        LiquidGlassBackground(shape: Circle(), tintOpacity: settings.glassOpacity, interactive: true)
                        Image(systemName: "square.on.square")
                            .font(.system(size: metrics.isCompact ? 17 : 18.5, weight: .medium))
                            .foregroundStyle(iconTint.opacity(0.94))
                        if realTabCount > 0 {
                            Text(realTabCount > 99 ? "99+" : "\(realTabCount)")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle(isLight ? .white : .black)
                                .contentTransition(.numericText())
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(isPrivateScope ? Color(hex: "818CF8") : iconTint))
                                .offset(x: 13, y: -12)
                                .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: realTabCount)
                        }
                    }
                    .frame(width: metrics.bottomBarButtonSize, height: metrics.bottomBarButtonSize)
                }
                .buttonStyle(LiquidPressStyle(reduced: settings.reducedMotionOverride))
                .transition(.scale(scale: 0.72).combined(with: .opacity))
                .contextMenu {
                    Button(L10n.t("Новая вкладка", "New Tab"), systemImage: "plus") { store.newTab(scope: .regular) }
                    Button(L10n.t("Поиск вкладок", "Search Tabs"), systemImage: "magnifyingglass") { store.showTabSearch = true }
                    Button(L10n.t("Частный доступ", "Private"), systemImage: "eyeglasses") { store.newTab(scope: .incognito) }
                }
            }
        }
    }
}

struct LiquidPressStyle: ButtonStyle {
    var reduced: Bool = false
    var pressedScale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(Motion.press(reduced: reduced), value: configuration.isPressed)
    }
}
