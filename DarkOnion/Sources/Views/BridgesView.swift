import SwiftUI

struct BridgesView: View {
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var tor: TorManager
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFilter: BridgeTransport = .all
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
    private var accent: Color { settings.accentPalette.color }

    private var filteredBridges: [TorBridge] {
        bridgeStore.bridges.filter { b in
            switch selectedFilter {
            case .all: return true
            case .custom: return b.isCustom
            default: return b.transport == selectedFilter
            }
        }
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

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    // 1. Sleek Single-Bar Telemetry + Action Strip
                    compactTelemetryHeader
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 10)

                    // 2. Compact Pill Filter Strip with Counts & Select All
                    compactFilterStrip
                        .padding(.bottom, 8)

                    // 3. Dense Rounded Card List (10+ rows visible at once)
                    ScrollView(.vertical, showsIndicators: false) {
                        if filteredBridges.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                    .font(.system(size: 28))
                                    .foregroundStyle(textSecondary.opacity(0.5))
                                Text(L10n.t("В этом фильтре нет мостов", "No bridges in this filter"))
                                    .font(ThemePalette.uiFont(14))
                                    .foregroundStyle(textSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 48)
                        } else {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(filteredBridges.enumerated()), id: \.element.id) { idx, bridge in
                                    denseBridgeRow(bridge)
                                    if idx < filteredBridges.count - 1 {
                                        Divider()
                                            .overlay(ThemePalette.hairline())
                                            .padding(.leading, 44)
                                    }
                                }
                            }
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(cardBg))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
                            .padding(.horizontal, 16)
                        }

                        // Compact source footer line
                        Text(bridgeStore.lastSourceName)
                            .font(ThemePalette.uiFont(11.5))
                            .foregroundStyle(textSecondary.opacity(0.75))
                            .padding(.top, 10)
                            .padding(.bottom, 86)
                    }
                }

                // Floating Minimal Bottom Action Dock
                bottomActionDock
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
                        Button(L10n.t("Снять выбор со всех", "Clear selection"), systemImage: "circle") {
                            bridgeStore.setSelectionForAll(matching: selectedFilter, selected: false)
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
                        .foregroundStyle(Color(hex: "0A84FF"))
                }
            }
            .sheet(isPresented: $showAddSheet) { addCustomBridgeSheet }
            .sheet(isPresented: $showFeedURLSheet) { customFeedSheet }
            .sheet(isPresented: $showExportSheet) { ShareSheet(items: [bridgeStore.exportText()]) }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    // MARK: - Compact Telemetry + Quick Buttons Header

    private var compactTelemetryHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                statPill(label: L10n.t("Выбрано", "Picked"), value: "\(selectedTotalCount)", color: textPrimary)
                verticalSep
                statPill(label: L10n.t("Онлайн", "Online"), value: "\(onlineCount)", color: onlineCount > 0 ? Color(hex: "34C759") : textSecondary)
                verticalSep
                statPill(
                    label: L10n.t("Лучший", "Best"),
                    value: bestPingMs.map { "\($0)" } ?? "—",
                    unit: bestPingMs != nil ? L10n.t("мс", "ms") : nil,
                    color: bestPingMs != nil ? Color(hex: "34C759") : textSecondary
                )

                Spacer(minLength: 4)

                // Compact circular Update button
                Button {
                    Haptics.light()
                    Task { await bridgeStore.updateFromNetwork() }
                } label: {
                    Group {
                        if bridgeStore.isUpdating {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(hex: "0A84FF")))
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(bridgeStore.isUpdating)
                .accessibilityLabel(L10n.t("Обновить мосты", "Update bridges"))

                // Compact circular Ping & Auto-pick button
                Button {
                    Haptics.light()
                    Task { await bridgeStore.testBridges(filter: selectedFilter, limit: 30, autoSelectBest: true) }
                } label: {
                    Group {
                        if bridgeStore.isTesting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "speedometer")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(hex: "34C759")))
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(bridgeStore.isTesting)
                .accessibilityLabel(L10n.t("Пинг и авто-выбор", "Ping & auto-select"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            if bridgeStore.isTesting {
                ProgressView(value: min(max(bridgeStore.testProgress, 0), 1))
                    .tint(Color(hex: "34C759"))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
            } else if let msg = bridgeStore.lastStatusMessage, !msg.isEmpty {
                Divider().overlay(ThemePalette.hairline())
                Text(msg)
                    .font(ThemePalette.uiFont(11.5))
                    .foregroundStyle(textSecondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
            }
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(cardBg))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
    }

    private func statPill(label: String, value: String, unit: String? = nil, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .contentTransition(.numericText())
                if let unit {
                    Text(unit)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(color.opacity(0.8))
                }
            }
            Text(label)
                .font(ThemePalette.uiFont(10.5))
                .foregroundStyle(textSecondary)
        }
    }

    private var verticalSep: some View {
        Rectangle()
            .fill(ThemePalette.hairline())
            .frame(width: 0.7, height: 24)
    }

    // MARK: - Filter Pill Strip

    private var compactFilterStrip: some View {
        let allShownSelected = !filteredBridges.isEmpty && filteredBridges.allSatisfy(\.isSelected)
        return HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(BridgeTransport.allCases) { transport in
                        let active = selectedFilter == transport
                        let cnt = count(for: transport)
                        Button {
                            Haptics.selection()
                            withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                                selectedFilter = transport
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(transport.title)
                                Text("\(cnt)")
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .opacity(active ? 0.85 : 0.55)
                            }
                            .font(ThemePalette.uiFont(12.5, weight: active ? .semibold : .medium))
                            .foregroundStyle(active ? (isLight ? .white : .black) : textPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(active ? (isLight ? Color(hex: "1C1C1E") : .white) : cardBg)
                            )
                            .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: active ? 0 : 0.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 16)
            }

            if !filteredBridges.isEmpty {
                Button {
                    Haptics.selection()
                    bridgeStore.setSelectionForAll(matching: selectedFilter, selected: !allShownSelected)
                } label: {
                    Text(allShownSelected ? L10n.t("Снять", "None") : L10n.t("Все", "All"))
                        .font(ThemePalette.uiFont(12, weight: .semibold))
                        .foregroundStyle(allShownSelected ? textSecondary : Color(hex: "0A84FF"))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(cardBg))
                }
                .buttonStyle(.plain)
                .padding(.trailing, 16)
            }
        }
    }

    // MARK: - Dense Bridge Row (~46pt height)

    private func denseBridgeRow(_ bridge: TorBridge) -> some View {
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
            HStack(spacing: 10) {
                Image(systemName: bridge.isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(bridge.isSelected ? Color(hex: "34C759") : textSecondary.opacity(0.35))

                Text(shortCode)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(bridge.isCustom ? .black : tColor)
                    .frame(width: 24, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(bridge.isCustom ? Color(hex: "FFD60A") : tColor.opacity(isLight ? 0.13 : 0.20))
                    )

                Text(bridge.displayAddress)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                if bridge.workedOnWifi {
                    Image(systemName: "wifi").font(.system(size: 9)).foregroundStyle(Color(hex: "34C759").opacity(0.9))
                }
                if bridge.workedOnCellular {
                    Image(systemName: "cellularbars").font(.system(size: 9)).foregroundStyle(Color(hex: "34C759").opacity(0.9))
                }

                Spacer(minLength: 4)

                latencyBadge(for: bridge)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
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
            ProgressView().controlSize(.mini)
        case .online:
            let ms = bridge.latencyMs ?? 0
            let color: Color = ms < 130 ? Color(hex: "34C759") : (ms < 300 ? Color(hex: "FF9500") : Color(hex: "FF6B35"))
            let bars = ms < 130 ? 3 : (ms < 300 ? 2 : 1)
            HStack(spacing: 4) {
                HStack(alignment: .bottom, spacing: 1.5) {
                    ForEach(1...3, id: \.self) { idx in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(idx <= bars ? color : textSecondary.opacity(0.22))
                            .frame(width: 2.5, height: CGFloat(3 + idx * 3))
                    }
                }
                Text("\(ms)")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(color)
                    .frame(minWidth: 26, alignment: .trailing)
            }
        case .offline:
            Text(L10n.t("Офф", "Off"))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color(hex: "FF3B30"))
        case .untested:
            Text("—")
                .font(.system(size: 12))
                .foregroundStyle(textSecondary.opacity(0.4))
        }
    }

    private func transportColor(_ t: BridgeTransport) -> Color {
        switch t {
        case .obfs4: return Color(hex: "0A84FF")
        case .webtunnel: return Color(hex: "30B0C7")
        case .snowflake: return Color(hex: "5AC8FA")
        default: return Color(hex: "8E8E93")
        }
    }

    // MARK: - Bottom Floating Capsule Dock

    private var bottomActionDock: some View {
        HStack(spacing: 10) {
            Button {
                Haptics.light()
                pasteInput = ""
                showAddSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .bold))
                    Text(L10n.t("Свой мост", "Add"))
                        .font(ThemePalette.uiFont(14, weight: .semibold))
                }
                .foregroundStyle(textPrimary)
                .padding(.horizontal, 18)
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
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(L10n.t("Запустить (\(selectedTotalCount))", "Start (\(selectedTotalCount))"))
                        .font(ThemePalette.uiFont(14.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Capsule().fill(Color(hex: "34C759")))
                .shadow(color: Color(hex: "34C759").opacity(0.28), radius: 8, y: 4)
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
                        .foregroundStyle(Color(hex: "0A84FF"))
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
                    .foregroundStyle(Color(hex: "34C759"))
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
                    .foregroundStyle(textPrimary)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }
}
