import Foundation
import SwiftUI
import PhotosUI
import AVKit
import AVFoundation
import UniformTypeIdentifiers
import UIKit

enum VaultMediaKind: String, Codable, CaseIterable, Identifiable {
    case photo
    case video

    var id: String { rawValue }
    @MainActor var title: String {
        switch self {
        case .photo: return L10n.t("Фото", "Photos")
        case .video: return L10n.t("Видео", "Videos")
        }
    }
    var symbol: String {
        switch self {
        case .photo: return "photo.fill"
        case .video: return "video.fill"
        }
    }
}

struct VaultMediaItem: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: VaultMediaKind
    let fileName: String
    let thumbFileName: String?
    let byteCount: Int64
    let createdAt: Date
    var tags: [String]

    init(
        id: UUID,
        kind: VaultMediaKind,
        fileName: String,
        thumbFileName: String?,
        byteCount: Int64,
        createdAt: Date,
        tags: [String] = []
    ) {
        self.id = id
        self.kind = kind
        self.fileName = fileName
        self.thumbFileName = thumbFileName
        self.byteCount = byteCount
        self.createdAt = createdAt
        self.tags = tags
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, fileName, thumbFileName, byteCount, createdAt, tags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(VaultMediaKind.self, forKey: .kind)
        fileName = try c.decode(String.self, forKey: .fileName)
        thumbFileName = try c.decodeIfPresent(String.self, forKey: .thumbFileName)
        byteCount = try c.decode(Int64.self, forKey: .byteCount)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        tags = (try? c.decode([String].self, forKey: .tags)) ?? []
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, byteCount), countStyle: .file)
    }
}

/// Local, iCloud-excluded, FileProtectionType.complete encrypted media locker stored inside Settings -> Private Folder.
@MainActor
final class VaultMediaStore: ObservableObject {
    static let shared = VaultMediaStore()

    @Published private(set) var items: [VaultMediaItem] = []
    @Published private(set) var availableTags: [String] = []
    @Published var isImporting: Bool = false

    private let indexKey = "DarkOnion.VaultMedia.Index.v1"
    private let tagsKey = "DarkOnion.VaultMedia.Tags.v1"
    private let clearedPresetsKey = "DarkOnion.VaultMedia.ClearedPresetTags.v1"
    private let legacyPresetTags: Set<String> = ["Любимое", "Коллекция", "Важное"]

    let directory: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("AuraVaultMedia", isDirectory: true)
        FileProtectionHelper.hardenDirectory(dir, excludeFromBackup: true, protection: .complete)
        return dir
    }()

    private init() {
        load()
    }

    var photoCount: Int { items.filter { $0.kind == .photo }.count }
    var videoCount: Int { items.filter { $0.kind == .video }.count }

    func totalBytes(for kind: VaultMediaKind? = nil) -> Int64 {
        items.filter { kind == nil || $0.kind == kind }.reduce(0) { $0 + max(0, $1.byteCount) }
    }

    func formattedTotalSize(for kind: VaultMediaKind? = nil) -> String {
        ByteCountFormatter.string(fromByteCount: totalBytes(for: kind), countStyle: .file)
    }

    func fileURL(for item: VaultMediaItem) -> URL {
        let base = directory.standardizedFileURL
        let clean = (item.fileName as NSString).lastPathComponent
        let candidate = base.appendingPathComponent(clean).standardizedFileURL
        guard candidate.path.hasPrefix(base.path + "/") else {
            return base.appendingPathComponent("invalid")
        }
        return candidate
    }

    func thumbURL(for item: VaultMediaItem) -> URL? {
        guard let t = item.thumbFileName else { return nil }
        let base = directory.standardizedFileURL
        let clean = (t as NSString).lastPathComponent
        let candidate = base.appendingPathComponent(clean).standardizedFileURL
        guard candidate.path.hasPrefix(base.path + "/") else { return nil }
        return candidate
    }

    private var indexLoadFailed = false

    private func load() {
        if let decoded = SecureCryptoBox.loadEncrypted([VaultMediaItem].self, forKey: indexKey) {
            let fm = FileManager.default
            items = decoded.filter { fm.fileExists(atPath: fileURL(for: $0).path) }
            indexLoadFailed = false
        } else if UserDefaults.standard.data(forKey: indexKey) != nil {
            // Encrypted index exists on disk but failed to decrypt right now — never overwrite it with []
            indexLoadFailed = true
        }
        var loadedTags = SecureCryptoBox.loadEncrypted([String].self, forKey: tagsKey) ?? []
        if !UserDefaults.standard.bool(forKey: clearedPresetsKey) {
            // One-time cleanup: remove old pre-created default tags while preserving any user-created tags
            let usedOnItems = Set(items.flatMap(\.tags))
            loadedTags.removeAll { legacyPresetTags.contains($0) && !usedOnItems.contains($0) }
            UserDefaults.standard.set(true, forKey: clearedPresetsKey)
            SecureCryptoBox.saveEncrypted(loadedTags, forKey: tagsKey)
        }
        availableTags = loadedTags
    }

    private func save() {
        guard !indexLoadFailed else { return }
        SecureCryptoBox.saveEncrypted(items, forKey: indexKey)
    }

    private func saveTags() {
        SecureCryptoBox.saveEncrypted(availableTags, forKey: tagsKey)
    }

    // MARK: - Tag Management

    @discardableResult
    func addAvailableTag(_ rawName: String) -> String? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let safe = String(trimmed.prefix(24))
        if let existing = availableTags.first(where: { $0.caseInsensitiveCompare(safe) == .orderedSame }) {
            return existing
        }
        availableTags.append(safe)
        saveTags()
        Haptics.selection()
        return safe
    }

    func removeAvailableTag(_ tag: String) {
        availableTags.removeAll { $0 == tag }
        for idx in items.indices {
            items[idx].tags.removeAll { $0 == tag }
        }
        saveTags()
        save()
        Haptics.light()
    }

    func ensureTag(_ tag: String, on itemID: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        if !availableTags.contains(tag) {
            availableTags.append(tag)
            saveTags()
        }
        if !items[idx].tags.contains(tag) {
            items[idx].tags.append(tag)
            save()
            Haptics.selection()
        }
    }

    func toggleTag(_ tag: String, on itemID: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == itemID }) else { return }
        if items[idx].tags.contains(tag) {
            items[idx].tags.removeAll { $0 == tag }
        } else {
            if !availableTags.contains(tag) {
                availableTags.append(tag)
                saveTags()
            }
            items[idx].tags.append(tag)
        }
        save()
        Haptics.selection()
    }

    func items(for kind: VaultMediaKind, tagFilter: String?) -> [VaultMediaItem] {
        items.filter { item in
            guard item.kind == kind else { return false }
            if let tagFilter, !tagFilter.isEmpty {
                return item.tags.contains(tagFilter)
            }
            return true
        }
    }

    // MARK: - Import / Save / Delete

    func importPickerItems(_ pickerItems: [PhotosPickerItem], defaultTag: String? = nil) async -> Int {
        guard !pickerItems.isEmpty else { return 0 }
        isImporting = true
        defer { isImporting = false }
        var added = 0
        let maxImportBytes = 250 * 1024 * 1024
        for pItem in pickerItems {
            let isVideo = pItem.supportedContentTypes.contains(where: { $0.conforms(to: .movie) || $0.conforms(to: .video) })
            if let data = try? await pItem.loadTransferable(type: Data.self), !data.isEmpty, data.count <= maxImportBytes {
                let ext = isVideo
                    ? (pItem.supportedContentTypes.first?.preferredFilenameExtension ?? "mp4")
                    : (pItem.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")
                let initialTags = defaultTag.map { [$0] } ?? []
                if saveRawMedia(data: data, ext: ext, kind: isVideo ? .video : .photo, tags: initialTags) != nil {
                    added += 1
                }
            }
        }
        return added
    }

    func importFileURL(_ url: URL, defaultTag: String? = nil) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let ext = url.pathExtension.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi"]
        let kind: VaultMediaKind = videoExts.contains(ext) ? .video : .photo
        let safeExt = ext.isEmpty ? (kind == .video ? "mp4" : "jpg") : String(ext.prefix(12))
        let id = UUID()
        let fileName = "\(id.uuidString).\(safeExt)"
        let targetURL = directory.appendingPathComponent(fileName)
        do {
            // Stream directly on disk so large videos never trigger iOS jetsam OOM crashes
            try fm.copyItem(at: url, to: targetURL)
            try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: targetURL.path)
            let size = (try? fm.attributesOfItem(atPath: targetURL.path)[.size] as? Int64) ?? 0
            guard size > 0 else {
                try? fm.removeItem(at: targetURL)
                return false
            }
            var thumbName: String? = nil
            if kind == .photo, let img = UIImage(contentsOfFile: targetURL.path), let thumbData = Self.makeJPEGThumbnail(from: img) {
                let tName = "\(id.uuidString)_t.jpg"
                let tURL = directory.appendingPathComponent(tName)
                if (try? thumbData.write(to: tURL, options: [.atomic, .completeFileProtection])) != nil {
                    thumbName = tName
                }
            } else if kind == .video, let frame = Self.makeVideoThumbnail(url: targetURL), let thumbData = Self.makeJPEGThumbnail(from: frame) {
                let tName = "\(id.uuidString)_t.jpg"
                let tURL = directory.appendingPathComponent(tName)
                if (try? thumbData.write(to: tURL, options: [.atomic, .completeFileProtection])) != nil {
                    thumbName = tName
                }
            }
            let item = VaultMediaItem(
                id: id,
                kind: kind,
                fileName: fileName,
                thumbFileName: thumbName,
                byteCount: size,
                createdAt: Date(),
                tags: defaultTag.map { [$0] } ?? []
            )
            items.insert(item, at: 0)
            save()
            return true
        } catch {
            try? fm.removeItem(at: targetURL)
            return false
        }
    }

    @discardableResult
    func saveRawMedia(data: Data, ext: String, kind: VaultMediaKind, tags: [String] = []) -> VaultMediaItem? {
        let id = UUID()
        let cleanExt = String(ext.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression).prefix(12))
        let safeExt = cleanExt.isEmpty ? (kind == .video ? "mp4" : "jpg") : cleanExt
        let fileName = "\(id.uuidString).\(safeExt)"
        let targetURL = directory.appendingPathComponent(fileName)
        do {
            try data.write(to: targetURL, options: [.atomic, .completeFileProtection])
        } catch {
            return nil
        }

        var thumbName: String? = nil
        if kind == .photo, let img = UIImage(data: data), let thumbData = Self.makeJPEGThumbnail(from: img) {
            let tName = "\(id.uuidString)_t.jpg"
            let tURL = directory.appendingPathComponent(tName)
            if (try? thumbData.write(to: tURL, options: [.atomic, .completeFileProtection])) != nil {
                thumbName = tName
            }
        } else if kind == .video, let frame = Self.makeVideoThumbnail(url: targetURL), let thumbData = Self.makeJPEGThumbnail(from: frame) {
            let tName = "\(id.uuidString)_t.jpg"
            let tURL = directory.appendingPathComponent(tName)
            if (try? thumbData.write(to: tURL, options: [.atomic, .completeFileProtection])) != nil {
                thumbName = tName
            }
        }

        let item = VaultMediaItem(
            id: id,
            kind: kind,
            fileName: fileName,
            thumbFileName: thumbName,
            byteCount: Int64(data.count),
            createdAt: Date(),
            tags: tags
        )
        items.insert(item, at: 0)
        save()
        return item
    }

    func delete(_ item: VaultMediaItem) {
        let fm = FileManager.default
        try? fm.removeItem(at: fileURL(for: item))
        if let tURL = thumbURL(for: item) {
            try? fm.removeItem(at: tURL)
        }
        items.removeAll { $0.id == item.id }
        save()
    }

    func wipeAll() {
        let fm = FileManager.default
        try? fm.removeItem(at: directory)
        FileProtectionHelper.hardenDirectory(directory, excludeFromBackup: true, protection: .complete)
        items.removeAll()
        save()
    }

    private static func makeJPEGThumbnail(from image: UIImage) -> Data? {
        let maxSide: CGFloat = 360
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let ratio = min(maxSide / size.width, maxSide / size.height, 1.0)
        let target = CGSize(width: size.width * ratio, height: size.height * ratio)
        let renderer = UIGraphicsImageRenderer(size: target)
        let scaled = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return scaled.jpegData(compressionQuality: 0.72)
    }

    private static func makeVideoThumbnail(url: URL) -> UIImage? {
        let asset = AVURLAsset(url: url)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        let time = CMTime(seconds: 0.5, preferredTimescale: 600)
        guard let cg = try? gen.copyCGImage(at: time, actualTime: nil) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Safari-style Listen to Page Speech Reader

@MainActor
final class PageSpeechService: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = PageSpeechService()
    private let synth = AVSpeechSynthesizer()

    override private init() {
        super.init()
        synth.delegate = self
    }

    func toggleSpeaking(text: String, languageCode: String = "ru-RU") {
        if synth.isSpeaking {
            stop()
            return
        }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: String(cleaned.prefix(12000)))
        utterance.voice = AVSpeechSynthesisVoice(language: languageCode) ?? AVSpeechSynthesisVoice(language: "ru-RU")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        BrowserStore.shared.isSpeakingPage = true
        synth.speak(utterance)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        BrowserStore.shared.isSpeakingPage = false
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in BrowserStore.shared.isSpeakingPage = false }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in BrowserStore.shared.isSpeakingPage = false }
    }
}

// MARK: - Settings -> Private Folder -> Local Media Storage (Photo & Video Groups + Custom Tags)

struct VaultMediaStorageView: View {
    @ObservedObject var mediaStore: VaultMediaStore
    @ObservedObject var settings: AppSettings
    @ObservedObject private var wpTheme = WallpaperThemeEngine.shared
    @ObservedObject private var vaultAuth = VaultAuthManager.shared

    @State private var selectedGroup: VaultMediaKind = .photo
    @State private var selectedTagFilter: String? = nil
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var activeViewerItem: VaultMediaItem?
    @State private var taggingItem: VaultMediaItem?
    @State private var showAddTagAlert = false
    @State private var newTagDraft = ""
    @State private var importToast: String?
    @State private var isLocallyUnlocked = false

    private var isLight: Bool { settings.themeMode == .light }
    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var primary: Color { ThemePalette.primaryText(highContrast: settings.highContrastText) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: settings.highContrastText) }
    private var accent: Color { wpTheme.activeAccent }

    private let columns = [
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6),
        GridItem(.flexible(), spacing: 6)
    ]

    private var filteredItems: [VaultMediaItem] {
        mediaStore.items(for: selectedGroup, tagFilter: selectedTagFilter)
    }

    var body: some View {
        Group {
            if settings.vaultFaceIDEnabled && !isLocallyUnlocked {
                lockGateView
            } else {
                SecureScreenshotProtectedView(enabled: settings.blockPrivateScreenshots) {
                    storageContentView
                }
            }
        }
        .background(bg.ignoresSafeArea())
        .navigationTitle(L10n.t("Приватная папка", "Private Folder"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !settings.vaultFaceIDEnabled {
                isLocallyUnlocked = true
            } else if !isLocallyUnlocked {
                let ok = await vaultAuth.authenticateLocalStorage()
                isLocallyUnlocked = ok
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .darkOnionLockLocalStorage)) { _ in
            guard settings.vaultFaceIDEnabled else { return }
            isLocallyUnlocked = false
            activeViewerItem = nil
            taggingItem = nil
        }
        .alert(L10n.t("Новый тег", "New Tag"), isPresented: $showAddTagAlert) {
            TextField(L10n.t("Например: Отпуск или 4K", "e.g. Favorites or 4K"), text: $newTagDraft)
            Button(L10n.t("Создать", "Create")) {
                if let tag = mediaStore.addAvailableTag(newTagDraft) {
                    selectedTagFilter = tag
                }
                newTagDraft = ""
            }
            Button(L10n.t("Отмена", "Cancel"), role: .cancel) { newTagDraft = "" }
        }
        .sheet(item: $taggingItem) { item in
            VaultMediaTagEditorSheet(itemID: item.id, mediaStore: mediaStore, settings: settings)
                .presentationDetents([.fraction(0.45), .medium])
                .presentationDragIndicator(.visible)
        }
        .fullScreenCover(item: $activeViewerItem) { item in
            SecureScreenshotProtectedView(enabled: settings.blockPrivateScreenshots) {
                VaultMediaViewer(itemID: item.id, mediaStore: mediaStore, settings: settings, onClose: {
                    activeViewerItem = nil
                })
            }
            .background(Color.black.ignoresSafeArea())
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: selectedGroup == .video ? [.movie, .video] : [.image],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                var added = 0
                for u in urls {
                    if mediaStore.importFileURL(u, defaultTag: selectedTagFilter) { added += 1 }
                }
                if added > 0 {
                    Haptics.success()
                    showBanner(L10n.t("Добавлено: \(added)", "Added: \(added)"))
                }
            }
        }
    }

    private var lockGateView: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle().fill(surface).frame(width: 84, height: 84)
                    .overlay(Circle().strokeBorder(ThemePalette.hairline(), lineWidth: 0.8))
                Image(systemName: "faceid").font(.system(size: 38, weight: .light)).foregroundStyle(primary)
            }
            Text(L10n.t("Фото и видео защищены", "Media storage locked"))
                .font(ThemePalette.uiFont(18, weight: .bold))
                .foregroundStyle(primary)
            Text(L10n.t("Откройте с помощью \(vaultAuth.biometryLabel).", "Unlock using \(vaultAuth.biometryLabel)."))
                .font(ThemePalette.uiFont(13.5))
                .foregroundStyle(secondary)
            Button {
                Task {
                    let ok = await vaultAuth.authenticateLocalStorage()
                    isLocallyUnlocked = ok
                }
            } label: {
                Label(L10n.t("Открыть", "Unlock"), systemImage: "lock.open.fill")
                    .font(ThemePalette.uiFont(15, weight: .semibold))
                    .foregroundStyle(isLight ? .white : .black)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(isLight ? Color.black : Color.white))
            }
            .buttonStyle(LiquidPressStyle())
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var storageContentView: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                // 1. Two Distinct Group Cards: Фото & Видео
                HStack(spacing: 10) {
                    groupCard(.photo, count: mediaStore.photoCount, size: mediaStore.formattedTotalSize(for: .photo), tint: wpTheme.activeAccent)
                    groupCard(.video, count: mediaStore.videoCount, size: mediaStore.formattedTotalSize(for: .video), tint: Color(hex: "AF52DE"))
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                // 2. Custom Tag Filter Bar
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        tagChip(title: L10n.t("Все", "All"), active: selectedTagFilter == nil) {
                            withAnimation(Motion.snappy()) { selectedTagFilter = nil }
                        }
                        ForEach(mediaStore.availableTags, id: \.self) { tag in
                            tagChip(title: "#\(tag)", active: selectedTagFilter == tag) {
                                withAnimation(Motion.snappy()) {
                                    selectedTagFilter = (selectedTagFilter == tag) ? nil : tag
                                }
                            }
                            .contextMenu {
                                Button(L10n.t("Удалить тег", "Delete tag"), systemImage: "trash", role: .destructive) {
                                    if selectedTagFilter == tag { selectedTagFilter = nil }
                                    mediaStore.removeAvailableTag(tag)
                                }
                            }
                        }
                        Button {
                            newTagDraft = ""
                            showAddTagAlert = true
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                                Text(L10n.t("Тег", "Tag")).font(ThemePalette.uiFont(12, weight: .semibold))
                            }
                            .foregroundStyle(wpTheme.activeAccent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(wpTheme.activeAccent.opacity(isLight ? 0.10 : 0.16)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                }

                // 3. Import Action Strip
                HStack(spacing: 10) {
                    PhotosPicker(
                        selection: $pickerItems,
                        maxSelectionCount: 25,
                        matching: selectedGroup == .video ? .videos : .images
                    ) {
                        Label(
                            selectedGroup == .video
                                ? L10n.t("Добавить видео", "Add Video")
                                : L10n.t("Добавить фото", "Add Photo"),
                            systemImage: selectedGroup == .video ? "video.badge.plus" : "photo.badge.plus"
                        )
                        .font(ThemePalette.uiFont(13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10.5)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selectedGroup == .video ? Color(hex: "AF52DE") : wpTheme.activeAccent))
                    }
                    .onChange(of: pickerItems) { _, newItems in
                        guard !newItems.isEmpty else { return }
                        Task {
                            let added = await mediaStore.importPickerItems(newItems, defaultTag: selectedTagFilter)
                            pickerItems = []
                            if added > 0 {
                                Haptics.success()
                                showBanner(L10n.t("Добавлено: \(added)", "Added: \(added)"))
                            }
                        }
                    }

                    Button {
                        Haptics.light()
                        showFileImporter = true
                    } label: {
                        Label(L10n.t("Из файлов", "Files"), systemImage: "folder.fill")
                            .font(ThemePalette.uiFont(13.5, weight: .semibold))
                            .foregroundStyle(primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10.5)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(surface))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)

                if mediaStore.isImporting {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L10n.t("Шифрование в хранилище…", "Encrypting into vault…"))
                            .font(ThemePalette.uiFont(12.5))
                            .foregroundStyle(secondary)
                    }
                } else if let toast = importToast {
                    Text(toast)
                        .font(ThemePalette.uiFont(12.5, weight: .semibold))
                        .foregroundStyle(Color(hex: "34C759"))
                }

                // 4. Media Grid
                if filteredItems.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: selectedGroup == .video ? "video.slash" : "photo.on.rectangle")
                            .font(.system(size: 38, weight: .light))
                            .foregroundStyle(secondary.opacity(0.55))
                        Text(selectedTagFilter == nil
                             ? (selectedGroup == .video
                                ? L10n.t("В группе «Видео» пока пусто", "No saved videos yet")
                                : L10n.t("В группе «Фото» пока пусто", "No saved photos yet"))
                             : L10n.t("Нет файлов с тегом #\(selectedTagFilter!)", "No items tagged #\(selectedTagFilter!)"))
                            .font(ThemePalette.uiFont(15.5, weight: .semibold))
                            .foregroundStyle(primary)
                        Text(L10n.t(
                            "Файлы шифруются локально внутри Aura Web (без iCloud). Можно ставить свои теги на каждое фото и видео.",
                            "Files are encrypted locally inside Aura Web (excluded from iCloud). Add custom tags to any photo or video."
                        ))
                        .font(ThemePalette.uiFont(12.5))
                        .foregroundStyle(secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 34)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(filteredItems) { item in
                            mediaTile(item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
            }
        }
    }

    private func groupCard(_ kind: VaultMediaKind, count: Int, size: String, tint: Color) -> some View {
        let active = selectedGroup == kind
        return Button {
            Haptics.selection()
            withAnimation(Motion.snappy(reduced: settings.reducedMotionOverride)) {
                selectedGroup = kind
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(active ? .white : tint)
                        .frame(width: 32, height: 32)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(active ? tint : tint.opacity(isLight ? 0.14 : 0.22)))
                    Spacer()
                    Text("\(count)")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(active ? tint : primary)
                        .contentTransition(.numericText())
                }
                Text(kind.title)
                    .font(ThemePalette.uiFont(14.5, weight: .bold))
                    .foregroundStyle(primary)
                Text(size)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(surface))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(active ? tint : ThemePalette.hairline(), lineWidth: active ? 1.8 : 0.7)
            )
        }
        .buttonStyle(LiquidPressStyle())
    }

    private func tagChip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(ThemePalette.uiFont(12, weight: .semibold))
                .foregroundStyle(active ? (isLight ? .white : .black) : primary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(active ? (isLight ? Color.black : Color.white) : surface))
                .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: active ? 0 : 0.6))
        }
        .buttonStyle(.plain)
    }

    private func mediaTile(_ item: VaultMediaItem) -> some View {
        Button {
            Haptics.light()
            activeViewerItem = item
        } label: {
            ZStack {
                GeometryReader { g in
                    let thumbImage: UIImage? = {
                        if let tURL = mediaStore.thumbURL(for: item) {
                            return UIImage(contentsOfFile: tURL.path)
                        }
                        if item.kind == .photo {
                            return UIImage(contentsOfFile: mediaStore.fileURL(for: item).path)
                        }
                        return nil
                    }()
                    if let img = thumbImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: g.size.width, height: g.size.width)
                            .clipped()
                    } else {
                        Rectangle()
                            .fill(surface)
                            .overlay(
                                Image(systemName: item.kind == .video ? "video.fill" : "photo")
                                    .foregroundStyle(secondary)
                            )
                    }
                }
                .aspectRatio(1, contentMode: .fit)

                // Top-left tag badge
                if let firstTag = item.tags.first {
                    VStack {
                        HStack {
                            Text(item.tags.count > 1 ? "#\(firstTag) +\(item.tags.count - 1)" : "#\(firstTag)")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.black.opacity(0.66)))
                                .padding(4)
                            Spacer()
                        }
                        Spacer()
                    }
                }

                // Bottom-right play badge for video
                if item.kind == .video {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Image(systemName: "play.fill")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(5)
                                .background(Circle().fill(Color.black.opacity(0.64)))
                                .padding(5)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(L10n.t("Теги…", "Tags…"), systemImage: "tag.fill") {
                taggingItem = item
            }
            Divider()
            Button(L10n.t("Удалить", "Delete"), systemImage: "trash", role: .destructive) {
                mediaStore.delete(item)
                Haptics.warning()
            }
        }
    }

    private func showBanner(_ msg: String) {
        importToast = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if importToast == msg { importToast = nil }
        }
    }
}

// MARK: - Media Tag Editor Sheet

struct VaultMediaTagEditorSheet: View {
    let itemID: UUID
    @ObservedObject var mediaStore: VaultMediaStore
    @ObservedObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss

    @State private var customTagDraft = ""

    private var liveItem: VaultMediaItem? {
        mediaStore.items.first(where: { $0.id == itemID })
    }

    private var bg: Color { ThemePalette.background(mode: settings.themeMode) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }
    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if let item = liveItem {
                    Text(L10n.t("Выберите теги для файла (\(item.formattedSize)):", "Select tags for this file (\(item.formattedSize)):"))
                        .font(ThemePalette.uiFont(13))
                        .foregroundStyle(secondary)

                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 95), spacing: 8)], alignment: .leading, spacing: 8) {
                        ForEach(mediaStore.availableTags, id: \.self) { tag in
                            let selected = item.tags.contains(tag)
                            Button {
                                mediaStore.toggleTag(tag, on: itemID)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: selected ? "checkmark.circle.fill" : "tag")
                                        .font(.system(size: 11.5))
                                    Text(tag)
                                        .font(ThemePalette.uiFont(12.5, weight: .semibold))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(selected ? .white : primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .frame(maxWidth: .infinity)
                                .background(Capsule().fill(selected ? ThemePalette.accent : surface))
                                .overlay(Capsule().strokeBorder(ThemePalette.hairline(), lineWidth: selected ? 0 : 0.7))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Divider().padding(.vertical, 4)

                    HStack(spacing: 8) {
                        TextField(L10n.t("Свой тег…", "Custom tag…"), text: $customTagDraft)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 11).fill(surface))
                            .foregroundStyle(primary)
                        Button(L10n.t("Добавить", "Add")) {
                            if let tag = mediaStore.addAvailableTag(customTagDraft) {
                                mediaStore.ensureTag(tag, on: itemID)
                            }
                            customTagDraft = ""
                        }
                        .font(ThemePalette.uiFont(13.5, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 11).fill(Color(hex: "34C759")))
                        .disabled(customTagDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(bg.ignoresSafeArea())
            .navigationTitle(L10n.t("Теги файла", "File Tags"))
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

// MARK: - Fullscreen Media Viewer with Tags Editor

struct VaultMediaViewer: View {
    let itemID: UUID
    @ObservedObject var mediaStore: VaultMediaStore
    @ObservedObject var settings: AppSettings
    var onClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var showShare = false
    @State private var showTagSheet = false
    @State private var player: AVPlayer?

    private var item: VaultMediaItem? {
        mediaStore.items.first(where: { $0.id == itemID })
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let item {
                if item.kind == .photo {
                    if let img = UIImage(contentsOfFile: mediaStore.fileURL(for: item).path) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .ignoresSafeArea()
                    }
                } else if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea()
                }

                VStack {
                    HStack {
                        Button {
                            player?.pause()
                            if let onClose { onClose() } else { dismiss() }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(Circle().fill(Color.black.opacity(0.6)))
                        }
                        Spacer()
                        Text(item.formattedSize)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.78))
                        Spacer()
                        HStack(spacing: 8) {
                            Button {
                                showTagSheet = true
                            } label: {
                                Image(systemName: "tag.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(Circle().fill(Color.black.opacity(0.6)))
                            }
                            Menu {
                                Button(L10n.t("Теги…", "Tags…"), systemImage: "tag") { showTagSheet = true }
                                Button(L10n.t("Поделиться / Экспорт", "Share / Export"), systemImage: "square.and.arrow.up") {
                                    showShare = true
                                }
                                Divider()
                                Button(L10n.t("Удалить из хранилища", "Delete from Vault"), systemImage: "trash", role: .destructive) {
                                    player?.pause()
                                    mediaStore.delete(item)
                                    if let onClose { onClose() } else { dismiss() }
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 38, height: 38)
                                    .background(Circle().fill(Color.black.opacity(0.6)))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)

                    Spacer()

                    if !item.tags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(item.tags, id: \.self) { tag in
                                    Text("#\(tag)")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Capsule().fill(Color.black.opacity(0.65)))
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.bottom, 18)
                        }
                    }
                }
            }
        }
        .onAppear {
            if let item, item.kind == .video {
                player = AVPlayer(url: mediaStore.fileURL(for: item))
                player?.play()
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
        }
        .sheet(isPresented: $showShare) {
            if let item { ShareSheet(items: [mediaStore.fileURL(for: item)]) }
        }
        .sheet(isPresented: $showTagSheet) {
            VaultMediaTagEditorSheet(itemID: itemID, mediaStore: mediaStore, settings: settings)
                .presentationDetents([.fraction(0.45), .medium])
                .presentationDragIndicator(.visible)
        }
    }
}
