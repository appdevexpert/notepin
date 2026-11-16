import Foundation

extension Data {
    func u16(_ at: Int) -> UInt16 {
        UInt16(self[startIndex + at]) | UInt16(self[startIndex + at + 1]) << 8
    }

    func u32(_ at: Int) -> UInt32 {
        var v: UInt32 = 0
        for i in 0..<4 { v |= UInt32(self[startIndex + at + i]) << (8 * i) }
        return v
    }

    func byte(_ at: Int) -> UInt8 { self[startIndex + at] }

    /// Zero-based slice that is safe to index from 0 again.
    func sub(_ from: Int, _ count: Int? = nil) -> Data {
        let a = startIndex + from
        let b = count.map { a + $0 } ?? endIndex
        return Data(self[a..<b])
    }

    mutating func appendLE(_ v: UInt16) { append(UInt8(v & 0xFF)); append(UInt8(v >> 8)) }
    mutating func appendLE(_ v: UInt32) { for i in 0..<4 { append(UInt8((v >> (8 * UInt32(i))) & 0xFF)) } }

    var hex: String { map { String(format: "%02x", $0) }.joined(separator: " ") }

    func short(_ n: Int = 48) -> String {
        count <= n ? hex : sub(0, n).hex + " … (+\(count - n)B)"
    }

    init?(hexString: String) {
        let s = hexString.filter { !$0.isWhitespace }
        guard s.count % 2 == 0 else { return nil }
        var d = Data(capacity: s.count / 2)
        var i = s.startIndex
        while i < s.endIndex {
            let j = s.index(i, offsetBy: 2)
            guard let b = UInt8(s[i..<j], radix: 16) else { return nil }
            d.append(b)
            i = j
        }
        self = d
    }
}

import CryptoKit

/// Short SHA-256 fingerprint, safe to log.
func fingerprint(_ d: Data) -> String {
    SHA256.hash(data: d).prefix(6).map { String(format: "%02x", $0) }.joined()
}
