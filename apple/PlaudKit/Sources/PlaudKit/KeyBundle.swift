import Foundation
import Security

/// Unlock + decrypt material for one NotePin, exported by scripts/export_keys.py.
public struct KeyBundle: Codable, Equatable {
    public let format: String
    public let serial: String
    public let snSignatureB64: String
    public let bindToken: String
    public let privateKeyPem: String
    public let publicKeyPem: String

    enum CodingKeys: String, CodingKey {
        case format, serial
        case snSignatureB64 = "sn_signature_b64"
        case bindToken = "bind_token"
        case privateKeyPem = "private_key_pem"
        case publicKeyPem = "public_key_pem"
    }

    public static func load(_ data: Data) throws -> KeyBundle {
        let b = try JSONDecoder().decode(KeyBundle.self, from: data)
        try b.validate()
        return b
    }

    public func validate() throws {
        guard format == "notepin-keys/1" else { throw PlaudError.keys("unknown bundle format \(format)") }
        guard serial.count == 16, serial.allSatisfy(\.isHexDigit) else { throw PlaudError.keys("serial must be 16 hex chars") }
        guard Data(base64Encoded: snSignatureB64)?.count == 256 else { throw PlaudError.keys("signature must be 256 bytes") }
        guard bindToken.count == 32, bindToken.allSatisfy(\.isASCII) else { throw PlaudError.keys("bind token must be 32 ASCII chars") }
        let k = try RSAPrivateKey(pem: privateKeyPem)
        guard k.bits == 2048 else { throw PlaudError.keys("expected RSA-2048, got \(k.bits)") }
    }

    public var signature: Data { Data(base64Encoded: snSignatureB64) ?? Data() }
    public func privateKey() throws -> RSAPrivateKey { try RSAPrivateKey(pem: privateKeyPem) }
    public var maskedSerial: String { "\(serial.prefix(3))…\(serial.suffix(4))" }
}

/// Where the bundle lives on this device. iOS: Keychain (this device only, after first unlock,
/// so background sync works while locked). macOS: a 0600 file in Application Support.
public enum KeyStore {
    static let service = "PlaudKit.NotePinKeys"

    public static func save(_ b: KeyBundle) throws {
        let data = try JSONEncoder().encode(b)
        #if os(iOS)
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "bundle"]
        SecItemDelete(q as CFDictionary)
        var add = q
        add[kSecValueData] = data
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let st = SecItemAdd(add as CFDictionary, nil)
        guard st == errSecSuccess else { throw PlaudError.keys("Keychain save failed (\(st))") }
        #else
        let url = try fileURL()
        FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #endif
    }

    public static func load() -> KeyBundle? {
        #if os(iOS)
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                  kSecAttrAccount: "bundle", kSecReturnData: true]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return try? JSONDecoder().decode(KeyBundle.self, from: d)
        #else
        guard let url = try? fileURL(), let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(KeyBundle.self, from: d)
        #endif
    }

    public static func clear() {
        #if os(iOS)
        let q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "bundle"]
        SecItemDelete(q as CFDictionary)
        #else
        if let url = try? fileURL() { try? FileManager.default.removeItem(at: url) }
        #endif
    }

    #if !os(iOS)
    static func fileURL() throws -> URL {
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("NotePinSync", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return dir.appendingPathComponent("notepin-keys.json")
    }
    #endif
}
