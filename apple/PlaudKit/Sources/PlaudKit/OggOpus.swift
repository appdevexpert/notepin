import Foundation

/// Minimal Ogg Opus writer for the bare 20 ms Opus frames the NotePin stores.
/// Byte-for-byte identical to scripts/plaudfile.py `wrap_ogg` (so the two can be cross-checked).
public enum OggOpus {
    static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var r = UInt32(i) << 24
        for _ in 0..<8 { r = (r & 0x8000_0000) != 0 ? (r << 1) ^ 0x04C1_1DB7 : r << 1 }
        return r
    }

    public static func crc(_ d: Data) -> UInt32 {
        var c: UInt32 = 0
        for b in d { c = (c << 8) ^ crcTable[Int(((c >> 24) ^ UInt32(b)) & 0xFF)] }
        return c
    }

    static func page(serial: UInt32, seq: UInt32, granule: UInt64, packets: [Data], headerType: UInt8) -> Data {
        var lacing = Data()
        for p in packets {
            lacing.append(contentsOf: [UInt8](repeating: 0xFF, count: p.count / 255))
            lacing.append(UInt8(p.count % 255))
        }
        var pg = Data("OggS".utf8)
        pg.append(0); pg.append(headerType)
        for i in 0..<8 { pg.append(UInt8((granule >> (8 * UInt64(i))) & 0xFF)) }
        pg.appendLE(serial); pg.appendLE(seq); pg.appendLE(UInt32(0))
        pg.append(UInt8(lacing.count)); pg.append(lacing)
        for p in packets { pg.append(p) }
        let c = crc(pg)
        pg.replaceSubrange(22..<26, with: [UInt8(c & 0xFF), UInt8((c >> 8) & 0xFF), UInt8((c >> 16) & 0xFF), UInt8(c >> 24)])
        return pg
    }

    /// Wrap mono 20 ms Opus frames (input rate 16 kHz) into an Ogg Opus file.
    public static func wrap(frames: [Data], inputRate: UInt32 = 16000) -> Data {
        let serial: UInt32 = 0x504C_4144
        var head = Data("OpusHead".utf8)
        head.append(1); head.append(1); head.appendLE(UInt16(312)); head.appendLE(inputRate); head.appendLE(UInt16(0)); head.append(0)
        var tags = Data("OpusTags".utf8)
        tags.appendLE(UInt32(9)); tags.append(Data("plaud-ble".utf8)); tags.appendLE(UInt32(0))

        var out = page(serial: serial, seq: 0, granule: 0, packets: [head], headerType: 0x02)
        out.append(page(serial: serial, seq: 1, granule: 0, packets: [tags], headerType: 0x00))
        var seq: UInt32 = 2
        var granule: UInt64 = 0
        var i = 0
        while i < frames.count {
            let chunk = Array(frames[i..<min(i + 50, frames.count)])
            granule += 960 * UInt64(chunk.count)
            let last = i + 50 >= frames.count
            out.append(page(serial: serial, seq: seq, granule: granule, packets: chunk, headerType: last ? 0x04 : 0x00))
            seq += 1
            i += 50
        }
        return out
    }
}
