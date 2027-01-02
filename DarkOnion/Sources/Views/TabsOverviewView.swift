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

    private enum ActiveTabGroup: Hashable {
        case incognito
        case regular
        case custom(UUID)
    }

    private func closeOverview() {
        if let onDismiss {
            withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                onDismiss()
            }
        } else {
            dismiss()
        }
    }

    @State private var selectedGroup: ActiveTabGroup = .regular
    @State private var searchText: String = ""
    @State private var showSearchField = false
    @State private var confirmCloseAll = false
    @State private var showCreateGroupAlert = false
    @State private var newGroupName = ""
    @State private var renamingGroup: TabGroupItem? = nil
    @State private var renameGroupText = ""
    @Namespace private var groupNS

    // Smooth continuous horizontal pager state
    @State private var pagerDragOffset: CGFloat = 0
    @State private var isDraggingPager = false

    // Tab long-press floating glass menu
    @State private var menuTab: TabItem?
    @State private var showMoveSubmenu = false

    // Multi-select mode ("Выбрать вкладки")
    @State private var isSelectingTabs = false
    @State private var selectedTabIDs: Set<UUID> = []

    // Dynamic Safari-style groups: Private | Regular | User Custom Groups (NO Tor group!)
    private var groupOrder: [ActiveTabGroup] {
        [.incognito, .regular] + store.tabGroups.map { .custom($0.id) }
    }

    private var selectedScope: TabScope {
        selectedGroup == .incognito ? .incognito : .regular
    }

    private var selectedCustomGroupID: UUID? {
        if case .custom(let id) = selectedGroup { return id }
        return nil
    }

    private func groupTitle(for group: ActiveTabGroup) -> String {
        switch group {
        case .incognito: return L10n.t("Частный доступ", "Private")
        case .regular: return L10n.t("Обычные", "Tabs")
        case .custom(let id):
            return store.tabGroups.first(where: { $0.id == id })?.name ?? L10n.t("Группа", "Group")
        }
    }

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var borderCol: Color { ThemePalette.cardBorder(mode: settings.themeMode) }
    private var blueAccent: Color { wpTheme.activeAccent }

    private var activeIdx: Int {
        groupOrder.firstIndex(of: selectedGroup) ?? 1
    }

    private func isGroupLocked(_ group: ActiveTabGroup) -> Bool {
        guard settings.vaultFaceIDEnabled else { return false }
        return group == .incognito ? !vaultAuth.isIncognitoUnlocked : false
    }

    private func visibleTabs(for group: ActiveTabGroup) -> [TabItem] {
        let base: [TabItem]
        switch group {
        case .incognito:
            base = store.tabs(for: .incognito, groupID: nil).filter { $0.url != nil }
        case .regular:
            base = store.tabs(for: .regular, groupID: nil).filter { $0.url != nil }
        case .custom(let gid):
            base = store.tabs(for: .regular, groupID: gid).filter { $0.url != nil }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { tab in
            tab.title.lowercased().contains(q) ||
            (tab.urlString?.lowercased().contains(q) ?? false)
        }
    }

    private var currentVisibleTabs: [TabItem] {
        visibleTabs(for: selectedGroup)
    }

    private var gridColumns: [GridItem] {
        [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
    }

    var body: some View {
        let p = max(0, min(1, switcherProgress))
        let groups = groupOrder
        let currentIdx = min(activeIdx, max(0, groups.count - 1))

        ZStack(alignment: .bottom) {
            bg.ignoresSafeArea()

            // Dynamic interactive horizontal pager (Частный доступ | Обычные | Пользовательские группы)
            GeometryReader { geo in
                let pageW = max(1, geo.size.width)
                let baseOffset = -CGFloat(currentIdx) * pageW
                let rawOffset = baseOffset + pagerDragOffset
                let minOffset = -pageW * CGFloat(max(0, groups.count - 1))
                let clampedOffset: CGFloat = {
                    if rawOffset > 0 { return rawOffset * 0.25 }
                    if rawOffset < minOffset { return minOffset + (rawOffset - minOffset) * 0.25 }
                    return rawOffset
                }()

                HStack(spacing: 0) {
                    ForEach(groups, id: \.self) { grp in
                        scopePageView(for: grp)
                            .frame(width: pageW, height: geo.size.height)
                    }
                }
                .offset(x: clampedOffset)
                .animation(
                    isDraggingPager ? nil : Motion.switcher(reduced: settings.reducedMotionOverride),
                    value: selectedGroup
                )
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 24)
                        .onChanged { value in
                            guard isPresented && !isSelectingTabs && menuTab == nil else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > abs(dy) * 1.45 else { return }
                            guard isGroupLocked(selectedGroup) || currentVisibleTabs.isEmpty else { return }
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
                            if (dx < -pageW * 0.22 || predicted < -pageW * 0.35), currentIdx < groups.count - 1 {
                                switchGroup(to: groups[currentIdx + 1])
                            } else if (dx > pageW * 0.22 || predicted > pageW * 0.35), currentIdx > 0 {
                                switchGroup(to: groups[currentIdx - 1])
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

            // Floating Liquid Glass Top Controls
            VStack(spacing: 10) {
                headerBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                if showSearchField && !isGroupLocked(selectedGroup) && !isSelectingTabs {
                    searchFieldBar
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            .opacity(Double(min(1, max(0, (p - 0.15) / 0.85))))
            .offset(y: (1.0 - p) * -14)
            .zIndex(10)

            // Bottom Dock: normal Safari group dock OR multi-select close bar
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
            .offset(y: (1.0 - p) * 28)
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
            L10n.t("Закрыть все вкладки в этой группе?", "Close all tabs in this group?"),
            isPresented: $confirmCloseAll,
            titleVisibility: .visible
        ) {
            Button(L10n.t("Закрыть все", "Close All"), role: .destructive) {
                store.closeAllTabs(in: selectedScope, groupID: selectedCustomGroupID)
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        }
        .alert(L10n.t("Новая группа вкладок", "New Tab Group"), isPresented: $showCreateGroupAlert) {
            TextField(L10n.t("Название группы", "Group name"), text: $newGroupName)
            Button(L10n.t("Создать", "Create")) {
                let created = store.createTabGroup(name: newGroupName)
                newGroupName = ""
                switchGroup(to: .custom(created.id))
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) { newGroupName = "" }
        }
        .alert(L10n.t("Переименовать группу", "Rename Tab Group"), isPresented: Binding(
            get: { renamingGroup != nil },
            set: { if !$0 { renamingGroup = nil } }
        )) {
            TextField(L10n.t("Название", "Name"), text: $renameGroupText)
            Button(L10n.t("Сохранить", "Save")) {
                if let grp = renamingGroup {
                    store.renameTabGroup(id: grp.id, name: renameGroupText)
                }
                renamingGroup = nil
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) { renamingGroup = nil }
        }
        .onAppear {
            if isPresented { handlePresentationChanged(true) }
        }
        .onChange(of: isPresented) { _, showing in
            handlePresentationChanged(showing)
        }
    }

    private func handlePresentationChanged(_ showing: Bool) {
        if showing {
            if store.activeScope == .incognito {
                selectedGroup = .incognito
            } else if let gid = store.activeGroupID, store.tabGroups.contains(where: { $0.id == gid }) {
                selectedGroup = .custom(gid)
            } else {
                selectedGroup = .regular
            }
            if selectedGroup == .incognito && settings.vaultFaceIDEnabled && !vaultAuth.isIncognitoUnlocked {
                Task { await vaultAuth.authenticateIncognito() }
            }
        } else {
            menuTab = nil
            showMoveSubmenu = false
            isSelectingTabs = false
            selectedTabIDs.removeAll()
            showSearchField = false
            searchText = ""
            if store.activeScope != .incognito {
                vaultAuth.lockIncognitoOnly()
            }
        }
    }

    // MARK: - Minimal Floating Top Bar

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
                    withAnimation(Motion.switcher(reduced: AppSettings.shared.reducedMotionOverride)) {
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
                if !isGroupLocked(selectedGroup) {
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
                    Button(L10n.t("Новая группа вкладок", "New Tab Group"), systemImage: "folder.badge.plus") {
                        newGroupName = ""
                        showCreateGroupAlert = true
                    }
                    if let cid = selectedCustomGroupID, let grp = store.tabGroups.first(where: { $0.id == cid }) {
                        Button(L10n.t("Переименовать «\(grp.name)»", "Rename “\(grp.name)”"), systemImage: "pencil") {
                            renameGroupText = grp.name
                            renamingGroup = grp
                        }
                        Button(L10n.t("Удалить группу", "Delete Group"), systemImage: "folder.badge.minus", role: .destructive) {
                            store.deleteTabGroup(id: cid)
                            selectedGroup = .regular
                        }
                    }
                    if !currentVisibleTabs.isEmpty {
                        Divider()
                        Button(L10n.t("Выбрать вкладки", "Select Tabs"), systemImage: "checkmark.circle") {
                            withAnimation(Motion.switcher(reduced: AppSettings.shared.reducedMotionOverride)) {
                                isSelectingTabs = true
                                selectedTabIDs.removeAll()
                            }
                        }
                        Button(L10n.t("Закрыть все вкладки здесь", "Close All Tabs Here"), systemImage: "trash", role: .destructive) {
                            if settings.confirmCloseAllTabs {
                                confirmCloseAll = true
                            } else {
                                store.closeAllTabs(in: selectedScope, groupID: selectedCustomGroupID)
                            }
                        }
                    }
                    if selectedGroup == .incognito && !isGroupLocked(.incognito) {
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

    private func switchGroup(to target: ActiveTabGroup) {
        guard target != selectedGroup else { return }
        Haptics.selection()
        if selectedGroup == .incognito && target != .incognito {
            vaultAuth.lockIncognitoOnly()
        }
        withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
            selectedGroup = target
            searchText = ""
            showSearchField = false
            isSelectingTabs = false
            selectedTabIDs.removeAll()
        }
        if target == .incognito && settings.vaultFaceIDEnabled && !vaultAuth.isIncognitoUnlocked && isPresented {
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
    private func scopePageView(for group: ActiveTabGroup) -> some View {
        if isGroupLocked(group) {
            scopeLockGateView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let items = visibleTabs(for: group)
            ScrollView(showsIndicators: false) {
                if items.isEmpty {
                    let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if isSearching {
                        Text(L10n.t("Ничего не найдено", "No matches"))
                            .font(ThemePalette.uiFont(14, weight: .medium))
                            .foregroundStyle(secondary)
                            .frame(maxWidth: .infinity, minHeight: 220)
                            .contentShape(Rectangle())
                    } else if case .custom = group {
                        VStack(spacing: 10) {
                            Image(systemName: "folder")
                                .font(.system(size: 30, weight: .light))
                                .foregroundStyle(secondary.opacity(0.8))
                            Text(groupTitle(for: group))
                                .font(ThemePalette.uiFont(16, weight: .semibold))
                                .foregroundStyle(primary.opacity(0.85))
                            Text(L10n.t("Нажмите «+» внизу, чтобы открыть вкладку", "Tap + below to open a tab in this group"))
                                .font(ThemePalette.uiFont(12.5))
                                .foregroundStyle(secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, 32)
                        .frame(maxWidth: .infinity, minHeight: 420)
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

    // MARK: - Safari iOS 27 Floating Bottom Dock ([+] | [Частный | Обычные / Группа ▾ | +Группа] | [✓])

    private var floatingBottomDock: some View {
        HStack(spacing: 10) {
            // Left: New Tab (+) in current group
            Button {
                if isGroupLocked(selectedGroup) {
                    Task { _ = await vaultAuth.authenticateIncognito() }
                    return
                }
                Haptics.light()
                store.isEditingAddress = false
                store.showShieldMenu = false
                store.newTab(scope: selectedScope, groupID: selectedCustomGroupID, url: nil, makeActive: true)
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

            // Center: Safari-style Group Pill (Private left | Group Menu center | New Group right + horizontal swipe)
            safariGroupDockPill
                .frame(maxWidth: .infinity)
                .frame(height: 50)

            // Right: Done (✓) — stays in selected scope/group!
            Button {
                Haptics.medium()
                if selectedGroup == .incognito && !isGroupLocked(.incognito) {
                    store.selectTabGroup(scope: .incognito, groupID: nil)
                } else {
                    store.selectTabGroup(scope: .regular, groupID: selectedCustomGroupID)
                    vaultAuth.lockIncognitoOnly()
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

    private var safariGroupDockPill: some View {
        let regularCount = store.tabs(for: .regular, groupID: nil).filter { $0.url != nil }.count
        let privateCount = store.tabs(for: .incognito, groupID: nil).filter { $0.url != nil }.count
        let isPrivateFocused = (selectedGroup == .incognito)
        let centerLabel: String = {
            if let gid = selectedCustomGroupID {
                let count = store.tabs(for: .regular, groupID: gid).filter { $0.url != nil }.count
                let name = store.tabGroups.first(where: { $0.id == gid })?.name ?? L10n.t("Группа", "Group")
                return count > 0 ? "\(name) (\(count))" : name
            }
            return regularCount > 0 ? "\(L10n.t("Обычные", "Tabs")) (\(regularCount))" : L10n.t("Обычные", "Tabs")
        }()

        return HStack(spacing: 4) {
            // Left: Private Browsing button
            Button {
                switchGroup(to: .incognito)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "eyeglasses")
                        .font(.system(size: 14, weight: .semibold))
                    if privateCount > 0 {
                        Text("\(privateCount)")
                            .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    }
                }
                .foregroundStyle(isPrivateFocused ? primary : primary.opacity(0.58))
                .padding(.horizontal, 11)
                .frame(maxHeight: .infinity)
                .background {
                    if isPrivateFocused {
                        Capsule()
                            .fill(isLight ? Color.white.opacity(0.86) : Color.white.opacity(0.18))
                            .matchedGeometryEffect(id: "tabGroupLens", in: groupNS)
                    }
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            // Center: Group selector menu (Safari-style)
            Menu {
                Button {
                    switchGroup(to: .incognito)
                } label: {
                    Label(
                        privateCount > 0 ? "\(L10n.t("Частный доступ", "Private")) (\(privateCount))" : L10n.t("Частный доступ", "Private"),
                        systemImage: selectedGroup == .incognito ? "checkmark" : "eyeglasses"
                    )
                }

                Button {
                    switchGroup(to: .regular)
                } label: {
                    Label(
                        regularCount > 0 ? "\(L10n.t("Обычные", "Tabs")) (\(regularCount))" : L10n.t("Обычные", "Tabs"),
                        systemImage: selectedGroup == .regular ? "checkmark" : "square.on.square"
                    )
                }

                if !store.tabGroups.isEmpty {
                    Divider()
                    ForEach(store.tabGroups) { grp in
                        let cnt = store.tabs(for: .regular, groupID: grp.id).filter { $0.url != nil }.count
                        let isSelected = (selectedCustomGroupID == grp.id)
                        Button {
                            switchGroup(to: .custom(grp.id))
                        } label: {
                            Label(
                                cnt > 0 ? "\(grp.name) (\(cnt))" : grp.name,
                                systemImage: isSelected ? "checkmark" : "folder"
                            )
                        }
                    }
                }

                Divider()
                Button {
                    newGroupName = ""
                    showCreateGroupAlert = true
                } label: {
                    Label(L10n.t("Создать группу вкладок", "New Tab Group"), systemImage: "folder.badge.plus")
                }

                if let cid = selectedCustomGroupID, let grp = store.tabGroups.first(where: { $0.id == cid }) {
                    Button {
                        renameGroupText = grp.name
                        renamingGroup = grp
                    } label: {
                        Label(L10n.t("Переименовать «\(grp.name)»", "Rename"), systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        store.deleteTabGroup(id: cid)
                        selectedGroup = .regular
                    } label: {
                        Label(L10n.t("Удалить группу", "Delete Group"), systemImage: "trash")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(centerLabel)
                        .font(ThemePalette.uiFont(13.2, weight: !isPrivateFocused ? .semibold : .medium))
                        .foregroundStyle(!isPrivateFocused ? primary : primary.opacity(0.62))
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 6)
                .background {
                    if !isPrivateFocused {
                        Capsule()
                            .fill(isLight ? Color.white.opacity(0.86) : Color.white.opacity(0.18))
                            .matchedGeometryEffect(id: "tabGroupLens", in: groupNS)
                    }
                }
                .contentShape(Capsule())
            }

            // Right: Quick Create New Tab Group (+)
            Button {
                Haptics.light()
                newGroupName = ""
                showCreateGroupAlert = true
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(blueAccent)
                    .padding(.horizontal, 10)
                    .frame(maxHeight: .infinity)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.t("Создать группу вкладок", "New Tab Group"))
        }
        .padding(4)
        .background {
            LiquidGlassBackground(
                shape: Capsule(),
                tintOpacity: max(0.56, settings.glassOpacity * 0.90),
                interactive: true,
                specularStrength: 0.95
            )
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onEnded { value in
                    let dx = value.translation.width
                    let pred = value.predictedEndTranslation.width
                    guard abs(dx) > abs(value.translation.height) else { return }
                    let groups = groupOrder
                    let idx = min(activeIdx, max(0, groups.count - 1))
                    if (dx < -38 || pred < -80) && idx < groups.count - 1 {
                        switchGroup(to: groups[idx + 1])
                    } else if (dx > 38 || pred > 80) && idx > 0 {
                        switchGroup(to: groups[idx - 1])
                    }
                }
        )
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
        let hasOtherClosable = store.tabs(for: liveTab.scope, groupID: liveTab.scope == .regular ? liveTab.groupID : nil)
            .contains { $0.id != liveTab.id && !$0.isPinned && $0.url != nil }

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
                        if liveTab.scope != .incognito {
                            menuRow(
                                symbol: "eyeglasses",
                                title: L10n.t("Частный доступ", "Private"),
                                color: blueAccent,
                                indent: 20
                            ) {
                                store.moveTabToScope(liveTab, targetScope: .incognito)
                                dismissMenuOverlay()
                            }
                        }
                        if liveTab.scope != .regular || liveTab.groupID != nil {
                            menuRow(
                                symbol: "square.on.square",
                                title: L10n.t("Обычные", "Tabs"),
                                color: blueAccent,
                                indent: 20
                            ) {
                                store.moveTabToScope(liveTab, targetScope: .regular, groupID: nil)
                                dismissMenuOverlay()
                            }
                        }
                        ForEach(store.tabGroups) { grp in
                            if liveTab.scope != .regular || liveTab.groupID != grp.id {
                                menuRow(
                                    symbol: "folder",
                                    title: grp.name,
                                    color: blueAccent,
                                    indent: 20
                                ) {
                                    store.moveTabToScope(liveTab, targetScope: .regular, groupID: grp.id)
                                    dismissMenuOverlay()
                                }
                            }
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
