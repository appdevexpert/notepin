import Foundation
import Security

/// The user's Anthropic API key in the Keychain: this device only, never synced or backed up.
public enum APIKeyStore {
    static let service = "com.appeneure.notepin.anthropic"

    public static func save(_ key: String) throws {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData] = Data(key.utf8)
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let st = SecItemAdd(add as CFDictionary, nil)
        guard st == errSecSuccess else { throw EngineError.notConfigured("Keychain save failed (\(st))") }
    }

    public static func load() -> String? {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key",
                                  kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public static func remove() {
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"]
        SecItemDelete(q as CFDictionary)
    }

    /// "sk-ant-…abcd" for display.
    public static func masked(_ key: String) -> String {
        key.count > 14 ? "\(key.prefix(7))…\(key.suffix(4))" : "••••"
    }
}
