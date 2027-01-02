import SwiftUI

struct TorControlSheet: View {
    @ObservedObject var tor: TorManager
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var browser: BrowserStore
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showLogs = false
    @State private var showSocksEditor = false
    @State private var showBridgesSheetLocal = false
    @State private var showNeedTorForTestAlert = false
    @State private var pendingTestActionName = ""
    @State private var isRotatingCircuit = false
    @State private var orbitSpin = false
    @State private var selectedHopID: String?

    private var isLight: Bool { settings.themeMode.resolvedIsLight }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }

    private var accent: Color { wpTheme.activeAccent }

    private var statusAccent: Color {
        switch tor.phase {
        case .connected: return Color(hex: "34C759")
        case .connecting: return Color(hex: "FF9500")
        case .error: return Color(hex: "FF3B30")
        case .disconnected: return tor.isExternalVPNActive ? accent : accent.opacity(0.82)
        }
    }

    private var statusTitle: String {
        switch tor.phase {
        case .connected:
            return tor.isUsingSnowflake ? "Snowflake" : L10n.t("Tor подключён", "Tor Connected")
        case .connecting(let p, _):
            return L10n.t("Подключение \(p)%", "Connecting \(p)%")
        case .error:
            return L10n.t("Ошибка", "Error")
        case .disconnected:
            return "Tor OFF"
        }
    }

    private var statusSubtitle: String {
        switch tor.phase {
        case .connected:
            return "\(tor.activeTransportLabel) • \(tor.currentNetworkKind.title)\(tor.isExternalVPNActive ? " • VPN" : "")"
        case .connecting(_, let summary):
            return summary
        case .error(let msg):
            return msg
        case .disconnected:
            return tor.isExternalVPNActive
                ? L10n.t("VPN обнаружен", "VPN detected")
                : L10n.t("Нажмите, чтобы включить", "Tap to connect")
        }
    }

    private var currentCountryOption: TorCountryOption {
        TorCountryOption.presets.first(where: { $0.code == settings.exitCountryCode.lowercased() })
            ?? TorCountryOption(code: "", name: L10n.t("Авто", "Auto"), flag: "🌐")
    }

    private var bridgeSubtitle: String {
        let selected = bridgeStore.bridges.filter { $0.isSelected && $0.isEnabled && $0.lastStatus != .offline }.count
        let total = bridgeStore.bridges.count
        let best = bridgeStore.bridges.compactMap { $0.lastStatus == .online ? $0.latencyMs : nil }.min()
        if let best {
            return "\(selected)/\(total) • \(L10n.t("\(best) мс", "\(best) ms"))"
        }
        return "\(selected)/\(total)"
    }

    var body: some View {
        NavigationStack {
            List {
                // 1. Unified Aura Web / Bridges-Style Hero Card (Power + Telemetry + Integrated Mode Strip)
                Section {
                    VStack(spacing: 12) {
                        compactHeroContent

                        compactModeStrip

                        HStack(spacing: 8) {
                            Button {
                                Haptics.light()
                                if tor.phase.isConnected {
                                    Task { await tor.verifyTorExit(autoRotateIfDead: false) }
                                } else {
                                    pendingTestActionName = L10n.t("Тест выхода", "Exit Check")
                                    showNeedTorForTestAlert = true
                                }
                            } label: {
                                Label(
                                    tor.isVerifyingExit ? L10n.t("Проверка…", "Checking…") : L10n.t("Тест выхода", "Check Exit"),
                                    systemImage: tor.torExitCheckStatus.hasPrefix("OK") ? "checkmark.shield.fill" : "network"
                                )
                                .font(ThemePalette.uiFont(12.5, weight: .semibold))
                                .foregroundStyle(tor.torExitCheckStatus.hasPrefix("OK") ? Color(hex: "34C759") : accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8.5)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill((tor.torExitCheckStatus.hasPrefix("OK") ? Color(hex: "34C759") : accent).opacity(isLight ? 0.10 : 0.16)))
                            }
                            .buttonStyle(LiquidPressStyle())

                            Button {
                                Haptics.light()
                                if tor.phase.isConnected {
                                    Task { await tor.runSpeedTest() }
                                } else {
                                    pendingTestActionName = L10n.t("Тест скорости", "Speed Test")
                                    showNeedTorForTestAlert = true
                                }
                            } label: {
                                Label(
                                    tor.isSpeedTesting ? L10n.t("Замер…", "Testing…") : (tor.lastSpeedTest?.formattedSpeed ?? L10n.t("Тест скорости", "Speed Test")),
                                    systemImage: "speedometer"
                                )
                                .font(ThemePalette.uiFont(12.5, weight: .semibold))
                                .foregroundStyle(accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8.5)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(accent.opacity(isLight ? 0.10 : 0.16)))
                            }
                            .buttonStyle(LiquidPressStyle())
                        }
                    }
                    .padding(13)
                    .background {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(rowBg)
                            .overlay {
                                if !isLight {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [statusAccent.opacity(0.14), .clear],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                }
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(statusAccent.opacity(isLight ? 0.16 : 0.28), lineWidth: 0.8)
                            }
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 2, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                // 2. Compact 3-Hop Route Strip (only when active)
                if tor.phase.isConnected || !tor.circuitHops.isEmpty {
                    Section(L10n.t("МАРШРУТ", "ROUTE")) {
                        compactRouteContent
                            .listRowInsets(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
                            .listRowBackground(rowBg)
                    }
                }

                // 3. Custom SOCKS5 Editor (when selected)
                if showSocksEditor || settings.torMode == .customSocks5 {
                    Section(L10n.t("СВОЙ SOCKS5", "CUSTOM SOCKS5")) {
                        compactSocksEditor
                            .listRowBackground(rowBg)
                    }
                }

                // 4. Essential Controls (Telegram jewel-tone icons, live accent tint)
                Section {
                    Button {
                        Haptics.light()
                        showBridgesSheetLocal = true
                    } label: {
                        HStack(spacing: 12) {
                            TelegramSquircleIcon(symbol: "antenna.radiowaves.left.and.right", colors: [Color(hex: "7C3AED"), Color(hex: "A855F7")], size: 28)
                            Text(L10n.t("Мосты и пинг", "Bridges & Ping"))
                                .font(ThemePalette.uiFont(15.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Text(bridgeSubtitle)
                                .font(.system(size: 13.5, design: .monospaced))
                                .foregroundStyle(textSecondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary.opacity(0.5))
                        }
                    }
                    .listRowBackground(rowBg)

                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "globe", colors: [Color(hex: "0EA5E9"), Color(hex: "22D3EE")], size: 28)
                        Picker(selection: $settings.exitCountryCode) {
                            ForEach(TorCountryOption.presets) { opt in
                                Text("\(opt.flag) \(opt.code.isEmpty ? L10n.t("Авто", "Auto") : opt.name)").tag(opt.code)
                            }
                        } label: {
                            Text(L10n.t("Страна выхода", "Exit Country"))
                                .font(ThemePalette.uiFont(15.5))
                                .foregroundStyle(textPrimary)
                        }
                        .pickerStyle(.menu)
                        .tint(textSecondary)
                    }
                    .listRowBackground(rowBg)

                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "lock.shield.fill", colors: [Color(hex: "28CD41"), Color(hex: "34C759")], size: 28)
                        Toggle("Kill-Switch", isOn: $settings.failClosedKillSwitch)
                            .font(ThemePalette.uiFont(15.5))
                            .tint(accent)
                    }
                    .listRowBackground(rowBg)

                    HStack(spacing: 12) {
                        TelegramSquircleIcon(symbol: "capsule.fill", colors: [Color(hex: "F97316"), Color(hex: "FB923C")], size: 28)
                        Toggle("Dynamic Island", isOn: $settings.liveActivityEnabled)
                            .font(ThemePalette.uiFont(15.5))
                            .tint(accent)
                    }
                    .listRowBackground(rowBg)

                    Button {
                        withAnimation(Motion.snappy()) {
                            if settings.torMode == .customSocks5 {
                                showSocksEditor.toggle()
                            } else {
                                settings.torMode = .customSocks5
                                showSocksEditor = true
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            TelegramSquircleIcon(symbol: "network", colors: [Color(hex: "636366"), Color(hex: "8E8E93")], size: 28)
                            Text(L10n.t("Свой SOCKS5", "Custom SOCKS5"))
                                .font(ThemePalette.uiFont(15.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Text(settings.torMode == .customSocks5 ? "\(settings.customSocksHost):\(settings.customSocksPort)" : L10n.t("Выкл", "Off"))
                                .font(.system(size: 13.5, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(rowBg)
                }

                // 5. Collapsible Compact Core Log
                Section {
                    DisclosureGroup(isExpanded: $showLogs) {
                        if tor.logs.isEmpty {
                            Text(L10n.t("Логи появятся после запуска.", "Logs appear after Tor starts."))
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        } else {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(Array(tor.logs.suffix(24).enumerated()), id: \.offset) { _, line in
                                    Text(line)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(logColor(for: line))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .padding(.vertical, 4)

                            Button {
                                ClipboardGuard.copySensitive(tor.logs.joined(separator: "\n"), expiresIn: 60)
                                Haptics.success()
                                browser.showToast(L10n.t("Лог скопирован (60с)", "Log copied (60s)"), symbol: "doc.on.doc", style: .success)
                            } label: {
                                Label(L10n.t("Копировать лог", "Copy log"), systemImage: "doc.on.doc")
                                    .font(ThemePalette.uiFont(13.5, weight: .medium))
                                    .foregroundStyle(accent)
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            TelegramSquircleIcon(symbol: "terminal.fill", colors: [Color(hex: "475569"), Color(hex: "64748B")], size: 28)
                            Text(L10n.t("Журнал ядра", "Core Log"))
                                .font(ThemePalette.uiFont(15.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Text("\(tor.logs.count)")
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        }
                    }
                    .listRowBackground(rowBg)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(bg.ignoresSafeArea())
            .navigationTitle("Tor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        Haptics.light()
                        tor.refreshVPNStatus()
                        tor.syncTorLogFile()
                        Task { await tor.measureLocalTorRTT() }
                        tor.refreshCircuits()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(accent)
                }
            }
            .onAppear {
                showSocksEditor = (settings.torMode == .customSocks5)
                tor.syncTorLogFile()
                if case .error = tor.phase { showLogs = true }
                syncOrbitAnimation()
            }
            .onChange(of: tor.phase) { _, newPhase in
                if case .error = newPhase {
                    tor.syncTorLogFile()
                    withAnimation(Motion.snappy()) { showLogs = true }
                }
                syncOrbitAnimation()
            }
            .sheet(isPresented: $showBridgesSheetLocal) {
                BridgesView(bridgeStore: bridgeStore, tor: tor, settings: settings)
                    .tint(accent)
                    .presentationDetents([.fraction(0.76), .large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
            }
            .alert(
                pendingTestActionName.isEmpty ? L10n.t("Нужен Tor", "Tor Required") : pendingTestActionName,
                isPresented: $showNeedTorForTestAlert
            ) {
                Button(L10n.t("Включить Tor", "Connect Tor")) {
                    tor.connect()
                }
                Button(L10n.t("Закрыть", "Close"), role: .cancel) {}
            } message: {
                Text(L10n.t("Эта проверка работает только при включённом Tor.", "This check works only when Tor is connected."))
            }
        }
        .tint(accent)
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    private func syncOrbitAnimation() {
        guard !settings.reducedMotionOverride else { orbitSpin = false; return }
        if tor.phase.isConnecting {
            withAnimation(.linear(duration: 3.5).repeatForever(autoreverses: false)) { orbitSpin = true }
        } else {
            withAnimation(.easeOut(duration: 0.25)) { orbitSpin = false }
        }
    }

    private var compactHeroContent: some View {
        let progressValue: CGFloat = {
            if tor.phase.isConnected { return 1.0 }
            if case .connecting(let p, _) = tor.phase { return CGFloat(max(0.08, Double(p) / 100.0)) }
            return 0.0
        }()

        return HStack(spacing: 14) {
            Button {
                Haptics.medium()
                tor.toggleConnection()
            } label: {
                ZStack {
                    Circle()
                        .stroke(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.10), lineWidth: 4.5)
                        .frame(width: 62, height: 62)

                    Circle()
                        .trim(from: 0, to: progressValue)
                        .stroke(statusAccent, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                        .rotationEffect(.degrees(orbitSpin ? 270 : -90))
                        .frame(width: 62, height: 62)
                        .animation(settings.reducedMotionOverride ? nil : .spring(response: 0.64, dampingFraction: 0.93), value: progressValue)

                    Circle()
                        .fill(tor.phase == .disconnected ? (isLight ? Color(hex: "F2F2F7") : Color(hex: "2C2C2E")) : statusAccent)
                        .frame(width: 48, height: 48)

                    Image(systemName: tor.phase.isConnecting ? "stop.fill" : "power")
                        .font(.system(size: tor.phase.isConnecting ? 16 : 21, weight: .semibold))
                        .foregroundStyle(tor.phase == .disconnected && isLight ? Color(hex: "1C1C1E") : .white)
                }
            }
            .buttonStyle(LiquidPressStyle())

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(statusTitle)
                        .font(ThemePalette.uiFont(17.5, weight: .semibold))
                        .foregroundStyle(textPrimary)
                        .contentTransition(.numericText())
                    if tor.torExitCheckStatus.hasPrefix("OK") {
                        Text("OK")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color(hex: "34C759"))
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color(hex: "34C759").opacity(0.16)))
                    }
                }
                Text(statusSubtitle)
                    .font(ThemePalette.uiFont(12.5))
                    .foregroundStyle(textSecondary)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    miniMetric(L10n.t("Пинг", "Ping"), tor.currentLatencyMs > 0 ? TorManager.formatLatency(tor.currentLatencyMs) : "—")
                    miniMetric(L10n.t("Порт", "Port"), tor.socksPort > 0 ? ":\(tor.socksPort)" : "—")
                    if let spd = tor.lastSpeedTest?.formattedSpeed {
                        miniMetric(L10n.t("Скор.", "Spd"), spd)
                    }
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
    }

    private func miniMetric(_ k: String, _ v: String) -> some View {
        HStack(spacing: 3) {
            Text(k).font(.system(size: 11)).foregroundStyle(textSecondary)
            Text(v).font(.system(size: 11.5, weight: .semibold, design: .monospaced)).foregroundStyle(textPrimary)
        }
    }

    private var compactRouteContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Text("📱").font(.system(size: 17))
                ForEach(tor.circuitHops) { hop in
                    routeLine
                    Button {
                        Haptics.selection()
                        withAnimation(Motion.snappy()) {
                            selectedHopID = (selectedHopID == hop.id) ? nil : hop.id
                        }
                    } label: {
                        Text(hop.flagEmoji)
                            .font(.system(size: 18))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(selectedHopID == hop.id ? statusAccent.opacity(0.22) : (isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.08))))
                    }
                    .buttonStyle(.plain)
                }
                routeLine
                Image(systemName: "lock.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "34C759"))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color(hex: "34C759").opacity(0.15)))

                Spacer(minLength: 8)

                Button {
                    Haptics.light()
                    isRotatingCircuit = true
                    tor.requestNewCircuit { _ in isRotatingCircuit = false }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(wpTheme.activeAccent)
                        .rotationEffect(.degrees(isRotatingCircuit ? 360 : 0))
                        .animation(isRotatingCircuit ? .linear(duration: 0.75).repeatForever(autoreverses: false) : .default, value: isRotatingCircuit)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(wpTheme.activeAccent.opacity(isLight ? 0.10 : 0.16)))
                }
                .buttonStyle(.plain)
            }

            if let hop = tor.circuitHops.first(where: { $0.id == selectedHopID }) ?? tor.circuitHops.last {
                Text("\(hop.role) • \(hop.nickname) • \(hop.countryName) (\(hop.ip))")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(textSecondary)
                    .lineLimit(1)
            } else {
                Text(L10n.t("Построение цепочки…", "Building circuit…"))
                    .font(ThemePalette.uiFont(12))
                    .foregroundStyle(textSecondary)
            }
        }
    }

    private var routeLine: some View {
        Rectangle()
            .fill(textSecondary.opacity(0.28))
            .frame(maxWidth: 16, maxHeight: 1.5)
            .padding(.horizontal, 2)
    }

    private var compactModeStrip: some View {
        HStack(spacing: 6) {
            modeChip(L10n.t("Авто", "Auto"), active: settings.torMode == .auto) {
                selectMode(.auto)
            }
            modeChip("VPN", active: settings.torMode == .vpnDirect) {
                selectMode(.vpnDirect)
            }
            modeChip(L10n.t("Мосты", "Bridges"), active: settings.torMode == .bridges) {
                selectMode(.bridges)
            }
            modeChip("Snow", active: settings.torMode == .snowflake) {
                selectMode(.snowflake)
            }
        }
    }

    private func modeChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(ThemePalette.uiFont(13, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .white : textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(active ? wpTheme.activeAccent : (isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.08)))
                )
        }
        .buttonStyle(.plain)
    }

    private func selectMode(_ mode: TorMode) {
        Haptics.selection()
        settings.torMode = mode
        if mode != .customSocks5 {
            showSocksEditor = false
        }
    }

    private var compactSocksEditor: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                TextField("127.0.0.1", text: $settings.customSocksHost)
                    .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    .font(.system(size: 13.5, design: .monospaced))
                Divider().frame(height: 18)
                TextField("9050", text: $settings.customSocksPort)
                    .keyboardType(.numberPad).frame(width: 64)
                    .font(.system(size: 13.5, design: .monospaced))
            }
            HStack(spacing: 8) {
                TextField(L10n.t("Логин (опц.)", "User (opt.)"), text: $settings.customSocksUsername)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .font(.system(size: 13.5))
                Divider().frame(height: 18)
                SecureField(L10n.t("Пароль", "Password"), text: $settings.customSocksPassword)
                    .font(.system(size: 13.5))
            }
            if tor.isCustomSocksNonLoopback && (!settings.customSocksUsername.isEmpty || !settings.customSocksPassword.isEmpty) {
                Text(L10n.t("Внимание: SOCKS5 передаёт логин и пароль без шифрования (RFC 1929).", "Warning: SOCKS5 sends credentials in plaintext (RFC 1929)."))
                    .font(ThemePalette.uiFont(11.5))
                    .foregroundStyle(ThemePalette.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(L10n.t("Подключить SOCKS5", "Connect SOCKS5")) {
                guard settings.parsedCustomSocksPort != nil,
                      !settings.customSocksHost.trimmingCharacters(in: .whitespaces).isEmpty else {
                    Haptics.error()
                    browser.showToast(L10n.t("Укажите адрес и порт (1–65535)", "Enter host and port (1–65535)"), symbol: "exclamationmark.triangle", style: .warning)
                    return
                }
                Haptics.medium()
                settings.torMode = .customSocks5
                tor.connect()
            }
            .font(ThemePalette.uiFont(14, weight: .semibold))
            .foregroundStyle(wpTheme.activeAccent)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
        }
    }

    private func logColor(for line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("[err]") || lower.contains("ошибка") || lower.contains("таймаут") { return Color(hex: "FF3B30") }
        if lower.contains("[warn]") || lower.contains("переход") || lower.contains("отклонён") { return Color(hex: "FF9500") }
        if lower.contains("100%") || lower.contains("готов") || lower.contains(" ok") { return Color(hex: "34C759") }
        return textPrimary.opacity(0.82)
    }
}
