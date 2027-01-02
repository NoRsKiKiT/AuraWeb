import SwiftUI
import UIKit

struct TabsOverviewView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var vaultAuth: VaultAuthManager
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @Environment(\.dismiss) private var dismiss
    var isPresented: Bool = true
    var switcherProgress: CGFloat = 1.0
    var onDismiss: (() -> Void)? = nil

    private enum StripSlot: Hashable {
        case incognito
        case regular
        case custom(UUID)
        case newGroupPlus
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

    @State private var selectedSlot: StripSlot = .regular
    @State private var scrollProgress: CGFloat = 1.0
    @State private var dragStartProgress: CGFloat = 1.0
    @State private var isDraggingPager = false
    @State private var isScrubbingStrip = false

    @State private var searchText: String = ""
    @State private var showSearchField = false
    @State private var confirmCloseAll = false
    @State private var newGroupName = ""
    @State private var renamingGroup: TabGroupItem? = nil
    @State private var renameGroupText = ""

    // Tab long-press floating glass menu
    @State private var menuTab: TabItem?
    @State private var showMoveSubmenu = false

    // Multi-select mode ("Выбрать вкладки")
    @State private var isSelectingTabs = false
    @State private var selectedTabIDs: Set<UUID> = []

    // Dynamic Safari iOS 27 strip slots (NO Tor group!)
    private var slots: [StripSlot] {
        [.incognito, .regular] + store.tabGroups.map { .custom($0.id) } + [.newGroupPlus]
    }

    private var selectedScope: TabScope {
        selectedSlot == .incognito ? .incognito : .regular
    }

    private var selectedCustomGroupID: UUID? {
        if case .custom(let id) = selectedSlot { return id }
        return nil
    }

    private var activeSlotIdx: Int {
        slots.firstIndex(of: selectedSlot) ?? min(1, max(0, slots.count - 1))
    }

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var borderCol: Color { ThemePalette.cardBorder(mode: settings.themeMode) }
    private var accent: Color { wpTheme.activeAccent }

    private func russianTabsLabel(count: Int) -> String {
        guard count > 0 else { return L10n.t("Стартовая", "Start Page") }
        if L10n.isEnglish {
            return count == 1 ? "1 Tab" : "\(count) Tabs"
        }
        let m100 = count % 100
        let m10 = count % 10
        if m10 == 1 && m100 != 11 { return "\(count) вкладка" }
        if (2...4).contains(m10) && !(12...14).contains(m100) { return "\(count) вкладки" }
        return "\(count) вкладок"
    }

    private func slotTitle(for slot: StripSlot) -> String {
        switch slot {
        case .incognito:
            return L10n.t("Частный доступ", "Private")
        case .regular:
            let n = store.tabs(for: .regular, groupID: nil).filter { $0.url != nil }.count
            return russianTabsLabel(count: n)
        case .custom(let id):
            return store.tabGroups.first(where: { $0.id == id })?.name ?? L10n.t("Группа", "Group")
        case .newGroupPlus:
            return "+"
        }
    }

    private func isSlotLocked(_ slot: StripSlot) -> Bool {
        guard settings.vaultFaceIDEnabled else { return false }
        return slot == .incognito ? !vaultAuth.isIncognitoUnlocked : false
    }

    private func visibleTabs(for slot: StripSlot) -> [TabItem] {
        let base: [TabItem]
        switch slot {
        case .incognito:
            base = store.tabs(for: .incognito, groupID: nil).filter { $0.url != nil }
        case .regular:
            base = store.tabs(for: .regular, groupID: nil).filter { $0.url != nil }
        case .custom(let gid):
            base = store.tabs(for: .regular, groupID: gid).filter { $0.url != nil }
        case .newGroupPlus:
            return []
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        return base.filter { tab in
            tab.title.lowercased().contains(q) ||
            (tab.urlString?.lowercased().contains(q) ?? false)
        }
    }

    private var currentVisibleTabs: [TabItem] {
        visibleTabs(for: selectedSlot)
    }

    private var gridColumns: [GridItem] {
        [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
    }

    // Exact UIKit-measured pill widths so lens wraps every label pixel-perfectly on frame 0
    private func measuredWidths(for list: [StripSlot]) -> [CGFloat] {
        let font = UIFont.systemFont(ofSize: 13.8, weight: .semibold)
        return list.map { slot in
            if slot == .newGroupPlus { return 42 }
            let text = slotTitle(for: slot) as NSString
            let w = ceil(text.size(withAttributes: [.font: font]).width)
            return max(66, min(176, w + 28))
        }
    }

    private func slotCenters(widths: [CGFloat], spacing: CGFloat) -> [CGFloat] {
        var out: [CGFloat] = []
        var cursor: CGFloat = 0
        for w in widths {
            out.append(cursor + w * 0.5)
            cursor += w + spacing
        }
        return out
    }

    private func interpolate(_ values: [CGFloat], at progress: CGFloat) -> CGFloat {
        guard !values.isEmpty else { return 0 }
        if values.count == 1 { return values[0] }
        let clamped = max(0, min(CGFloat(values.count - 1), progress))
        let lo = Int(floor(clamped))
        let hi = min(values.count - 1, lo + 1)
        let frac = clamped - CGFloat(lo)
        return values[lo] + (values[hi] - values[lo]) * frac
    }

    var body: some View {
        let p = max(0, min(1, switcherProgress))
        let slotList = slots
        let maxIdx = CGFloat(max(0, slotList.count - 1))
        let clampedP = max(0, min(maxIdx, scrollProgress))
        let hideSideButtons = isDraggingPager || isScrubbingStrip || selectedSlot == .newGroupPlus

        ZStack(alignment: .bottom) {
            // Soft translucent Safari-style frosted backdrop (NOT a solid black void!)
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(
                    (isLight ? Color.white : Color(hex: "1B1C22"))
                        .opacity(isLight ? 0.34 : 0.44)
                )
                .ignoresSafeArea()

            // Continuous 1:1 Horizontal Pager synchronized with bottom lens strip
            GeometryReader { geo in
                let pageW = max(1, geo.size.width)
                let rubberP: CGFloat = {
                    if scrollProgress < 0 { return scrollProgress * 0.25 }
                    if scrollProgress > maxIdx { return maxIdx + (scrollProgress - maxIdx) * 0.25 }
                    return scrollProgress
                }()

                HStack(spacing: 0) {
                    ForEach(slotList, id: \.self) { slot in
                        if slot == .newGroupPlus {
                            createNewGroupPageView
                                .frame(width: pageW, height: geo.size.height)
                        } else {
                            scopePageView(for: slot)
                                .frame(width: pageW, height: geo.size.height)
                        }
                    }
                }
                .offset(x: -rubberP * pageW)
                .contentShape(Rectangle())
                .simultaneousGesture(
                    DragGesture(minimumDistance: 22)
                        .onChanged { value in
                            guard isPresented && !isSelectingTabs && menuTab == nil else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            guard abs(dx) > abs(dy) * 1.4 else { return }
                            guard selectedSlot == .newGroupPlus || isSlotLocked(selectedSlot) || currentVisibleTabs.isEmpty else { return }
                            if !isDraggingPager {
                                isDraggingPager = true
                                dragStartProgress = scrollProgress
                            }
                            scrollProgress = dragStartProgress - (dx / pageW)
                        }
                        .onEnded { value in
                            guard isDraggingPager else { return }
                            let dx = value.translation.width
                            let pred = value.predictedEndTranslation.width
                            let rawTarget = dragStartProgress - (pred / pageW)
                            let curIdx = activeSlotIdx
                            var targetIdx = Int(round(max(0, min(maxIdx, rawTarget))))
                            if targetIdx == curIdx {
                                if dx < -pageW * 0.22 && curIdx < slotList.count - 1 { targetIdx = curIdx + 1 }
                                else if dx > pageW * 0.22 && curIdx > 0 { targetIdx = curIdx - 1 }
                            }
                            targetIdx = max(0, min(slotList.count - 1, targetIdx))
                            withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                                isDraggingPager = false
                            }
                            snapToSlot(slotList[targetIdx])
                        }
                )
            }
            .clipped()

            // Soft top gradient so floating controls stay crisp over scrolled cards
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [
                        (isLight ? Color.white : Color(hex: "14151A")).opacity(isLight ? 0.56 : 0.62),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 82)
                .ignoresSafeArea(edges: .top)
                Spacer(minLength: 0)
            }
            .allowsHitTesting(false)

            // Minimal Floating Top Controls
            VStack(spacing: 10) {
                headerBar
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                if showSearchField && selectedSlot != .newGroupPlus && !isSlotLocked(selectedSlot) && !isSelectingTabs {
                    searchFieldBar
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
                Spacer(minLength: 0)
            }
            .opacity(Double(min(1, max(0, (p - 0.15) / 0.85))))
            .offset(y: (1.0 - p) * -14)
            .zIndex(10)

            // Bottom Dock: Safari iOS 27 dual-layer Liquid Glass sliding group lens OR multi-select close bar
            Group {
                if isSelectingTabs {
                    multiSelectBottomBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    safariBottomDock(slotList: slotList, progress: clampedP, hideSides: hideSideButtons)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                }
            }
            .offset(y: (1.0 - p) * 28)
            .opacity(Double(min(1, p * 1.25)))
            .zIndex(15)

            // Long-Press Floating Liquid Glass Menu
            if let target = menuTab {
                tabContextMenuOverlay(for: target)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(50)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .preferredColorScheme(ThemePalette.colorScheme)
        .confirmationDialog(
            L10n.t("Закрыть все вкладки в этой группе?", "Close all tabs in this group?"),
            isPresented: $confirmCloseAll,
            titleVisibility: .visible
        ) {
            Button(L10n.t("Закрыть все", "Close All"), role: .destructive) {
                store.closeAllTabs(in: selectedScope, groupID: selectedCustomGroupID)
                closeOverview()
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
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
            let target: StripSlot
            if store.activeScope == .incognito {
                target = .incognito
            } else if let gid = store.activeGroupID, store.tabGroups.contains(where: { $0.id == gid }) {
                target = .custom(gid)
            } else {
                target = .regular
            }
            selectedSlot = target
            scrollProgress = CGFloat(slots.firstIndex(of: target) ?? 1)
            dragStartProgress = scrollProgress
            if target == .incognito && settings.vaultFaceIDEnabled && !vaultAuth.isIncognitoUnlocked {
                Task { await vaultAuth.authenticateIncognito() }
            }
        } else {
            menuTab = nil
            showMoveSubmenu = false
            isSelectingTabs = false
            selectedTabIDs.removeAll()
            showSearchField = false
            searchText = ""
            isDraggingPager = false
            isScrubbingStrip = false
            if store.activeScope != .incognito {
                vaultAuth.lockIncognitoOnly()
            }
        }
    }

    private func snapToSlot(_ target: StripSlot) {
        let idx = slots.firstIndex(of: target) ?? 1
        let changed = (target != selectedSlot)
        if changed {
            Haptics.selection()
        }
        if selectedSlot == .incognito && target != .incognito {
            vaultAuth.lockIncognitoOnly()
        }
        withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
            selectedSlot = target
            scrollProgress = CGFloat(idx)
            if changed {
                searchText = ""
                showSearchField = false
                isSelectingTabs = false
                selectedTabIDs.removeAll()
            }
        }
        if target == .incognito && changed && settings.vaultFaceIDEnabled && !vaultAuth.isIncognitoUnlocked && isPresented {
            Task { await vaultAuth.authenticateIncognito() }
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
                        .foregroundStyle(accent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(LiquidGlassBackground(shape: Capsule(), tintOpacity: settings.glassOpacity * 0.9, interactive: true))
                }
                .buttonStyle(LiquidPressStyle())
            } else {
                if selectedSlot != .newGroupPlus && !isSlotLocked(selectedSlot) {
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.smooth(reduced: settings.reducedMotionOverride)) {
                            showSearchField.toggle()
                        }
                    } label: {
                        Image(systemName: showSearchField ? "xmark" : "magnifyingglass")
                            .font(.system(size: 17.5, weight: .semibold))
                            .foregroundStyle(showSearchField ? accent : primary)
                            .frame(width: 44, height: 44)
                            .background(LiquidGlassBackground(shape: Circle(), tintOpacity: max(0.58, settings.glassOpacity), interactive: true))
                    }
                    .buttonStyle(LiquidPressStyle())
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }

                Spacer()

                if selectedSlot != .newGroupPlus {
                    Menu {
                        if let cid = selectedCustomGroupID, let grp = store.tabGroups.first(where: { $0.id == cid }) {
                            Button(L10n.t("Переименовать «\(grp.name)»", "Rename “\(grp.name)”"), systemImage: "pencil") {
                                renameGroupText = grp.name
                                renamingGroup = grp
                            }
                            Button(L10n.t("Удалить группу", "Delete Group"), systemImage: "folder.badge.minus", role: .destructive) {
                                store.deleteTabGroup(id: cid)
                                snapToSlot(.regular)
                            }
                            Divider()
                        }
                        if !currentVisibleTabs.isEmpty {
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
                                    closeOverview()
                                }
                            }
                        }
                        if selectedSlot == .incognito && !isSlotLocked(.incognito) {
                            Divider()
                            Button(L10n.t("Заблокировать сейчас", "Lock Now"), systemImage: "lock.fill") {
                                vaultAuth.lockIncognitoOnly()
                                Haptics.light()
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17.5, weight: .semibold))
                            .foregroundStyle(primary)
                            .frame(width: 44, height: 44)
                            .background(LiquidGlassBackground(shape: Circle(), tintOpacity: max(0.58, settings.glassOpacity), interactive: true))
                    }
                } else {
                    Color.clear.frame(width: 44, height: 44)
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
                .fill(surface.opacity(0.92))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(borderCol, lineWidth: 0.7))
        )
    }

    // MARK: - Pager Content Views

    @ViewBuilder
    private func scopePageView(for slot: StripSlot) -> some View {
        if isSlotLocked(slot) {
            scopeLockGateView
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let items = visibleTabs(for: slot)
            ScrollView(showsIndicators: false) {
                if items.isEmpty {
                    let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    if isSearching {
                        Text(L10n.t("Ничего не найдено", "No matches"))
                            .font(ThemePalette.uiFont(14.5, weight: .medium))
                            .foregroundStyle(secondary)
                            .frame(maxWidth: .infinity, minHeight: 280)
                            .contentShape(Rectangle())
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: slot == .incognito ? "eyeglasses" : (slot == .regular ? "square.on.square" : "folder"))
                                .font(.system(size: 34, weight: .light))
                                .foregroundStyle(primary.opacity(0.55))
                            Text(slot == .incognito
                                 ? L10n.t("Частный доступ", "Private Browsing")
                                 : (slot == .regular ? L10n.t("Стартовая страница", "Start Page") : slotTitle(for: slot)))
                                .font(ThemePalette.uiFont(19, weight: .semibold))
                                .foregroundStyle(primary.opacity(0.90))
                            Text(L10n.t("Нажмите «+» внизу, чтобы открыть вкладку", "Tap + below to open a tab"))
                                .font(ThemePalette.uiFont(13.5))
                                .foregroundStyle(secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, 36)
                        .frame(maxWidth: .infinity, minHeight: 460)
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
                                        guard !tab.isPinned else { Haptics.warning(); return }
                                        if selectedTabIDs.contains(tab.id) { selectedTabIDs.remove(tab.id) }
                                        else { selectedTabIDs.insert(tab.id) }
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

    private var createNewGroupPageView: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(accent.opacity(isLight ? 0.14 : 0.22))
                    .frame(width: 82, height: 82)
                    .overlay(Circle().strokeBorder(accent.opacity(0.35), lineWidth: 0.9))
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundStyle(accent)
            }

            VStack(spacing: 6) {
                Text(L10n.t("Новая группа вкладок", "New Tab Group"))
                    .font(ThemePalette.uiFont(22, weight: .bold))
                    .foregroundStyle(primary)
                Text(L10n.t("Организуйте сайты по темам или проектам", "Organize related tabs into a dedicated group"))
                    .font(ThemePalette.uiFont(13.5))
                    .foregroundStyle(secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }

            VStack(spacing: 12) {
                TextField(L10n.t("Название группы", "Group name"), text: $newGroupName)
                    .font(ThemePalette.uiFont(16, weight: .medium))
                    .foregroundStyle(primary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .frame(height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(isLight ? Color.white.opacity(0.84) : Color.white.opacity(0.11))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(borderCol, lineWidth: 0.8))
                    )
                    .submitLabel(.done)
                    .onSubmit { createGroupAndSelect() }

                Button {
                    createGroupAndSelect()
                } label: {
                    Text(L10n.t("Создать группу", "Create Group"))
                        .font(ThemePalette.uiFont(15.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Capsule().fill(accent))
                }
                .buttonStyle(LiquidPressStyle())

                Button {
                    snapToSlot(.regular)
                } label: {
                    Text(L10n.t("Вернуться к вкладкам", "Back to Tabs"))
                        .font(ThemePalette.uiFont(14, weight: .medium))
                        .foregroundStyle(secondary)
                        .padding(.top, 4)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 34)
        }
        .padding(.bottom, 66)
    }

    private func createGroupAndSelect() {
        let created = store.createTabGroup(name: newGroupName)
        newGroupName = ""
        snapToSlot(.custom(created.id))
    }

    // MARK: - Private Face ID Gate

    private var scopeLockGateView: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(surface.opacity(0.9))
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

    // MARK: - Safari iOS 27 Floating Bottom Dock ([+] | <==== Liquid Glass Lens Strip ====> | [✓])

    private func safariBottomDock(slotList: [StripSlot], progress: CGFloat, hideSides: Bool) -> some View {
        HStack(spacing: hideSides ? 0 : 10) {
            // Left: Circular Glass New Tab (+) button (hides smoothly during swipe or on + slot)
            Button {
                if isSlotLocked(selectedSlot) {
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
            .frame(width: hideSides ? 0 : 50, height: 50)
            .scaleEffect(hideSides ? 0.42 : 1.0)
            .opacity(hideSides ? 0 : 1)
            .clipped()
            .allowsHitTesting(!hideSides)

            // Center: Scrollable Strip + Dual-Layer Masked Liquid Glass Lens
            liquidGlassGroupStrip(slotList: slotList, progress: progress)
                .frame(maxWidth: .infinity)
                .frame(height: 50)

            // Right: Circular Glass Done (✓) button (hides smoothly during swipe or on + slot)
            Button {
                Haptics.medium()
                if selectedSlot == .incognito && !isSlotLocked(.incognito) {
                    store.selectTabGroup(scope: .incognito, groupID: nil)
                } else if selectedSlot != .newGroupPlus {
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
                            .fill(accent)
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
                    )
            }
            .buttonStyle(LiquidPressStyle())
            .frame(width: hideSides ? 0 : 50, height: 50)
            .scaleEffect(hideSides ? 0.42 : 1.0)
            .opacity(hideSides ? 0 : 1)
            .clipped()
            .allowsHitTesting(!hideSides)
        }
        .animation(Motion.switcher(reduced: settings.reducedMotionOverride), value: hideSides)
    }

    private func liquidGlassGroupStrip(slotList: [StripSlot], progress: CGFloat) -> some View {
        let spacing: CGFloat = 14
        let widths = measuredWidths(for: slotList)
        let centers = slotCenters(widths: widths, spacing: spacing)
        let totalW = widths.reduce(0, +) + spacing * CGFloat(max(0, slotList.count - 1))
        let lensW = interpolate(widths, at: progress)
        let centerPos = interpolate(centers, at: progress)
        let shiftX = totalW * 0.5 - centerPos
        let maxIdx = CGFloat(max(0, slotList.count - 1))

        return ZStack {
            // Outer glass track capsule (strictly defines layout width inside dock!)
            LiquidGlassBackground(
                shape: Capsule(),
                tintOpacity: max(0.54, settings.glassOpacity * 0.88),
                interactive: true,
                specularStrength: 0.90
            )
            .overlay {
                ZStack {
                    // Bottom layer: muted gray strip (~40% opacity) with soft edge gradient fade
                    stripLabelsRow(slotList: slotList, widths: widths, spacing: spacing, highlighted: false)
                        .frame(width: totalW, height: 42)
                        .offset(x: shiftX)
                        .mask(
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: .black, location: 0.14),
                                    .init(color: .black, location: 0.86),
                                    .init(color: .clear, location: 1.0)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .allowsHitTesting(false)

                    // Center Liquid Glass Lens (interpolated width: wide for text, compact oval for +)
                    Capsule()
                        .fill(isLight ? Color.white.opacity(0.68) : Color.white.opacity(0.16))
                        .frame(width: lensW, height: 42)
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(isLight ? 0.92 : 0.44),
                                            Color.white.opacity(isLight ? 0.25 : 0.08),
                                            Color.white.opacity(isLight ? 0.60 : 0.24)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 0.9
                                )
                        )
                        .allowsHitTesting(false)

                    // Top layer: IDENTICAL bright white/black strip masked strictly to the center lens capsule!
                    stripLabelsRow(slotList: slotList, widths: widths, spacing: spacing, highlighted: true)
                        .frame(width: totalW, height: 42)
                        .offset(x: shiftX)
                        .mask(
                            Capsule()
                                .frame(width: lensW, height: 42)
                        )
                        .allowsHitTesting(false)

                    // Invisible tap & horizontal drag scrubber layer across the entire track
                    stripTapTargets(slotList: slotList, widths: widths, spacing: spacing, totalW: totalW, shiftX: shiftX)
                }
                .clipShape(Capsule())
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 50)
        .clipShape(Capsule())
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard abs(dx) > abs(dy) * 0.9 else { return }
                    if !isScrubbingStrip {
                        isScrubbingStrip = true
                        dragStartProgress = scrollProgress
                    }
                    let raw = dragStartProgress - (dx / 86.0)
                    scrollProgress = max(-0.25, min(maxIdx + 0.25, raw))
                }
                .onEnded { value in
                    guard isScrubbingStrip else { return }
                    let predicted = dragStartProgress - (value.predictedEndTranslation.width / 86.0)
                    let idx = max(0, min(slotList.count - 1, Int(round(predicted))))
                    withAnimation(Motion.switcher(reduced: settings.reducedMotionOverride)) {
                        isScrubbingStrip = false
                    }
                    snapToSlot(slotList[idx])
                }
        )
    }

    private func stripLabelsRow(slotList: [StripSlot], widths: [CGFloat], spacing: CGFloat, highlighted: Bool) -> some View {
        let fg: Color = highlighted
            ? (isLight ? Color(hex: "0B0B0D") : .white)
            : primary.opacity(isLight ? 0.42 : 0.40)

        return HStack(spacing: spacing) {
            ForEach(Array(slotList.enumerated()), id: \.element) { idx, slot in
                Group {
                    if slot == .newGroupPlus {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: highlighted ? .semibold : .medium))
                            .foregroundStyle(fg)
                    } else {
                        Text(slotTitle(for: slot))
                            .font(.system(size: 13.8, weight: highlighted ? .semibold : .medium))
                            .foregroundStyle(fg)
                            .lineLimit(1)
                    }
                }
                .frame(width: widths[idx], height: 42)
            }
        }
    }

    private func stripTapTargets(slotList: [StripSlot], widths: [CGFloat], spacing: CGFloat, totalW: CGFloat, shiftX: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(Array(slotList.enumerated()), id: \.element) { idx, slot in
                Color.clear
                    .frame(width: widths[idx], height: 50)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard !isScrubbingStrip else { return }
                        snapToSlot(slot)
                    }
            }
        }
        .frame(width: totalW, height: 50)
        .offset(x: shiftX)
    }

    private var multiSelectBottomBar: some View {
        let closable = currentVisibleTabs.filter { !$0.isPinned }
        let allSelected = !closable.isEmpty && closable.allSatisfy { selectedTabIDs.contains($0.id) }
        return HStack(spacing: 12) {
            Button {
                Haptics.selection()
                if allSelected { selectedTabIDs.removeAll() }
                else { selectedTabIDs = Set(closable.map(\.id)) }
            } label: {
                Text(allSelected ? L10n.t("Снять все", "Deselect All") : L10n.t("Выбрать все", "Select All"))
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
        let hasOtherClosable = store.tabs(for: liveTab.scope, groupID: liveTab.scope == .regular ? liveTab.groupID : nil)
            .contains { $0.id != liveTab.id && !$0.isPinned && $0.url != nil }

        return ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(isLight ? 0.16 : 0.44))
                .ignoresSafeArea()
                .onTapGesture { dismissMenuOverlay() }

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
                            menuRow(symbol: "eyeglasses", title: L10n.t("Частный доступ", "Private"), color: accent, indent: 20) {
                                store.moveTabToScope(liveTab, targetScope: .incognito)
                                dismissMenuOverlay()
                            }
                        }
                        if liveTab.scope != .regular || liveTab.groupID != nil {
                            menuRow(symbol: "square.on.square", title: L10n.t("Обычные", "Tabs"), color: accent, indent: 20) {
                                store.moveTabToScope(liveTab, targetScope: .regular, groupID: nil)
                                dismissMenuOverlay()
                            }
                        }
                        ForEach(store.tabGroups) { grp in
                            if liveTab.scope != .regular || liveTab.groupID != grp.id {
                                menuRow(symbol: "folder", title: grp.name, color: accent, indent: 20) {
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

                HStack(spacing: 8) {
                    Image(systemName: liveTab.isOnion ? "shield.lefthalf.filled" : "globe")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(liveTab.isOnion ? ThemePalette.online : accent)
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

// MARK: - Safari iOS 27 Tab Preview Card (Mini Favicon + Single-Line Title BELOW Card)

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
        VStack(alignment: .leading, spacing: 7) {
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
                                    ? [Color(hex: "F2F2F7"), Color(hex: "E5E5EA")]
                                    : [Color(hex: "2A2B33"), Color(hex: "1C1D24")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            VStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(tab.isOnion ? ThemePalette.online.opacity(0.16) : accent.opacity(0.16))
                                        .frame(width: 42, height: 42)
                                    Image(systemName: tab.isOnion ? "shield.lefthalf.filled" : "globe")
                                        .font(.system(size: 19, weight: .semibold))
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
                .frame(height: 176)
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
                        guard !tab.isPinned else { Haptics.warning(); return }
                        withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                            store.closeTab(tab)
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.black.opacity(0.58)))
                    }
                    .padding(8)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(
                        isHoldingDown
                            ? accent
                            : (isSelectedInBatch ? accent : (isActive ? accent.opacity(0.85) : borderCol.opacity(0.75))),
                        lineWidth: (isHoldingDown || isSelectedInBatch) ? 2.2 : (isActive ? 1.8 : 0.7)
                    )
            )
            .scaleEffect(isHoldingDown ? 0.955 : 1.0)
            .animation(.easeOut(duration: 0.14), value: isHoldingDown)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .onTapGesture {
                guard !isClosing && abs(dragOffsetX) < 8 else { return }
                onSelect()
            }
            .onLongPressGesture(
                minimumDuration: 0.48,
                maximumDistance: 30,
                pressing: { pressing in
                    if !isSelectionMode && !isClosing { isHoldingDown = pressing }
                },
                perform: {
                    isHoldingDown = false
                    guard !isClosing && abs(dragOffsetX) < 12 else { return }
                    onLongPressMenu()
                }
            )

            // Safari iOS 27 single-line mini favicon + title BELOW card
            HStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(tab.isOnion ? ThemePalette.online.opacity(0.18) : (isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14)))
                    Image(systemName: tab.isOnion ? "shield.lefthalf.filled" : "globe")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(tab.isOnion ? ThemePalette.online : primary.opacity(0.80))
                }
                .frame(width: 15, height: 15)

                Text(tab.title.isEmpty ? tab.hostDisplay : tab.title)
                    .font(ThemePalette.uiFont(12.2, weight: .medium))
                    .foregroundStyle(primary.opacity(0.92))
                    .lineLimit(1)
            }
            .padding(.horizontal, 4)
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
                        withAnimation(.spring(response: 0.44, dampingFraction: 0.88)) { dragOffsetX = 0 }
                    } else if abs(dx) > 68 || abs(pred) > 125 {
                        isClosing = true
                        let direction: CGFloat = (abs(pred) > abs(dx) ? pred : dx) >= 0 ? 1 : -1
                        Haptics.soft()
                        withAnimation(Motion.snappy(reduced: AppSettings.shared.reducedMotionOverride)) {
                            dragOffsetX = direction * 300
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                            withAnimation(Motion.spring(reduced: AppSettings.shared.reducedMotionOverride)) {
                                store.closeTab(tab)
                            }
                        }
                    } else {
                        withAnimation(.spring(response: 0.44, dampingFraction: 0.88)) { dragOffsetX = 0 }
                    }
                }
        )
    }
}
