import Foundation
import Security

/// Values that change per release channel. Filled in for the signed release; source builds leave them alone.
enum AppConfig {
    static let website = URL(string: "https://www.notepin.dev")!
    static let buyURL = URL(string: "https://buy.polar.sh/polar_cl_ouHOF16Wv46QdPp3HbmBjzGyU1V9Cw4yL5FD110ZOIY")!
    static let licensePage = URL(string: "https://polar.sh/notepin/portal")!
    static let sourceURL = URL(string: "https://github.com/appdevexpert/notepin")!
    static let polarAPI = "https://api.polar.sh/v1/customer-portal/license-keys"
    static let polarOrganization = Bundle.main.object(forInfoDictionaryKey: "NPPolarOrganization") as? String ?? ""
    /// Only the signed release asks for a license. Builds from source are free and skip it.
    static var licenseRequired: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "NPLicenseRequired") as? String) == "YES" && !polarOrganization.isEmpty
    }
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0" }
}

/// One license, one Mac. Activation talks to Polar's public license endpoints (no secret in the app).
/// A lost connection never locks the app: only Polar saying the key is gone does (refund, moved Mac).
@MainActor
final class License: ObservableObject {
    static let shared = License()

    enum State: Equatable {
        case notNeeded          // built from source
        case none               // no key yet
        case active(masked: String)
        case removed            // Polar no longer accepts it (refund, or moved to another Mac)
    }

    enum Problem: Equatable {
        case tooShort, notFound, otherMac, offline, other(String)
        var message: String {
            switch self {
            case .tooShort: return "That key looks too short. Try pasting it from the email again."
            case .notFound: return "That key wasn’t recognised. Check it matches the email, including the dashes."
            case .otherMac: return "This key is already used on another Mac."
            case .offline: return "Can’t reach the license server. Check your internet connection."
            case .other(let s): return s
            }
        }
    }

    @Published private(set) var state: State
    @Published private(set) var checking = false
    @Published var problem: Problem?
    @Published private(set) var email: String?

    private struct Stored: Codable { var key: String; var activation: String; var email: String?; var checked: Date }
    private let service = "NotePin.License"

    private init() {
        if !AppConfig.licenseRequired { state = .notNeeded; return }
        if let s = Self.read(service) {
            state = UserDefaults.standard.bool(forKey: "license.removed") ? .removed : .active(masked: Self.mask(s.key))
            email = s.email
        } else { state = .none }
    }

    var unlocked: Bool { if case .active = state { return true }; return state == .notNeeded }
    var key: String? { Self.read(service)?.key }

    static func mask(_ k: String) -> String {
        let parts = k.split(separator: "-")
        guard parts.count > 2 else { return String(k.prefix(8)) + "…" }
        return parts.enumerated().map { i, p in i == 0 || i == parts.count - 1 ? String(p) : String(repeating: "•", count: p.count) }.joined(separator: "-")
    }

    // MARK: activate / check / remove

    func activate(_ raw: String) async -> Bool {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        problem = nil
        guard key.count >= 20 else { problem = .tooShort; return false }
        checking = true; defer { checking = false }
        let label = Host.current().localizedName ?? "Mac"
        do {
            let (code, j) = try await post("activate", ["key": key, "organization_id": AppConfig.polarOrganization, "label": label,
                                                         "meta": ["app": "NotePin", "version": AppConfig.version]])
            switch code {
            case 200:
                guard let id = j["id"] as? String else { problem = .other("The license server sent an odd reply."); return false }
                let mail = ((j["license_key"] as? [String: Any])?["customer"] as? [String: Any])?["email"] as? String
                Self.write(service, Stored(key: key, activation: id, email: mail, checked: Date()))
                UserDefaults.standard.set(false, forKey: "license.removed")
                email = mail
                state = .active(masked: Self.mask(key))
                Analytics.track("license_activated")
                return true
            case 403: problem = .otherMac
            case 404, 422: problem = .notFound
            default: problem = .other("The license server said \(code). Try again in a minute.")
            }
        } catch { problem = .offline }
        Analytics.track("license_failed", ["reason": "\(problem.map { "\($0)" } ?? "")"])
        return false
    }

    /// Quietly re-checks at most once a week. Never locks on network errors.
    func revalidate() {
        guard AppConfig.licenseRequired, let s = Self.read(service), Date().timeIntervalSince(s.checked) > 7 * 86400 else { return }
        Task {
            guard let (code, _) = try? await post("validate", ["key": s.key, "organization_id": AppConfig.polarOrganization,
                                                                 "activation_id": s.activation]) else { return }
            if code == 200 {
                var n = s; n.checked = Date(); Self.write(service, n)
            } else if code == 404 {
                UserDefaults.standard.set(true, forKey: "license.removed")
                state = .removed
                Analytics.track("license_removed_remotely")
            }
        }
    }

    /// Settings › License › Remove from This Mac. Needs the internet; without it nothing changes.
    func deactivate() async -> Bool {
        guard let s = Self.read(service) else { state = .none; return true }
        checking = true; defer { checking = false }
        do {
            let (code, _) = try await post("deactivate", ["key": s.key, "organization_id": AppConfig.polarOrganization, "activation_id": s.activation])
            guard code == 204 || code == 404 else { problem = .other("The license server said \(code)."); return false }
        } catch { problem = .offline; return false }
        Self.delete(service)
        state = .none
        Analytics.track("license_deactivated")
        return true
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> (Int, [String: Any]) {
        var r = URLRequest(url: URL(string: "\(AppConfig.polarAPI)/\(path)")!, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (d, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return (code, (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:])
    }

    // MARK: Keychain

    private static func read(_ service: String) -> Stored? {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "license", kSecReturnData: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: d)
    }

    private static func write(_ service: String, _ s: Stored) {
        delete(service)
        guard let d = try? JSONEncoder().encode(s) else { return }
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "license",
                                  kSecValueData: d, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlock]
        SecItemAdd(q as CFDictionary, nil)
    }

    private static func delete(_ service: String) {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "license"]
        SecItemDelete(q as CFDictionary)
    }
}
