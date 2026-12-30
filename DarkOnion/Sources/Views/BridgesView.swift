import SwiftUI

struct BridgesView: View {
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var tor: TorManager
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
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

    // Exact Aura Web adaptive palette (harmonizes with active wallpaper!)
    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var cardBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var blueAccent: Color { wpTheme.activeAccent }
    private var greenOnline: Color { Color(hex: "34C759") }
    private var cyanAccent: Color { wpTheme.activeAccent }
    private var amberWarn: Color { Color(hex: "FF9500") }
    private var redOff: Color { Color(hex: "FF3B30") }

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
        bridgeStore.bridges.filter { $0.isSelected && $0.isEnabled && $0.lastStatus != .offline }.count
    }

    private var availableFilterTabs: [BridgeTransport] {
        [.all, .obfs4, .webtunnel, .custom]
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                VStack(spacing: 10) {
                    // 1. Unified Aura Web Status & Quick Controls Card (matches TorControlSheet 1:1!)
                    unifiedStatusCard
                        .padding(.horizontal, 16)
                        .padding(.top, 6)

                    // 2. Inline Compact Filter & Actions Strip
                    filterStrip

                    // 3. Clean Collapsible Sections — everything visible at a glance on open!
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
                                        title: L10n.t("Активные в маршруте", "Active Bridges"),
                                        symbol: "checkmark.shield.fill",
                                        tint: greenOnline,
                                        items: selectedGroup,
                                        isExpanded: $expandSelected
                                    )
                                }

                                if !otherAvailableGroup.isEmpty {
                                    collapsibleGroup(
                                        title: L10n.t("Доступные", "Available"),
                                        symbol: "antenna.radiowaves.left.and.right",
                                        tint: cyanAccent,
                                        items: otherAvailableGroup,
                                        isExpanded: $expandOther,
                                        collapsedHint: L10n.t("Показать", "Show")
                                    )
                                }

                                if !offlineGroup.isEmpty {
                                    collapsibleGroup(
                                        title: L10n.t("Офлайн", "Offline"),
                                        symbol: "wifi.slash",
                                        tint: redOff,
                                        items: offlineGroup,
                                        isExpanded: $expandOffline,
                                        collapsedHint: L10n.t("Скрыты", "Hidden")
                                    )
                                }

                                // Quick Expand / Collapse + Source Strip
                                HStack(spacing: 8) {
                                    if !otherAvailableGroup.isEmpty || !offlineGroup.isEmpty {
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
                                            Text(
                                                (expandOther || expandOffline)
                                                    ? L10n.t("Свернуть лишние", "Collapse")
                                                    : L10n.t("Показать все (\(filteredBridges.count))", "Show all (\(filteredBridges.count))")
                                            )
                                            .font(ThemePalette.uiFont(12, weight: .semibold))
                                            .foregroundStyle(blueAccent)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Capsule().fill(blueAccent.opacity(isLight ? 0.10 : 0.16)))
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    Spacer()

                                    Text(bridgeStore.lastSourceName)
                                        .font(ThemePalette.uiFont(11.5))
                                        .foregroundStyle(textSecondary.opacity(0.72))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 4)
                                .padding(.top, 2)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 98)
                    }
                }

                // Bottom Floating Liquid Glass Action Dock (exact Aura Web style)
                bottomDock
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Мосты", "Bridges"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button(L10n.t("Источник URL…", "Feed URL…"), systemImage: "link") {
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
                        Button(L10n.t("Сбросить базу (РФ)", "Reset RU Seed"), systemImage: "arrow.counterclockwise") {
                            bridgeStore.seedFromBundle()
                            Haptics.success()
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(textPrimary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(blueAccent)
                }
            }
            .sheet(isPresented: $showAddSheet) { addCustomBridgeSheet }
            .sheet(isPresented: $showFeedURLSheet) { customFeedSheet }
            .sheet(isPresented: $showExportSheet) { ShareSheet(items: [bridgeStore.exportText()]) }
        }
        .tint(blueAccent)
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    // MARK: - Unified Aura Web Status + Quick Toggles Card

    private var unifiedStatusCard: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                TelegramSquircleIcon(symbol: "antenna.radiowaves.left.and.right", colors: [cyanAccent], size: 38)

                HStack(spacing: 14) {
                    metricTile("\(selectedTotalCount)/\(bridgeStore.bridges.count)", L10n.t("выбрано", "picked"), textPrimary)
                    metricTile("\(onlineCount)", L10n.t("онлайн", "online"), onlineCount > 0 ? greenOnline : textSecondary)
                    metricTile(bestPingMs.map { TorManager.formatLatency($0) } ?? "—", L10n.t("лучший", "best"), bestPingMs != nil ? greenOnline : textSecondary)
                }
                Spacer(minLength: 0)
            }

            // Two crisp labeled action buttons (instant clarity!)
            HStack(spacing: 8) {
                Button {
                    Haptics.light()
                    Task { await bridgeStore.updateFromNetwork() }
                } label: {
                    HStack(spacing: 5) {
                        if bridgeStore.isUpdating {
                            ProgressView().controlSize(.mini).tint(blueAccent)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        Text(L10n.t("Обновить список", "Update List"))
                            .font(ThemePalette.uiFont(12.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(blueAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8.5)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(blueAccent.opacity(isLight ? 0.10 : 0.16)))
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(bridgeStore.isUpdating)

                Button {
                    Haptics.light()
                    Task { await bridgeStore.testBridges(filter: selectedFilter, limit: 35, autoSelectBest: true) }
                } label: {
                    HStack(spacing: 5) {
                        if bridgeStore.isTesting {
                            ProgressView().controlSize(.mini).tint(greenOnline)
                        } else {
                            Image(systemName: "speedometer")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        Text(L10n.t("Пинг и автовыбор", "Ping & Auto"))
                            .font(ThemePalette.uiFont(12.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(greenOnline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8.5)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(greenOnline.opacity(isLight ? 0.10 : 0.16)))
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(bridgeStore.isTesting)
            }

            // Quick inline switches so key Tor bridge tuning is visible right on open
            HStack(spacing: 10) {
                Toggle(L10n.t("Предпочитать obfs4", "Prefer obfs4"), isOn: $settings.preferObfs4OverWebTunnel)
                    .font(ThemePalette.uiFont(12.5, weight: .medium))
                    .foregroundStyle(textPrimary)
                    .tint(greenOnline)
            }

            if bridgeStore.isTesting {
                ProgressView(value: min(max(bridgeStore.testProgress, 0), 1))
                    .tint(greenOnline)
            } else if let msg = bridgeStore.lastStatusMessage, !msg.isEmpty {
                Text(msg)
                    .font(ThemePalette.uiFont(11.5))
                    .foregroundStyle(textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(13)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(cardBg)
                .overlay {
                    if !isLight {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [blueAccent.opacity(0.12), .clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                }
        }
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ThemePalette.cardBorder(mode: settings.themeMode), lineWidth: 0.9))
    }

    private func metricTile(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(textSecondary)
        }
    }

    // MARK: - Filter Pill Strip (Zero Overlap!)

    private var filterStrip: some View {
        let allShownSelected = !filteredBridges.isEmpty && filteredBridges.allSatisfy(\.isSelected)
        return HStack(spacing: 8) {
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
                            .font(ThemePalette.uiFont(12.2, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? .white : textPrimary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(active ? blueAccent : cardBg))
                            .overlay(Capsule().strokeBorder(active ? Color.clear : ThemePalette.cardBorder(mode: settings.themeMode), lineWidth: 0.7))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 16)
                .padding(.trailing, 14)
            }
            .frame(maxWidth: .infinity)
            .clipped()
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.89),
                        .init(color: .clear, location: 1.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )

            if !filteredBridges.isEmpty {
                Button {
                    Haptics.selection()
                    bridgeStore.setSelectionForAll(matching: selectedFilter, selected: !allShownSelected)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: allShownSelected ? "checkmark.circle.fill" : "circle.dashed")
                            .font(.system(size: 11, weight: .semibold))
                        Text(allShownSelected ? L10n.t("Снять", "None") : L10n.t("Выбр.", "Pick"))
                            .font(ThemePalette.uiFont(11.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(blueAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(blueAccent.opacity(isLight ? 0.12 : 0.16)))
                    .overlay(Capsule().strokeBorder(blueAccent.opacity(0.28), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .fixedSize()
                .padding(.trailing, 16)
            }
        }
    }

    // MARK: - Collapsible Bridge Group Card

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
                HStack(spacing: 9) {
                    Image(systemName: symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 18)
                    Text(title)
                        .font(ThemePalette.uiFont(13.5, weight: .semibold))
                        .foregroundStyle(textPrimary)
                    Text("\(items.count)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(tint.opacity(isLight ? 0.12 : 0.18)))

                    Spacer()

                    if !isExpanded.wrappedValue, let collapsedHint {
                        Text(collapsedHint)
                            .font(ThemePalette.uiFont(11.5, weight: .medium))
                            .foregroundStyle(textSecondary)
                    }
                    Image(systemName: isExpanded.wrappedValue ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.7))
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10.5)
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
                                .padding(.leading, 42)
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(ThemePalette.cardBorder(mode: settings.themeMode), lineWidth: 0.8)
        )
    }

    // MARK: - Compact Bridge Row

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
            HStack(spacing: 9) {
                Image(systemName: bridge.isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(bridge.isSelected ? greenOnline : textSecondary.opacity(0.35))

                Text(shortCode)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(bridge.isCustom ? .black : tColor)
                    .frame(width: 24, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(bridge.isCustom ? Color(hex: "FFD60A") : tColor.opacity(isLight ? 0.12 : 0.20))
                    )

                Text(bridge.displayAddress)
                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if bridge.workedOnWifi {
                    Image(systemName: "wifi").font(.system(size: 8.5)).foregroundStyle(greenOnline.opacity(0.9))
                }
                if bridge.workedOnCellular {
                    Image(systemName: "cellularbars").font(.system(size: 8.5)).foregroundStyle(greenOnline.opacity(0.9))
                }

                Spacer(minLength: 4)

                latencyBadge(for: bridge)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L10n.t("Оставить только этот", "Use only this bridge"), systemImage: "star.fill") {
                bridgeStore.selectOnly(bridge)
            }
            Button(L10n.t("Копировать строку", "Copy bridge line"), systemImage: "doc.on.doc") {
                UIPasteboard.general.setItems(
                    [["public.utf8-plain-text": bridge.rawLine]],
                    options: [.localOnly: true]
                )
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
            ProgressView().controlSize(.mini).tint(blueAccent)
        case .online:
            let ms = bridge.latencyMs ?? 0
            let color: Color = ms < 160 ? greenOnline : (ms < 350 ? amberWarn : Color(hex: "FF6B35"))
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
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(redOff)
        case .untested:
            Text("—")
                .font(.system(size: 11.5))
                .foregroundStyle(textSecondary.opacity(0.4))
        }
    }

    private func transportColor(_ t: BridgeTransport) -> Color {
        switch t {
        case .obfs4: return blueAccent
        case .webtunnel: return cyanAccent
        case .snowflake: return blueAccent.opacity(0.88)
        default: return Color(hex: "8E8E93")
        }
    }

    private var emptyStateCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                .font(.system(size: 28))
                .foregroundStyle(textSecondary.opacity(0.5))
            Text(L10n.t("В этом фильтре нет мостов", "No bridges in this filter"))
                .font(ThemePalette.uiFont(14, weight: .medium))
                .foregroundStyle(textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
    }

    // MARK: - Bottom Floating Liquid Glass Action Dock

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
                    Text(L10n.t("Свой мост", "Add"))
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
                    Text(L10n.t("Подключить (\(selectedTotalCount))", "Connect (\(selectedTotalCount))"))
                        .font(ThemePalette.uiFont(14.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Capsule().fill(blueAccent))
                .shadow(color: blueAccent.opacity(0.32), radius: 8, y: 4)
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
                        .foregroundStyle(blueAccent)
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
                    .foregroundStyle(greenOnline)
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
                    .foregroundStyle(blueAccent)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }
}
