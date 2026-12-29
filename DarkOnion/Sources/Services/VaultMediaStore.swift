import Foundation
import SwiftUI
import PhotosUI
import AVKit
import AVFoundation
import UniformTypeIdentifiers
import UIKit

enum VaultMediaKind: String, Codable {
    case photo
    case video
}

struct VaultMediaItem: Identifiable, Codable, Equatable {
    let id: UUID
    let kind: VaultMediaKind
    let fileName: String
    let thumbFileName: String?
    let byteCount: Int64
    let createdAt: Date

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: max(0, byteCount), countStyle: .file)
    }
}

/// Local, iCloud-excluded, FileProtectionType.complete encrypted media locker stored inside the Face ID Vault.
@MainActor
final class VaultMediaStore: ObservableObject {
    static let shared = VaultMediaStore()

    @Published private(set) var items: [VaultMediaItem] = []
    @Published var isImporting: Bool = false

    private let indexKey = "DarkOnion.VaultMedia.Index.v1"

    let directory: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = support.appendingPathComponent("AuraVaultMedia", isDirectory: true)
        FileProtectionHelper.hardenDirectory(dir, excludeFromBackup: true, protection: .complete)
        return dir
    }()

    private init() {
        load()
    }

    func fileURL(for item: VaultMediaItem) -> URL {
        directory.appendingPathComponent(item.fileName)
    }

    func thumbURL(for item: VaultMediaItem) -> URL? {
        guard let t = item.thumbFileName else { return nil }
        return directory.appendingPathComponent(t)
    }

    private func load() {
        if let decoded = SecureCryptoBox.loadEncrypted([VaultMediaItem].self, forKey: indexKey) {
            let fm = FileManager.default
            items = decoded.filter { fm.fileExists(atPath: fileURL(for: $0).path) }
        }
    }

    private func save() {
        SecureCryptoBox.saveEncrypted(items, forKey: indexKey)
    }

    func importPickerItems(_ pickerItems: [PhotosPickerItem]) async -> Int {
        guard !pickerItems.isEmpty else { return 0 }
        isImporting = true
        defer { isImporting = false }
        var added = 0
        for pItem in pickerItems {
            let isVideo = pItem.supportedContentTypes.contains(where: { $0.conforms(to: .movie) || $0.conforms(to: .video) })
            if let data = try? await pItem.loadTransferable(type: Data.self), !data.isEmpty {
                let ext = isVideo
                    ? (pItem.supportedContentTypes.first?.preferredFilenameExtension ?? "mp4")
                    : (pItem.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")
                if saveRawMedia(data: data, ext: ext, kind: isVideo ? .video : .photo) != nil {
                    added += 1
                }
            }
        }
        return added
    }

    func importFileURL(_ url: URL) -> Bool {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return false }
        let ext = url.pathExtension.lowercased()
        let videoExts: Set<String> = ["mp4", "mov", "m4v", "webm", "mkv", "avi"]
        let kind: VaultMediaKind = videoExts.contains(ext) ? .video : .photo
        return saveRawMedia(data: data, ext: ext.isEmpty ? (kind == .video ? "mp4" : "jpg") : ext, kind: kind) != nil
    }

    @discardableResult
    func saveRawMedia(data: Data, ext: String, kind: VaultMediaKind) -> VaultMediaItem? {
        let id = UUID()
        let cleanExt = ext.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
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
            createdAt: Date()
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

// MARK: - Vault Media Grid & Fullscreen Viewer

struct VaultMediaGalleryView: View {
    @ObservedObject var mediaStore: VaultMediaStore
    @ObservedObject var settings: AppSettings

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var activeViewerItem: VaultMediaItem?
    @State private var importToast: String?

    private var primary: Color { ThemePalette.primaryText(highContrast: true) }
    private var secondary: Color { ThemePalette.secondaryText(highContrast: true) }
    private var surface: Color { ThemePalette.surface(mode: settings.themeMode) }
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]

    var body: some View {
        VStack(spacing: 12) {
            // Upload Action Strip
            HStack(spacing: 10) {
                PhotosPicker(
                    selection: $pickerItems,
                    maxSelectionCount: 20,
                    matching: .any(of: [.images, .videos])
                ) {
                    Label(L10n.t("Из галереи", "Photos"), systemImage: "photo.on.rectangle.angled")
                        .font(ThemePalette.uiFont(13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: "0A84FF")))
                }
                .onChange(of: pickerItems) { _, newItems in
                    guard !newItems.isEmpty else { return }
                    Task {
                        let count = await mediaStore.importPickerItems(newItems)
                        pickerItems = []
                        if count > 0 {
                            Haptics.success()
                            importToast = L10n.t("Добавлено: \(count)", "Added: \(count)")
                            try? await Task.sleep(nanoseconds: 2_000_000_000)
                            importToast = nil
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
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(surface))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(ThemePalette.hairline(), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)

            if mediaStore.isImporting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L10n.t("Сохранение в защищённое хранилище…", "Encrypting into vault…"))
                        .font(ThemePalette.uiFont(12.5))
                        .foregroundStyle(secondary)
                }
            } else if let toast = importToast {
                Text(toast)
                    .font(ThemePalette.uiFont(12.5, weight: .semibold))
                    .foregroundStyle(Color(hex: "34C759"))
            }

            if mediaStore.items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "lock.rectangle.stack")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(secondary.opacity(0.6))
                    Text(L10n.t("Локальное хранилище пусто", "Private storage is empty"))
                        .font(ThemePalette.uiFont(16, weight: .semibold))
                        .foregroundStyle(primary)
                    Text(L10n.t(
                        "Загружайте фото и видео прямо сюда. Они хранятся только внутри Aura Web под Face ID (без iCloud).",
                        "Store photos and videos strictly inside Aura Web under Face ID (excluded from iCloud)."
                    ))
                    .font(ThemePalette.uiFont(12.5))
                    .foregroundStyle(secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 34)
                }
                .frame(maxWidth: .infinity, minHeight: 280)
                .padding(.bottom, 100)
            } else {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(mediaStore.items) { item in
                        Button {
                            Haptics.light()
                            activeViewerItem = item
                        } label: {
                            ZStack(alignment: .bottomTrailing) {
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

                                if item.kind == .video {
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(5)
                                        .background(Circle().fill(Color.black.opacity(0.62)))
                                        .padding(5)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(L10n.t("Удалить", "Delete"), systemImage: "trash", role: .destructive) {
                                mediaStore.delete(item)
                                Haptics.warning()
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 120)
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.image, .movie, .video],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                var added = 0
                for u in urls {
                    if mediaStore.importFileURL(u) { added += 1 }
                }
                if added > 0 { Haptics.success() }
            }
        }
        .fullScreenCover(item: $activeViewerItem) { item in
            VaultMediaViewer(item: item, mediaStore: mediaStore)
        }
    }
}

struct VaultMediaViewer: View {
    let item: VaultMediaItem
    @ObservedObject var mediaStore: VaultMediaStore
    @Environment(\.dismiss) private var dismiss
    @State private var showShare = false
    @State private var player: AVPlayer?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if item.kind == .photo {
                if let img = UIImage(contentsOfFile: mediaStore.fileURL(for: item).path) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFit()
                        .ignoresSafeArea()
                }
            } else {
                if let player {
                    VideoPlayer(player: player)
                        .ignoresSafeArea()
                }
            }
            VStack {
                HStack {
                    Button {
                        player?.pause()
                        dismiss()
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
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Menu {
                        Button(L10n.t("Поделиться / Экспорт", "Share / Export"), systemImage: "square.and.arrow.up") {
                            showShare = true
                        }
                        Divider()
                        Button(L10n.t("Удалить из хранилища", "Delete from Vault"), systemImage: "trash", role: .destructive) {
                            player?.pause()
                            mediaStore.delete(item)
                            dismiss()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Color.black.opacity(0.6)))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                Spacer()
            }
        }
        .onAppear {
            if item.kind == .video {
                player = AVPlayer(url: mediaStore.fileURL(for: item))
                player?.play()
            }
        }
        .onDisappear { player?.pause() }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: [mediaStore.fileURL(for: item)])
        }
    }
}
