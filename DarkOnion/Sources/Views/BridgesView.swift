import SwiftUI

struct BridgesView: View {
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var tor: TorManager
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFilter: BridgeTransport = .all
    @State private var expandCustom = true
    @State private var expandSelected = true
    @State private var expandOther = false
    @State private var expandOffline = false

    @State private var showAddSheet = false
    @State private var showFeedURLSheet = false
    @State private var pasteInput = ""
    @State private var customFeedDraft = ""
    @State private var showExportSheet = false

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }

    // Signature Tor Purple palette
    private var torPurple: Color { isLight ? Color(hex: "6D28D9") : Color(hex: "A855F7") }
    private var torPurpleDeep: Color { Color(hex: "7D4698") }
    private var onlineGreen: Color { Color(hex: "34C759") }

    private var filteredBridges: [TorBridge] {
        bridgeStore.bridges.filter { b in
            switch selectedFilter {
            case .all: return true
            case .custom: return b.isCustom
            default: return b.transport == selectedFilter
            }
        }
    }

    private var customGroup: [TorBridge] {
        filteredBridges.filter { $0.isCustom && $0.lastStatus != .offline }
    }

    private var selectedGroup: [TorBridge] {
        filteredBridges.filter { !$0.isCustom && $0.isSelected && $0.lastStatus != .offline }
    }

    private var otherAvailableGroup: [TorBridge] {
        filteredBridges.filter { !$0.isCustom && !$0.isSelected && $0.lastStatus != .offline }
    }

    private var offlineGroup: [TorBridge] {
        filteredBridges.filter { $0.lastStatus == .offline }
    }

    private func count(for filter: BridgeTransport) -> Int {
        bridgeStore.bridges.filter { b in
            switch filter {
            case .all: return true
            case .custom: return b.isCustom
            default: return b.transport == filter
            }
        }.count
    }

    private var onlineCount: Int {
        bridgeStore.bridges.filter { $0.lastStatus == .online }.count
    }

    private var bestPingMs: Int? {
        bridgeStore.bridges.compactMap { $0.lastStatus == .online ? $0.latencyMs : nil }.min()
    }

    private var selectedTotalCount: Int {
        bridgeStore.bridges.filter(\.isSelected).count
    }

    private var availableFilterTabs: [BridgeTransport] {
        [.all, .obfs4, .webtunnel, .custom]
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                // Subtle Tor radial ambient header glow
                VStack {
                    LinearGradient(
                        colors: [torPurpleDeep.opacity(isLight ? 0.14 : 0.24), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 180)
                    Spacer()
                }
                .ignoresSafeArea()

                VStack(spacing: 10) {
                    // 1. Compact Tor Node Status Card (fits cleanly at top)
                    torHeroStrip
                        .padding(.horizontal, 14)
                        .padding(.top, 4)

                    // 2. Compact Filter Pills + Select All
                    filterStrip

                    // 3. Collapsible Tor Bridge Groups (zero clutter, fits cleanly on screen!)
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(spacing: 10) {
                            if filteredBridges.isEmpty {
                                emptyStateCard
                            } else {
                                if !customGroup.isEmpty {
                                    collapsibleGroup(
                                        title: L10n.t("Свои мосты", "Custom Bridges"),
                                        symbol: "star.fill",
                                        tint: Color(hex: "FFD60A"),
                                        items: customGroup,
                                        isExpanded: $expandCustom
                                    )
                                }

                                if !selectedGroup.isEmpty {
                                    collapsibleGroup(
                                        title: L10n.t("Активные в маршруте", "Active in Route"),
                                        symbol: "checkmark.shield.fill",
                                        tint: onlineGreen,
                                        items: selectedGroup,
                                        isExpanded: $expandSelected
                                    )
                                }

                                if !otherAvailableGroup.isEmpty {
                                    collapsibleGroup(
                                        title: L10n.t("Другие доступные", "Other Available"),
                                        symbol: "point.3.connected.trianglepath.dotted",
                                        tint: torPurple,
                                        items: otherAvailableGroup,
                                        isExpanded: $expandOther,
                                        collapsedHint: L10n.t("Развернуть", "Show")
                                    )
                                }

                                if !offlineGroup.isEmpty {
                                    collapsibleGroup(
                                        title: L10n.t("Недоступные", "Offline"),
                                        symbol: "wifi.slash",
                                        tint: Color(hex: "FF3B30"),
                                        items: offlineGroup,
                                        isExpanded: $expandOffline,
                                        collapsedHint: L10n.t("Скрыты", "Hidden")
                                    )
                                }

                                // Quick expand / collapse all row when list has multiple groups
                                if !otherAvailableGroup.isEmpty || !offlineGroup.isEmpty {
                                    HStack(spacing: 8) {
                                        Button {
                                            Haptics.selection()
                                            let open = !(expandOther && expandOffline)
                                            withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                                                expandSelected = true
                                                expandCustom = true
                                                expandOther = open
                                                expandOffline = open
                                            }
                                        } label: {
                                            Label(
                                                (expandOther || expandOffline)
                                                    ? L10n.t("Свернуть лишние", "Collapse extra")
                                                    : L10n.t("Развернуть все (\(filteredBridges.count))", "Expand all (\(filteredBridges.count))"),
                                                systemImage: (expandOther || expandOffline) ? "rectangle.compress.vertical" : "rectangle.expand.vertical"
                                            )
                                            .font(ThemePalette.uiFont(12, weight: .semibold))
                                            .foregroundStyle(torPurple)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Capsule().fill(torPurple.opacity(isLight ? 0.10 : 0.16)))
                                        }
                                        .buttonStyle(.plain)

                                        Spacer()

                                        Text(bridgeStore.lastSourceName)
                                            .font(ThemePalette.uiFont(11))
                                            .foregroundStyle(textSecondary.opacity(0.7))
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 4)
                                    .padding(.top, 2)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 84)
                    }
                }

                // Floating Tor Action Dock
                bottomDock
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
            }
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Мосты Tor", "Tor Bridges"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button(L10n.t("Свой URL списка…", "Custom Feed URL…"), systemImage: "link") {
                            customFeedDraft = settings.bridgeFeedURL
                            showFeedURLSheet = true
                        }
                        Button(L10n.t("Поделиться списком", "Share List"), systemImage: "square.and.arrow.up") {
                            showExportSheet = true
                        }
                        Divider()
                        Button(L10n.t("Выбрать все в фильтре", "Select all shown"), systemImage: "checkmark.circle.fill") {
                            bridgeStore.setSelectionForAll(matching: selectedFilter, selected: true)
                        }
                        Button(L10n.t("Снять выбор", "Clear selection"), systemImage: "circle") {
                            bridgeStore.setSelectionForAll(matching: selectedFilter, selected: false)
                        }
                        Divider()
                        Button(L10n.t("Пересоздать базу (РФ)", "Reset RU Seed"), systemImage: "arrow.counterclockwise") {
                            bridgeStore.seedFromBundle()
                            Haptics.success()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(torPurple)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(torPurple)
                }
            }
            .sheet(isPresented: $showAddSheet) { addCustomBridgeSheet }
            .sheet(isPresented: $showFeedURLSheet) { customFeedSheet }
            .sheet(isPresented: $showExportSheet) { ShareSheet(items: [bridgeStore.exportText()]) }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    // MARK: - Tor-Style Compact Header Card

    private var torHeroStrip: some View {
        VStack(spacing: 8) {
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "9333EA"), Color(hex: "581C87")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 42, height: 42)
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(.white)
                }

                HStack(spacing: 12) {
                    heroStat("\(selectedTotalCount)/\(bridgeStore.bridges.count)", L10n.t("актив.", "active"), textPrimary)
                    heroStat("\(onlineCount)", L10n.t("онлайн", "online"), onlineCount > 0 ? onlineGreen : textSecondary)
                    heroStat(bestPingMs.map { TorManager.formatLatency($0) } ?? "—", L10n.t("пинг", "ping"), bestPingMs != nil ? onlineGreen : textSecondary)
                }

                Spacer(minLength: 4)

                // Update from network
                Button {
                    Haptics.light()
                    Task { await bridgeStore.updateFromNetwork() }
                } label: {
                    Group {
                        if bridgeStore.isUpdating {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 14, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(torPurpleDeep))
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(bridgeStore.isUpdating)

                // Test ping & auto-pick balanced mix
                Button {
                    Haptics.light()
                    Task { await bridgeStore.testBridges(filter: selectedFilter, limit: 35, autoSelectBest: true) }
                } label: {
                    Group {
                        if bridgeStore.isTesting {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: "speedometer")
                                .font(.system(size: 14, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(onlineGreen))
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(bridgeStore.isTesting)
            }

            if bridgeStore.isTesting {
                ProgressView(value: min(max(bridgeStore.testProgress, 0), 1))
                    .tint(torPurple)
            } else if let msg = bridgeStore.lastStatusMessage, !msg.isEmpty {
                Text(msg)
                    .font(ThemePalette.uiFont(11.5, weight: .medium))
                    .foregroundStyle(textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(torPurple.opacity(isLight ? 0.22 : 0.30), lineWidth: 0.8)
                )
        )
    }

    private func heroStat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 14.5, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(textSecondary)
        }
    }

    // MARK: - Compact Filter Pills

    private var filterStrip: some View {
        let allShownSelected = !filteredBridges.isEmpty && filteredBridges.allSatisfy(\.isSelected)
        return HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(availableFilterTabs) { transport in
                        let active = selectedFilter == transport
                        let cnt = count(for: transport)
                        Button {
                            Haptics.selection()
                            withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                                selectedFilter = transport
                                if transport != .all { expandOther = true }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(transport.title)
                                Text("\(cnt)")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .opacity(active ? 0.9 : 0.55)
                            }
                            .font(ThemePalette.uiFont(12, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(active ? torPurpleDeep : cardBg))
                            .overlay(Capsule().strokeBorder(active ? Color.clear : ThemePalette.hairline(), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 14)
            }

            if !filteredBridges.isEmpty {
                Button {
                    Haptics.selection()
                    bridgeStore.setSelectionForAll(matching: selectedFilter, selected: !allShownSelected)
                } label: {
                    Text(allShownSelected ? L10n.t("Снять", "None") : L10n.t("Все", "All"))
                        .font(ThemePalette.uiFont(11.5, weight: .semibold))
                        .foregroundStyle(torPurple)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(torPurple.opacity(isLight ? 0.10 : 0.16)))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 14)
            }
        }
    }

    // MARK: - Collapsible Group Card

    private func collapsibleGroup(
        title: String,
        symbol: String,
        tint: Color,
        items: [TorBridge],
        isExpanded: Binding<Bool>,
        collapsedHint: String? = nil
    ) -> some View {
        VStack(spacing: 0) {
            Button {
                Haptics.selection()
                withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                    isExpanded.wrappedValue.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 18)
                    Text(title)
                        .font(ThemePalette.uiFont(13, weight: .semibold))
                        .foregroundStyle(textPrimary)
                    Text("\(items.count)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(tint.opacity(isLight ? 0.12 : 0.18)))

                    Spacer()

                    if !isExpanded.wrappedValue, let collapsedHint {
                        Text(collapsedHint)
                            .font(ThemePalette.uiFont(11, weight: .medium))
                            .foregroundStyle(textSecondary)
                    }
                    Image(systemName: isExpanded.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.7))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded.wrappedValue {
                Divider().overlay(ThemePalette.hairline())
                LazyVStack(spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, bridge in
                        compactBridgeRow(bridge)
                        if idx < items.count - 1 {
                            Divider()
                                .overlay(ThemePalette.hairline())
                                .padding(.leading, 40)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(ThemePalette.hairline(), lineWidth: 0.6)
        )
    }

    // MARK: - Compact Tor Bridge Row (~42pt)

    private func compactBridgeRow(_ bridge: TorBridge) -> some View {
        let tColor = transportColor(bridge.transport)
        let shortCode: String = {
            if bridge.isCustom { return "MY" }
            switch bridge.transport {
            case .obfs4: return "o4"
            case .webtunnel: return "WT"
            case .snowflake: return "SN"
            default: return "BR"
            }
        }()

        return Button {
            Haptics.selection()
            bridgeStore.toggleSelection(for: bridge)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: bridge.isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17.5))
                    .foregroundStyle(bridge.isSelected ? torPurple : textSecondary.opacity(0.35))

                Text(shortCode)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(bridge.isCustom ? .black : tColor)
                    .frame(width: 23, height: 17)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(bridge.isCustom ? Color(hex: "FFD60A") : tColor.opacity(isLight ? 0.12 : 0.20))
                    )

                Text(bridge.displayAddress)
                    .font(.system(size: 12.2, weight: .medium, design: .monospaced))
                    .foregroundStyle(textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if bridge.workedOnWifi {
                    Image(systemName: "wifi").font(.system(size: 8.5)).foregroundStyle(onlineGreen.opacity(0.9))
                }
                if bridge.workedOnCellular {
                    Image(systemName: "cellularbars").font(.system(size: 8.5)).foregroundStyle(onlineGreen.opacity(0.9))
                }

                Spacer(minLength: 4)

                latencyBadge(for: bridge)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L10n.t("Оставить только этот", "Use only this bridge"), systemImage: "star.fill") {
                bridgeStore.selectOnly(bridge)
            }
            Button(L10n.t("Копировать строку", "Copy bridge line"), systemImage: "doc.on.doc") {
                UIPasteboard.general.string = bridge.rawLine
                Haptics.light()
            }
            Divider()
            Button(L10n.t("Удалить", "Delete"), systemImage: "trash", role: .destructive) {
                bridgeStore.delete(bridge: bridge)
            }
        }
    }

    @ViewBuilder
    private func latencyBadge(for bridge: TorBridge) -> some View {
        switch bridge.lastStatus {
        case .testing:
            ProgressView().controlSize(.mini).tint(torPurple)
        case .online:
            let ms = bridge.latencyMs ?? 0
            let color: Color = ms < 160 ? onlineGreen : (ms < 350 ? Color(hex: "FF9500") : Color(hex: "FF6B35"))
            let bars = ms < 160 ? 3 : (ms < 350 ? 2 : 1)
            HStack(spacing: 4) {
                HStack(alignment: .bottom, spacing: 1.5) {
                    ForEach(1...3, id: \.self) { idx in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(idx <= bars ? color : textSecondary.opacity(0.22))
                            .frame(width: 2.5, height: CGFloat(3 + idx * 3))
                    }
                }
                Text(TorManager.formatLatency(ms))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(color)
                    .frame(minWidth: 36, alignment: .trailing)
            }
        case .offline:
            Text(L10n.t("офф", "off"))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color(hex: "FF3B30"))
        case .untested:
            Text("—")
                .font(.system(size: 11.5))
                .foregroundStyle(textSecondary.opacity(0.4))
        }
    }

    private func transportColor(_ t: BridgeTransport) -> Color {
        switch t {
        case .obfs4: return torPurple
        case .webtunnel: return Color(hex: "30B0C7")
        case .snowflake: return Color(hex: "5AC8FA")
        default: return Color(hex: "8E8E93")
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 28))
                .foregroundStyle(torPurple.opacity(0.5))
            Text(L10n.t("В этом фильтре нет мостов", "No bridges in this filter"))
                .font(ThemePalette.uiFont(14, weight: .medium))
                .foregroundStyle(textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
    }

    // MARK: - Bottom Floating Tor Dock

    private var bottomDock: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.light()
                pasteInput = ""
                showAddSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "plus")
                        .font(.system(size: 13.5, weight: .bold))
                    Text(L10n.t("Свой", "Add"))
                        .font(ThemePalette.uiFont(14, weight: .semibold))
                }
                .foregroundStyle(textPrimary)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background {
                    LiquidGlassBackground(shape: Capsule(), tintOpacity: max(0.75, settings.glassOpacity), interactive: true)
                }
            }
            .buttonStyle(LiquidPressStyle())

            Button {
                Haptics.medium()
                settings.torMode = .bridges
                tor.connect()
                dismiss()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text(L10n.t("Подключить Tor (\(selectedTotalCount))", "Connect Tor (\(selectedTotalCount))"))
                        .font(ThemePalette.uiFont(14, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(
                    Capsule().fill(
                        LinearGradient(
                            colors: [Color(hex: "9333EA"), Color(hex: "6D28D9")],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                )
                .shadow(color: torPurpleDeep.opacity(0.38), radius: 8, y: 4)
            }
            .buttonStyle(LiquidPressStyle())
        }
    }

    // MARK: - Add & Feed Sheets

    private var addCustomBridgeSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.t("Вставьте одну или несколько строк obfs4 / webtunnel / snowflake:", "Paste one or more obfs4 / webtunnel / snowflake lines:"))
                    .font(ThemePalette.uiFont(13.5))
                    .foregroundStyle(textSecondary)
                TextEditor(text: $pasteInput)
                    .font(.system(size: 13, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardBg))
                    .foregroundStyle(textPrimary)
                Button {
                    if let clip = UIPasteboard.general.string {
                        pasteInput = clip
                        Haptics.light()
                    }
                } label: {
                    Label(L10n.t("Вставить из буфера", "Paste from clipboard"), systemImage: "doc.on.clipboard")
                        .font(ThemePalette.uiFont(14, weight: .medium))
                        .foregroundStyle(torPurple)
                }
                Spacer()
            }
            .padding(16)
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Свои мосты", "Custom Bridges"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L10n.t("Отмена", "Cancel")) { showAddSheet = false }.foregroundStyle(textSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Добавить", "Add")) {
                        let count = bridgeStore.addCustomBridges(text: pasteInput)
                        showAddSheet = false
                        if count == 0 {
                            bridgeStore.lastStatusMessage = L10n.t("Строки мостов не распознаны", "No valid bridge lines found")
                        }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(torPurple)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    private var customFeedSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(L10n.t("Укажите ссылку на raw TXT со строками мостов Tor. Пустое поле = GitLab РФ + GitHub + Tor Moat.", "Enter a raw TXT feed URL of Tor bridges. Empty = GitLab RU + GitHub + Tor Moat."))
                    .font(ThemePalette.uiFont(13.5))
                    .foregroundStyle(textSecondary)
                TextField("https://example.com/bridges.txt", text: $customFeedDraft)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardBg))
                    .foregroundStyle(textPrimary)
                Spacer()
            }
            .padding(16)
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Источник мостов", "Bridge Feed"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L10n.t("Отмена", "Cancel")) { showFeedURLSheet = false }.foregroundStyle(textSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Сохранить", "Save")) {
                        settings.bridgeFeedURL = customFeedDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                        showFeedURLSheet = false
                        Task { await bridgeStore.updateFromNetwork() }
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(torPurple)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }
}
