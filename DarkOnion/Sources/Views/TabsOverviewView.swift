import SwiftUI

struct TabsOverviewView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var vaultAuth: VaultAuthManager
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @Environment(\.dismiss) private var dismiss
    var isPresented: Bool = true
    var switcherProgress: CGFloat = 1.0
    var onDismiss: (() -> Void)? = nil

    private func closeOverview() {
        if let onDismiss {
            onDismiss()
        } else {
            dismiss()
        }
    }

    @State private var searchText: String = ""
    @State private var showSearchField = false
    @State private var confirmCloseAll = false

    // Tab long-press floating glass menu
    @State private var menuTab: TabItem?

    // Multi-select mode ("Выбрать вкладки")
    @State private var isSelectingTabs = false
    @State private var selectedTabIDs: Set<UUID> = []

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var borderCol: Color { ThemePalette.cardBorder(mode: settings.themeMode) }
    private var blueAccent: Color { wpTheme.activeAccent }

    private var regularTabs: [TabItem] {
        store.tabs(for: .regular).filter { $0.url != nil }
    }

    private var currentVisibleTabs: [TabItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return regularTabs }
        return regularTabs.filter { tab in
            tab.title.lowercased().contains(q) ||
            (tab.urlString?.lowercased().contains(q) ?? false)
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
    }

    var body: some View {
        let p = max(0, min(1, switcherProgress))
        ZStack(alignment: .bottom) {
            bg.ignoresSafeArea()

            // Single smooth regular-tabs grid
            tabsGridView
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Soft top atmospheric fade so floating glass circles stay legible over scrolled cards
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [bg.opacity(0.88), bg.opacity(0.45), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 82)
                .ignoresSafeArea(edges: .top)
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)

            // Floating Liquid Glass Top Controls
            VStack(spacing: 10) {
                headerBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                if showSearchField && !isSelectingTabs {
                    searchFieldBar
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            .opacity(Double(min(1, max(0, (p - 0.12) / 0.82))))
            .offset(y: (1.0 - p) * -12)
            .zIndex(10)

            // Bottom Dock: normal pill OR multi-select close bar
            Group {
                if isSelectingTabs {
                    multiSelectBottomBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    floatingBottomDock
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                }
            }
            .offset(y: (1.0 - p) * 20)
            .opacity(Double(min(1, p * 1.25)))

            // Long-Press Floating Liquid Glass Menu
            if let target = menuTab {
                tabContextMenuOverlay(for: target)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(50)
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
        .confirmationDialog(
            L10n.t("Закрыть все вкладки?", "Close all tabs?"),
            isPresented: $confirmCloseAll,
            titleVisibility: .visible
        ) {
            Button(L10n.t("Закрыть все", "Close All"), role: .destructive) {
                let ids = Set(regularTabs.map(\.id))
                if !ids.isEmpty { store.closeTabs(ids: ids) }
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        }
        .onChange(of: isPresented) { _, showing in
            if !showing {
                menuTab = nil
                isSelectingTabs = false
                selectedTabIDs.removeAll()
                showSearchField = false
                searchText = ""
            }
        }
    }

    // MARK: - Minimal Floating Top Bar (Search left, More right)

    private var headerBar: some View {
        HStack(alignment: .center) {
            if isSelectingTabs {
                Text(L10n.t("Выбрано: \(selectedTabIDs.count)", "Selected: \(selectedTabIDs.count)"))
                    .font(ThemePalette.uiFont(14.5, weight: .semibold))
                    .foregroundStyle(primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(LiquidGlassBackground(shape: Capsule(), tintOpacity: settings.glassOpacity * 0.9, interactive: false))

                Spacer()

                Button {
                    Haptics.selection()
                    withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                        isSelectingTabs = false
                        selectedTabIDs.removeAll()
                    }
                } label: {
                    Text(L10n.t("Готово", "Done"))
                        .font(ThemePalette.uiFont(15, weight: .semibold))
                        .foregroundStyle(blueAccent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(LiquidGlassBackground(shape: Capsule(), tintOpacity: settings.glassOpacity * 0.9, interactive: true))
                }
                .buttonStyle(LiquidPressStyle())
            } else {
                Button {
                    Haptics.selection()
                    withAnimation(Motion.smooth(reduced: settings.reducedMotionOverride)) {
                        showSearchField.toggle()
                    }
                } label: {
                    Image(systemName: showSearchField ? "xmark" : "magnifyingglass")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(showSearchField ? blueAccent : primary)
                        .frame(width: 44, height: 44)
                        .background(LiquidGlassBackground(shape: Circle(), tintOpacity: max(0.60, settings.glassOpacity), interactive: true))
                }
                .buttonStyle(LiquidPressStyle())

                Spacer()

                Menu {
                    if !currentVisibleTabs.isEmpty {
                        Button(L10n.t("Выбрать вкладки", "Select Tabs"), systemImage: "checkmark.circle") {
                            withAnimation(Motion.switcher(reduced: AppSettings.shared.reducedMotionOverride)) {
                                isSelectingTabs = true
                                selectedTabIDs.removeAll()
                            }
                        }
                        Button(L10n.t("Закрыть все вкладки", "Close All Tabs"), systemImage: "trash", role: .destructive) {
                            if settings.confirmCloseAllTabs {
                                confirmCloseAll = true
                            } else {
                                let ids = Set(regularTabs.map(\.id))
                                if !ids.isEmpty { store.closeTabs(ids: ids) }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(primary)
                        .frame(width: 44, height: 44)
                        .background(LiquidGlassBackground(shape: Circle(), tintOpacity: max(0.60, settings.glassOpacity), interactive: true))
                }
            }
        }
    }

    private var searchFieldBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(secondary)
            TextField(L10n.t("Поиск по вкладкам…", "Search tabs…"), text: $searchText)
                .font(ThemePalette.uiFont(14))
                .foregroundStyle(primary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(surface)
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))
        )
    }

    // MARK: - Regular Tabs Grid (clean empty state when zero tabs)

    private var tabsGridView: some View {
        let items = currentVisibleTabs
        return ScrollView(showsIndicators: false) {
            if items.isEmpty {
                let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if isSearching {
                    Text(L10n.t("Ничего не найдено", "No matches"))
                        .font(ThemePalette.uiFont(14, weight: .medium))
                        .foregroundStyle(secondary)
                        .frame(maxWidth: .infinity, minHeight: 220)
                        .contentShape(Rectangle())
                } else {
                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: 420)
                        .contentShape(Rectangle())
                }
            } else {
                LazyVGrid(columns: gridColumns, spacing: 18) {
                    ForEach(items) { tab in
                        TabPreviewCard(
                            tab: tab,
                            isActive: tab.id == store.activeTabID,
                            isSelectionMode: isSelectingTabs,
                            isSelectedInBatch: selectedTabIDs.contains(tab.id),
                            store: store,
                            settings: settings,
                            isLight: isLight,
                            onSelect: {
                                if isSelectingTabs {
                                    guard !tab.isPinned else {
                                        Haptics.warning()
                                        return
                                    }
                                    if selectedTabIDs.contains(tab.id) {
                                        selectedTabIDs.remove(tab.id)
                                    } else {
                                        selectedTabIDs.insert(tab.id)
                                    }
                                    Haptics.selection()
                                } else {
                                    store.selectTab(tab)
                                    closeOverview()
                                }
                            },
                            onLongPressMenu: {
                                guard !isSelectingTabs else { return }
                                Haptics.medium()
                                withAnimation(Motion.switcher(reduced: AppSettings.shared.reducedMotionOverride)) {
                                    menuTab = tab
                                }
                            }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, showSearchField ? 116 : 64)
                .padding(.bottom, 118)
            }
        }
    }

    // MARK: - Minimal Floating Bottom Dock ([+] | [Обычные] | [✓])

    private var floatingBottomDock: some View {
        let count = regularTabs.count
        let pillLabel = count > 0
            ? "\(L10n.t("Обычные", "Tabs")) · \(count)"
            : L10n.t("Обычные", "Tabs")

        return HStack(spacing: 10) {
            // Left: New Tab (+)
            Button {
                Haptics.light()
                store.isEditingAddress = false
                store.showShieldMenu = false
                store.activeScope = .regular
                store.activeGroupID = nil
                store.newTab(scope: .regular, groupID: nil, url: nil, makeActive: true)
                store.addressInput = ""
                closeOverview()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(primary)
                    .frame(width: 50, height: 50)
                    .background(LiquidGlassBackground(shape: Circle(), tintOpacity: max(0.62, settings.glassOpacity), interactive: true))
            }
            .buttonStyle(LiquidPressStyle())

            // Center: Single Regular Tabs Glass Pill
            HStack(spacing: 6) {
                Text(pillLabel)
                    .font(ThemePalette.uiFont(14, weight: .semibold))
                    .foregroundStyle(primary)
                    .lineLimit(1)
                    .contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background {
                LiquidGlassBackground(
                    shape: Capsule(),
                    tintOpacity: max(0.56, settings.glassOpacity * 0.90),
                    interactive: false,
                    specularStrength: 0.95
                )
            }

            // Right: Done (✓)
            Button {
                Haptics.medium()
                store.activeScope = .regular
                store.activeGroupID = nil
                if store.activeTab?.scope != .regular {
                    if let existing = store.tabs(for: .regular).sorted(by: { $0.lastAccessedAt > $1.lastAccessedAt }).first {
                        store.activeTabID = existing.id
                    } else {
                        store.newTab(scope: .regular, groupID: nil, url: nil, makeActive: true)
                    }
                }
                vaultAuth.lockIncognitoOnly()
                store.syncActiveAddress()
                store.saveTabs()
                closeOverview()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(
                        Circle()
                            .fill(blueAccent)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
                    )
            }
            .buttonStyle(LiquidPressStyle())
        }
    }

    private var multiSelectBottomBar: some View {
        let closable = currentVisibleTabs.filter { !$0.isPinned }
        let allSelected = !closable.isEmpty && closable.allSatisfy { selectedTabIDs.contains($0.id) }
        return HStack(spacing: 12) {
            Button {
                Haptics.selection()
                if allSelected {
                    selectedTabIDs.removeAll()
                } else {
                    selectedTabIDs = Set(closable.map(\.id))
                }
            } label: {
                Text(allSelected
                     ? L10n.t("Снять все", "Deselect All")
                     : L10n.t("Выбрать все", "Select All"))
                    .font(ThemePalette.uiFont(14.5, weight: .semibold))
                    .foregroundStyle(primary)
                    .padding(.horizontal, 18)
                    .frame(height: 50)
                    .background(LiquidGlassBackground(shape: Capsule(), tintOpacity: max(0.68, settings.glassOpacity), interactive: true))
            }
            .buttonStyle(LiquidPressStyle())

            Button {
                guard !selectedTabIDs.isEmpty else { return }
                let ids = selectedTabIDs
                withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                    store.closeTabs(ids: ids)
                    selectedTabIDs.removeAll()
                    isSelectingTabs = false
                }
            } label: {
                Text(L10n.t("Закрыть (\(selectedTabIDs.count))", "Close (\(selectedTabIDs.count))"))
                    .font(ThemePalette.uiFont(15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Capsule().fill(selectedTabIDs.isEmpty ? Color.gray.opacity(0.45) : Color(hex: "FF453A")))
            }
            .buttonStyle(LiquidPressStyle())
            .disabled(selectedTabIDs.isEmpty)
        }
    }

    // MARK: - Tab Long-Press Floating Glass Menu

    private func tabContextMenuOverlay(for tab: TabItem) -> some View {
        let liveTab = store.tabs.first(where: { $0.id == tab.id }) ?? tab
        let divColor = isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.12)
        let fg: Color = isLight ? Color(hex: "1C1C1E") : .white
        let hasOtherClosable = store.tabs(for: .regular).contains { $0.id != liveTab.id && !$0.isPinned && $0.url != nil }

        return ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(isLight ? 0.16 : 0.44))
                .ignoresSafeArea()
                .onTapGesture {
                    dismissMenuOverlay()
                }

            VStack(spacing: 14) {
                VStack(spacing: 0) {
                    menuRow(
                        symbol: "link",
                        title: L10n.t("Скопировать ссылку", "Copy Link"),
                        color: liveTab.url != nil ? fg : fg.opacity(0.35),
                        disabled: liveTab.url == nil
                    ) {
                        guard let url = liveTab.url else { return }
                        ClipboardGuard.copySensitive(url.absoluteString, expiresIn: 60)
                        dismissMenuOverlay()
                        store.showToast(L10n.t("Ссылка скопирована", "Link copied"), symbol: "link", style: .success)
                    }
                    Divider().background(divColor).padding(.leading, 50)

                    menuRow(
                        symbol: liveTab.isPinned ? "pin.slash" : "pin",
                        title: liveTab.isPinned ? L10n.t("Открепить вкладку", "Unpin Tab") : L10n.t("Закрепить вкладку", "Pin Tab"),
                        color: fg
                    ) {
                        var copy = liveTab
                        copy.isPinned.toggle()
                        store.updateTab(copy)
                        Haptics.selection()
                        dismissMenuOverlay()
                    }
                    Divider().background(divColor).padding(.leading, 50)

                    menuRow(symbol: "plus.square.on.square", title: L10n.t("Дублировать вкладку", "Duplicate Tab"), color: fg) {
                        store.duplicateTab(liveTab)
                        dismissMenuOverlay()
                    }
                    Divider().background(divColor).padding(.leading, 50)

                    menuRow(symbol: "checkmark.circle", title: L10n.t("Выбрать вкладки", "Select Tabs"), color: fg) {
                        dismissMenuOverlay()
                        withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                            isSelectingTabs = true
                            selectedTabIDs = [liveTab.id]
                        }
                    }
                    Divider().background(divColor)

                    menuRow(
                        symbol: "xmark",
                        title: L10n.t("Закрыть вкладку", "Close Tab"),
                        color: liveTab.isPinned ? Color(hex: "FF453A").opacity(0.35) : Color(hex: "FF453A"),
                        disabled: liveTab.isPinned
                    ) {
                        guard !liveTab.isPinned else { return }
                        dismissMenuOverlay()
                        withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                            store.closeTab(liveTab)
                        }
                    }

                    Divider().background(divColor).padding(.leading, 50)

                    menuRow(
                        symbol: "xmark",
                        title: L10n.t("Закрыть остальные вкладки", "Close Other Tabs"),
                        color: hasOtherClosable ? Color(hex: "FF453A") : Color(hex: "FF453A").opacity(0.35),
                        disabled: !hasOtherClosable
                    ) {
                        guard hasOtherClosable else { return }
                        dismissMenuOverlay()
                        withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                            store.closeOtherTabs(except: liveTab, in: .regular)
                        }
                    }
                }
                .padding(.vertical, 6)
                .frame(width: 278)
                .background {
                    LiquidGlassBackground(
                        shape: RoundedRectangle(cornerRadius: 24, style: .continuous),
                        tintOpacity: isLight ? 0.90 : 0.86,
                        interactive: true,
                        specularStrength: 1.0
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(borderCol, lineWidth: 0.9)
                )
                .shadow(color: .black.opacity(0.42), radius: 30, y: 14)

                HStack(spacing: 8) {
                    Image(systemName: liveTab.isOnion ? "shield.lefthalf.filled" : "globe")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(liveTab.isOnion ? ThemePalette.online : blueAccent)
                    Text(liveTab.title)
                        .font(ThemePalette.uiFont(13, weight: .semibold))
                        .foregroundStyle(fg)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(LiquidGlassBackground(shape: Capsule(), tintOpacity: 0.84, interactive: false))
            }
            .padding(.horizontal, 24)
        }
    }

    private func dismissMenuOverlay() {
        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
            menuTab = nil
        }
    }

    private func menuRow(
        symbol: String,
        title: String,
        color: Color,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 22)
                Text(title)
                    .font(ThemePalette.uiFont(15.5, weight: .regular))
                    .foregroundStyle(color)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 6)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

// MARK: - Tab Preview Card (Real Snapshot + Corner × + Swipe Close + Reliable Long-Press Menu)

private struct TabPreviewCard: View {
    let tab: TabItem
    let isActive: Bool
    let isSelectionMode: Bool
    let isSelectedInBatch: Bool
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    let isLight: Bool
    let onSelect: () -> Void
    let onLongPressMenu: () -> Void

    @State private var dragOffsetX: CGFloat = 0
    @State private var isClosing = false
    @State private var lockedAxis: Axis?
    @State private var isHoldingDown = false

    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var borderCol: Color { ThemePalette.cardBorder(mode: settings.themeMode) }
    private var accent: Color { wpTheme.activeAccent }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let snapshot = store.tabSnapshotNSCache.object(forKey: tab.id as NSUUID) ?? store.tabSnapshots[tab.id] {
                        Image(uiImage: snapshot)
                            .resizable()
                            .scaledToFill()
                    } else {
                        ZStack {
                            LinearGradient(
                                colors: isLight
                                    ? [Color(hex: "E5E7EB"), Color(hex: "D1D5DB")]
                                    : [ThemePalette.surfaceElevated(pureOLED: settings.themeMode == .oled), ThemePalette.surface(mode: settings.themeMode)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            VStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(tab.isOnion ? ThemePalette.online.opacity(0.16) : accent.opacity(0.16))
                                        .frame(width: 44, height: 44)
                                    Image(systemName: tab.isOnion ? "shield.lefthalf.filled" : "globe")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(tab.isOnion ? ThemePalette.online : accent)
                                }
                                Text(tab.hostDisplay)
                                    .font(ThemePalette.uiFont(11, weight: .medium))
                                    .foregroundStyle(secondary)
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                            }
                        }
                    }
                }
                .frame(height: 174)
                .frame(maxWidth: .infinity)
                .clipped()

                // Pin badge (top-left)
                if tab.isPinned {
                    HStack {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color(hex: "FBBF24"))
                            .padding(6)
                            .background(Circle().fill(Color.black.opacity(0.58)))
                        Spacer()
                    }
                    .padding(8)
                }

                // Multi-select checkmark OR Close (×) button
                if isSelectionMode {
                    Image(systemName: isSelectedInBatch ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(isSelectedInBatch ? accent : .white)
                        .background(Circle().fill(isSelectedInBatch ? Color.white : Color.black.opacity(0.35)))
                        .padding(8)
                } else {
                    Button {
                        guard !tab.isPinned else {
                            Haptics.warning()
                            return
                        }
                        withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                            store.closeTab(tab)
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.black.opacity(0.62)))
                    }
                    .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isHoldingDown
                            ? accent
                            : (isSelectedInBatch ? accent : (isActive ? accent.opacity(0.75) : borderCol)),
                        lineWidth: (isHoldingDown || isSelectedInBatch) ? 2.2 : (isActive ? 1.5 : 0.8)
                    )
            )
            .scaleEffect(isHoldingDown ? 0.955 : 1.0)
            .animation(.easeInOut(duration: 0.30), value: isHoldingDown)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture {
                guard !isClosing && abs(dragOffsetX) < 8 else { return }
                onSelect()
            }
            .onLongPressGesture(
                minimumDuration: 0.48,
                maximumDistance: 30,
                pressing: { pressing in
                    if !isSelectionMode && !isClosing {
                        isHoldingDown = pressing
                    }
                },
                perform: {
                    isHoldingDown = false
                    guard !isClosing && abs(dragOffsetX) < 12 else { return }
                    onLongPressMenu()
                }
            )

            VStack(alignment: .leading, spacing: 1.5) {
                Text(tab.title)
                    .font(ThemePalette.uiFont(12.5, weight: .semibold))
                    .foregroundStyle(primary)
                    .lineLimit(1)
                Text(tab.hostDisplay)
                    .font(ThemePalette.uiFont(11))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .background(alignment: dragOffsetX <= 0 ? .trailing : .leading) {
            if !tab.isPinned && abs(dragOffsetX) > 22 {
                Image(systemName: "trash.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(ThemePalette.danger.opacity(min(1.0, abs(dragOffsetX) / 76.0))))
                    .padding(.horizontal, 12)
                    .opacity(min(1.0, abs(dragOffsetX) / 68.0))
                    .scaleEffect(abs(dragOffsetX) > 68 ? 1.06 : 0.85)
            }
        }
        .offset(x: dragOffsetX)
        .opacity(isClosing ? 0 : max(0.22, 1.0 - abs(dragOffsetX) / 220.0))
        .simultaneousGesture(
            DragGesture(minimumDistance: 20, coordinateSpace: .global)
                .onChanged { v in
                    guard !isClosing && !isSelectionMode && !isHoldingDown else { return }
                    let dx = v.translation.width
                    let dy = v.translation.height
                    if lockedAxis == nil {
                        if abs(dx) > 14 || abs(dy) > 14 {
                            lockedAxis = (abs(dx) > abs(dy) * 1.25) ? .horizontal : .vertical
                        }
                    }
                    guard lockedAxis == .horizontal else { return }
                    dragOffsetX = tab.isPinned ? dx * 0.18 : dx
                }
                .onEnded { v in
                    let wasHorizontal = (lockedAxis == .horizontal)
                    lockedAxis = nil
                    guard wasHorizontal, !isClosing, !isSelectionMode else { return }
                    let dx = v.translation.width
                    let pred = v.predictedEndTranslation.width
                    if tab.isPinned {
                        if abs(dx) > 40 { Haptics.warning() }
                        withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) { dragOffsetX = 0 }
                    } else if abs(dx) > 68 || abs(pred) > 125 {
                        isClosing = true
                        let direction: CGFloat = (abs(pred) > abs(dx) ? pred : dx) >= 0 ? 1 : -1
                        Haptics.soft()
                        withAnimation(Motion.snappy(reduced: AppSettings.shared.reducedMotionOverride)) {
                            dragOffsetX = direction * 300
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                            withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                                store.closeTab(tab)
                            }
                        }
                    } else {
                        withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) { dragOffsetX = 0 }
                    }
                }
        )
    }
}
