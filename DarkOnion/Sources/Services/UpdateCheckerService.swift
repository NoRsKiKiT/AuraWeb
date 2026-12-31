import Foundation
import Combine

struct GitHubUpdateInfo: Equatable {
    let releaseTitle: String
    let publishedAt: Date?
    let releaseCommitSHA: String
    let remoteCommitSHA: String
    let remoteCommitMessage: String
    let ipaDownloadURL: URL?
    let ipaSizeBytes: Int64
    let releasePageURL: URL
    let releaseNotes: String
    let isNewerBuild: Bool

    var formattedSize: String {
        guard ipaSizeBytes > 0 else { return "—" }
        return ByteCountFormatter.string(fromByteCount: ipaSizeBytes, countStyle: .file)
    }

    @MainActor
    var formattedDate: String {
        guard let publishedAt else { return "—" }
        let df = DateFormatter()
        df.locale = Locale(identifier: AppSettings.shared.language == .ru ? "ru_RU" : "en_US")
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: publishedAt)
    }
}

@MainActor
final class UpdateCheckerService: ObservableObject {
    static let shared = UpdateCheckerService()

    enum CheckState: Equatable {
        case idle
        case checking
        case upToDate(GitHubUpdateInfo)
        case updateAvailable(GitHubUpdateInfo)
        case failed(String)
    }

    @Published var state: CheckState = .idle
    @Published var lastCheckedAt: Date?

    let ownerRepo = "NoRsKiKiT/AuraWeb"

    var installedCommitSHA: String {
        (Bundle.main.object(forInfoDictionaryKey: "DarkOnionBuildCommit") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "local"
    }

    var installedBuildDate: Date? {
        guard let str = Bundle.main.object(forInfoDictionaryKey: "DarkOnionBuildDate") as? String, !str.isEmpty else {
            return nil
        }
        return ISO8601DateFormatter().date(from: str)
    }

    var formattedInstalledBuildDate: String {
        guard let installedBuildDate else { return L10n.t("Локальная сборка", "Local build") }
        let df = DateFormatter()
        df.locale = Locale(identifier: AppSettings.shared.language == .ru ? "ru_RU" : "en_US")
        df.dateStyle = .medium
        df.timeStyle = .short
        return df.string(from: installedBuildDate)
    }

    var hasUpdateBadge: Bool {
        if case .updateAvailable = state { return true }
        return false
    }

    private init() {}

    func checkForUpdates(useTorProxy: Bool = true, silent: Bool = false) async {
        guard state != .checking else { return }
        if useTorProxy && !TorManager.shared.phase.isConnected {
            if !silent {
                state = .failed(L10n.t("Сначала подключите Tor или отключите проверку через Tor.", "Connect Tor first or turn off checking via Tor."))
            }
            return
        }
        let torActiveOrWanted = TorManager.shared.shouldBlockClearnetRequests
            || TorManager.shared.torSessionWanted
            || TorManager.shared.phase.isConnected
            || TorManager.shared.phase.isConnecting
        if !useTorProxy && torActiveOrWanted {
            if !silent {
                state = .failed(L10n.t("Tor или Kill-Switch активны — прямая проверка заблокирована.", "Tor or Kill-Switch is active — direct check blocked."))
            }
            return
        }
        state = .checking

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        if useTorProxy {
            guard TorManager.shared.hasLiveProxy,
                  let proxy = TorManager.shared.activeProxyConfiguration else {
                if !silent {
                    state = .failed(L10n.t("Прокси Tor недоступен.", "Tor proxy unavailable."))
                } else {
                    state = .idle
                }
                return
            }
            cfg.proxyConfigurations = [proxy]
        }
        let session = URLSession(configuration: cfg, delegate: SafeCrossHostRedirectDelegate.shared, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        do {
            guard let releaseURL = URL(string: "https://api.github.com/repos/\(ownerRepo)/releases/latest") else {
                state = .failed(L10n.t("Некорректный адрес репозитория.", "Invalid repository URL."))
                return
            }
            var relReq = URLRequest(url: releaseURL)
            relReq.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            relReq.setValue("AuraWeb-iOS/1.0", forHTTPHeaderField: "User-Agent")
            let (relData, relResp) = try await session.data(for: relReq)
            guard let http = relResp as? HTTPURLResponse, (200...299).contains(http.statusCode), relData.count <= 2 * 1024 * 1024 else {
                state = .failed(L10n.t("GitHub недоступен. Попробуйте с VPN или Tor.", "GitHub unreachable. Try with VPN or Tor."))
                return
            }

            guard let relObj = try? JSONSerialization.jsonObject(with: relData) as? [String: Any],
                  relObj["tag_name"] != nil || relObj["name"] != nil else {
                state = .failed(L10n.t("Некорректный ответ от GitHub.", "Invalid response from GitHub."))
                return
            }
            let relTitle = (relObj["name"] as? String) ?? "Aura Web V 1.0"
            let rawNotes = (relObj["body"] as? String) ?? ""
            let releaseCommit = Self.extractBuildCommit(from: rawNotes)
            let cleanNotes = rawNotes
                .replacingOccurrences(of: #"<!--\s*build-commit:[a-fA-F0-9]{7,40}\s*-->"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let isTrustedGitHubURL: (URL) -> Bool = { url in
                guard url.scheme?.lowercased() == "https",
                      let host = url.host?.lowercased() else { return false }
                return host == "github.com" || host == "objects.githubusercontent.com" || host == "github-releases.githubusercontent.com"
            }
            let fallbackReleasePage = URL(string: "https://github.com/\(ownerRepo)/releases/tag/latest") ?? releaseURL
            let parsedPage = URL(string: (relObj["html_url"] as? String) ?? "")
            let relPage = (parsedPage.flatMap { isTrustedGitHubURL($0) ? $0 : nil }) ?? fallbackReleasePage
            let iso = ISO8601DateFormatter()
            let published = (relObj["published_at"] as? String).flatMap { iso.date(from: $0) }

            var ipaURL: URL?
            var ipaSize: Int64 = 0
            if let assets = relObj["assets"] as? [[String: Any]],
               let ipa = assets.first(where: { ($0["name"] as? String)?.lowercased().hasSuffix(".ipa") == true }) {
                if let u = ipa["browser_download_url"] as? String,
                   let candidate = URL(string: u),
                   isTrustedGitHubURL(candidate) {
                    ipaURL = candidate
                    if let s = ipa["size"] as? Int64 { ipaSize = s }
                    else if let s = ipa["size"] as? Int { ipaSize = Int64(s) }
                }
            }

            // Fetch latest commit on main for visibility alongside permanent V 1.0 tag
            var remoteSHA = ""
            var remoteMsg = ""
            if let commitURL = URL(string: "https://api.github.com/repos/\(ownerRepo)/commits/main") {
                var cReq = URLRequest(url: commitURL)
                cReq.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                cReq.setValue("AuraWeb-iOS/1.0", forHTTPHeaderField: "User-Agent")
                if let (cData, cResp) = try? await session.data(for: cReq),
                   let cHTTP = cResp as? HTTPURLResponse, (200...299).contains(cHTTP.statusCode),
                   let cObj = try? JSONSerialization.jsonObject(with: cData) as? [String: Any] {
                    if let full = cObj["sha"] as? String { remoteSHA = String(full.prefix(7)) }
                    if let commitDict = cObj["commit"] as? [String: Any],
                       let msg = commitDict["message"] as? String {
                        remoteMsg = msg.components(separatedBy: .newlines).first ?? msg
                    }
                }
            }

            // Compare installed build SHA strictly against the published IPA release SHA (never raw commits/main bot commits!)
            let isNewer: Bool
            if installedCommitSHA != "local", !releaseCommit.isEmpty {
                if releaseCommit.lowercased() == installedCommitSHA.lowercased() {
                    isNewer = false
                } else if let instDate = installedBuildDate, let pub = published {
                    isNewer = pub.timeIntervalSince(instDate) > 60
                } else {
                    isNewer = true
                }
            } else if let instDate = installedBuildDate, let pub = published {
                isNewer = pub.timeIntervalSince(instDate) > 900
            } else {
                isNewer = false
            }

            let info = GitHubUpdateInfo(
                releaseTitle: relTitle,
                publishedAt: published,
                releaseCommitSHA: releaseCommit.isEmpty ? "—" : releaseCommit,
                remoteCommitSHA: remoteSHA.isEmpty ? "—" : remoteSHA,
                remoteCommitMessage: remoteMsg,
                ipaDownloadURL: ipaURL,
                ipaSizeBytes: ipaSize,
                releasePageURL: relPage,
                releaseNotes: cleanNotes,
                isNewerBuild: isNewer
            )
            lastCheckedAt = Date()
            state = isNewer ? .updateAvailable(info) : .upToDate(info)
            if isNewer && !silent { Haptics.success() }
        } catch {
            state = .failed(L10n.t("Ошибка проверки: \(error.localizedDescription)", "Check failed: \(error.localizedDescription)"))
        }
    }

    private static func extractBuildCommit(from notes: String) -> String {
        let pattern = #"<!--\s*build-commit:([a-fA-F0-9]{7,40})\s*-->"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: notes, range: NSRange(notes.startIndex..., in: notes)),
              let range = Range(match.range(at: 1), in: notes) else {
            return ""
        }
        return String(notes[range].prefix(7))
    }
}
