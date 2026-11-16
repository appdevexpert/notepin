import Foundation

/// NotePin / Plaud protocol 20 framing. See docs/protocol-notes.md and docs/findings.md.
public enum PlaudProtocol {
    public static let service = "1910"
    public static let notifyChar = "2BB0"
    public static let writeChar = "2BB1"
    public static let companyID: UInt16 = 0x005D

    public enum Pre: UInt16 { case signature = 0xFE10, accepted = 0xFE11, publicKey = 0xFE12, ecdh = 0xFE30 }

    public enum Cmd: UInt16 {
        case handshake = 1, handshakeSerial = 2, state = 3, timeSync = 4, battery = 9
        case sessions = 26, download = 28, tail = 29, syncStopAck = 30
    }

    /// The only commands this code will ever put on the wire. Delete / format / firmware /
    /// settings writes are not representable: `guardOutgoing` throws for anything else.
    static let allowed: Set<UInt16> = [1, 3, 4, 9, 26, 28, 29]

    public static func guardOutgoing(_ pkt: Data, encrypted: Bool, allowPublicKey: Bool) throws {
        if !encrypted {
            let op = pkt.u16(0)
            if op == Pre.signature.rawValue || (op == Pre.publicKey.rawValue && allowPublicKey) { return }
            throw PlaudError.stop(String(format: "guard: refusing pre-handshake opcode 0x%04X", op))
        }
        guard pkt.count >= 3, pkt.byte(0) == 1 else { throw PlaudError.stop("guard: refusing outgoing frame type \(pkt.first ?? 0)") }
        let cmd = pkt.u16(1)
        guard allowed.contains(cmd) else { throw PlaudError.stop("guard: refusing cmd \(cmd)") }
    }

    // MARK: builders

    static func command(_ c: Cmd, _ payload: Data = Data()) -> Data {
        var d = Data([1]); d.appendLE(c.rawValue); d.append(payload); return d
    }

    static func preChunks(_ op: Pre, _ blob: Data) -> [Data] {
        let n = (blob.count + 99) / 100
        return (0..<n).map { i in
            var d = Data(); d.appendLE(op.rawValue); d.append(UInt8(n)); d.append(UInt8(i))
            d.append(blob.sub(i * 100, min(100, blob.count - i * 100)))
            return d
        }
    }

    static func handshake(token: String, mode: UInt8) -> Data {
        var p = Data([2, 0, mode]); p.append(Data(token.utf8)); return command(.handshake, p)
    }

    static func listSessions(requestID: UInt32) -> Data {
        var p = Data(); p.appendLE(requestID); p.appendLE(UInt32(0)); p.append(0); return command(.sessions, p)
    }

    static func download(session: UInt32, from: UInt32, to: UInt32) -> Data {
        var p = Data(); p.appendLE(session); p.appendLE(from); p.appendLE(to); return command(.download, p)
    }

    static func cmdID(_ pkt: Data) -> UInt16? { pkt.count >= 3 && pkt.byte(0) == 1 ? pkt.u16(1) : nil }

    // MARK: advertisement

    /// Serial from 0x005D manufacturer data (CoreBluetooth includes the 2-byte company ID).
    /// Anchors on the 0x08 length byte + 8 bytes starting with nibble 8 (NotePin has no model block).
    public static func advertisedSerial(_ mfr: Data) -> (serial: String, protocolVersion: Int)? {
        let d = mfr.sub(0)
        guard d.count > 2, d.u16(0) == companyID else { return nil }
        let p = d.sub(2)
        guard p.count >= 12 else { return nil }
        for i in 0..<(p.count - 11) where p[i] == 0x08 && p[i + 1] >> 4 == 0x8 {
            let serial = p.sub(i + 1, 8).map { String(format: "%02X", $0) }.joined()
            return (serial, Int(p.u16(i + 10)))
        }
        return nil
    }
}

public struct HandshakeInfo: CustomStringConvertible {
    public let protocolVersion: Int
    public let tzHours: Int, tzMinutes: Int
    public let channels: Int
    public let oggAudio: Bool
    public let raw: Data
    public var description: String {
        "protocol \(protocolVersion) tz \(tzHours):\(String(format: "%02d", tzMinutes)) ch \(channels) ogg \(oggAudio)"
    }

    init(_ r: Data) {
        raw = r
        protocolVersion = r.count >= 6 ? Int(r.u16(4)) : 0
        tzHours = r.count > 6 ? Int(Int8(bitPattern: r.byte(6))) : 0
        tzMinutes = r.count > 7 ? Int(r.byte(7)) : 0
        channels = r.count > 8 ? Int(r.byte(8)) : 1
        oggAudio = r.count > 11 && r.byte(11) == 1
    }

    static let statusText: [UInt8: String] = [0: "OK", 1: "token mismatch", 2: "recording in progress",
                                              3: "rejected on device", 4: "SSN check failed", 255: "not in pairing mode"]
}

public struct PinRecording: Hashable, Codable, CustomStringConvertible {
    /// Unix time the recording started (confirmed on the NotePin).
    public let session: UInt32
    public let size: UInt32
    public var started: Date { Date(timeIntervalSince1970: TimeInterval(session)) }
    /// ~4000 bytes per second of audio (80 B per 20 ms frame) plus the 512 B header.
    public var approxSeconds: Double { Double(max(Int(size) - 512, 0)) / 4000 }
    public var description: String { "\(session) \(started) \(size) B" }
}
