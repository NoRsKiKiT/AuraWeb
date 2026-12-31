import Foundation
import Combine
import UIKit

@MainActor
final class DownloadsManager: ObservableObject {
    static let shared = DownloadsManager()

    @Published var items: [DownloadItem] = []
    @Published var speedByID: [UUID: Double] = [:]

    private let storageKey = "DarkOnion.Downloads.v1"
    let downloadsDirectory: URL
    private let resumeDirectory: URL
    private var pauseHandlers: [UUID: () -> Void] = [:]
    private var resumeHandlers: [UUID: () -> Void] = [:]

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        FileProtectionHelper.hardenDirectory(dir)
        self.downloadsDirectory = dir
        let resDir = dir.appendingPathComponent(".resume", isDirectory: true)
        FileProtectionHelper.hardenDirectory(resDir)
        self.resumeDirectory = resDir
        load()
    }

    func fileURL(for item: DownloadItem) -> URL {
        let base = downloadsDirectory.standardizedFileURL
        let clean = (item.filename as NSString).lastPathComponent
        let candidate = base.appendingPathComponent(clean).standardizedFileURL
        guard candidate.path.hasPrefix(base.path + "/") else {
            return base.appendingPathComponent("invalid")
        }
        return candidate
    }

    private func resumeFileURL(for id: UUID) -> URL {
        resumeDirectory.appendingPathComponent("\(id.uuidString).resume")
    }

    func saveResumeData(_ data: Data, for id: UUID) {
        try? data.write(to: resumeFileURL(for: id), options: [.atomic, .completeFileProtection])
    }

    func loadResumeData(for id: UUID) -> Data? {
        try? Data(contentsOf: resumeFileURL(for: id))
    }

    func clearResumeData(for id: UUID) {
        try? FileManager.default.removeItem(at: resumeFileURL(for: id))
    }

    func registerControls(id: UUID, onPause: (() -> Void)?, onResume: (() -> Void)?) {
        if let onPause { pauseHandlers[id] = onPause }
        if let onResume { resumeHandlers[id] = onResume }
    }

    func clearControls(id: UUID) {
        pauseHandlers.removeValue(forKey: id)
        resumeHandlers.removeValue(forKey: id)
    }

    func pause(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPaused = true
        speedByID.removeValue(forKey: id)
        let handler = pauseHandlers.removeValue(forKey: id)
        handler?()
        save()
    }

    func resume(item: DownloadItem) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].isPaused = false
        items[idx].errorMessage = nil
        save()
        if let handler = resumeHandlers[item.id] {
            handler()
        } else if let url = URL(string: item.sourceURL),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            VideoDownloadService.shared.resumeQueuedDownload(item: item, url: url)
        }
    }

    func canPause(id: UUID) -> Bool {
        pauseHandlers[id] != nil
    }

    func formattedSpeed(for id: UUID) -> String? {
        guard let bps = speedByID[id], bps > 1024 else { return nil }
        let mbps = bps / 1_048_576.0
        if mbps >= 1.0 {
            return String(format: "%.1f МБ/с", mbps)
        }
        return String(format: "%.0f КБ/с", bps / 1024.0)
    }

    func registerCompleted(filename: String, sourceURL: String, fileSize: Int64) {
        let item = DownloadItem(filename: filename, sourceURL: sourceURL, fileSize: fileSize, progress: 1.0, isCompleted: true, isPaused: false, totalBytesExpected: fileSize)
        items.insert(item, at: 0)
        save()
        Haptics.success()
    }

    func registerInProgress(filename: String, sourceURL: String) -> UUID {
        let item = DownloadItem(filename: filename, sourceURL: sourceURL, fileSize: 0, progress: 0.02, isCompleted: false, isPaused: false, totalBytesExpected: 0)
        items.insert(item, at: 0)
        save()
        return item.id
    }

    func updateProgress(id: UUID, progress: Double, size: Int64? = nil, expected: Int64? = nil, speedBps: Double? = nil) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].progress = progress
        if let size { items[idx].fileSize = size }
        if let expected, expected > 0 { items[idx].totalBytesExpected = expected }
        if let speedBps { speedByID[id] = speedBps }
    }

    func markPaused(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].isPaused = true
        speedByID.removeValue(forKey: id)
        save()
    }

    func markDone(id: UUID, finalFilename: String? = nil, size: Int64) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        if let finalFilename {
            let candidate = (finalFilename as NSString).lastPathComponent
            let candidatePath = downloadsDirectory.appendingPathComponent(candidate).path
            if candidate == items[idx].filename || FileManager.default.fileExists(atPath: candidatePath) {
                items[idx].filename = candidate
            } else {
                items[idx].filename = uniqueFilename(preferred: candidate)
            }
        }
        items[idx].fileSize = size
        items[idx].totalBytesExpected = max(items[idx].totalBytesExpected, size)
        items[idx].progress = 1.0
        items[idx].isCompleted = true
        items[idx].isPaused = false
        items[idx].errorMessage = nil
        speedByID.removeValue(forKey: id)
        clearResumeData(for: id)
        clearControls(id: id)
        save()
        Haptics.success()
    }

    func markFailed(id: UUID, message: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].errorMessage = message
        items[idx].isCompleted = false
        items[idx].isPaused = false
        speedByID.removeValue(forKey: id)
        pauseHandlers.removeValue(forKey: id)
        save()
        Haptics.error()
    }

    func delete(_ item: DownloadItem) {
        let pause = pauseHandlers.removeValue(forKey: item.id)
        items.removeAll { $0.id == item.id }
        clearControls(id: item.id)
        speedByID.removeValue(forKey: item.id)
        pause?()
        clearResumeData(for: item.id)
        try? FileManager.default.removeItem(at: fileURL(for: item))
        save()
    }

    func clearAll() {
        let snapshot = items
        items.removeAll()
        speedByID.removeAll()
        for item in snapshot {
            let pause = pauseHandlers.removeValue(forKey: item.id)
            clearControls(id: item.id)
            pause?()
            clearResumeData(for: item.id)
            try? FileManager.default.removeItem(at: fileURL(for: item))
        }
        save()
    }

    func saveImageData(_ data: Data, suggestedName: String = "auraweb-image.jpg", sourceURL: String) -> Bool {
        let safe = uniqueFilename(preferred: suggestedName)
        let url = downloadsDirectory.appendingPathComponent(safe)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            registerCompleted(filename: safe, sourceURL: sourceURL, fileSize: Int64(data.count))
            return true
        } catch {
            return false
        }
    }

    func uniqueFilename(preferred: String) -> String {
        let lastComponent = (preferred as NSString).lastPathComponent
        let sanitizedChars = lastComponent.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar) && scalar.value != 0
        }
        var cleaned = String(String.UnicodeScalarView(sanitizedChars))
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        let fallback = "file-\(Int(Date().timeIntervalSince1970))"
        let base = cleaned.isEmpty ? fallback : cleaned
        let ns = base as NSString
        let rawStem = ns.deletingPathExtension
        let stem = String(rawStem.prefix(100)).isEmpty ? fallback : String(rawStem.prefix(100))
        let rawExt = ns.pathExtension.lowercased().replacingOccurrences(of: "[^a-z0-9]", with: "", options: .regularExpression)
        let ext = String(rawExt.prefix(12))
        let activeNames = Set(items.map(\.filename))
        let first = ext.isEmpty ? stem : "\(stem).\(ext)"
        var candidate = first
        var counter = 1
        while FileManager.default.fileExists(atPath: downloadsDirectory.appendingPathComponent(candidate).path)
                || activeNames.contains(candidate) {
            candidate = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            counter += 1
        }
        return candidate
    }

    private func load() {
        if let decoded = SecureCryptoBox.loadEncrypted([DownloadItem].self, forKey: storageKey) {
            items = decoded
        }
    }

    private func save() {
        SecureCryptoBox.saveEncrypted(items, forKey: storageKey)
    }
}
