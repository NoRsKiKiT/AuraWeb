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
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }

    private var filteredBridges: [TorBridge] {
        bridgeStore.bridges.filter { b in
            switch selectedFilter {
            case .all: return true
            case .custom: return b.isCustom
            default: return b.transport == selectedFilter
            }
        }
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
                List {
                    // 1. Compact Status + Primary Actions
                    Section {
                        VStack(spacing: 10) {
                            HStack {
                                Text(L10n.t("Выбрано \(selectedTotalCount)/\(bridgeStore.bridges.count)", "Selected \(selectedTotalCount)/\(bridgeStore.bridges.count)"))
                                    .font(ThemePalette.uiFont(14, weight: .semibold))
                                    .foregroundStyle(textPrimary)
                                Text("•")
                                    .foregroundStyle(textSecondary)
                                Text(L10n.t("Онлайн: \(onlineCount)", "Online: \(onlineCount)"))
                                    .font(ThemePalette.uiFont(13))
                                    .foregroundStyle(onlineCount > 0 ? Color(hex: "34C759") : textSecondary)
                                Spacer()
                                if let bestPingMs {
                                    Text(L10n.t("\(bestPingMs) мс", "\(bestPingMs) ms"))
                                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(Color(hex: "34C759"))
                                }
                            }

                            HStack(spacing: 8) {
                                Button {
                                    Task { await bridgeStore.updateFromNetwork() }
                                } label: {
                                    Label(bridgeStore.isUpdating ? L10n.t("Обновление…", "Updating…") : L10n.t("Обновить", "Update"), systemImage: "arrow.triangle.2.circlepath")
                                        .font(ThemePalette.uiFont(13.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: "007AFF").opacity(bridgeStore.isUpdating ? 0.55 : 1)))
                                }
                                .buttonStyle(.plain)
                                .disabled(bridgeStore.isUpdating)

                                Button {
                                    Task { await bridgeStore.testBridges(filter: selectedFilter, limit: 30, autoSelectBest: true) }
                                } label: {
                                    Label(bridgeStore.isTesting ? L10n.t("Тест…", "Testing…") : L10n.t("Пинг и авто", "Ping & Best"), systemImage: "speedometer")
                                        .font(ThemePalette.uiFont(13.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(hex: "34C759").opacity(bridgeStore.isTesting ? 0.55 : 1)))
                                }
                                .buttonStyle(.plain)
                                .disabled(bridgeStore.isTesting)
                            }

                            if bridgeStore.isTesting {
                                ProgressView(value: min(max(bridgeStore.testProgress, 0), 1))
                                    .tint(Color(hex: "34C759"))
                            } else if let msg = bridgeStore.lastStatusMessage, !msg.isEmpty {
                                Text(msg)
                                    .font(ThemePalette.uiFont(11.5))
                                    .foregroundStyle(textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 2)
                        .listRowBackground(rowBg)
                    }

                    // 2. Filter Strip + Select All
                    Section {
                        VStack(spacing: 8) {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(BridgeTransport.allCases) { transport in
                                        let active = selectedFilter == transport
                                        Button {
                                            Haptics.selection()
                                            withAnimation(Motion.snappy()) { selectedFilter = transport }
                                        } label: {
                                            Text(transport.title)
                                                .font(ThemePalette.uiFont(12.5, weight: active ? .semibold : .medium))
                                                .foregroundStyle(active ? .white : textPrimary)
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 6)
                                                .background(Capsule().fill(active ? Color(hex: "007AFF") : (isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.08))))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            let allShownSelected = !filteredBridges.isEmpty && filteredBridges.allSatisfy(\.isSelected)
                            HStack {
                                Text("\(filteredBridges.count) • \(bridgeStore.lastSourceName)")
                                    .font(ThemePalette.uiFont(11.5))
                                    .foregroundStyle(textSecondary)
                                    .lineLimit(1)
                                Spacer()
                                if !filteredBridges.isEmpty {
                                    Button(allShownSelected ? L10n.t("Снять все", "Clear") : L10n.t("Выбрать все", "Select All")) {
                                        Haptics.selection()
                                        bridgeStore.setSelectionForAll(matching: selectedFilter, selected: !allShownSelected)
                                    }
                                    .font(ThemePalette.uiFont(12, weight: .semibold))
                                    .foregroundStyle(allShownSelected ? textSecondary : Color(hex: "007AFF"))
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .listRowBackground(rowBg)
                    }

                    // 3. Compact Bridge Rows (8–10 visible per screen)
                    Section {
                        if filteredBridges.isEmpty {
                            Text(L10n.t("В этой категории нет мостов", "No bridges in this filter"))
                                .font(ThemePalette.uiFont(14))
                                .foregroundStyle(textSecondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 18)
                                .listRowBackground(rowBg)
                        } else {
                            ForEach(filteredBridges) { bridge in
                                compactBridgeRow(bridge)
                                    .listRowBackground(rowBg)
                                    .swipeActions(edge: .trailing) {
                                        Button(L10n.t("Удалить", "Delete"), role: .destructive) {
                                            bridgeStore.delete(bridge: bridge)
                                        }
                                    }
                            }
                        }
                    }

                    // Safe spacer for compact bottom dock
                    Section { Color.clear.frame(height: 52).listRowBackground(Color.clear) }
                }
                .listStyle(.insetGrouped)
                .listSectionSpacing(.compact)
                .scrollContentBackground(.hidden)

                // Compact bottom dock
                HStack(spacing: 10) {
                    Button {
                        Haptics.light()
                        pasteInput = ""
                        showAddSheet = true
                    } label: {
                        Label(L10n.t("Свой мост", "Add"), systemImage: "plus")
                            .font(ThemePalette.uiFont(14, weight: .semibold))
                            .foregroundStyle(textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background { LiquidGlassBackground(shape: Capsule(), tintOpacity: max(0.75, settings.glassOpacity), interactive: true) }
                    }
                    .buttonStyle(LiquidPressStyle())

                    Button {
                        Haptics.medium()
                        settings.torMode = .bridges
                        tor.connect()
                        dismiss()
                    } label: {
                        Label(L10n.t("Запустить Tor", "Start Tor"), systemImage: "bolt.fill")
                            .font(ThemePalette.uiFont(14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Capsule().fill(Color(hex: "34C759")))
                    }
                    .buttonStyle(LiquidPressStyle())
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Мосты Tor", "Tor Bridges"))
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
                        .foregroundStyle(Color(hex: "007AFF"))
                }
            }
            .sheet(isPresented: $showAddSheet) { addCustomBridgeSheet }
            .sheet(isPresented: $showFeedURLSheet) { customFeedSheet }
            .sheet(isPresented: $showExportSheet) { ShareSheet(items: [bridgeStore.exportText()]) }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    private func compactBridgeRow(_ bridge: TorBridge) -> some View {
        let tColor = transportColor(bridge.transport)
        return Button {
            Haptics.selection()
            bridgeStore.toggleSelection(for: bridge)
        } label: {
            HStack(spacing: 11) {
                Image(systemName: bridge.isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(bridge.isSelected ? Color(hex: "34C759") : textSecondary.opacity(0.42))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(bridge.transport.title)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(tColor.opacity(isLight ? 0.12 : 0.18)))
                        if bridge.isCustom {
                            Text(L10n.t("МОЙ", "OWN"))
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color(hex: "FFD60A")))
                        }
                        if bridge.workedOnWifi {
                            Image(systemName: "wifi").font(.system(size: 9)).foregroundStyle(Color(hex: "34C759"))
                        }
                        if bridge.workedOnCellular {
                            Image(systemName: "cellularbars").font(.system(size: 9)).foregroundStyle(Color(hex: "34C759"))
                        }
                    }
                    Text(bridge.displayAddress)
                        .font(.system(size: 13.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 6)

                latencyBadge(for: bridge)
            }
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
            ProgressView().controlSize(.small)
        case .online:
            let ms = bridge.latencyMs ?? 0
            let color: Color = ms < 130 ? Color(hex: "34C759") : (ms < 300 ? Color(hex: "FF9500") : Color(hex: "FF6B35"))
            let bars = ms < 130 ? 3 : (ms < 300 ? 2 : 1)
            HStack(spacing: 4) {
                HStack(alignment: .bottom, spacing: 1.5) {
                    ForEach(1...3, id: \.self) { idx in
                        RoundedRectangle(cornerRadius: 1)
                            .fill(idx <= bars ? color : textSecondary.opacity(0.25))
                            .frame(width: 2.5, height: CGFloat(3 + idx * 3))
                    }
                }
                Text(L10n.t("\(ms) мс", "\(ms) ms"))
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(color)
            }
        case .offline:
            Text(L10n.t("Офф", "Off"))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(hex: "FF3B30"))
        case .untested:
            Text("—")
                .font(.system(size: 13))
                .foregroundStyle(textSecondary.opacity(0.45))
        }
    }

    private func transportColor(_ t: BridgeTransport) -> Color {
        switch t {
        case .obfs4: return Color(hex: "007AFF")
        case .webtunnel: return Color(hex: "30B0C7")
        case .snowflake: return Color(hex: "5AC8FA")
        default: return Color(hex: "8E8E93")
        }
    }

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
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(rowBg))
                    .foregroundStyle(textPrimary)
                Button {
                    if let clip = UIPasteboard.general.string {
                        pasteInput = clip
                        Haptics.light()
                    }
                } label: {
                    Label(L10n.t("Вставить из буфера", "Paste from clipboard"), systemImage: "doc.on.clipboard")
                        .font(ThemePalette.uiFont(14, weight: .medium))
                        .foregroundStyle(Color(hex: "007AFF"))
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
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(rowBg))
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
