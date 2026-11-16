import Foundation

/// Decode a recording exactly as downloaded from the pin into an Ogg Opus file.
/// Mirrors scripts/plaudfile.py; see docs/findings.md (gate 4) for the format.
public enum PlaudFile {
    public struct Header: CustomStringConvertible {
        public let version, headerSize, fileType, channel, encryptType: Int
        public let durationSeconds, counter, segmentSize: UInt32
        public var description: String {
            "v\(version) header \(headerSize) type \(fileType) ch \(channel) enc \(encryptType) segment \(segmentSize)"
        }
    }

    public struct Result {
        public let ogg: Data
        public let frames: Int
        /// The bare Opus packets (empty when the source was already Ogg).
        public var frameData: [Data] = []
        public let header: Header?
        public var seconds: Double { Double(frames) * 0.02 }
    }

    public static let frameSize = 80

    public static func header(_ d: Data) -> Header {
        Header(version: Int(d.u16(8)), headerSize: Int(d.u16(10)), fileType: Int(d.u16(48)), channel: Int(d.u16(50)),
               encryptType: Int(d.u16(52)), durationSeconds: d.u32(54), counter: d.u32(128), segmentSize: d.u32(144))
    }

    public static func decode(_ raw: Data, privateKey: RSAPrivateKey) throws -> Result {
        let d = raw.sub(0)
        if d.count >= 512, d.prefix(8) == Data("PLAUD.AI".utf8) {
            let h = header(d)
            guard h.version == 1 else { throw PlaudError.decode("container version \(h.version) (only v1/RSA supported)") }
            let fileKey = try privateKey.decryptPKCS1(d.sub(256, 256)).suffix(32)
            let nonce = d.sub(132, 12)
            let body = d.sub(h.headerSize)
            let seg = Int(h.segmentSize)
            if seg == 0 {
                let plain = ChaCha20.xor(body, key: Data(fileKey), nonce: nonce, counter: h.counter)
                guard plain.prefix(4) == Data("OggS".utf8) else {
                    throw PlaudError.decode("stream body is not Ogg: \(plain.short(32))")
                }
                return Result(ogg: plain, frames: 0, header: h)
            }
            var frames: [Data] = []
            frames.reserveCapacity(body.count / seg + 1)
            var i = 0
            while i < body.count {
                let n = min(seg, body.count - i)
                frames.append(ChaCha20.xor(body.sub(i, n), key: Data(fileKey), nonce: nonce, counter: h.counter))
                i += seg
            }
            try checkTOC(frames)
            return Result(ogg: OggOpus.wrap(frames: frames), frames: frames.count, frameData: frames, header: h)
        }
        if d.prefix(4) == Data("OggS".utf8) { return Result(ogg: d, frames: 0, header: nil) }
        let frames = stride(from: 0, to: d.count - frameSize + 1, by: frameSize).map { d.sub($0, frameSize) }
        try checkTOC(frames)
        return Result(ogg: OggOpus.wrap(frames: frames), frames: frames.count, frameData: frames, header: nil)
    }

    /// Raw ChaCha20 has no tag, so a wrong key yields noise. All NotePin frames seen so far
    /// start with TOC 0xB8 (CELT FB 20 ms mono); reject the file if most frames don't.
    static func checkTOC(_ frames: [Data]) throws {
        guard !frames.isEmpty else { throw PlaudError.decode("no audio frames") }
        let good = frames.filter { $0.first.map { $0 & 0xF8 == 0xB8 } ?? false }.count
        if Double(good) / Double(frames.count) < 0.9 {
            throw PlaudError.decode("only \(good)/\(frames.count) frames have a CELT TOC byte; wrong key or new format")
        }
    }
}
