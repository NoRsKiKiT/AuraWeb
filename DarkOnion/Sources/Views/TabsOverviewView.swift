import SwiftUI
import UniformTypeIdentifiers

struct TabsOverviewView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var vaultAuth: VaultAuthManager
    @Environment(\.dismiss) private var dismiss

    @State private var selectedScope: TabScope = .regular
    @State private var vaultSearch: String = ""
    @State private var showSearchField = false
    @State private var confirmCloseAll = false
    @State private var draggingTabID: UUID?
    @State private var tagPickerTab: TabItem?
    @State private var customTagName = ""
    @State private var isCardSwiping = false
    @State private var capsuleDragOffset: CGFloat = 0
    @State private var isDraggingCapsule = false
    @State private var dragHoverIndex: Int? = nil
    @State private var movingRight = true

    private let scopeOrder: [TabScope] = [.incognito, .regular, .vault]

    private var isLight: Bool { settings.themeMode == .light }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }

    private var isScopeLocked: Bool {
        guard settings.vaultFaceIDEnabled else { return false }
        switch selectedScope {
        case .incognito: return !vaultAuth.isIncognitoUnlocked
        case .vault: return !vaultAuth.isUnlocked
        case .regular: return false
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
    }

    private var visibleTabs: [TabItem] {
        let base = store.tabs(for: selectedScope)
        let q = vaultSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return base }
        let matchedTagIDs = Set(store.vaultTags.filter { $0.name.lowercased().contains(q) }.map(\.id))
        return base.filter { tab in
            tab.title.lowercased().contains(q) ||
            (tab.urlString?.lowercased().contains(q) ?? false) ||
            (!matchedTagIDs.isEmpty && tab.tagIDs.contains { matchedTagIDs.contains($0) })
        }
    }

    private func scopeTitle(_ scope: TabScope) -> String {
        switch scope {
        case .regular: return L10n.t("Вкладки", "Tabs")
        case .incognito: return L10n.t("Частный доступ", "Private")
        case .vault: return "18+"
        }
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

            VStack(spacing: 10) {
                // Clean Safari Top Header
                headerBar
                    .padding(.horizontal, 18)
                    .padding(.top, 14)

                if showSearchField && !isScopeLocked {
                    searchFieldBar
                        .padding(.horizontal, 16)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Animated Scope Pager (Private [Face ID] | Regular | 18+ [Face ID])
                ZStack {
                    Group {
                        if isScopeLocked {
                            scopeLockGateView(for: selectedScope)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            tabsScrollArea
                        }
                    }
                    .id(selectedScope)
                    .transition(
                        .asymmetric(
                            insertion: .offset(x: movingRight ? 54 : -54).combined(with: .opacity),
                            removal: .offset(x: movingRight ? -54 : 54).combined(with: .opacity)
                        )
                    )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }

            // Safari iOS 27 Floating Bottom Dock matching photo-1.jpg: [+] | [Частный | N вкладок | 18+] | [✓]
            floatingBottomDock
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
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
        .sheet(item: $tagPickerTab) { tab in
            VaultTagPickerSheet(tab: tab, store: store, settings: settings, customTagName: $customTagName)
                .presentationDetents([.fraction(0.42), .medium])
        }
        .onAppear {
            selectedScope = store.activeScope
            if settings.vaultFaceIDEnabled {
                if selectedScope == .vault && !vaultAuth.isUnlocked {
                    Task { await vaultAuth.authenticate() }
                } else if selectedScope == .incognito && !vaultAuth.isIncognitoUnlocked {
                    Task { await vaultAuth.authenticateIncognito() }
                }
            }
        }
        .onDisappear {
            if store.activeScope != .vault {
                vaultAuth.lockVaultOnly()
            }
            if store.activeScope != .incognito {
                vaultAuth.lockIncognitoOnly()
            }
        }
    }

    // MARK: - Top Header

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(scopeTitle(selectedScope))
                    .font(ThemePalette.uiFont(26, weight: .bold))
                    .foregroundStyle(primary)
                    .contentTransition(.opacity)
                if isScopeLocked {
                    Text(L10n.t("Защищено \(vaultAuth.biometryLabel)", "Locked with \(vaultAuth.biometryLabel)"))
                        .font(ThemePalette.uiFont(12.5, weight: .medium))
                        .foregroundStyle(secondary)
                } else {
                    Text(L10n.t("\(visibleTabs.count) вкл.", "\(visibleTabs.count) tabs"))
                        .font(ThemePalette.uiFont(12.5, weight: .medium))
                        .foregroundStyle(secondary)
                        .contentTransition(.numericText())
                }
            }

            Spacer()

            HStack(spacing: 10) {
                if !isScopeLocked {
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.snappy()) { showSearchField.toggle() }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(primary)
                            .frame(width: 38, height: 38)
                            .background(LiquidGlassBackground(shape: Circle(), tintOpacity: settings.glassOpacity * 0.85, interactive: true))
                    }
                    .buttonStyle(LiquidPressStyle())
                }

                Menu {
                    Button(L10n.t("Закрыть все вкладки здесь", "Close All Tabs Here"), systemImage: "trash", role: .destructive) {
                        if settings.confirmCloseAllTabs {
                            confirmCloseAll = true
                        } else {
                            store.closeAllTabs(in: selectedScope)
                        }
                    }
                    if selectedScope == .vault && !isScopeLocked {
                        Button(L10n.t("Удалить дубликаты", "Remove Duplicates"), systemImage: "sparkles") {
                            store.removeDuplicateVaultTabs()
                        }
                    }
                    if (selectedScope == .vault || selectedScope == .incognito) && !isScopeLocked {
                        Divider()
                        Button(L10n.t("Заблокировать сейчас", "Lock Now"), systemImage: "lock.fill") {
                            if selectedScope == .vault { vaultAuth.lockVaultOnly() }
                            else { vaultAuth.lockIncognitoOnly() }
                            Haptics.light()
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(primary)
                        .frame(width: 38, height: 38)
                        .background(LiquidGlassBackground(shape: Circle(), tintOpacity: settings.glassOpacity * 0.85, interactive: true))
                }
            }
        }
    }

    private func switchScope(to target: TabScope) {
        guard target != selectedScope else { return }
        let oldIdx = scopeOrder.firstIndex(of: selectedScope) ?? 1
        let newIdx = scopeOrder.firstIndex(of: target) ?? 1
        movingRight = newIdx > oldIdx
        Haptics.selection()
        if selectedScope == .vault && target != .vault {
            vaultAuth.lockVaultOnly()
        }
        if selectedScope == .incognito && target != .incognito {
            vaultAuth.lockIncognitoOnly()
        }
        withAnimation(.interactiveSpring(response: 0.34, dampingFraction: 0.84, blendDuration: 0.12)) {
            selectedScope = target
            vaultSearch = ""
            showSearchField = false
        }
        if settings.vaultFaceIDEnabled {
            if target == .vault && !vaultAuth.isUnlocked {
                Task { await vaultAuth.authenticate() }
            } else if target == .incognito && !vaultAuth.isIncognitoUnlocked {
                Task { await vaultAuth.authenticateIncognito() }
            }
        }
    }

    private var searchFieldBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(secondary)
            TextField(L10n.t("Поиск по вкладкам или тегам…", "Search tabs or tags…"), text: $vaultSearch)
                .font(ThemePalette.uiFont(14))
                .foregroundStyle(primary)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !vaultSearch.isEmpty {
                Button { vaultSearch = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(surface).overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.7)))
    }

    // MARK: - Grid Scroll Area

    private var tabsScrollArea: some View {
        ScrollView(showsIndicators: false) {
            if visibleTabs.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: selectedScope == .incognito ? "eyeglasses" : (selectedScope == .vault ? "lock.open" : "square.on.square"))
                        .font(.system(size: 42, weight: .light))
                        .foregroundStyle(secondary.opacity(0.6))
                    Text(L10n.t("Вкладок пока нет", "No open tabs"))
                        .font(ThemePalette.uiFont(17, weight: .semibold))
                        .foregroundStyle(primary)
                    Text(L10n.t("Нажмите +, чтобы открыть ссылку или выполнить поиск.", "Tap + to open a link or search."))
                        .font(ThemePalette.uiFont(13))
                        .foregroundStyle(secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
                .frame(maxWidth: .infinity, minHeight: 420)
                .padding(.top, 40)
                .padding(.bottom, 140)
                .contentShape(Rectangle())
            } else {
                LazyVGrid(columns: gridColumns, spacing: 18) {
                    ForEach(visibleTabs) { tab in
                        SafariTabCard(
                            tab: tab,
                            isVault: selectedScope == .vault,
                            isActive: tab.id == store.activeTabID,
                            store: store,
                            settings: settings,
                            isLight: isLight,
                            isAnyCardSwiping: $isCardSwiping,
                            onSelect: {
                                store.selectTab(tab)
                                if tab.scope != .vault {
                                    vaultAuth.lock()
                                }
                                dismiss()
                            },
                            onOpenTags: {
                                customTagName = ""
                                tagPickerTab = tab
                            }
                        )
                        .onDrag {
                            draggingTabID = tab.id
                            return NSItemProvider(object: tab.id.uuidString as NSString)
                        }
                        .onDrop(
                            of: [UTType.text],
                            delegate: TabDropDelegate(
                                targetTab: tab,
                                scope: selectedScope,
                                draggingTabID: $draggingTabID,
                                store: store
                            )
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 118) // generous clearance above floating glass dock
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    // MARK: - Face ID Gate (Private Access & 18+)

    private func scopeLockGateView(for scope: TabScope) -> some View {
        let isPrivate = (scope == .incognito)
        return VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(surface)
                    .frame(width: 96, height: 96)
                    .overlay(Circle().strokeBorder(ThemePalette.hairline(), lineWidth: 0.9))
                Image(systemName: "faceid")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(primary)
            }
            VStack(spacing: 6) {
                Text(isPrivate ? L10n.t("Частный доступ", "Private Browsing") : "18+")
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
                Task {
                    if isPrivate { _ = await vaultAuth.authenticateIncognito() }
                    else { _ = await vaultAuth.authenticate() }
                }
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

    // MARK: - Safari iOS 27 Floating Bottom Dock ([+] | [Частный | N вкладок | 18+] | [✓])

    private var floatingBottomDock: some View {
        HStack(spacing: 10) {
            // Left: New Tab (+)
            Button {
                if isScopeLocked {
                    Task {
                        if selectedScope == .incognito { _ = await vaultAuth.authenticateIncognito() }
                        else { _ = await vaultAuth.authenticate() }
                    }
                    return
                }
                Haptics.light()
                store.newTab(scope: selectedScope, url: nil, makeActive: true)
                store.addressInput = ""
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                    withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.26)) {
                        store.isEditingAddress = true
                    }
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(primary)
                    .frame(width: 50, height: 50)
                    .background(LiquidGlassBackground(shape: Circle(), tintOpacity: max(0.62, settings.glassOpacity), interactive: true))
            }
            .buttonStyle(LiquidPressStyle())

            // Center: Wide Liquid Glass Segmented Capsule (Tap OR Drag strictly INSIDE this capsule!)
            capsuleScopeSwitcher
                .frame(maxWidth: .infinity)
                .frame(height: 50)

            // Right: Crisp Solid Blue Done (✓) matching photo-4.jpg
            Button {
                Haptics.medium()
                if store.activeScope != .vault { vaultAuth.lockVaultOnly() }
                if store.activeScope != .incognito { vaultAuth.lockIncognitoOnly() }
                dismiss()
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .background(
                        Circle()
                            .fill(Color(hex: "3B82F6"))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
                    )
            }
            .buttonStyle(LiquidPressStyle())
        }
    }

    private var capsuleScopeSwitcher: some View {
        let regularCount = store.tabs(for: .regular).count
        let activeIdx = scopeOrder.firstIndex(of: selectedScope) ?? 1
        let labels: [String] = [
            L10n.t("Частный доступ", "Private"),
            russianTabsCountLabel(regularCount),
            "18+"
        ]

        return GeometryReader { geo in
            let trackW = max(1, geo.size.width)
            let trackH = geo.size.height
            let stepW = trackW * 0.43
            let lensW = max(116, min(trackW * 0.49, 152))
            let lensH = trackH - 8

            // Continuous carousel position: dragging RIGHT moves pos toward 0 (left item)
            let rawPos = CGFloat(activeIdx) - (capsuleDragOffset / stepW)
            let carouselPos: CGFloat = {
                if rawPos < 0 { return rawPos * 0.22 }
                if rawPos > 2 { return 2 + (rawPos - 2) * 0.22 }
                return rawPos
            }()
            let highlightIdx = dragHoverIndex ?? activeIdx

            ZStack {
                // Outer Liquid Glass Track
                LiquidGlassBackground(
                    shape: Capsule(),
                    tintOpacity: max(0.56, settings.glassOpacity * 0.90),
                    interactive: true,
                    specularStrength: isDraggingCapsule ? 1.15 : 0.92
                )

                // Center Glass Lens Bubble (exact Safari iOS 27 look from photo-4.jpg!)
                Capsule()
                    .fill(
                        isLight
                            ? Color.white.opacity(isDraggingCapsule ? 0.72 : 0.56)
                            : Color.white.opacity(isDraggingCapsule ? 0.22 : 0.16)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: isLight
                                        ? [Color.white.opacity(0.9), Color.black.opacity(0.08)]
                                        : [Color.white.opacity(isDraggingCapsule ? 0.42 : 0.28), Color.white.opacity(0.08), Color.white.opacity(0.18)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.8
                            )
                    )
                    .frame(width: lensW, height: lensH)
                    .scaleEffect(x: isDraggingCapsule ? 1.05 : 1.0, y: isDraggingCapsule ? 1.06 : 1.0)
                    .animation(.interactiveSpring(response: 0.22, dampingFraction: 0.82), value: isDraggingCapsule)

                // Sliding Edge-Masked Scope Labels (neighboring titles fade under curved edges!)
                ZStack {
                    ForEach(0..<3, id: \.self) { idx in
                        let dist = CGFloat(idx) - carouselPos
                        let absDist = abs(dist)
                        let isFocused = (idx == highlightIdx) && absDist < 0.55
                        Text(labels[idx])
                            .font(ThemePalette.uiFont(isFocused ? 14.5 : 13.5, weight: isFocused ? .semibold : .medium))
                            .foregroundStyle(isFocused ? primary : primary.opacity(max(0.28, 0.62 - absDist * 0.22)))
                            .lineLimit(1)
                            .minimumScaleFactor(0.80)
                            .frame(width: lensW - 14)
                            .scaleEffect(isFocused ? 1.02 : 0.95)
                            .offset(x: dist * stepW)
                    }
                }
                .frame(width: trackW, height: trackH)
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: .black.opacity(0.55), location: 0.08),
                            .init(color: .black, location: 0.20),
                            .init(color: .black, location: 0.80),
                            .init(color: .black.opacity(0.55), location: 0.92),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .clipShape(Capsule())
                .allowsHitTesting(false)
            }
            .contentShape(Capsule())
            .onTapGesture { location in
                let x = location.x
                let targetIdx: Int
                if x < trackW * 0.30 {
                    targetIdx = max(0, activeIdx - 1)
                } else if x > trackW * 0.70 {
                    targetIdx = min(2, activeIdx + 1)
                } else {
                    return
                }
                withAnimation(.interactiveSpring(response: 0.30, dampingFraction: 0.84)) {
                    capsuleDragOffset = 0
                    dragHoverIndex = nil
                    switchScope(to: scopeOrder[targetIdx])
                }
            }
            .gesture(
                DragGesture(minimumDistance: 5)
                    .onChanged { value in
                        if !isDraggingCapsule {
                            isDraggingCapsule = true
                            Haptics.soft()
                        }
                        capsuleDragOffset = value.translation.width
                        let candidate = min(2, max(0, Int((CGFloat(activeIdx) - value.translation.width / stepW).rounded())))
                        if candidate != (dragHoverIndex ?? activeIdx) {
                            dragHoverIndex = candidate
                            Haptics.selection()
                        }
                    }
                    .onEnded { value in
                        let predictedShift = value.translation.width + (value.predictedEndTranslation.width - value.translation.width) * 0.28
                        let targetIdx = min(2, max(0, Int((CGFloat(activeIdx) - predictedShift / stepW).rounded())))
                        withAnimation(.interactiveSpring(response: 0.32, dampingFraction: 0.82)) {
                            isDraggingCapsule = false
                            capsuleDragOffset = 0
                            dragHoverIndex = nil
                            switchScope(to: scopeOrder[targetIdx])
                        }
                    }
            )
        }
    }
}

// MARK: - Safari Variant-A Card (Miniature Start Page + Real Preview + Corner × + Smooth Both-Way Swipe Close + Inline Tag)

private struct SafariTabCard: View {
    let tab: TabItem
    let isVault: Bool
    let isActive: Bool
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    let isLight: Bool
    @Binding var isAnyCardSwiping: Bool
    let onSelect: () -> Void
    let onOpenTags: () -> Void

    @State private var dragOffsetX: CGFloat = 0
    @State private var isClosing = false
    @State private var lockedAxis: Axis?

    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Tall Safari Preview Card
            ZStack(alignment: .topTrailing) {
                Group {
                    if let snapshot = store.tabSnapshots[tab.id], !(isVault && settings.vaultBlurPreviews) {
                        Image(uiImage: snapshot)
                            .resizable()
                            .scaledToFill()
                    } else if tab.url == nil {
                        StartPageMiniPreview(
                            favorites: store.favorites,
                            settings: settings,
                            isLight: isLight
                        )
                    } else {
                        ZStack {
                            LinearGradient(
                                colors: isLight
                                    ? [Color(hex: "E5E7EB"), Color(hex: "D1D5DB")]
                                    : [Color(hex: "1C1C24"), Color(hex: "0C0C10")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            VStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(tab.isOnion ? ThemePalette.online.opacity(0.16) : primary.opacity(0.08))
                                        .frame(width: 44, height: 44)
                                    Image(systemName: tab.isOnion ? "shield.lefthalf.filled" : "globe")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(tab.isOnion ? ThemePalette.online : primary.opacity(0.55))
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

                // Pin indicator (top-left)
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

                // Corner Close Button (×)
                Button {
                    guard !tab.isPinned else {
                        Haptics.warning()
                        return
                    }
                    withAnimation(Motion.snappy()) {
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
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        isActive ? settings.accentPalette.color.opacity(0.68) : (isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.14)),
                        lineWidth: isActive ? 1.6 : 0.75
                    )
            )
            .shadow(color: .black.opacity(isLight ? 0.08 : 0.30), radius: 6, y: 3)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onTapGesture {
                guard !isClosing && abs(dragOffsetX) < 8 else { return }
                onSelect()
            }

            // Title + Link/Domain
            VStack(alignment: .leading, spacing: 1.5) {
                Text(tab.title)
                    .font(ThemePalette.uiFont(12.5, weight: .semibold))
                    .foregroundStyle(primary)
                    .lineLimit(1)
                Text(tab.url == nil ? L10n.t("Поиск или ссылка", "Search or URL") : tab.hostDisplay)
                    .font(ThemePalette.uiFont(11))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)

            // Inline Tags Directly Under the Link inside porno
            if isVault {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(store.vaultTags.filter { tab.tagIDs.contains($0.id) }) { tag in
                            Button { onOpenTags() } label: {
                                Text(tag.name)
                                    .font(ThemePalette.uiFont(10, weight: .bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(Capsule().fill(Color(hex: tag.colorHex)))
                            }
                            .buttonStyle(.plain)
                        }
                        Button { onOpenTags() } label: {
                            HStack(spacing: 2) {
                                Image(systemName: "plus").font(.system(size: 8.5, weight: .bold))
                                if tab.tagIDs.isEmpty {
                                    Text(L10n.t("Тег", "Tag")).font(ThemePalette.uiFont(10, weight: .semibold))
                                }
                            }
                            .foregroundStyle(secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(surface).overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: 0.7)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 1)
            }
        }
        .offset(x: dragOffsetX)
        .opacity(isClosing ? 0 : max(0.22, 1.0 - abs(dragOffsetX) / 220.0))
        .simultaneousGesture(
            DragGesture(minimumDistance: 14, coordinateSpace: .global)
                .onChanged { v in
                    guard !isClosing else { return }
                    let dx = v.translation.width
                    let dy = v.translation.height
                    if lockedAxis == nil {
                        if abs(dx) > 10 || abs(dy) > 10 {
                            lockedAxis = (abs(dx) > abs(dy) * 1.1) ? .horizontal : .vertical
                        }
                    }
                    guard lockedAxis == .horizontal else { return }
                    isAnyCardSwiping = true
                    dragOffsetX = tab.isPinned ? dx * 0.18 : dx
                }
                .onEnded { v in
                    let wasHorizontal = (lockedAxis == .horizontal)
                    lockedAxis = nil
                    guard wasHorizontal, !isClosing else {
                        isAnyCardSwiping = false
                        return
                    }
                    let dx = v.translation.width
                    let pred = v.predictedEndTranslation.width
                    if tab.isPinned {
                        if abs(dx) > 40 { Haptics.warning() }
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) { dragOffsetX = 0 }
                    } else if abs(dx) > 68 || abs(pred) > 125 {
                        isClosing = true
                        let direction: CGFloat = (abs(pred) > abs(dx) ? pred : dx) >= 0 ? 1 : -1
                        Haptics.soft()
                        withAnimation(.easeOut(duration: 0.18)) {
                            dragOffsetX = direction * 290
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                            isAnyCardSwiping = false
                            store.closeTab(tab)
                        }
                        return
                    } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) { dragOffsetX = 0 }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        isAnyCardSwiping = false
                    }
                }
        )
        .contextMenu {
            Button(tab.isPinned ? L10n.t("Открепить", "Unpin") : L10n.t("Закрепить (защита от свайпа)", "Pin (Swipe Lock)"), systemImage: "pin") {
                var copy = tab; copy.isPinned.toggle(); store.updateTab(copy)
            }
            if isVault {
                Button(L10n.t("Теги", "Tags"), systemImage: "tag") { onOpenTags() }
            } else if let url = tab.url {
                Button(L10n.t("В приватную папку", "Move to Private Folder"), systemImage: "lock.fill") {
                    store.moveTabToVault(url, title: tab.title)
                }
            }
            if !tab.isPinned {
                Divider()
                Button(L10n.t("Закрыть", "Close"), systemImage: "xmark", role: .destructive) {
                    store.closeTab(tab)
                }
            }
        }
    }
}

// MARK: - Drag & Drop Reorder Delegate

private struct TabDropDelegate: DropDelegate {
    let targetTab: TabItem
    let scope: TabScope
    @Binding var draggingTabID: UUID?
    let store: BrowserStore

    func dropEntered(info: DropInfo) {
        guard let fromID = draggingTabID, fromID != targetTab.id else { return }
        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
            store.moveTab(fromID: fromID, toID: targetTab.id, in: scope)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingTabID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }
}

// MARK: - Compact Inline Tag Picker Sheet

private struct VaultTagPickerSheet: View {
    let tab: TabItem
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    @Binding var customTagName: String
    @Environment(\.dismiss) private var dismiss

    private let palette = ["60A5FA", "F87171", "34D399", "FBBF24", "C084FC", "FB923C"]
    @State private var selectedHex = "60A5FA"

    private var liveTab: TabItem {
        store.tabs.first(where: { $0.id == tab.id }) ?? tab
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(liveTab.title)
                    .font(ThemePalette.uiFont(14, weight: .semibold))
                    .foregroundStyle(ThemePalette.primaryText(highContrast: true))
                    .lineLimit(1)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.vaultTags) { tag in
                            let active = liveTab.tagIDs.contains(tag.id)
                            Button {
                                store.toggleTag(tag.id, on: tab.id)
                            } label: {
                                Text(tag.name)
                                    .font(ThemePalette.uiFont(13, weight: .bold))
                                    .foregroundStyle(active ? .black : ThemePalette.primaryText(highContrast: true))
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 7)
                                    .background(Capsule().fill(active ? Color(hex: tag.colorHex) : ThemePalette.surface(mode: settings.themeMode)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.t("Новый тег", "New Tag"))
                        .font(ThemePalette.uiFont(12, weight: .semibold))
                        .foregroundStyle(ThemePalette.secondaryText(highContrast: true))
                    HStack(spacing: 8) {
                        TextField(L10n.t("Например: Любимое", "e.g. Watch later"), text: $customTagName)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 11).fill(ThemePalette.surface(mode: settings.themeMode)))
                            .foregroundStyle(ThemePalette.primaryText(highContrast: true))
                        Button(L10n.t("Добавить", "Add")) {
                            store.addVaultTag(name: customTagName, colorHex: selectedHex)
                            if let added = store.vaultTags.last {
                                store.toggleTag(added.id, on: tab.id)
                            }
                            customTagName = ""
                        }
                        .font(ThemePalette.uiFont(13.5, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 11).fill(Color(hex: selectedHex)))
                        .disabled(customTagName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    HStack(spacing: 10) {
                        ForEach(palette, id: \.self) { hex in
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 24, height: 24)
                                .overlay(Circle().strokeBorder(.white, lineWidth: selectedHex == hex ? 2.2 : 0))
                                .onTapGesture { selectedHex = hex }
                        }
                    }
                }
                Spacer()
            }
            .padding(18)
            .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
            .navigationTitle(L10n.t("Теги вкладки", "Tab Tags"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }.fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }
}

// MARK: - Miniature Start Page Replica (Replaces plain magnifying glass card in Tabs Overview)

private struct StartPageMiniPreview: View {
    let favorites: [FavoriteItem]
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpCache = WallpaperImageCache.shared
    let isLight: Bool

    var body: some View {
        let fg: Color = isLight ? .black : .white
        let colsCount = settings.favoriteColumns == 3 ? 3 : 4
        let gridCols = Array(repeating: GridItem(.flexible(), spacing: 6), count: colsCount)
        let previewFavs = Array(favorites.prefix(colsCount * 2))

        ZStack {
            // Active Wallpaper Background
            if settings.wallpaper == .customPhoto,
               !settings.customWallpaperPath.isEmpty,
               let img = wpCache.image(forPath: settings.customWallpaperPath) {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .opacity(settings.wallpaperOpacity)
            } else if settings.wallpaper != .pureBlack {
                Image(settings.wallpaper.rawValue)
                    .resizable()
                    .scaledToFill()
                    .opacity(settings.wallpaperOpacity)
            } else {
                ThemePalette.background(mode: settings.themeMode)
            }

            // Soft vignette for crisp miniature readability
            LinearGradient(
                colors: isLight
                    ? [Color.white.opacity(0.32), Color.white.opacity(0.14), Color.white.opacity(0.36)]
                    : [Color.black.opacity(0.34), Color.black.opacity(0.18), Color.black.opacity(0.56)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: settings.homeHeaderCentered ? .center : .leading, spacing: 10) {
                // Mini Header
                ZStack {
                    if settings.homeHeaderCentered {
                        Text(settings.effectiveDisguiseLabel)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(fg.opacity(0.95))
                            .lineLimit(1)
                            .padding(.horizontal, 18)
                    }
                    HStack {
                        if !settings.homeHeaderCentered {
                            Text(settings.effectiveDisguiseLabel)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(fg.opacity(0.95))
                                .lineLimit(1)
                        }
                        Spacer()
                        Circle()
                            .fill(isLight ? Color.white.opacity(0.65) : Color.white.opacity(0.18))
                            .frame(width: 14, height: 14)
                            .overlay(
                                Image(systemName: "gearshape")
                                    .font(.system(size: 7.5, weight: .semibold))
                                    .foregroundStyle(fg.opacity(0.85))
                            )
                    }
                }
                .padding(.top, 10)

                // Mini Favorites Brand Tiles
                if !previewFavs.isEmpty {
                    LazyVGrid(columns: gridCols, spacing: 8) {
                        ForEach(previewFavs) { fav in
                            FavoriteBrandIcon(
                                item: fav,
                                size: colsCount == 3 ? 28 : 24,
                                iconShape: settings.favoriteIconShape
                            )
                        }
                    }
                } else {
                    LazyVGrid(columns: gridCols, spacing: 8) {
                        ForEach(0..<colsCount, id: \.self) { i in
                            let palette: [Color] = [Color(hex: "FF5E3A"), Color(hex: "3B82F6"), Color(hex: "22C55E"), Color(hex: "E11D48")]
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(palette[i % palette.count].opacity(0.88))
                                .frame(width: 24, height: 24)
                        }
                    }
                }

                Spacer(minLength: 4)

                // Mini Bottom Liquid Address Bar
                HStack(spacing: 4) {
                    Circle()
                        .fill(isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.22))
                        .frame(width: 13, height: 13)
                    HStack(spacing: 3) {
                        Circle()
                            .fill(settings.accentPalette.color.opacity(0.9))
                            .frame(width: 4.5, height: 4.5)
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(fg.opacity(0.32))
                            .frame(width: 34, height: 3)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 14)
                    .background(
                        Capsule()
                            .fill(isLight ? Color.white.opacity(0.70) : Color.black.opacity(0.45))
                            .overlay(Capsule().strokeBorder(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.20), lineWidth: 0.5))
                    )
                    Circle()
                        .fill(isLight ? Color.black.opacity(0.14) : Color.white.opacity(0.22))
                        .frame(width: 13, height: 13)
                }
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 10)
        }
        .clipped()
    }
}
