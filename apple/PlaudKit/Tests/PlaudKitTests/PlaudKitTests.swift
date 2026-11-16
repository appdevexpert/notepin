import CryptoKit
import Foundation
import XCTest
@testable import PlaudKit

final class PlaudKitTests: XCTestCase {
    /// RFC 8439 §2.4.2 test vector.
    func testChaCha20RFC8439() {
        let key = Data((0..<32).map { UInt8($0) })
        let nonce = Data(hexString: "000000000000004a00000000")!
        let pt = Data("Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.".utf8)
        let ct = ChaCha20.xor(pt, key: key, nonce: nonce, counter: 1)
        XCTAssertEqual(ct.prefix(16), Data(hexString: "6e2e359a2568f98041ba0728dd0d6981"))
        XCTAssertEqual(ct.suffix(18), Data(hexString: "5af90bbf74a35be6b40b8eedf2785e42874d"))
        XCTAssertEqual(ChaCha20.xor(ct, key: key, nonce: nonce, counter: 1), pt)
    }

    func testOggCRC() {
        // Ogg uses CRC-32 poly 0x04C11DB7, init 0, no reflection: CRC of "123456789" is 0x89A1897F.
        XCTAssertEqual(OggOpus.crc(Data("123456789".utf8)), 0x89A1_897F)
    }

    func testCRC32MatchesZlib() {
        XCTAssertEqual(CRC32.of(Data("123456789".utf8)), 0xCBF4_3926)
    }

    func testAdvertisementParserNotePin() {
        // Layout from gate 1 (NotePin), with the 0x005D company ID that CoreBluetooth includes.
        // Serial replaced with a made-up one so the real serial stays out of git.
        let mfr = Data(hexString: "5d00 04 56 02 02 02 08 88 00 00 00 12 34 56 78 44 14 00 04 cd e9 b3 a4 01 01")!
        let r = PlaudProtocol.advertisedSerial(mfr)
        XCTAssertEqual(r?.serial, "8800000012345678")
        XCTAssertEqual(r?.protocolVersion, 20)
    }

    func testGuardBlocksDangerousCommands() {
        for cmd: UInt16 in [5, 7, 8, 12, 13, 30, 31, 50, 102, 128, 151] {
            var f = Data([1]); f.appendLE(cmd)
            XCTAssertThrowsError(try PlaudProtocol.guardOutgoing(f, encrypted: true, allowPublicKey: false), "cmd \(cmd)")
        }
        for cmd: UInt16 in [1, 9, 26, 28, 29] {
            var f = Data([1]); f.appendLE(cmd)
            XCTAssertNoThrow(try PlaudProtocol.guardOutgoing(f, encrypted: true, allowPublicKey: false))
        }
        XCTAssertThrowsError(try PlaudProtocol.guardOutgoing(Data([2, 0, 0]), encrypted: true, allowPublicKey: false))
        XCTAssertThrowsError(try PlaudProtocol.guardOutgoing(Data([0x12, 0xFE, 1, 0]), encrypted: false, allowPublicKey: false))
        XCTAssertNoThrow(try PlaudProtocol.guardOutgoing(Data([0x10, 0xFE, 3, 0]), encrypted: false, allowPublicKey: false))
    }

    func testFramesMatchPythonWireFormat() {
        // Exact bytes seen on the wire in gates 3 and 4.
        XCTAssertEqual(PlaudProtocol.download(session: 1_794_840_695, from: 0, to: 88832).hex,
                       "01 1c 00 77 18 fb 6a 00 00 00 00 00 5b 01 00")
        XCTAssertEqual(PlaudProtocol.listSessions(requestID: 0x6AFB_1E49).hex, "01 1a 00 49 1e fb 6a 00 00 00 00 00")
        XCTAssertEqual(PlaudProtocol.preChunks(.signature, Data(count: 256)).map(\.count), [104, 104, 60])
    }

    func testSessionCipherRoundTrip() throws {
        let key = SymmetricKey(size: .bits256)
        let nonce = Data((0..<12).map { UInt8($0) }), aad = Data((12..<24).map { UInt8($0) })
        let seal = try ChaChaPoly.seal(Data("PLAUD.AI".utf8), using: key, nonce: ChaChaPoly.Nonce(data: nonce), authenticating: aad)
        let material = key.withUnsafeBytes { Data($0) } + nonce + aad + seal.ciphertext + seal.tag
        var c = try SessionCipher(material: material)
        let (seq, wire) = try c.encrypt(Data([1, 9, 0]))
        XCTAssertEqual(seq, 2)
        // Decrypting our own frame works once, then is rejected as a replay.
        guard case .frame(2, let f) = c.decrypt(wire) else { return XCTFail("decrypt") }
        XCTAssertEqual(f, Data([1, 9, 0]))
        guard case .replay = c.decrypt(wire) else { return XCTFail("replay not detected") }
    }

    /// Cross-check against the real recording and the Python decoder, when they exist locally
    /// (both are gitignored). Run from apple/PlaudKit.
    func testRealRecordingMatchesPython() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../..").standardized
        let keysURL = root.appendingPathComponent("secrets/notepin-keys.json")
        let rec = root.appendingPathComponent("recordings")
        guard let keys = try? KeyBundle.load(Data(contentsOf: keysURL)),
              let bin = try FileManager.default.contentsOfDirectory(at: rec, includingPropertiesForKeys: nil)
                .first(where: { $0.pathExtension == "bin" }) else {
            throw XCTSkip("no local keys/recording")
        }
        let r = try PlaudFile.decode(Data(contentsOf: bin), privateKey: keys.privateKey())
        XCTAssertEqual(r.header?.segmentSize, 80)
        let py = try Data(contentsOf: bin.deletingPathExtension().appendingPathExtension("ogg"))
        XCTAssertEqual(r.ogg, py, "Swift and Python Ogg output differ")
    }
}
