import Foundation
import Security

public enum PlaudError: Error, CustomStringConvertible {
    case stop(String)        // gate-style failure: report, don't retry blindly
    case timeout(String)
    case bluetooth(String)
    case keys(String)
    case decode(String)
    /// The pin is recording, so it won't list or send files until the recording stops. Not an error to the user.
    case recording(String)

    public var description: String {
        switch self {
        case .stop(let s): return s
        case .timeout(let s): return "timed out: \(s)"
        case .bluetooth(let s): return "Bluetooth: \(s)"
        case .keys(let s): return "keys: \(s)"
        case .decode(let s): return "decode: \(s)"
        case .recording(let s): return s
        }
    }
}

/// RSA-2048 private key from the Plaud `gen_key` reply (PEM, PKCS#8 or PKCS#1).
public struct RSAPrivateKey {
    let key: SecKey

    public init(pem: String) throws {
        let body = pem.split(separator: "\n").filter { !$0.hasPrefix("-----") }.joined()
        guard let der = Data(base64Encoded: body) else { throw PlaudError.keys("private key PEM is not base64") }
        let pkcs1 = pem.contains("BEGIN RSA PRIVATE KEY") ? der : try Self.unwrapPKCS8(der)
        let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        var err: Unmanaged<CFError>?
        guard let k = SecKeyCreateWithData(pkcs1 as CFData, attrs as CFDictionary, &err) else {
            throw PlaudError.keys("SecKeyCreateWithData failed: \(err?.takeRetainedValue().localizedDescription ?? "?")")
        }
        key = k
    }

    public var bits: Int { SecKeyGetBlockSize(key) * 8 }

    public func decryptPKCS1(_ data: Data) throws -> Data {
        var err: Unmanaged<CFError>?
        guard let out = SecKeyCreateDecryptedData(key, .rsaEncryptionPKCS1, data as CFData, &err) else {
            throw PlaudError.keys("RSA decrypt failed: \(err?.takeRetainedValue().localizedDescription ?? "?")")
        }
        return out as Data
    }

    /// PKCS#8 PrivateKeyInfo ::= SEQ { INTEGER version, SEQ algId, OCTET STRING privateKey }
    static func unwrapPKCS8(_ der: Data) throws -> Data {
        var r = DER(der)
        var outer = try r.enter(0x30)
        _ = try outer.read(0x02)
        _ = try outer.read(0x30)
        return try outer.read(0x04)
    }

    struct DER {
        let d: Data
        var i = 0
        init(_ d: Data) { self.d = d.sub(0) }

        mutating func header(_ tag: UInt8) throws -> Int {
            guard i < d.count, d[i] == tag else { throw PlaudError.keys("unexpected DER tag") }
            i += 1
            var len = Int(d[i]); i += 1
            if len & 0x80 != 0 {
                let n = len & 0x7F
                len = 0
                for _ in 0..<n { len = len << 8 | Int(d[i]); i += 1 }
            }
            guard i + len <= d.count else { throw PlaudError.keys("DER length out of range") }
            return len
        }

        mutating func read(_ tag: UInt8) throws -> Data {
            let len = try header(tag)
            defer { i += len }
            return d.sub(i, len)
        }

        mutating func enter(_ tag: UInt8) throws -> DER {
            DER(try read(tag))
        }
    }
}
