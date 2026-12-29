import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var browser: BrowserStore
    @Environment(\.dismiss) private var dismiss

    @State private var showTorModal = false
    @State private var showBridgesModal = false
    @State private var showUpdatesSheet = false
    @State private var showDiagnosticsSheet = false
    @State private var showExportPassAlert = false
    @State private var exportPassphrase = ""
    @State private var exportedBackupURL: URL?
    @State private var showBackupImporter = false
    @State private var pendingImportURL: URL?
    @State private var showImportPassAlert = false
    @State private var importPassphrase = ""

    private var isLight: Bool { settings.themeMode == .light }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }

    private var torStatusBadgeText: String {
        if tor.phase.isConnected {
            return tor.currentLatencyMs > 0 ? TorManager.formatLatency(tor.currentLatencyMs) : L10n.t("Вкл", "On")
        }
        if case .connecting(let p, _) = tor.phase { return "\(p)%" }
        return "Tor OFF"
    }

    private var torStatusDotColor: Color {
        switch tor.phase {
        case .connected: return Color(hex: "34C759")
        case .connecting: return Color(hex: "FF9500")
        case .error: return Color(hex: "FF3B30")
        case .disconnected: return tor.isExternalVPNActive ? Color(hex: "0A84FF") : textSecondary.opacity(0.45)
        }
    }

    private enum SettingsRoute: Hashable {
        case general, privacy, passwords, mediaVault, personalization, downloads, history, archive, about
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 12) {
                    // Compact Flagship Aura Web Hero Card (zero heavy shadow blur!)
                    compactHeroCard

                    // 1. Core Browser Controls (Pure SwiftUI Card — instant open!)
                    settingsCard {
                        NavigationLink(value: SettingsRoute.general) {
                            compactRow("gear", Color(hex: "8E8E93"),
                                       L10n.t("Основные", "General"),
                                       settings.language.title)
                        }
                        cardDivider

                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "magnifyingglass", colors: [Color(hex: "007AFF")], size: 26)
                            Text(L10n.t("Поисковик", "Search"))
                                .font(ThemePalette.uiFont(15))
                                .foregroundStyle(textPrimary)
                            Spacer(minLength: 6)
                            Menu {
                                ForEach(SearchEngine.selectableSearchEngines) { eng in
                                    Button {
                                        Haptics.selection()
                                        settings.defaultSearchEngine = eng
                                    } label: {
                                        HStack {
                                            Text(eng.isOnion ? "\(eng.title) (.onion)" : eng.title)
                                            if settings.defaultSearchEngine == eng {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(settings.defaultSearchEngine.title)
                                        .font(ThemePalette.uiFont(13.5, weight: .medium))
                                        .foregroundStyle(textSecondary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(textSecondary.opacity(0.65))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.07)))
                            }
                        }
                        .padding(.horizontal, 13)
                        .frame(minHeight: 43)

                        cardDivider

                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "translate", colors: [Color(hex: "5856D6")], size: 26)
                            Text(L10n.t("Перевод", "Translate"))
                                .font(ThemePalette.uiFont(15))
                                .foregroundStyle(textPrimary)
                            Spacer(minLength: 6)
                            Menu {
                                ForEach(TranslationLanguage.allCases) { lang in
                                    Button {
                                        Haptics.selection()
                                        settings.translationTarget = lang
                                    } label: {
                                        HStack {
                                            Text(lang.title)
                                            if settings.translationTarget == lang {
                                                Image(systemName: "checkmark")
                                            }
                                        }
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(settings.translationTarget.title)
                                        .font(ThemePalette.uiFont(13.5, weight: .medium))
                                        .foregroundStyle(textSecondary)
                                        .lineLimit(1)
                                    Image(systemName: "chevron.up.chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(textSecondary.opacity(0.65))
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.07)))
                            }
                        }
                        .padding(.horizontal, 13)
                        .frame(minHeight: 43)

                        cardDivider

                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "bolt.fill", colors: [Color(hex: "34C759")], size: 26)
                            Toggle(L10n.t("Автоподключение Tor", "Auto-connect Tor"), isOn: $settings.autoConnectTor)
                                .font(ThemePalette.uiFont(15))
                                .foregroundStyle(textPrimary)
                        }
                        .padding(.horizontal, 13)
                        .frame(minHeight: 43)
                    }

                    // 2. Privacy & Security (Private Folder goes DIRECTLY to Face ID -> Local Storage!)
                    settingsCard {
                        NavigationLink(value: SettingsRoute.privacy) {
                            compactRow("hand.raised.fill", Color(hex: "007AFF"),
                                       L10n.t("Конфиденциальность", "Privacy & Security"),
                                       settings.adBlockMode == .off ? L10n.t("Выкл", "Off") : settings.adBlockMode.title)
                        }
                        cardDivider

                        NavigationLink(value: SettingsRoute.passwords) {
                            compactRow("key.fill", Color(hex: "8E8E93"),
                                       L10n.t("Пароли", "Passwords"), "Face ID")
                        }
                        cardDivider

                        NavigationLink(value: SettingsRoute.mediaVault) {
                            SettingsVaultRow(title: settings.neutralVaultLabel, textPrimary: textPrimary, textSecondary: textSecondary)
                        }
                    }

                    // 3. Appearance & Library
                    settingsCard {
                        NavigationLink(value: SettingsRoute.personalization) {
                            compactRow("paintbrush.fill", Color(hex: "FF2D55"),
                                       L10n.t("Персонализация", "Personalization"),
                                       settings.themeMode.title)
                        }
                        cardDivider

                        NavigationLink(value: SettingsRoute.downloads) {
                            compactRow("arrow.down.circle.fill", Color(hex: "007AFF"),
                                       L10n.t("Загрузки", "Downloads"), nil)
                        }
                        cardDivider

                        NavigationLink(value: SettingsRoute.history) {
                            compactRow("clock.fill", Color(hex: "8E8E93"),
                                       L10n.t("История", "History"),
                                       browser.history.isEmpty ? nil : "\(browser.history.count)")
                        }
                        cardDivider

                        NavigationLink(value: SettingsRoute.archive) {
                            SettingsArchiveRow(textPrimary: textPrimary, textSecondary: textSecondary)
                        }
                    }

                    // 4. Updates, About & Diagnostics
                    settingsCard {
                        Button {
                            Haptics.light()
                            showUpdatesSheet = true
                        } label: {
                            SettingsUpdatesRow(textPrimary: textPrimary, textSecondary: textSecondary)
                        }
                        .buttonStyle(.plain)
                        cardDivider

                        NavigationLink(value: SettingsRoute.about) {
                            compactRow("info.circle.fill", Color(hex: "5856D6"),
                                       L10n.t("О приложении", "About Aura Web"), nil)
                        }
                        cardDivider

                        Button {
                            Haptics.light()
                            showDiagnosticsSheet = true
                        } label: {
                            compactRow("stethoscope", Color(hex: "8E8E93"),
                                       L10n.t("Диагностика", "Diagnostics"), nil)
                        }
                        .buttonStyle(.plain)
                    }

                    Text(L10n.t(
                        "Aura Block заблокировал: \(settings.totalBlockedTrackers + settings.totalBlockedRedirects) трекеров и окон.",
                        "Aura Block stopped \(settings.totalBlockedTrackers + settings.totalBlockedRedirects) trackers & popups."
                    ))
                    .font(ThemePalette.uiFont(11.5))
                    .foregroundStyle(textSecondary.opacity(0.8))
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)
                    .padding(.bottom, 12)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Настройки", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .general: GeneralSettingsView(settings: settings, browser: browser)
                case .privacy: PrivacySettingsView(settings: settings, browser: browser)
                case .passwords: PasswordManagerView(settings: settings, isEmbedded: true)
                case .mediaVault: VaultMediaStorageView(mediaStore: VaultMediaStore.shared, settings: settings)
                case .personalization: PersonalizationView(settings: settings)
                case .downloads: DownloadsView(settings: settings, isEmbedded: true)
                case .history: HistoryView(store: browser, settings: settings, isEmbedded: true)
                case .archive: OfflineArchiveView(store: browser, settings: settings, isEmbedded: true)
                case .about: aboutAppSubmenu
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(Color(hex: "0A84FF"))
                }
            }
            .sheet(isPresented: $showTorModal) { TorControlSheet(tor: tor, bridgeStore: bridgeStore, settings: settings, browser: browser) }
            .sheet(isPresented: $showBridgesModal) {
                BridgesView(bridgeStore: bridgeStore, tor: tor, settings: settings)
                    .presentationDetents([.fraction(0.76), .large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
            }
            .sheet(isPresented: $showUpdatesSheet) { GitHubUpdatesSheet(settings: settings, tor: tor, checker: UpdateCheckerService.shared) }
            .sheet(isPresented: $showDiagnosticsSheet) {
                NavigationStack {
                    DiagnosticsView(tor: tor, bridgeStore: bridgeStore, settings: settings)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(L10n.t("Готово", "Done")) { showDiagnosticsSheet = false }
                            }
                        }
                }
                .preferredColorScheme(ThemePalette.colorScheme)
            }
            .task {
                // Defer network check well past sheet presentation animation
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                guard !Task.isCancelled else { return }
                let checker = UpdateCheckerService.shared
                let shouldCheck: Bool = {
                    guard let last = checker.lastCheckedAt else { return true }
                    return Date().timeIntervalSince(last) > 300
                }()
                if shouldCheck && checker.state != .checking {
                    await checker.checkForUpdates(useTorProxy: settings.updateCheckViaTor)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    private func settingsCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(rowBg))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
    }

    private var cardDivider: some View {
        Divider()
            .overlay(ThemePalette.hairline())
            .padding(.leading, 50)
    }

    private var compactHeroCard: some View {
        let totalBlocked = settings.totalBlockedTrackers + settings.totalBlockedRedirects
        let selectedBridges = bridgeStore.bridges.filter(\.isSelected).count
        let bestPing = bridgeStore.bridges.compactMap { $0.lastStatus == .online ? $0.latencyMs : nil }.min()
        let glowColor = tor.phase.isConnected ? Color(hex: "34C759") : (tor.isExternalVPNActive ? Color(hex: "0A84FF") : settings.accentPalette.color)

        return VStack(spacing: 11) {
            HStack(spacing: 12) {
                ZStack(alignment: .bottomTrailing) {
                    Image(settings.selectedAppIcon.previewAsset)
                        .resizable()
                        .interpolation(.medium)
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(glowColor.opacity(0.45), lineWidth: 1.2)
                        )
                    Circle()
                        .fill(torStatusDotColor)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().stroke(rowBg, lineWidth: 2))
                        .offset(x: 2, y: 2)
                }

                VStack(alignment: .leading, spacing: 3.5) {
                    HStack(spacing: 6) {
                        Text(settings.effectiveDisguiseLabel)
                            .font(ThemePalette.uiFont(19, weight: .bold))
                            .foregroundStyle(textPrimary)
                            .lineLimit(1)
                        Text("V 1.0")
                            .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                            .foregroundStyle(isLight ? Color(hex: "1C1C1E") : .white)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14)))
                    }

                    Text(tor.phase.isConnected
                         ? "\(tor.activeTransportLabel)\(tor.currentLatencyMs > 0 ? " • \(TorManager.formatLatency(tor.currentLatencyMs))" : "")"
                         : (tor.isExternalVPNActive ? L10n.t("Tor OFF • VPN обнаружен", "Tor OFF • VPN detected") : "Tor OFF"))
                        .font(ThemePalette.uiFont(12, weight: .medium))
                        .foregroundStyle(textSecondary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        heroMiniChip(symbol: "checkmark.shield.fill", text: "\(totalBlocked)", color: Color(hex: "34C759"))
                        heroMiniChip(symbol: "lock.fill", text: "AES-256", color: Color(hex: "0A84FF"))
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                heroActionCard(
                    symbol: tor.phase.isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled",
                    title: "Tor",
                    subtitle: torStatusBadgeText,
                    accent: tor.phase.isConnected ? Color(hex: "34C759") : (tor.isExternalVPNActive ? Color(hex: "0A84FF") : Color(hex: "8E8E93"))
                ) {
                    Haptics.light()
                    showTorModal = true
                }
                heroActionCard(
                    symbol: "antenna.radiowaves.left.and.right",
                    title: L10n.t("Мосты", "Bridges"),
                    subtitle: bestPing != nil ? "\(selectedBridges)/\(bridgeStore.bridges.count) • \(bestPing!)мс" : "\(selectedBridges)/\(bridgeStore.bridges.count)",
                    accent: Color(hex: "30B0C7")
                ) {
                    Haptics.light()
                    showBridgesModal = true
                }
                SettingsUpdatesHeroButton(isLight: isLight, textPrimary: textPrimary, textSecondary: textSecondary) {
                    Haptics.light()
                    showUpdatesSheet = true
                }
            }
        }
        .padding(13)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(rowBg)
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [glowColor.opacity(isLight ? 0.08 : 0.14), .clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(glowColor.opacity(isLight ? 0.14 : 0.20), lineWidth: 0.7)
                }
        }
    }

    private func heroMiniChip(symbol: String, text: String, color: Color) -> some View {
        HStack(spacing: 3.5) {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(textPrimary.opacity(0.85))
        }
        .padding(.horizontal, 6.5)
        .padding(.vertical, 2)
        .background(Capsule().fill(isLight ? Color.black.opacity(0.05) : Color.white.opacity(0.08)))
    }

    private func heroActionCard(symbol: String, title: String, subtitle: String, accent: Color, badge: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(isLight ? 0.14 : 0.20))
                        .frame(width: 28, height: 28)
                    Image(systemName: symbol)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(ThemePalette.uiFont(12.2, weight: .bold))
                        .foregroundStyle(textPrimary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(ThemePalette.uiFont(10, weight: .medium))
                        .foregroundStyle(badge ? Color(hex: "34C759") : textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isLight ? Color.black.opacity(0.035) : Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.5))
        }
        .buttonStyle(LiquidPressStyle())
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.secondary.opacity(0.45))
    }

    private func compactRow(_ symbol: String, _ color: Color, _ title: String, _ value: String?, showChevron: Bool = true, valueAccent: Bool = false) -> some View {
        HStack(spacing: 11) {
            TelegramSquircleIcon(symbol: symbol, colors: [color], size: 26)
            Text(title)
                .font(ThemePalette.uiFont(15, weight: .regular))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
            Spacer(minLength: 6)
            if let value {
                if valueAccent {
                    Text(value)
                        .font(ThemePalette.uiFont(10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color(hex: "34C759")))
                } else {
                    Text(value)
                        .font(ThemePalette.uiFont(13.5))
                        .foregroundStyle(textSecondary)
                        .lineLimit(1)
                }
            }
            if showChevron {
                chevron
            }
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 43)
        .contentShape(Rectangle())
    }

    // MARK: - About Submenu

    private var aboutAppSubmenu: some View {
        let buildCommit = (Bundle.main.object(forInfoDictionaryKey: "DarkOnionBuildCommit") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let shortCommit = (buildCommit?.isEmpty == false) ? String(buildCommit!.prefix(7)) : "dev"

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                VStack(spacing: 8) {
                    Image(settings.selectedAppIcon.previewAsset)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.primary.opacity(0.12), lineWidth: 0.7))
                    Text("Aura Web")
                        .font(ThemePalette.uiFont(20, weight: .bold))
                        .foregroundStyle(textPrimary)
                    Text("V 1.0 • iOS")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)

                settingsCard {
                    Text(L10n.t(
                        "Сделал Костя, студент. Захотелось нормальный быстрый браузер на iPhone с Tor, щитом Aura Block и без лишнего мусора.",
                        "Made by Kostya, a student. Wanted a fast, clean iPhone browser with built-in Tor, Aura Block, and no extra clutter."
                    ))
                    .font(ThemePalette.uiFont(14))
                    .foregroundStyle(textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(13)
                }

                settingsCard {
                    aboutInfoRow(L10n.t("Разработчик", "Developer"), L10n.t("Костя (студент)", "Kostya (student)"))
                    Divider().overlay(ThemePalette.hairline()).padding(.leading, 13)
                    aboutInfoRow(L10n.t("Версия", "Version"), "V 1.0")
                    Divider().overlay(ThemePalette.hairline()).padding(.leading, 13)
                    aboutInfoRow(L10n.t("Сборка", "Commit"), shortCommit)
                    Divider().overlay(ThemePalette.hairline()).padding(.leading, 13)
                    aboutInfoRow(L10n.t("Движок", "Engine"), "WKWebView (WebKit)")
                    Divider().overlay(ThemePalette.hairline()).padding(.leading, 13)
                    aboutInfoRow("Tor", "CTor 0.4.9.18")
                }

                settingsCard {
                    Button {
                        Haptics.light()
                        exportPassphrase = ""
                        showExportPassAlert = true
                    } label: {
                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "square.and.arrow.up.fill", colors: [Color(hex: "34C759")], size: 26)
                            Text(L10n.t("Экспорт резервной копии", "Export Backup"))
                                .font(ThemePalette.uiFont(14.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Text("AES-256")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(textSecondary)
                        }
                        .padding(.horizontal, 13)
                        .frame(minHeight: 43)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    cardDivider

                    Button {
                        Haptics.light()
                        showBackupImporter = true
                    } label: {
                        HStack(spacing: 11) {
                            TelegramSquircleIcon(symbol: "square.and.arrow.down.fill", colors: [Color(hex: "0A84FF")], size: 26)
                            Text(L10n.t("Импорт резервной копии", "Import Backup"))
                                .font(ThemePalette.uiFont(14.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            chevron
                        }
                        .padding(.horizontal, 13)
                        .frame(minHeight: 43)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if let repoURL = URL(string: "https://github.com/NoRsKiKiT/DarkOnion") {
                    settingsCard {
                        Link(destination: repoURL) {
                            HStack(spacing: 11) {
                                TelegramSquircleIcon(symbol: "chevron.left.forwardslash.chevron.right", colors: [Color(hex: "30363D")], size: 26)
                                Text("GitHub • NoRsKiKiT/DarkOnion")
                                    .font(ThemePalette.uiFont(14.5))
                                    .foregroundStyle(textPrimary)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(textSecondary)
                            }
                            .padding(.horizontal, 13)
                            .frame(minHeight: 43)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .padding(.bottom, 20)
        }
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("О приложении", "About"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(L10n.t("Экспорт копии", "Export Backup"), isPresented: $showExportPassAlert) {
            SecureField(L10n.t("Пароль шифрования (необязательно)", "Password (optional)"), text: $exportPassphrase)
            Button(L10n.t("Экспорт", "Export")) {
                do {
                    exportedBackupURL = try AuraBackupService.exportBackupFile(passphrase: exportPassphrase)
                } catch {
                    browser.showToast(error.localizedDescription, symbol: "exclamationmark.triangle", style: .error)
                }
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) {}
        } message: {
            Text(L10n.t(
                "Сохраняются избранное, правила Aura Block, свои мосты и настройки. С паролем файл шифруется AES-256-GCM.",
                "Saves favorites, Aura Block rules, custom bridges, and settings. Adding a password encrypts with AES-256-GCM."
            ))
        }
        .alert(L10n.t("Пароль копии", "Backup Password"), isPresented: $showImportPassAlert) {
            SecureField(L10n.t("Пароль расшифровки", "Decryption password"), text: $importPassphrase)
            Button(L10n.t("Импорт", "Import")) {
                guard let url = pendingImportURL else { return }
                do {
                    let msg = try AuraBackupService.importBackupFile(url: url, passphrase: importPassphrase)
                    browser.showToast(msg, symbol: "checkmark.circle.fill", style: .success)
                } catch {
                    browser.showToast(L10n.t("Неверный пароль или файл", "Wrong password or invalid file"), symbol: "exclamationmark.triangle", style: .error)
                }
                pendingImportURL = nil
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) { pendingImportURL = nil }
        }
        .sheet(isPresented: Binding(
            get: { exportedBackupURL != nil },
            set: { if !$0 { exportedBackupURL = nil } }
        )) {
            if let fileURL = exportedBackupURL {
                ShareSheet(items: [fileURL])
            }
        }
        .fileImporter(
            isPresented: $showBackupImporter,
            allowedContentTypes: [.data, .json, .item],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let first = urls.first else { return }
                if AuraBackupService.peekIsEncrypted(url: first) {
                    pendingImportURL = first
                    importPassphrase = ""
                    showImportPassAlert = true
                } else {
                    do {
                        let msg = try AuraBackupService.importBackupFile(url: first, passphrase: "")
                        browser.showToast(msg, symbol: "checkmark.circle.fill", style: .success)
                    } catch {
                        browser.showToast(L10n.t("Не удалось прочитать файл копии", "Could not read backup file"), symbol: "exclamationmark.triangle", style: .error)
                    }
                }
            case .failure:
                break
            }
        }
    }

    private func aboutInfoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(ThemePalette.uiFont(14.5)).foregroundStyle(textPrimary)
            Spacer(minLength: 10)
            Text(value).font(.system(size: 13, design: .monospaced)).foregroundStyle(textSecondary).lineLimit(1)
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 40)
    }
}

// MARK: - Isolated Leaf Subviews (Zero Root SettingsView Re-renders!)

private struct SettingsVaultRow: View {
    @ObservedObject private var vaultMedia = VaultMediaStore.shared
    let title: String
    let textPrimary: Color
    let textSecondary: Color

    var body: some View {
        HStack(spacing: 11) {
            TelegramSquircleIcon(symbol: "faceid", colors: [Color(hex: "34C759")], size: 26)
            Text(title)
                .font(ThemePalette.uiFont(15))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(vaultMedia.items.isEmpty ? "Face ID" : "\(vaultMedia.photoCount) ф • \(vaultMedia.videoCount) в")
                .font(ThemePalette.uiFont(13.5))
                .foregroundStyle(textSecondary)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary.opacity(0.45))
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 43)
        .contentShape(Rectangle())
    }
}

private struct SettingsArchiveRow: View {
    @ObservedObject private var archive = OfflineArchiveManager.shared
    let textPrimary: Color
    let textSecondary: Color

    var body: some View {
        HStack(spacing: 11) {
            TelegramSquircleIcon(symbol: "tray.full.fill", colors: [Color(hex: "30B0C7")], size: 26)
            Text(L10n.t("Оффлайн-архив", "Offline Archive"))
                .font(ThemePalette.uiFont(15))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text("\(archive.items.count)")
                .font(ThemePalette.uiFont(13.5))
                .foregroundStyle(textSecondary)
            Image(systemName: "chevron.right")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary.opacity(0.45))
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 43)
        .contentShape(Rectangle())
    }
}

private struct SettingsUpdatesRow: View {
    @ObservedObject private var checker = UpdateCheckerService.shared
    let textPrimary: Color
    let textSecondary: Color

    var body: some View {
        HStack(spacing: 11) {
            TelegramSquircleIcon(symbol: "arrow.down.app.fill", colors: [Color(hex: "34C759")], size: 26)
            Text(L10n.t("Обновления", "Updates"))
                .font(ThemePalette.uiFont(15))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
            Spacer(minLength: 6)
            if checker.hasUpdateBadge {
                Text(L10n.t("Новая версия", "New Version"))
                    .font(ThemePalette.uiFont(10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color(hex: "34C759")))
            } else {
                Text("V 1.0")
                    .font(ThemePalette.uiFont(13.5))
                    .foregroundStyle(textSecondary)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary.opacity(0.45))
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 43)
        .contentShape(Rectangle())
    }
}

private struct SettingsUpdatesHeroButton: View {
    @ObservedObject private var checker = UpdateCheckerService.shared
    let isLight: Bool
    let textPrimary: Color
    let textSecondary: Color
    let action: () -> Void

    var body: some View {
        let accent = checker.hasUpdateBadge ? Color(hex: "34C759") : Color(hex: "5856D6")
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accent.opacity(isLight ? 0.14 : 0.20))
                        .frame(width: 28, height: 28)
                    Image(systemName: "arrow.down.app.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 28, height: 28)
                    if checker.hasUpdateBadge {
                        Circle().fill(Color(hex: "34C759")).frame(width: 7, height: 7).offset(x: 2, y: -2)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("Обновл.", "Updates"))
                        .font(ThemePalette.uiFont(12.2, weight: .bold))
                        .foregroundStyle(textPrimary)
                        .lineLimit(1)
                    Text(checker.hasUpdateBadge ? L10n.t("Новое!", "New!") : L10n.t("Актуально", "Latest"))
                        .font(ThemePalette.uiFont(10, weight: .medium))
                        .foregroundStyle(checker.hasUpdateBadge ? Color(hex: "34C759") : textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(isLight ? Color.black.opacity(0.035) : Color.white.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.5))
        }
        .buttonStyle(LiquidPressStyle())
    }
}

// MARK: - Compact Standalone General Settings (Lazy Load + Useful Features)

private struct GeneralSettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var browser: BrowserStore
    @ObservedObject private var appleTranslation = AppleTranslationBridge.shared

    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { settings.accentPalette.color }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                // Language & Clipboard
                groupCard(L10n.t("ЯЗЫК И БЫСТРЫЕ ДЕЙСТВИЯ", "LANGUAGE & QUICK ACTIONS")) {
                    Picker("", selection: $settings.language) {
                        ForEach(AppLanguage.allCases) { lang in Text(lang.title).tag(lang) }
                    }
                    .pickerStyle(.segmented)
                    .padding(10)

                    rowDivider

                    Button {
                        UIPasteboard.general.string = ""
                        Haptics.success()
                        browser.showToast(L10n.t("Буфер обмена очищен", "Clipboard cleared"), symbol: "sparkles", style: .success)
                    } label: {
                        HStack(spacing: 10) {
                            TelegramSquircleIcon(symbol: "doc.on.clipboard", colors: [Color(hex: "FF9500")], size: 25)
                            Text(L10n.t("Очистить буфер обмена", "Clear clipboard"))
                                .font(ThemePalette.uiFont(14.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Image(systemName: "trash")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(textSecondary)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 42)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                // Tabs
                groupCard(L10n.t("ВКЛАДКИ", "TABS")) {
                    toggleRow(L10n.t("Открывать ссылки в фоне", "Open links in background"), isOn: $settings.openLinksInBackground)
                    rowDivider
                    toggleRow(L10n.t("Новая вкладка рядом с текущей", "Open new tab next to current"), isOn: $settings.openNewTabNextToCurrent)
                    rowDivider
                    pickerMenuRow(
                        title: L10n.t("Автозакрытие старых", "Close old tabs"),
                        value: settings.autoCloseOldTabs.title
                    ) {
                        ForEach(AutoCloseTabsPeriod.allCases) { p in
                            Button(p.title) { settings.autoCloseOldTabs = p; Haptics.selection() }
                        }
                    }
                    rowDivider
                    toggleRow(L10n.t("Подтверждать «Закрыть все»", "Confirm Close All"), isOn: $settings.confirmCloseAllTabs)
                    rowDivider
                    toggleRow(L10n.t("Восстанавливать вкладки при старте", "Restore last session"), isOn: $settings.restoreLastSession)
                    rowDivider
                    toggleRow(L10n.t("Сохранять историю просмотров", "Save browsing history"), isOn: $settings.saveHistory)
                }

                // Convenience & Gestures
                groupCard(L10n.t("УДОБСТВО И ЖЕСТЫ", "CONVENIENCE & GESTURES")) {
                    toggleRow(L10n.t("Полный адрес (URL) в строке", "Show full URL in bar"), isOn: $settings.showFullURLInBar)
                    rowDivider
                    toggleRow(L10n.t("Свайп по панели меняет вкладки", "Swipe bar switches tabs"), isOn: $settings.swipeBarSwitchesTabs)
                    rowDivider
                    toggleRow(L10n.t("Скрывать панель при прокрутке", "Hide bar while scrolling"), isOn: $settings.autoHideBarOnScroll)
                    rowDivider
                    toggleRow(L10n.t("Потянуть для обновления", "Pull to refresh"), isOn: $settings.pullToRefreshEnabled)
                    rowDivider
                    toggleRow(L10n.t("Свайп от края «Назад / Вперёд»", "Edge swipe Back / Forward"), isOn: $settings.edgeSwipeNavigation)
                    rowDivider
                    toggleRow(L10n.t("Полоса загрузки в капсуле", "Loading bar in capsule"), isOn: $settings.showLoadingBarOnCapsule)
                    rowDivider
                    toggleRow(L10n.t("Запоминать позицию прокрутки", "Remember scroll position"), isOn: $settings.restoreScrollPosition)
                    rowDivider
                    toggleRow(L10n.t("Предпросмотр ссылок", "Link previews"), isOn: $settings.linkPreviewsEnabled)
                    rowDivider
                    toggleRow(L10n.t("Распознавать номера и даты", "Detect phone numbers & dates"), isOn: $settings.dataDetectorsEnabled)
                    rowDivider
                    toggleRow(L10n.t("Размытие в многозадачности", "Blur in App Switcher"), isOn: $settings.appSwitcherPrivacyBlur)
                    rowDivider
                    toggleRow(L10n.t("Встряхнуть — экстренный выход", "Shake for panic exit"), isOn: $settings.panicShakeEnabled)
                    rowDivider
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("Тактильный отклик", "Haptics Strength"))
                            .font(ThemePalette.uiFont(14))
                            .foregroundStyle(textPrimary)
                        Picker("", selection: $settings.hapticsStrength) {
                            ForEach(HapticsStrength.allCases) { hs in Text(hs.title).tag(hs) }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: settings.hapticsStrength) { _, _ in Haptics.medium() }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                }

                // Sites, Video & Tor
                groupCard(L10n.t("САЙТЫ, ВИДЕО И TOR", "SITES, VIDEO & TOR")) {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(L10n.t("Масштаб страниц", "Page zoom"))
                                .font(ThemePalette.uiFont(14.5))
                                .foregroundStyle(textPrimary)
                            Spacer()
                            Text("\(Int((settings.defaultPageZoom * 100).rounded()))%")
                                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(accent)
                        }
                        Slider(value: $settings.defaultPageZoom, in: 0.85...1.25, step: 0.05)
                            .tint(accent)
                            .onChange(of: settings.defaultPageZoom) { _, newZoom in
                                browser.applyPageZoomCommand?(newZoom)
                            }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    rowDivider
                    toggleRow(L10n.t("Кнопка скачивания в плеере", "Download button in player"), isOn: $settings.videoHUDEnabled)
                    rowDivider
                    toggleRow(L10n.t("Блокировать автовоспроизведение", "Block autoplay"), isOn: $settings.blockAutoplay)
                    rowDivider
                    toggleRow(L10n.t("Отчёт Tor на главной", "Tor report on home"), isOn: $settings.showTorReportCard)
                    rowDivider
                    toggleRow(L10n.t("Автоподбор рабочего моста", "Auto-failover to working bridge"), isOn: $settings.autoFailoverBridges)
                    rowDivider
                    toggleRow(L10n.t("Автообновление списка мостов", "Auto-update bridge list"), isOn: $settings.autoUpdateBridges)
                }

                // Translation (Safari-style)
                groupCard(L10n.t("ПЕРЕВОД (КАК В SAFARI)", "TRANSLATION (SAFARI-STYLE)")) {
                    pickerMenuRow(
                        title: L10n.t("Язык комиксов (OCR)", "Comic OCR language"),
                        value: settings.ocrSourceLanguage.title
                    ) {
                        ForEach(OCRSourceLanguage.allCases) { lang in
                            Button(lang.title) { settings.ocrSourceLanguage = lang; Haptics.selection() }
                        }
                    }

                    if #available(iOS 18.0, *) {
                        rowDivider
                        Button {
                            Haptics.light()
                            appleTranslation.requestLanguagePackDownload(source: "en", target: settings.translationTarget.rawValue)
                        } label: {
                            HStack {
                                Text(L10n.t("Оффлайн-пакет перевода iOS", "iOS Offline Pack"))
                                    .font(ThemePalette.uiFont(14.5))
                                    .foregroundStyle(textPrimary)
                                Spacer()
                                if appleTranslation.isCheckingPack {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Text(appleTranslation.isPackInstalledForCurrentTarget
                                         ? L10n.t("Установлен", "Installed")
                                         : L10n.t("Скачать", "Download"))
                                        .font(ThemePalette.uiFont(13, weight: .medium))
                                        .foregroundStyle(appleTranslation.isPackInstalledForCurrentTarget ? Color(hex: "34C759") : Color(hex: "0A84FF"))
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 42)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .task {
                            await appleTranslation.refreshPackStatus(source: "en", target: settings.translationTarget.rawValue)
                        }
                    }
                }

                Button {
                    Haptics.light()
                    browser.resetDefaultFavorites()
                } label: {
                    Text(L10n.t("Вернуть стандартное избранное", "Restore default favorites"))
                        .font(ThemePalette.uiFont(14.5, weight: .semibold))
                        .foregroundStyle(Color(hex: "0A84FF"))
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(rowBg))
                        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
                }
                .buttonStyle(LiquidPressStyle())
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 26)
        }
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Основные", "General"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func groupCard<Content: View>(_ header: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(header)
                .font(ThemePalette.uiFont(10.5, weight: .semibold))
                .foregroundStyle(textSecondary)
                .padding(.leading, 10)
            VStack(spacing: 0) {
                content()
            }
            .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(rowBg))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.6))
        }
    }

    private var rowDivider: some View {
        Divider().overlay(ThemePalette.hairline()).padding(.leading, 12)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .font(ThemePalette.uiFont(14.5))
            .foregroundStyle(textPrimary)
            .padding(.horizontal, 12)
            .frame(minHeight: 41)
    }

    private func pickerMenuRow<MenuItems: View>(title: String, value: String, @ViewBuilder items: () -> MenuItems) -> some View {
        HStack {
            Text(title)
                .font(ThemePalette.uiFont(14.5))
                .foregroundStyle(textPrimary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Menu {
                items()
            } label: {
                HStack(spacing: 4) {
                    Text(value)
                        .font(ThemePalette.uiFont(13.5, weight: .medium))
                        .foregroundStyle(textSecondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(textSecondary.opacity(0.6))
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 41)
    }
}

private struct DiagnosticsView: View {
    @ObservedObject var tor: TorManager
    @ObservedObject var bridgeStore: BridgeStore
    @ObservedObject var settings: AppSettings

    var body: some View {
        List {
            Section(L10n.t("Компоненты", "Components")) {
                infoRow("Aura Web", "V 1.0 (build 1)")
                infoRow("Tor", "0.4.9.18 (CTor)")
                infoRow("Transports", "Lyrebird 0.10.1 / Snowflake 2.15.4")
                infoRow(L10n.t("Сеть", "Network"), tor.currentNetworkKind.title)
                infoRow(
                    L10n.t("Внешний VPN", "External VPN"),
                    tor.isExternalVPNActive
                        ? "\(tor.detectedVPNInterface.isEmpty ? L10n.t("Активен", "Active") : tor.detectedVPNInterface) (\(tor.vpnDetectionReason))"
                        : L10n.t("Не обнаружен", "Not detected")
                )
                Button {
                    Haptics.light()
                    tor.refreshVPNStatus()
                } label: {
                    HStack {
                        Text(L10n.t("Перепроверить статус VPN", "Re-check VPN status"))
                            .foregroundStyle(settings.accentPalette.color)
                        Spacer()
                        Image(systemName: "arrow.clockwise").foregroundStyle(settings.accentPalette.color)
                    }
                }.listRowBackground(ThemePalette.surface(mode: settings.themeMode))
                infoRow("Aura Block", settings.adBlockMode.title)
                infoRow(L10n.t("Трекеров блок.", "Trackers blocked"), "\(settings.totalBlockedTrackers)")
                infoRow(L10n.t("Редиректов блок.", "Redirects blocked"), "\(settings.totalBlockedRedirects)")
                infoRow(L10n.t("Мостов в базе", "Bridges"), "\(bridgeStore.bridges.count)")
                infoRow(L10n.t("Экран", "Screen"), "\(Int(UIScreen.main.bounds.width))×\(Int(UIScreen.main.bounds.height)) pt")
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
        .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
        .navigationTitle(L10n.t("Диагностика", "Diagnostics"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(ThemePalette.primaryText(highContrast: true))
            Spacer()
            Text(v).foregroundStyle(.secondary).font(.system(size: 13.5, design: .monospaced))
        }.listRowBackground(ThemePalette.surface(mode: settings.themeMode))
    }
}

private struct GitHubUpdatesSheet: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var tor: TorManager
    @ObservedObject var checker: UpdateCheckerService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var rowBg: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var textPrimary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var textSecondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        TelegramSquircleIcon(symbol: statusSymbol, colors: [statusColor], size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(statusTitle)
                                .font(ThemePalette.uiFont(16, weight: .semibold))
                                .foregroundStyle(textPrimary)
                            Text(statusSubtitle)
                                .font(ThemePalette.uiFont(12.5))
                                .foregroundStyle(textSecondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        if checker.state == .checking { ProgressView() }
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(rowBg)
                }

                Section(L10n.t("УСТАНОВЛЕННАЯ СБОРКА", "INSTALLED BUILD")) {
                    row(L10n.t("Приложение", "App"), "Aura Web V 1.0")
                    row(L10n.t("Коммит", "Commit"), checker.installedCommitSHA)
                    row(L10n.t("Дата сборки", "Build Date"), checker.formattedInstalledBuildDate)
                }

                if let info = currentInfo {
                    Section(info.isNewerBuild ? L10n.t("ДОСТУПНА НОВАЯ ВЕРСИЯ", "NEW VERSION AVAILABLE") : L10n.t("ПОСЛЕДНИЙ РЕЛИЗ GITHUB", "LATEST GITHUB RELEASE")) {
                        row(L10n.t("Новая сборка", "Latest Commit"), info.releaseCommitSHA)
                        row(L10n.t("Размер IPA", "IPA Size"), info.formattedSize)
                        if !info.releaseNotes.isEmpty {
                            Text(info.releaseNotes)
                                .font(ThemePalette.uiFont(12.5))
                                .foregroundStyle(textSecondary)
                                .listRowBackground(rowBg)
                        }
                        if let ipaURL = info.ipaDownloadURL {
                            Button {
                                Haptics.medium()
                                openURL(ipaURL)
                            } label: {
                                HStack(spacing: 12) {
                                    TelegramSquircleIcon(symbol: "arrow.down.circle.fill", colors: [Color(hex: "30B866")], size: 28)
                                    Text(info.isNewerBuild ? L10n.t("Скачать новую версию", "Download New Version") : L10n.t("Скачать DarkOnion.ipa", "Download IPA"))
                                        .font(ThemePalette.uiFont(15, weight: .semibold))
                                        .foregroundStyle(textPrimary)
                                    Spacer()
                                    Text(info.formattedSize)
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .foregroundStyle(textSecondary)
                                }
                            }
                            .listRowBackground(rowBg)
                        }
                        Button { openURL(info.releasePageURL) } label: {
                            HStack(spacing: 12) {
                                TelegramSquircleIcon(symbol: "safari.fill", colors: [Color(hex: "0A84FF")], size: 28)
                                Text(L10n.t("Открыть GitHub Releases", "Open GitHub Releases"))
                                    .font(ThemePalette.uiFont(15))
                                    .foregroundStyle(textPrimary)
                                Spacer()
                                Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                            }
                        }
                        .listRowBackground(rowBg)
                    }
                }

                Section {
                    Toggle(L10n.t("Проверять через Tor", "Check via Tor"), isOn: $settings.updateCheckViaTor)
                        .listRowBackground(rowBg)
                    Button {
                        Haptics.light()
                        Task { await checker.checkForUpdates(useTorProxy: settings.updateCheckViaTor) }
                    } label: {
                        HStack {
                            Spacer()
                            if checker.state == .checking { ProgressView().padding(.trailing, 6) }
                            Text(L10n.t("Проверить сейчас", "Check Now"))
                                .font(ThemePalette.uiFont(15.5, weight: .semibold))
                                .foregroundStyle(Color(hex: "0A84FF"))
                            Spacer()
                        }
                    }
                    .disabled(checker.state == .checking)
                    .listRowBackground(rowBg)
                }
            }
            .listStyle(.insetGrouped)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Обновления", "Updates"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(textPrimary)
                }
            }
            .task {
                if checker.state == .idle {
                    await checker.checkForUpdates(useTorProxy: settings.updateCheckViaTor)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    private var currentInfo: GitHubUpdateInfo? {
        switch checker.state {
        case .upToDate(let info), .updateAvailable(let info): return info
        default: return nil
        }
    }

    private var statusColor: Color {
        switch checker.state {
        case .updateAvailable: return Color(hex: "34C759")
        case .upToDate: return Color(hex: "0A84FF")
        case .failed: return Color(hex: "E5484D")
        default: return Color(hex: "636366")
        }
    }

    private var statusSymbol: String {
        switch checker.state {
        case .updateAvailable: return "arrow.down.app.fill"
        case .upToDate: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "arrow.triangle.2.circlepath"
        }
    }

    private var statusTitle: String {
        switch checker.state {
        case .idle: return L10n.t("Проверка GitHub", "GitHub Check")
        case .checking: return L10n.t("Проверяю…", "Checking…")
        case .upToDate: return L10n.t("Установлена последняя сборка", "Up to date")
        case .updateAvailable: return L10n.t("Доступна новая версия!", "New Version Available!")
        case .failed: return L10n.t("Ошибка проверки", "Check failed")
        }
    }

    private var statusSubtitle: String {
        switch checker.state {
        case .idle: return checker.ownerRepo
        case .checking: return checker.ownerRepo
        case .upToDate(let info): return info.formattedDate
        case .updateAvailable(let info): return "\(info.releaseCommitSHA) • \(info.formattedSize)"
        case .failed(let msg): return msg
        }
    }

    private func row(_ key: String, _ val: String) -> some View {
        HStack {
            Text(key).font(ThemePalette.uiFont(14.5)).foregroundStyle(textPrimary)
            Spacer()
            Text(val).font(.system(size: 13.5, design: .monospaced)).foregroundStyle(textSecondary).lineLimit(1)
        }
        .listRowBackground(rowBg)
    }
}
