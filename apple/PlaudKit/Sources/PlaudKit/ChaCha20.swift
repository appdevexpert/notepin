import Foundation

/// Raw ChaCha20 stream cipher (RFC 8439), no authentication.
/// Needed for the PLAUD.AI recording container; CryptoKit only exposes ChaCha20-Poly1305.
public enum ChaCha20 {
    /// XOR `data` with the keystream starting at block `counter`. `nonce` is 12 bytes.
    public static func xor(_ data: Data, key: Data, nonce: Data, counter: UInt32) -> Data {
        precondition(key.count == 32 && nonce.count == 12)
        var state = [UInt32](repeating: 0, count: 16)
        state[0] = 0x6170_7865; state[1] = 0x3320_646e; state[2] = 0x7962_2d32; state[3] = 0x6b20_6574
        for i in 0..<8 { state[4 + i] = key.u32(4 * i) }
        state[12] = counter
        for i in 0..<3 { state[13 + i] = nonce.u32(4 * i) }

        var out = Data(count: data.count)
        var block = [UInt8](repeating: 0, count: 64)
        var offset = 0
        data.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                while offset < data.count {
                    keystream(state, into: &block)
                    let n = min(64, data.count - offset)
                    for i in 0..<n { dst[offset + i] = src[offset + i] ^ block[i] }
                    offset += n
                    state[12] &+= 1
                }
            }
        }
        return out
    }

    @inline(__always)
    private static func qr(_ x: inout [UInt32], _ a: Int, _ b: Int, _ c: Int, _ d: Int) {
        x[a] &+= x[b]; x[d] ^= x[a]; x[d] = (x[d] << 16) | (x[d] >> 16)
        x[c] &+= x[d]; x[b] ^= x[c]; x[b] = (x[b] << 12) | (x[b] >> 20)
        x[a] &+= x[b]; x[d] ^= x[a]; x[d] = (x[d] << 8) | (x[d] >> 24)
        x[c] &+= x[d]; x[b] ^= x[c]; x[b] = (x[b] << 7) | (x[b] >> 25)
    }

    private static func keystream(_ input: [UInt32], into out: inout [UInt8]) {
        var x = input
        for _ in 0..<10 {
            qr(&x, 0, 4, 8, 12); qr(&x, 1, 5, 9, 13); qr(&x, 2, 6, 10, 14); qr(&x, 3, 7, 11, 15)
            qr(&x, 0, 5, 10, 15); qr(&x, 1, 6, 11, 12); qr(&x, 2, 7, 8, 13); qr(&x, 3, 4, 9, 14)
        }
        for i in 0..<16 {
            let v = x[i] &+ input[i]
            out[4 * i] = UInt8(v & 0xFF); out[4 * i + 1] = UInt8((v >> 8) & 0xFF)
            out[4 * i + 2] = UInt8((v >> 16) & 0xFF); out[4 * i + 3] = UInt8(v >> 24)
        }
    }
}
