import Foundation
import Combine
import LocalAuthentication
import Security

struct SavedCredential: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var domain: String
    var username: String
    var password: String
    var notes: String = ""
    var updatedAt: Date = Date()

    var normalizedDomain: String {
        domain.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "^https?://", with: "", options: .regularExpression)
            .replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
            .components(separatedBy: "/").first ?? domain
    }
}

struct PendingPasswordSave: Equatable {
    let domain: String
    let username: String
    let password: String
}

struct PasswordAuditReport: Equatable {
    let weakIDs: Set<UUID>
    let reusedIDs: Set<UUID>

    static let empty = PasswordAuditReport(weakIDs: [], reusedIDs: [])

    var totalIssues: Int {
        weakIDs.union(reusedIDs).count
    }
}

@MainActor
final class PasswordManagerService: ObservableObject {
    static let shared = PasswordManagerService()

    @Published private(set) var isUnlocked: Bool = false
    @Published private(set) var credentials: [SavedCredential] = [] {
        didSet { recomputeAuditReport() }
    }
    @Published private(set) var auditReport: PasswordAuditReport = .empty
    @Published var pendingSavePrompt: PendingPasswordSave?
    @Published var lastError: String?

    private let keychainAccount = "passwords.vault.aes256.v1"

    private init() {}

    func lock() {
        isUnlocked = false
        // Immediately wipe decrypted passwords and pending unsaved prompt from memory
        credentials = []
        pendingSavePrompt = nil
        lastError = nil
    }

    func offerToSave(domain: String, username: String, password: String) {
        let normDomain = domain
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        guard !normDomain.isEmpty, normDomain.count <= 253,
              !password.isEmpty, password.count <= 512,
              username.count <= 256 else { return }
        if isUnlocked, credentials.contains(where: { $0.normalizedDomain == normDomain && $0.username == username && $0.password == password }) {
            return
        }
        pendingSavePrompt = PendingPasswordSave(domain: normDomain, username: username, password: password)
    }

    func dismissPendingSave() {
        pendingSavePrompt = nil
    }

    func confirmPendingSave() async -> Bool {
        guard let prompt = pendingSavePrompt else { return false }
        let wasUnlocked = isUnlocked
        if !wasUnlocked {
            let ok = await unlock(reason: L10n.t("Сохраните пароль для \(prompt.domain)", "Save password for \(prompt.domain)"))
            guard ok else { return false }
        }
        if let idx = credentials.firstIndex(where: { $0.normalizedDomain == prompt.domain && $0.username == prompt.username }) {
            credentials[idx].password = prompt.password
            credentials[idx].updatedAt = Date()
        } else {
            credentials.insert(SavedCredential(domain: prompt.domain, username: prompt.username, password: prompt.password), at: 0)
        }
        saveToKeychain()
        pendingSavePrompt = nil
        if !wasUnlocked {
            // Re-lock right after saving so plaintext doesn't remain in RAM
            isUnlocked = false
            credentials = []
        }
        Haptics.success()
        return true
    }

    func unlock(reason: String? = nil) async -> Bool {
        let context = LAContext()
        context.localizedCancelTitle = L10n.t("Отмена", "Cancel")
        context.localizedFallbackTitle = L10n.t("Код-пароль", "Passcode")
        var err: NSError?
        let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err)
            ? .deviceOwnerAuthentication
            : .deviceOwnerAuthenticationWithBiometrics

        guard context.canEvaluatePolicy(policy, error: &err) else {
            lastError = L10n.t("Настройте Face ID или код-пароль iPhone для защиты паролей.", "Set up Face ID or iPhone passcode to protect passwords.")
            return false
        }
        let prompt = reason ?? L10n.t("Откройте менеджер паролей Aura Web", "Unlock Aura Web Password Manager")
        do {
            let ok = try await context.evaluatePolicy(policy, localizedReason: prompt)
            if ok {
                credentials = loadFromKeychain()
                isUnlocked = true
                lastError = nil
                Haptics.success()
            }
            return ok
        } catch let la as LAError where la.code == .userCancel || la.code == .appCancel {
            return false
        } catch {
            lastError = error.localizedDescription
            Haptics.error()
            return false
        }
    }

    private func recomputeAuditReport() {
        guard !credentials.isEmpty else {
            auditReport = .empty
            return
        }
        var weak: Set<UUID> = []
        var counts: [String: [UUID]] = [:]
        for cred in credentials {
            if Self.isWeak(cred.password) {
                weak.insert(cred.id)
            }
            counts[cred.password, default: []].append(cred.id)
        }
        var reused: Set<UUID> = []
        for (_, ids) in counts where ids.count > 1 {
            reused.formUnion(ids)
        }
        auditReport = PasswordAuditReport(weakIDs: weak, reusedIDs: reused)
    }

    func addOrUpdate(_ credential: SavedCredential) {
        guard isUnlocked else { return }
        var item = credential
        item.domain = item.normalizedDomain
        item.updatedAt = Date()
        if let idx = credentials.firstIndex(where: { $0.id == item.id }) {
            credentials[idx] = item
        } else {
            credentials.insert(item, at: 0)
        }
        saveToKeychain()
        Haptics.success()
    }

    func delete(_ credential: SavedCredential) {
        guard isUnlocked else { return }
        credentials.removeAll { $0.id == credential.id }
        saveToKeychain()
        Haptics.light()
    }

    func matchingCredentials(for host: String?) -> [SavedCredential] {
        guard isUnlocked, let host = host?.lowercased(), !host.isEmpty else { return [] }
        let norm = host.replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        return credentials.filter { c in
            norm == c.normalizedDomain || norm.hasSuffix("." + c.normalizedDomain)
        }
    }

    static func generateStrongPassword(length: Int = 20, includeSymbols: Bool = true) -> String {
        let letters = "abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ"
        let digits = "23456789"
        let symbols = "!@#$%^&*-_=+?"
        let alphabet = Array(letters + digits + (includeSymbols ? symbols : ""))
        let clamped = max(12, min(32, length))
        var out: [Character] = []
        out.reserveCapacity(clamped)
        while out.count < clamped {
            let idx = randomIndex(upperBound: alphabet.count)
            out.append(alphabet[idx])
        }
        if clamped >= 4 {
            let dArr = Array(digits)
            out[0] = dArr[randomIndex(upperBound: dArr.count)]
            if includeSymbols {
                let sArr = Array(symbols)
                out[1] = sArr[randomIndex(upperBound: sArr.count)]
            }
        }
        return String(out)
    }

    private static func randomIndex(upperBound: Int) -> Int {
        guard upperBound > 1 else { return 0 }
        let limit = UInt8.max - (UInt8.max % UInt8(upperBound))
        var byte: UInt8 = 0
        repeat {
            _ = SecRandomCopyBytes(kSecRandomDefault, 1, &byte)
        } while byte >= limit
        return Int(byte) % upperBound
    }

    func exportCSV() -> String {
        guard isUnlocked else { return "" }
        func csvEscape(_ raw: String) -> String {
            let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        var lines = ["name,url,username,password,note"]
        for c in credentials {
            let url = c.normalizedDomain.hasPrefix("http") ? c.normalizedDomain : "https://\(c.normalizedDomain)"
            lines.append([
                csvEscape(c.normalizedDomain),
                csvEscape(url),
                csvEscape(c.username),
                csvEscape(c.password),
                csvEscape(c.notes)
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    @discardableResult
    func importCSV(_ raw: String) -> Int {
        guard isUnlocked else { return 0 }
        let rows = Self.parseCSVRows(raw)
        guard !rows.isEmpty else { return 0 }
        var added = 0
        for (idx, cols) in rows.enumerated() {
            guard cols.count >= 4 else { continue }
            let col0 = cols[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let col1 = cols[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let user = cols[2].trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = cols[3]
            if idx == 0 && col1.lowercased() == "url" && user.lowercased() == "username" {
                continue
            }
            let domainCandidate = col1.isEmpty ? col0 : col1
            guard !domainCandidate.isEmpty, !pass.isEmpty else { continue }
            let note = cols.count >= 5 ? cols[4] : ""
            var item = SavedCredential(domain: domainCandidate, username: user, password: pass, notes: note)
            item.domain = item.normalizedDomain
            guard !item.domain.isEmpty else { continue }
            if let existingIdx = credentials.firstIndex(where: { $0.normalizedDomain == item.domain && $0.username == item.username }) {
                if credentials[existingIdx].password != item.password {
                    credentials[existingIdx].password = item.password
                    credentials[existingIdx].notes = item.notes
                    credentials[existingIdx].updatedAt = Date()
                    added += 1
                }
            } else {
                credentials.insert(item, at: 0)
                added += 1
            }
        }
        if added > 0 {
            saveToKeychain()
            Haptics.success()
        }
        return added
    }

    private static func parseCSVRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    row.append(field)
                    field = ""
                } else if ch == "\n" || ch == "\r" {
                    if ch == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                    row.append(field)
                    field = ""
                    if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                        rows.append(row)
                    }
                    row = []
                } else {
                    field.append(ch)
                }
            }
            i += 1
        }
        row.append(field)
        if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            rows.append(row)
        }
        return rows
    }

    static func isWeak(_ password: String) -> Bool {
        if password.count < 10 { return true }
        var hasUpper = false, hasLower = false, hasDigit = false, hasSym = false
        for s in password.unicodeScalars {
            if CharacterSet.uppercaseLetters.contains(s) { hasUpper = true }
            else if CharacterSet.lowercaseLetters.contains(s) { hasLower = true }
            else if CharacterSet.decimalDigits.contains(s) { hasDigit = true }
            else { hasSym = true }
        }
        let score = (hasUpper ? 1 : 0) + (hasLower ? 1 : 0) + (hasDigit ? 1 : 0) + (hasSym ? 1 : 0)
        return score < 3
    }

    private func loadFromKeychain() -> [SavedCredential] {
        guard let sealed = KeychainVault.loadData(account: keychainAccount),
              let plain = SecureCryptoBox.open(sealed),
              let decoded = try? JSONDecoder().decode([SavedCredential].self, from: plain) else {
            return []
        }
        return decoded
    }

    private func saveToKeychain() {
        guard let plain = try? JSONEncoder().encode(credentials),
              let sealed = SecureCryptoBox.seal(plain) else { return }
        _ = KeychainVault.saveData(sealed, account: keychainAccount)
    }
}
