import SwiftUI

struct TabsOverviewView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var vaultAuth: VaultAuthManager
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @Environment(\.dismiss) private var dismiss
    var onDismiss: (() -> Void)? = nil

    private func closeOverview() {
        if let onDismiss {
            withAnimation(Motion.spring(reduced: settings.reducedMotionOverride)) {
                onDismiss()
            }
        } else {
            dismiss()
        }
    }

    @State private var selectedScope: TabScope = .regular
    @State private var searchText: String = ""
    @State private var showSearchField = false
    @State private var confirmCloseAll = false

    // Smooth continuous horizontal pager state
    @State private var pagerDragOffset: CGFloat = 0
    @State private var isDraggingPager = false

    // Capsule glass switcher state
    @State private var isDraggingCapsule = false
    @State private var capsuleDragOffset: CGFloat = 0

    // Tab long-press floating glass menu
    @State private var menuTab: TabItem?
    @State private var showMoveSubmenu = false

    // Multi-select mode ("Выбрать вкладки")
    @State private var isSelectingTabs = false
    @State private var selectedTabIDs: Set<UUID> = []

    // Only 2 scopes in Tab Group Switcher: Private (Face ID) | Tabs
    private let scopeOrder: [TabScope] = [.incognito, .regular]

    private var isLight: Bool { settings.themeMode == .light }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var borderCol: Color { ThemePalette.cardBorder(mode: settings.themeMode) }
    private var blueAccent: Color { wpTheme.activeAccent }

    private var activeIdx: Int {
        scopeOrder.firstIndex(of: selectedScope) ?? 1
    }

    private func isScopeLocked(_ scope: TabScope) -> Bool {
        guard settings.vaultFaceIDEnabled else { return false }
        return scope == .incognito ? !vaultAuth.isIncognitoUnlocked : false
    }

    private func visibleTabs(for scope: TabScope) -> [TabItem] {
        let base = store.tabs(for: scope).filter { $0.url != nil }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { tab in
            tab.title.lowercased().contains(q) ||
            (tab.urlString?.lowercased().contains(q) ?? false)
        }
    }

    private var currentVisibleTabs: [TabItem] {
        visibleTabs(for: selectedScope)
    }

    private var gridColumns: [GridItem] {
        [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
    }

    private func scopeTitle(_ scope: TabScope) -> String {
        scope == .incognito ? L10n.t("Частный доступ", "Private") : L10n.t("Вкладки", "Tabs")
    }

    private func russianTabsCountLabel(_ count: Int) -> String {
        if settings.language == .en {
            return count == 1 ? "1 tab" : "\(count) tabs"
        }
        let mod100 = count % 100
        let mod10 = count % 10
        let word: String
        if (11...14).contains(mod100) { word = "вкладок" }
        else if mod10 == 1 { word = "вкладка" }
        else if (2...4).contains(mod10) { word = "вкладки" }
        else { word = "вкладок" }
        return "\(count) \(word)"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            bg.ignoresSafeArea()

            // True 2-page interactive horizontal pager extending under floating Liquid Glass top buttons
            GeometryReader { geo in
                let pageW = max(1, geo.size.width)
                let capsuleShift = (capsuleDragOffset / max(1, pageW * 0.44)) * pageW
                let combinedDrag = pagerDragOffset + capsuleShift
                let baseOffset = -CGFloat(activeIdx) * pageW
                let rawOffset = baseOffset + combinedDrag
                let minOffset = -pageW
                let clampedOffset: CGFloat = {
                    if rawOffset > 0 { return rawOffset * 0.25 }
                    if rawOffset < minOffset { return minOffset + (rawOffset - minOffset) * 0.25 }
                    return rawOffset
                }()

                HStack(spacing: 0) {
                    scopePageView(for: .incognito)
                        .frame(width: pageW, height: geo.size.height)
                    scopePageView(for: .regular)
                        .frame(width: pageW, height: geo.size.height)
                }
                .offset(x: clampedOffset)
                .animation(
                    (isDraggingPager || isDraggingCapsule)
                        ? nil
                        : Motion.spring(reduced: settings.reducedMotionOverride),
                    value: activeIdx
                )
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onChanged { value in
                            guard !isSelectingTabs && menuTab == nil else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > abs(dy) * 1.45 else { return }
                            guard isScopeLocked(selectedScope) || currentVisibleTabs.isEmpty else { return }
                            if !isDraggingPager {
                                isDraggingPager = true
                            }
                            pagerDragOffset = dx
                        }
                        .onEnded { value in
                            guard isDraggingPager else { return }
                            let dx = value.translation.width
                            let predicted = value.predictedEndTranslation.width
                            isDraggingPager = false
                            pagerDragOffset = 0
                            if dx < -pageW * 0.22 || predicted < -pageW * 0.35 {
                                switchScope(to: .regular)
                            } else if dx > pageW * 0.22 || predicted > pageW * 0.35 {
                                switchScope(to: .incognito)
                            }
                        }
                )
            }
            .clipped()

            // Soft top atmospheric fade so floating glass circles stay crystal legible over scrolled cards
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

            // Floating Liquid Glass Top Controls (top-left Search | top-right More, matching screenshot 3)
            VStack(spacing: 10) {
                headerBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                if showSearchField && !isScopeLocked(selectedScope) && !isSelectingTabs {
                    searchFieldBar
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            .zIndex(10)

            // Bottom Dock: normal capsule OR multi-select close bar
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

            // Long-Press Floating Liquid Glass Menu
            if let target = menuTab {
                tabContextMenuOverlay(for: target)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(50)
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
        .confirmationDialog(
            L10n.t("Закрыть все вкладки в этой группе?", "Close all tabs in this group?"),
            isPresented: $confirmCloseAll,
            titleVisibility: .visible
        ) {
            Button(L10n.t("Закрыть все", "Close All"), role: .destructive) {
                store.closeAllTabs(in: selectedScope)
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        }
        .onAppear {
            selectedScope = (store.activeScope == .incognito) ? .incognito : .regular
            if selectedScope == .incognito && settings.vaultFaceIDEnabled && !vaultAuth.isIncognitoUnlocked {
                Task { await vaultAuth.authenticateIncognito() }
            }
        }
        .onDisappear {
            if store.activeScope != .incognito {
                vaultAuth.lockIncognitoOnly()
            }
        }
    }

    // MARK: - Minimal Floating Top Bar (matches screenshot 3: Search left, More right)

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
                // Top-left floating Liquid Glass Search circle
                if !isScopeLocked(selectedScope) {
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
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }

                Spacer()

                // Top-right floating Liquid Glass More circle
                Menu {
                    if !currentVisibleTabs.isEmpty {
                        Button(L10n.t("Выбрать вкладки", "Select Tabs"), systemImage: "checkmark.circle") {
                            withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                                isSelectingTabs = true
                                selectedTabIDs.removeAll()
                            }
                        }
                        Button(L10n.t("Закрыть все вкладки здесь", "Close All Tabs Here"), systemImage: "trash", role: .destructive) {
                            if settings.confirmCloseAllTabs {
                                confirmCloseAll = true
                            } else {
                                store.closeAllTabs(in: selectedScope)
                            }
                        }
                    }
                    if selectedScope == .incognito && !isScopeLocked(.incognito) {
                        Divider()
                        Button(L10n.t("Заблокировать сейчас", "Lock Now"), systemImage: "lock.fill") {
                            vaultAuth.lockIncognitoOnly()
                            Haptics.light()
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

    private func switchScope(to target: TabScope) {
        guard target != selectedScope else { return }
        Haptics.selection()
        if selectedScope == .incognito && target != .incognito {
            vaultAuth.lockIncognitoOnly()
        }
        withAnimation(Motion.spring(reduced: settings.reducedMotionOverride)) {
            selectedScope = target
            searchText = ""
            showSearchField = false
            isSelectingTabs = false
            selectedTabIDs.removeAll()
        }
        if target == .incognito && settings.vaultFaceIDEnabled && !vaultAuth.isIncognitoUnlocked {
            Task { await vaultAuth.authenticateIncognito() }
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

    // MARK: - Individual Pager Page

    @ViewBuilder
    private func scopePageView(for scope: TabScope) -> some View {
        if isScopeLocked(scope) {
            scopeLockGateView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let items = visibleTabs(for: scope)
            ScrollView(showsIndicators: false) {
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
                                    showMoveSubmenu = false
                                    withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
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
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Private Face ID Gate

    private var scopeLockGateView: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(surface)
                    .frame(width: 96, height: 96)
                    .overlay(Circle().strokeBorder(borderCol, lineWidth: 0.9))
                Image(systemName: "faceid")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(primary)
            }
            VStack(spacing: 6) {
                Text(L10n.t("Частный доступ", "Private Browsing"))
                    .font(ThemePalette.uiFont(22, weight: .bold))
                    .foregroundStyle(primary)
                Text(L10n.t("Эта группа вкладок защищена \(vaultAuth.biometryLabel).", "This tab group is protected by \(vaultAuth.biometryLabel)."))
                    .font(ThemePalette.uiFont(13.5))
                    .foregroundStyle(secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }
            if let err = vaultAuth.lastError {
                Text(err)
                    .font(ThemePalette.uiFont(12.5))
                    .foregroundStyle(ThemePalette.danger)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            Button {
                Task { _ = await vaultAuth.authenticateIncognito() }
            } label: {
                Label(L10n.t("Открыть через \(vaultAuth.biometryLabel)", "Unlock with \(vaultAuth.biometryLabel)"), systemImage: "lock.open.fill")
                    .font(ThemePalette.uiFont(15, weight: .semibold))
                    .foregroundStyle(isLight ? .white : .black)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 13)
                    .background(Capsule().fill(isLight ? Color.black : Color.white))
            }
            .buttonStyle(LiquidPressStyle())
        }
        .padding(.bottom, 70)
    }

    // MARK: - Safari iOS 27 Floating Bottom Dock ([+] | [Частный доступ | N вкладок] | [✓])

    private var floatingBottomDock: some View {
        HStack(spacing: 10) {
            // Left: New Tab (+) — opens clean Home screen in the current scope (no forced keyboard!)
            Button {
                if isScopeLocked(selectedScope) {
                    Task { _ = await vaultAuth.authenticateIncognito() }
                    return
                }
                Haptics.light()
                store.isEditingAddress = false
                store.showShieldMenu = false
                store.newTab(scope: selectedScope, url: nil, makeActive: true)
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

            // Center: 2-Item Liquid Glass Sliding Switcher (Zero clipping, smooth spring!)
            capsuleScopeSwitcher
                .frame(maxWidth: .infinity)
                .frame(height: 50)

            // Right: Crisp Solid Accent Done (✓) — stays in the selected scope (including Private!)
            Button {
                Haptics.medium()
                if selectedScope == .incognito && !isScopeLocked(.incognito) {
                    store.activeScope = .incognito
                    if store.activeTab?.scope != .incognito {
                        if let existing = store.tabs(for: .incognito).sorted(by: { $0.lastAccessedAt > $1.lastAccessedAt }).first {
                            store.activeTabID = existing.id
                        } else {
                            store.newTab(scope: .incognito, url: nil, makeActive: true)
                        }
                    }
                    store.syncActiveAddress()
                    store.saveTabs()
                } else {
                    store.activeScope = .regular
                    if store.activeTab?.scope != .regular {
                        if let existing = store.tabs(for: .regular).sorted(by: { $0.lastAccessedAt > $1.lastAccessedAt }).first {
                            store.activeTabID = existing.id
                        } else {
                            store.newTab(scope: .regular, url: nil, makeActive: true)
                        }
                    }
                    vaultAuth.lockIncognitoOnly()
                    store.syncActiveAddress()
                    store.saveTabs()
                }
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

    private var capsuleScopeSwitcher: some View {
        let regularCount = store.tabs(for: .regular).filter { $0.url != nil }.count
        let privateCount = store.tabs(for: .incognito).filter { $0.url != nil }.count
        let privateLabel = privateCount > 0 ? "\(L10n.t("Частный", "Private")) (\(privateCount))" : L10n.t("Частный", "Private")
        let labels: [String] = [
            privateLabel,
            russianTabsCountLabel(regularCount)
        ]

        return GeometryReader { geo in
            let inset: CGFloat = 4
            let trackW = max(1, geo.size.width)
            let trackH = geo.size.height
            let segW = (trackW - inset * 2) / 2.0
            let rawOffsetX = inset + CGFloat(activeIdx) * segW - capsuleDragOffset
            let clampedLensX: CGFloat = {
                let minX = inset
                let maxX = inset + segW
                if rawOffsetX < minX { return minX + (rawOffsetX - minX) * 0.16 }
                if rawOffsetX > maxX { return maxX + (rawOffsetX - maxX) * 0.16 }
                return rawOffsetX
            }()

            ZStack(alignment: .leading) {
                LiquidGlassBackground(
                    shape: Capsule(),
                    tintOpacity: max(0.56, settings.glassOpacity * 0.90),
                    interactive: true,
                    specularStrength: isDraggingCapsule ? 1.15 : 0.92
                )

                // Smooth Sliding Glass Lens Pill (Safari iOS 27!)
                Capsule()
                    .fill(
                        isLight
                            ? Color.white.opacity(isDraggingCapsule ? 0.78 : 0.62)
                            : Color.white.opacity(isDraggingCapsule ? 0.24 : 0.16)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: isLight
                                        ? [Color.white.opacity(0.9), Color.black.opacity(0.08)]
                                        : [Color.white.opacity(isDraggingCapsule ? 0.42 : 0.28), Color.white.opacity(0.06), Color.white.opacity(0.16)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                    )
                    .frame(width: segW, height: trackH - inset * 2)
                    .offset(x: clampedLensX)
                    .scaleEffect(y: isDraggingCapsule ? 1.05 : 1.0)
                    .animation(
                        isDraggingCapsule
                            ? nil
                            : Motion.interactive(reduced: settings.reducedMotionOverride),
                        value: activeIdx
                    )
                    .animation(Motion.snappy(reduced: settings.reducedMotionOverride), value: isDraggingCapsule)

                HStack(spacing: 0) {
                    ForEach(0..<2, id: \.self) { idx in
                        let isFocused = (idx == activeIdx)
                        Text(labels[idx])
                            .font(ThemePalette.uiFont(isFocused ? 14 : 13.2, weight: isFocused ? .semibold : .medium))
                            .foregroundStyle(isFocused ? primary : primary.opacity(0.58))
                            .lineLimit(1)
                            .minimumScaleFactor(0.84)
                            .frame(width: segW, height: trackH)
                            .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, inset)
                .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .onTapGesture { location in
                let targetIdx = (location.x < trackW * 0.5) ? 0 : 1
                switchScope(to: scopeOrder[targetIdx])
            }
            .gesture(
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        if !isDraggingCapsule {
                            isDraggingCapsule = true
                            Haptics.soft()
                        }
                        // Dragging RIGHT moves content toward Private (idx 0); drag left moves toward Tabs (idx 1)
                        capsuleDragOffset = -value.translation.width * 0.92
                    }
                    .onEnded { value in
                        let dx = value.translation.width
                        let pred = value.predictedEndTranslation.width
                        let targetIdx: Int
                        if activeIdx == 1 && (dx < -segW * 0.28 || pred < -segW * 0.48) {
                            targetIdx = 0
                        } else if activeIdx == 0 && (dx > segW * 0.28 || pred > segW * 0.48) {
                            targetIdx = 1
                        } else {
                            targetIdx = activeIdx
                        }
                        withAnimation(Motion.interactive(reduced: settings.reducedMotionOverride)) {
                            isDraggingCapsule = false
                            capsuleDragOffset = 0
                        }
                        switchScope(to: scopeOrder[targetIdx])
                    }
            )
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

    // MARK: - Tab Long-Press Floating Glass Menu (Exact Match to Screenshot)

    private func tabContextMenuOverlay(for tab: TabItem) -> some View {
        let liveTab = store.tabs.first(where: { $0.id == tab.id }) ?? tab
        let divColor = isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.12)
        let fg: Color = isLight ? Color(hex: "1C1C1E") : .white
        let targetOtherScope: TabScope = (liveTab.scope == .incognito) ? .regular : .incognito
        let hasOtherClosable = store.tabs(for: liveTab.scope).contains { $0.id != liveTab.id && !$0.isPinned && $0.url != nil }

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
                    Divider().background(divColor).padding(.leading, 50)

                    menuRow(
                        symbol: "arrow.right",
                        title: L10n.t("Переместить вкладку", "Move Tab"),
                        color: fg,
                        trailingChevron: true
                    ) {
                        withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                            showMoveSubmenu.toggle()
                        }
                    }

                    if showMoveSubmenu {
                        menuRow(
                            symbol: targetOtherScope == .incognito ? "eyeglasses" : "square.on.square",
                            title: targetOtherScope == .incognito
                                ? L10n.t("В Частный доступ", "To Private")
                                : L10n.t("В Обычные вкладки", "To Tabs"),
                            color: blueAccent,
                            indent: 20
                        ) {
                            store.moveTabToScope(liveTab, targetScope: targetOtherScope)
                            dismissMenuOverlay()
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
                            store.closeOtherTabs(except: liveTab, in: liveTab.scope)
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
            showMoveSubmenu = false
        }
    }

    private func menuRow(
        symbol: String,
        title: String,
        color: Color,
        trailingChevron: Bool = false,
        indent: CGFloat = 0,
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
                if trailingChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(color.opacity(0.55))
                        .rotationEffect(.degrees(showMoveSubmenu ? 90 : 0))
                }
            }
            .padding(.leading, 18 + indent)
            .padding(.trailing, 18)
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
                    if let snapshot = store.tabSnapshots[tab.id] {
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
            .animation(.easeOut(duration: 0.16), value: isHoldingDown)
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
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) { dragOffsetX = 0 }
                    } else if abs(dx) > 68 || abs(pred) > 125 {
                        isClosing = true
                        let direction: CGFloat = (abs(pred) > abs(dx) ? pred : dx) >= 0 ? 1 : -1
                        Haptics.soft()
                        withAnimation(Motion.snappy(reduced: AppSettings.shared.reducedMotionOverride)) {
                            dragOffsetX = direction * 300
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                                store.closeTab(tab)
                            }
                        }
                    } else {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) { dragOffsetX = 0 }
                    }
                }
        )
    }
}
