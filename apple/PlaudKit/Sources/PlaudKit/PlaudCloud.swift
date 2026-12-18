import CommonCrypto
import CryptoKit
import Foundation

/// The few Plaud cloud calls needed once, at setup, to get the material that unlocks the user's own pin:
/// the device signature (sn-sign) and the account's RSA key pair (gen_key). Read-only on the account.
/// Ported from scripts/gate2_keys.py; request shape follows plaude-archiver's PlaudAPI.swift (MIT).
public struct PlaudCloud: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case expired
        case noPin
        case refused(String)
        case network(String)

        public var errorDescription: String? {
            switch self {
            case .expired: return "Your Plaud sign-in has expired. Sign in again."
            case .noPin: return "No NotePin is added to this Plaud account."
            case .refused(let s): return "Plaud didn’t send a key (\(s))."
            case .network(let s): return s
            }
        }
    }

    public let token: String
    private var host: String

    public init(token: String) {
        var t = token.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        if t.lowercased().hasPrefix("bearer ") { t = String(t.dropFirst(7)) }
        self.token = t
        host = Self.host(for: t)
    }

    // MARK: token

    static func claims(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2, let d = base64url(String(parts[1])) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }

    static func host(for token: String) -> String {
        let map = ["aws:ap-southeast-1": "apse1", "aws:us-east-1": "use1", "aws:eu-central-1": "euc1", "aws:us-west-2": "usw2"]
        if let r = claims(token)?["region"] as? String, let s = map[r] { return "https://api-\(s).plaud.ai" }
        return "https://api.plaud.ai"
    }

    public var isExpired: Bool {
        guard let exp = Self.claims(token)?["exp"] as? Double else { return false }
        return Date(timeIntervalSince1970: exp) < Date()
    }

    /// The pin's bind token: the account's user id (JWT `sub`), cut or right-padded with "0" to 32 chars.
    public var bindToken: String? {
        guard let sub = Self.claims(token)?["sub"] as? String, !sub.isEmpty else { return nil }
        let s = String(sub.prefix(32))
        return s + String(repeating: "0", count: 32 - s.count)
    }

    // MARK: calls

    private mutating func call(_ method: String, _ path: String, _ body: [String: Any]?) async throws -> [String: Any] {
        for _ in 0..<2 {
            var req = URLRequest(url: URL(string: host + path)!, timeoutInterval: 30)
            req.httpMethod = method
            req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            req.setValue("web", forHTTPHeaderField: "app-platform")
            req.setValue("web", forHTTPHeaderField: "edit-from")
            req.setValue("1", forHTTPHeaderField: "X-Encrypt-Response")
            if let body {
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
            }
            let data: Data, resp: URLResponse
            do { (data, resp) = try await URLSession.shared.data(for: req) } catch {
                throw Failure.network("Can’t reach Plaud. Check your internet connection.")
            }
            guard let http = resp as? HTTPURLResponse else { throw Failure.network("No reply from Plaud.") }
            if http.statusCode == 401 { throw Failure.expired }
            var text = String(decoding: data, as: UTF8.self)
            if http.value(forHTTPHeaderField: "x-encrypt-response") == "1" {
                text = String(decoding: try Self.fernet(text), as: UTF8.self)
            }
            guard let j = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
                throw Failure.refused("unreadable reply")
            }
            let status = (j["status"] as? Int) ?? (j["code"] as? Int)
            if status == -302, let api = ((j["data"] as? [String: Any])?["domains"] as? [String: Any])?["api"] as? String {
                host = api.hasPrefix("http") ? api : "https://" + api
                continue
            }
            if status == 401 || status == -401 { throw Failure.expired }
            return j
        }
        throw Failure.refused("region redirect loop")
    }

    /// Serials of the devices on this account.
    public mutating func deviceSerials() async throws -> [String] {
        let j = try await call("GET", "/device-app/device/list", nil)
        let data = j["data"]
        let devs = (j["data_devices"] as? [Any]) ?? ((data as? [String: Any])?["data_devices"] as? [Any]) ?? (data as? [Any]) ?? []
        var out: [String] = []
        for d in devs {
            guard let o = d as? [String: Any], let sn = (o["sn"] as? String) ?? (o["serial_number"] as? String) else { continue }
            out.append(sn.uppercased())
        }
        return out
    }

    public mutating func signature(serial: String) async throws -> String {
        let j = try await call("POST", "/device-app/device/sn-sign", ["sns": [serial]])
        guard (j["status"] as? Int) == 0,
              let sig = ((j["data"] as? [String: Any])?["signature"] as? [String: Any])?[serial] as? String,
              Data(base64Encoded: sig)?.count == 256
        else { throw Failure.refused("sn-sign: \(j["msg"] as? String ?? "status \(j["status"] ?? "?")")") }
        return sig
    }

    /// The account's key pair. Plaud returns the same pair on repeat calls; it is the one the pin was bound with.
    public mutating func keyPair() async throws -> (priv: String, pub: String) {
        let j = try await call("POST", "/device-app/e2ee/gen_key", [:])
        guard (j["status"] as? Int) == 0, let d = j["data"] as? [String: Any],
              let a = (d["private_key_base64"] as? String).flatMap({ Data(base64Encoded: $0) }),
              let b = (d["public_key_base64"] as? String).flatMap({ Data(base64Encoded: $0) })
        else { throw Failure.refused("gen_key: \(j["msg"] as? String ?? "status \(j["status"] ?? "?")")") }
        return (String(decoding: a, as: UTF8.self), String(decoding: b, as: UTF8.self))
    }

    /// Everything needed to unlock the NotePin on this account. `preferredSerial` picks one when several exist.
    public mutating func keyBundle(preferredSerial: String? = nil) async throws -> KeyBundle {
        if isExpired { throw Failure.expired }
        guard let bind = bindToken else { throw Failure.expired }
        let serials = try await deviceSerials()
        let pins = serials.filter { $0.hasPrefix("880") && $0.count == 16 }
        let serial: String
        if let p = preferredSerial?.uppercased(), serials.contains(p) { serial = p }
        else if let p = pins.first { serial = p }
        else { throw Failure.noPin }
        let sig = try await signature(serial: serial)
        let pair = try await keyPair()
        let b = KeyBundle(format: "notepin-keys/1", serial: serial, snSignatureB64: sig, bindToken: bind,
                          privateKeyPem: pair.priv, publicKeyPem: pair.pub)
        try b.validate()
        return b
    }

    // MARK: crypto helpers

    static func base64url(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }

    /// Plaud encrypts replies with Fernet using a key built into its own app.
    static let fernetKey = base64url("8rRmMCskL3NaUiGr-UsmEEeI8NKH-ZfeGbpRGqSLpuI=")!

    static func fernet(_ token: String) throws -> Data {
        guard let raw = base64url(token.trimmingCharacters(in: .whitespacesAndNewlines)), raw.count >= 73, raw.first == 0x80 else {
            throw Failure.refused("bad encrypted reply")
        }
        let r = [UInt8](raw)
        let body = Data(r[0..<(r.count - 32)]), mac = Data(r[(r.count - 32)...])
        guard HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: body, using: SymmetricKey(data: fernetKey.prefix(16))) else {
            throw Failure.refused("reply failed its check")
        }
        let iv = Data(r[9..<25]), ct = Data(r[25..<(r.count - 32)])
        let key = Data(fernetKey.suffix(16))
        var out = Data(count: ct.count + kCCBlockSizeAES128)
        let cap = out.count
        var moved = 0
        let st = out.withUnsafeMutableBytes { o in ct.withUnsafeBytes { c in key.withUnsafeBytes { k in iv.withUnsafeBytes { v in
            CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                    k.baseAddress, key.count, v.baseAddress, c.baseAddress, ct.count, o.baseAddress, cap, &moved)
        } } } }
        guard st == kCCSuccess else { throw Failure.refused("couldn’t decrypt reply") }
        return out.prefix(moved)
    }
}

extension KeyBundle {
    /// The key file setup accepts (Settings › Pin › Save a Copy).
    public func fileData() throws -> Data {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try e.encode(self)
    }
}
