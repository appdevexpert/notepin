import CryptoKit
import Foundation

/// Post-unlock link cipher: ChaCha20-Poly1305 with a fixed key, nonce and AAD from the
/// 80-byte RSA-wrapped material. Plaintext = [seq u32 LE][frame]. Host seq starts at 2,
/// device seq must strictly increase.
struct SessionCipher {
    let key: SymmetricKey
    let nonce: ChaChaPoly.Nonce
    let aad: Data
    let keyFingerprint: String
    private(set) var txSeq: UInt32 = 1
    private(set) var rxSeq: Int64 = -1

    init(material m: Data) throws {
        let d = m.sub(0)
        guard d.count >= 80 else { throw PlaudError.stop("session material is \(d.count) B, expected 80: \(d.hex)") }
        key = SymmetricKey(data: d.sub(0, 32))
        nonce = try ChaChaPoly.Nonce(data: d.sub(32, 12))
        aad = d.sub(44, 12)
        keyFingerprint = fingerprint(d.sub(0, 32))
        let seal = try? open(d.sub(56, 24))
        guard seal == Data("PLAUD.AI".utf8) else { throw PlaudError.stop("PLAUD.AI seal did not open with the decrypted material") }
    }

    private func open(_ ct: Data) throws -> Data {
        guard ct.count >= 16 else { throw PlaudError.stop("encrypted packet too short") }
        let box = try ChaChaPoly.SealedBox(nonce: nonce, ciphertext: ct.dropLast(16), tag: ct.suffix(16))
        return try ChaChaPoly.open(box, using: key, authenticating: aad)
    }

    mutating func encrypt(_ frame: Data) throws -> (seq: UInt32, wire: Data) {
        txSeq += 1
        var p = Data(); p.appendLE(txSeq); p.append(frame)
        let box = try ChaChaPoly.seal(p, using: key, nonce: nonce, authenticating: aad)
        return (txSeq, box.ciphertext + box.tag)
    }

    enum Rx { case frame(seq: UInt32, Data), replay(UInt32), bad }

    mutating func decrypt(_ wire: Data) -> Rx {
        guard let p = try? open(wire.sub(0)), p.count >= 4 else { return .bad }
        let seq = p.u32(0)
        guard Int64(seq) > rxSeq else { return .replay(seq) }
        rxSeq = Int64(seq)
        return .frame(seq: seq, p.sub(4))
    }
}
