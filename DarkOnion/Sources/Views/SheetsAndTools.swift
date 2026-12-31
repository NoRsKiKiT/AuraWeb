import SwiftUI
import UIKit
import QuickLook

// MARK: - Address Editor Overlay (Instant Suggestions, Search Engines, Paste & Go, QR, Voice)

struct AddressEditorOverlay: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    let onVoiceTap: () -> Void

    private func dismissOverlay() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: settings.reducedMotionOverride ? 0.12 : 0.25)) {
            store.isEditingAddress = false
        }
    }

    private var queryTrimmed: String {
        store.addressInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var matchingOpenTabs: [TabItem] {
        guard !queryTrimmed.isEmpty else { return [] }
        return store.tabs
            .filter { tab in
                guard let u = tab.urlString, !u.isEmpty else { return false }
                if tab.scope == .vault && !VaultAuthManager.shared.isUnlocked { return false }
                if tab.id == store.activeTabID { return false }
                return u.lowercased().contains(queryTrimmed) || tab.title.lowercased().contains(queryTrimmed)
            }
            .sorted { ($0.scope == store.activeScope ? 0 : 1) < ($1.scope == store.activeScope ? 0 : 1) }
            .prefix(3)
            .map { $0 }
    }

    private var matchingHistory: [HistoryEntry] {
        guard !queryTrimmed.isEmpty else { return [] }
        let openURLs = Set(matchingOpenTabs.compactMap { $0.urlString?.lowercased() })
        var seen: Set<String> = []
        var out: [HistoryEntry] = []
        for entry in store.history {
            let key = entry.urlString.lowercased()
            guard !openURLs.contains(key), !seen.contains(key) else { continue }
            if key.contains(queryTrimmed) || entry.title.lowercased().contains(queryTrimmed) {
                seen.insert(key)
                out.append(entry)
                if out.count >= max(1, 5 - matchingOpenTabs.count) { break }
            }
        }
        return out
    }

    var body: some View {
        let isLight = settings.themeMode == .light
        let primary = ThemePalette.primaryText(highContrast: true)
        let secondary = ThemePalette.secondaryText(highContrast: true)
        let openMatches = matchingOpenTabs
        let histMatches = matchingHistory

        return ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(isLight ? 0.16 : 0.72))
                .ignoresSafeArea()
                .onTapGesture {
                    dismissOverlay()
                }

            VStack(spacing: 8) {
                Spacer(minLength: 24)

                // Smart Open-Tab & History Suggestions (only shown while typing)
                if !openMatches.isEmpty || !histMatches.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(openMatches.enumerated()), id: \.element.id) { idx, tab in
                            Button {
                                Haptics.selection()
                                dismissOverlay()
                                store.activeScope = tab.scope
                                store.activeTabID = tab.id
                                store.syncActiveAddress()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "arrow.right.circle.fill")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(WallpaperThemeEngine.shared.activeAccent)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(tab.title.isEmpty ? (tab.url?.host ?? "") : tab.title)
                                            .font(ThemePalette.uiFont(13.5, weight: .semibold))
                                            .foregroundStyle(primary)
                                            .lineLimit(1)
                                        Text(tab.url?.host ?? tab.urlString ?? "")
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Text(L10n.t("Открыта", "Switch"))
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(WallpaperThemeEngine.shared.activeAccent)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3)
                                        .background(Capsule().fill(WallpaperThemeEngine.shared.activeAccent.opacity(isLight ? 0.12 : 0.20)))
                                }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 9)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if idx < openMatches.count - 1 || !histMatches.isEmpty {
                                Divider().opacity(0.25).padding(.leading, 39)
                            }
                        }

                        ForEach(Array(histMatches.enumerated()), id: \.element.id) { idx, entry in
                            Button {
                                Haptics.selection()
                                dismissOverlay()
                                store.openInput(entry.urlString)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "clock")
                                        .font(.system(size: 14.5, weight: .medium))
                                        .foregroundStyle(secondary)
                                        .frame(width: 18)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.title.isEmpty ? entry.urlString : entry.title)
                                            .font(ThemePalette.uiFont(13.5, weight: .medium))
                                            .foregroundStyle(primary)
                                            .lineLimit(1)
                                        Text(entry.urlString)
                                            .font(.system(size: 11))
                                            .foregroundStyle(secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 13)
                                .padding(.vertical, 8.5)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if idx < histMatches.count - 1 {
                                Divider().opacity(0.25).padding(.leading, 41)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(isLight ? Color.white.opacity(0.95) : Color(hex: "1C1C22").opacity(0.95))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.14), lineWidth: 0.7)
                            )
                    )
                    .padding(.horizontal, 16)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                HStack(spacing: 10) {
                    HStack(spacing: 9) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15.5, weight: .medium))
                            .foregroundStyle(secondary)
                        SelectableAddressTextField(
                            text: $store.addressInput,
                            placeholder: L10n.t("Поиск или адрес сайта", "Search or enter address"),
                            textColor: isLight ? .black : .white,
                            placeholderColor: isLight ? UIColor.darkGray : UIColor.lightGray,
                            font: UIFont.systemFont(ofSize: settings.scaledUIFontSize(16)),
                            onSubmit: {
                                let input = store.addressInput
                                dismissOverlay()
                                store.openInput(input)
                            }
                        )
                        .frame(height: 26)
                        if !store.addressInput.isEmpty {
                            Button {
                                Haptics.selection()
                                store.addressInput = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 17))
                                    .foregroundStyle(secondary)
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 50)
                    .background(
                        Capsule()
                            .fill(isLight ? Color.white : Color(hex: "1C1C22"))
                            .overlay(
                                Capsule()
                                    .strokeBorder(isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.16), lineWidth: 0.8)
                            )
                    )
                    .shadow(color: .black.opacity(isLight ? 0.14 : 0.45), radius: 14, y: 6)

                    Button {
                        Haptics.light()
                        dismissOverlay()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(primary.opacity(0.86))
                            .frame(width: 48, height: 48)
                            .background(
                                Circle()
                                    .fill(isLight ? Color.white : Color(hex: "1C1C22"))
                                    .overlay(
                                        Circle().strokeBorder(isLight ? Color.black.opacity(0.10) : Color.white.opacity(0.16), lineWidth: 0.8)
                                    )
                            )
                    }
                    .buttonStyle(LiquidPressStyle())
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
        }
    }
}

// MARK: - Add / Edit Favorite Sheet

struct AddFavoriteSheet: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var urlText = ""
    @State private var selectedSymbol = "globe"
    @State private var selectedHex = "3B82F6"

    private let symbols = ["globe", "flame.fill", "book.pages.fill", "play.rectangle.fill", "shield.fill", "star.fill", "bolt.fill", "newspaper.fill"]
    private let colors = ["3B82F6", "10B981", "8B5CF6", "EF4444", "F59E0B", "EC4899", "64748B", "14B8A6"]

    var body: some View {
        NavigationStack {
            Form {
                Section(L10n.t("Сайт", "Site")) {
                    TextField(L10n.t("Название", "Title"), text: $title)
                    TextField(L10n.t("https:// или .onion", "https:// or .onion"), text: $urlText)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
                Section(L10n.t("Иконка", "Icon")) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10) {
                        ForEach(symbols, id: \.self) { sym in
                            Button {
                                selectedSymbol = sym
                                Haptics.selection()
                            } label: {
                                TelegramSquircleIcon(symbol: sym, colors: [Color(hex: selectedHex), Color(hex: selectedHex).opacity(0.55)], size: 42)
                                    .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(selectedSymbol == sym ? ThemePalette.primaryText(highContrast: true) : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)

                    HStack(spacing: 10) {
                        ForEach(colors, id: \.self) { hex in
                            Button {
                                selectedHex = hex
                                Haptics.selection()
                            } label: {
                                Circle().fill(Color(hex: hex))
                                    .frame(width: 26, height: 26)
                                    .overlay(Circle().strokeBorder(selectedHex == hex ? ThemePalette.primaryText(highContrast: true) : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
            .navigationTitle(store.editingFavorite == nil ? L10n.t("Добавить сайт", "Add Site") : L10n.t("Изменить", "Edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(L10n.t("Отмена", "Cancel")) { dismiss() }
                        .foregroundStyle(ThemePalette.primaryText(highContrast: true).opacity(0.85))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Сохранить", "Save")) {
                        if var existing = store.editingFavorite {
                            existing.title = title.isEmpty ? existing.title : title
                            existing.urlString = BrowserStore.normalizeURLString(urlText)
                            existing.iconSymbol = selectedSymbol
                            existing.accentHex = selectedHex
                            store.updateFavorite(existing)
                        } else {
                            store.addFavorite(title: title, urlString: urlText, symbol: selectedSymbol, accentHex: selectedHex)
                        }
                        store.editingFavorite = nil
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(ThemePalette.primaryText(highContrast: true))
                    .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if let existing = store.editingFavorite {
                    title = existing.title
                    urlText = existing.urlString
                    selectedSymbol = existing.iconSymbol
                    selectedHex = existing.accentHex
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }
}

// MARK: - Bookmarks, History, Downloads, Reader, Security, Share, Toast

struct BookmarksManagerView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var showAddSheet = false

    var body: some View {
        let primary = ThemePalette.primaryText(highContrast: true)
        let rowBg = ThemePalette.surface(mode: settings.themeMode)
        NavigationStack {
            List {
                if !store.readingList.isEmpty {
                    Section(L10n.t("Дочитать позже", "Read Later")) {
                        ForEach(store.readingList) { item in
                            Button {
                                store.openReadingItem(item)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(ThemePalette.online.opacity(0.16))
                                            .frame(width: 32, height: 32)
                                        Image(systemName: "bookmark.fill")
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(ThemePalette.online)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title)
                                            .foregroundStyle(primary)
                                            .font(.system(size: 14.5, weight: .semibold))
                                            .lineLimit(1)
                                        let pct = Int((item.scrollProgress * 100).rounded())
                                        Text(pct > 2 ? "\(item.hostDisplay) • \(pct)%" : item.hostDisplay)
                                            .foregroundStyle(.secondary)
                                            .font(.system(size: 11.5))
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .listRowBackground(rowBg)
                            .swipeActions {
                                Button(L10n.t("Удалить", "Delete"), role: .destructive) {
                                    store.removeReadingItem(item)
                                }
                            }
                        }
                    }
                }
                Section(L10n.t("Избранное", "Favorites")) {
                    ForEach(store.favorites) { fav in
                        Button {
                            store.openInput(fav.urlString)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                FavoriteBrandIcon(item: fav, size: 36)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(fav.title).foregroundStyle(primary).font(.system(size: 15, weight: .semibold))
                                    Text(fav.urlString).foregroundStyle(.secondary).font(.system(size: 11.5)).lineLimit(1)
                                }
                            }
                        }
                        .listRowBackground(rowBg)
                        .swipeActions {
                            Button(L10n.t("Удалить", "Delete"), role: .destructive) { store.deleteFavorite(fav) }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
            .navigationTitle(L10n.t("Избранное", "Favorites"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        store.editingFavorite = nil
                        showAddSheet = true
                    } label: { Image(systemName: "plus").foregroundStyle(primary) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }.foregroundStyle(primary)
                }
            }
        }
        .sheet(isPresented: $showAddSheet) {
            AddFavoriteSheet(store: store, settings: settings)
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }
}

struct HistoryView: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var settings: AppSettings
    var isEmbedded: Bool = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if isEmbedded {
            historyContent
        } else {
            NavigationStack {
                historyContent
            }
            .preferredColorScheme(ThemePalette.colorScheme)
        }
    }

    private var historyContent: some View {
        let primary = ThemePalette.primaryText(highContrast: true)
        let rowBg = ThemePalette.surface(mode: settings.themeMode)
        return List {
            if store.history.isEmpty {
                Text(L10n.t("История пуста", "History is empty")).foregroundStyle(.secondary)
                    .listRowBackground(rowBg)
            } else {
                ForEach(store.history) { entry in
                    Button {
                        store.openInput(entry.urlString)
                        if isEmbedded { store.showSettings = false }
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title).foregroundStyle(primary).font(.system(size: 14.5, weight: .medium)).lineLimit(1)
                            Text(entry.urlString).foregroundStyle(.secondary).font(.system(size: 11.5)).lineLimit(1)
                        }
                    }
                    .listRowBackground(rowBg)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
        .navigationTitle(L10n.t("История", "History"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !store.history.isEmpty {
                ToolbarItem(placement: isEmbedded ? .topBarTrailing : .topBarLeading) {
                    Menu {
                        Button(L10n.t("За последний час", "Last Hour"), systemImage: "clock") {
                            store.clearHistory(since: Date().addingTimeInterval(-3600), label: L10n.t("Удалён последний час", "Last hour cleared"))
                        }
                        Button(L10n.t("За сегодня", "Today"), systemImage: "calendar") {
                            let startOfDay = Calendar.current.startOfDay(for: Date())
                            store.clearHistory(since: startOfDay, label: L10n.t("Удалена история за сегодня", "Today's history cleared"))
                        }
                        Divider()
                        Button(L10n.t("Всю историю", "All History"), systemImage: "trash", role: .destructive) {
                            store.clearHistory()
                        }
                    } label: {
                        Text(L10n.t("Очистить", "Clear"))
                            .foregroundStyle(ThemePalette.danger)
                    }
                }
            }
            if !isEmbedded {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }.foregroundStyle(primary)
                }
            }
        }
    }
}

struct DownloadsView: View {
    @ObservedObject var manager = DownloadsManager.shared
    @ObservedObject var settings: AppSettings
    var isEmbedded: Bool = false
    @Environment(\.dismiss) private var dismiss
    @State private var previewURL: URL?
    @State private var shareURL: URL?

    private func isVideoFile(_ name: String) -> Bool {
        let lower = name.lowercased()
        return [".mp4", ".mov", ".m4v", ".webm", ".ts"].contains { lower.hasSuffix($0) }
    }

    var body: some View {
        if isEmbedded {
            downloadsContent
        } else {
            NavigationStack {
                downloadsContent
            }
            .preferredColorScheme(ThemePalette.colorScheme)
        }
    }

    private var downloadsContent: some View {
        List {
            if manager.items.isEmpty {
                Text(L10n.t("Загрузок пока нет. Скачанные файлы изолированы внутри приложения — выгрузить их можно вручную через кнопку «Поделиться».", "No downloads yet. Files stay isolated inside the app — export manually via Share."))
                    .font(ThemePalette.uiFont(13.5))
                    .foregroundStyle(.secondary)
                    .listRowBackground(ThemePalette.surface(mode: settings.themeMode))
            } else {
                ForEach(manager.items) { item in
                    let isVid = isVideoFile(item.filename)
                    let liveSpeed = manager.formattedSpeed(for: item.id)
                    let statusLine: String = {
                        if let err = item.errorMessage { return err }
                        if item.isCompleted { return item.formattedSize }
                        let pct = Int((item.progress * 100).rounded())
                        let exp = item.totalBytesExpected > 0 ? " / \(ByteCountFormatter.string(fromByteCount: item.totalBytesExpected, countStyle: .file))" : ""
                        let got = ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file)
                        if item.isPaused {
                            return L10n.t("Пауза • \(pct)% (\(got)\(exp))", "Paused • \(pct)%")
                        }
                        return "\(pct)% • \(got)\(exp)\(liveSpeed.map { " • \($0)" } ?? "")"
                    }()

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            Button {
                                if item.isCompleted {
                                    previewURL = manager.fileURL(for: item)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    TelegramSquircleIcon(
                                        symbol: isVid ? "film.fill" : "doc.fill",
                                        colors: isVid ? [ThemePalette.accent] : [Color(hex: "5E5CE6")],
                                        size: 30
                                    )
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.filename)
                                            .foregroundStyle(ThemePalette.primaryText(highContrast: true))
                                            .font(ThemePalette.uiFont(14.5, weight: .medium))
                                            .lineLimit(1)
                                        Text(statusLine)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(item.errorMessage != nil ? ThemePalette.danger : (item.isPaused ? ThemePalette.warning : .secondary))
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                }
                            }
                            .buttonStyle(.plain)

                            if item.isCompleted {
                                Button {
                                    Haptics.light()
                                    shareURL = manager.fileURL(for: item)
                                } label: {
                                    Image(systemName: "square.and.arrow.up")
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(ThemePalette.accent)
                                        .frame(width: 32, height: 32)
                                        .background(Circle().fill(ThemePalette.accent.opacity(0.14)))
                                }
                                .buttonStyle(.plain)
                            } else {
                                if item.isPaused || item.errorMessage != nil {
                                    Button {
                                        Haptics.light()
                                        manager.resume(item: item)
                                    } label: {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(ThemePalette.accent)
                                            .frame(width: 32, height: 32)
                                            .background(Circle().fill(ThemePalette.accent.opacity(0.15)))
                                    }
                                    .buttonStyle(.plain)
                                } else if manager.canPause(id: item.id) {
                                    Button {
                                        Haptics.light()
                                        manager.pause(id: item.id)
                                    } label: {
                                        Image(systemName: "pause.fill")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(ThemePalette.warning)
                                            .frame(width: 32, height: 32)
                                            .background(Circle().fill(ThemePalette.warning.opacity(0.15)))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        if !item.isCompleted && item.errorMessage == nil {
                            ProgressView(value: min(1.0, max(0.02, item.progress)))
                                .tint(item.isPaused ? ThemePalette.warning : ThemePalette.accent)
                        }
                    }
                    .listRowBackground(ThemePalette.surface(mode: settings.themeMode))
                    .swipeActions(edge: .leading) {
                        if item.isCompleted {
                            Button {
                                shareURL = manager.fileURL(for: item)
                            } label: {
                                Label(L10n.t("Поделиться", "Share"), systemImage: "square.and.arrow.up")
                            }
                            .tint(ThemePalette.accent)
                        }
                        if item.isCompleted && isVid {
                            Button(L10n.t("В Фото", "Photos")) {
                                VideoDownloadService.shared.saveToPhotos(fileURL: manager.fileURL(for: item)) { ok, msg in
                                    BrowserStore.shared.showToast(msg, symbol: ok ? "photo.fill" : "exclamationmark.triangle", style: ok ? .success : .warning)
                                }
                            }
                            .tint(ThemePalette.online)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(L10n.t("Удалить", "Delete"), role: .destructive) { manager.delete(item) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
        .navigationTitle(L10n.t("Загрузки", "Downloads"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isEmbedded {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }.foregroundStyle(ThemePalette.primaryText(highContrast: true))
                }
            }
        }
        .sheet(item: Binding(
            get: { previewURL.map { URLWrapper(url: $0) } },
            set: { previewURL = $0?.url }
        )) { wrapper in
            QuickLookPreview(url: wrapper.url)
        }
        .sheet(item: Binding(
            get: { shareURL.map { URLWrapper(url: $0) } },
            set: { shareURL = $0?.url }
        )) { wrapper in
            ShareSheet(items: [wrapper.url])
        }
    }
}

private struct URLWrapper: Identifiable {
    let id = UUID()
    let url: URL
}

struct QuickLookPreview: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> QLPreviewController {
        let vc = QLPreviewController()
        vc.dataSource = context.coordinator
        return vc
    }
    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(url: url) }
    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}

struct ReaderModeView: View {
    let title: String
    let blocks: [String]
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var fontSize: CGFloat = 17

    var body: some View {
        let primary = ThemePalette.primaryText(highContrast: true)
        let bodyText = ThemePalette.primaryText(highContrast: false)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(title)
                        .font(.system(size: fontSize + 8, weight: .bold, design: .serif))
                        .foregroundStyle(primary)
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, raw in
                        let parts = raw.split(separator: "::", maxSplits: 1).map(String.init)
                        let tag = parts.first ?? "p"
                        let text = parts.count > 1 ? parts[1] : raw
                        Text(text)
                            .font(.system(size: tag.hasPrefix("h") ? fontSize + 3 : fontSize, weight: tag.hasPrefix("h") ? .semibold : .regular, design: .serif))
                            .foregroundStyle(bodyText)
                            .lineSpacing(5)
                    }
                }
                .padding(20)
            }
            .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
            .navigationTitle(settings.themeMode == .oled ? L10n.t("Чтение OLED", "OLED Reader") : L10n.t("Чтение", "Reader"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack {
                        Button("A-") { fontSize = max(13, fontSize - 2) }.foregroundStyle(primary)
                        Button("A+") { fontSize = min(26, fontSize + 2) }.foregroundStyle(primary)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Закрыть", "Close")) { dismiss() }.foregroundStyle(primary)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }
}

struct SiteSecuritySheet: View {
    @ObservedObject var store: BrowserStore
    @ObservedObject var tor: TorManager
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let url = store.activeTab?.url
        let isOnion = url?.host?.hasSuffix(".onion") == true
        let isHTTPS = url?.scheme?.lowercased() == "https"
        let primary = ThemePalette.primaryText(highContrast: true)
        NavigationStack {
            List {
                Section(L10n.t("Соединение", "Connection")) {
                    row(L10n.t("Адрес", "Host"), url?.host ?? "—")
                    row(L10n.t("Протокол", "Protocol"), isOnion ? "Tor v3 Onion (E2EE)" : (isHTTPS ? (store.activePageHasOnlySecureContent ? "HTTPS TLS" : L10n.t("HTTPS (смешанный контент)", "HTTPS (mixed content)")) : "HTTP"))
                    row(L10n.t("Режим блокировки", "Lockdown Mode"), settings.effectiveLockdownMode(for: url?.host, usingTor: tor.torSessionWanted || tor.phase.isConnected || isOnion) ? L10n.t("Вкл", "On") : L10n.t("Выкл", "Off"))
                    row(L10n.t("Маршрут", "Route"), tor.hasLiveProxy ? tor.activeTransportLabel : (tor.torSessionWanted ? L10n.t("Блокировано (Kill Switch)", "Blocked (Kill Switch)") : L10n.t("Без Tor", "Direct")))
                    row(L10n.t("Пинг", "Ping"), tor.currentLatencyMs > 0 ? TorManager.formatLatency(tor.currentLatencyMs) : "—")
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(ThemePalette.background(mode: settings.themeMode).ignoresSafeArea())
            .navigationTitle(L10n.t("Безопасность", "Security"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L10n.t("Готово", "Done")) { dismiss() }.foregroundStyle(primary)
                }
            }
        }
        .preferredColorScheme(ThemePalette.colorScheme)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(ThemePalette.primaryText(highContrast: true))
            Spacer()
            Text(v).foregroundStyle(.secondary).lineLimit(1)
        }
        .listRowBackground(ThemePalette.surface(mode: settings.themeMode))
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

struct ToastBanner: View {
    let message: ToastMessage
    @Environment(\.colorScheme) private var colorScheme

    private var isLight: Bool { colorScheme == .light }

    private var tint: Color {
        switch message.style {
        case .success: return ThemePalette.online
        case .warning: return ThemePalette.warning
        case .error: return ThemePalette.danger
        case .info: return isLight ? Color(hex: "1C1C1E") : .white
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: message.systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(tint)
            Text(message.text)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(isLight ? Color(hex: "1C1C1E") : .white)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background {
            LiquidGlassBackground(shape: Capsule(), tintOpacity: 0.78, interactive: false)
        }
    }
}

struct SelectableAddressTextField: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let textColor: UIColor
    let placeholderColor: UIColor
    let font: UIFont
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let tf = UITextField()
        tf.delegate = context.coordinator
        tf.keyboardType = .webSearch
        tf.returnKeyType = .go
        tf.autocorrectionType = .no
        tf.autocapitalizationType = .none
        tf.spellCheckingType = .no
        tf.font = font
        tf.textColor = textColor
        tf.tintColor = textColor
        tf.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: placeholderColor]
        )
        tf.text = text
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tf.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        return tf
    }

    func updateUIView(_ tf: UITextField, context: Context) {
        context.coordinator.parent = self
        if tf.text != text {
            tf.text = text
        }
        tf.textColor = textColor
        tf.font = font
        tf.attributedPlaceholder = NSAttributedString(
            string: placeholder,
            attributes: [.foregroundColor: placeholderColor]
        )
        if !context.coordinator.didAutoFocus {
            context.coordinator.didAutoFocus = true
            DispatchQueue.main.async { [weak tf] in
                guard let tf, tf.window != nil else { return }
                tf.becomeFirstResponder()
                if let t = tf.text, !t.isEmpty {
                    tf.selectAll(nil)
                }
            }
        }
    }

    static func dismantleUIView(_ tf: UITextField, coordinator: Coordinator) {
        tf.resignFirstResponder()
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SelectableAddressTextField
        var didAutoFocus = false

        init(_ parent: SelectableAddressTextField) { self.parent = parent }

        @objc func textChanged(_ sender: UITextField) {
            parent.text = sender.text ?? ""
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if let t = textField.text, !t.isEmpty {
                DispatchQueue.main.async {
                    textField.selectedTextRange = textField.textRange(from: textField.beginningOfDocument, to: textField.endOfDocument)
                }
            }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            textField.resignFirstResponder()
            parent.onSubmit()
            return true
        }
    }
}
