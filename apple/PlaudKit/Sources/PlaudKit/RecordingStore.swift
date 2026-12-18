import AudioToolbox
import Foundation

/// A folder of synced recordings plus index.json, the same layout scripts/sync_all.py uses:
///   plaud_<session>.bin  exact bytes from the pin (encrypted container)
///   plaud_<session>.ogg  Ogg Opus (for ffmpeg / Whisper)
///   plaud_<session>.caf  Opus in CAF (plays in AVFoundation / QuickTime / afplay)
public final class RecordingStore: @unchecked Sendable {
    public struct Entry: Codable, Hashable {
        public var size: Int
        public var crc32: String
        public var started: String
        public var syncedAt: String
        public var ogg: String?
        public var caf: String?
        public var seconds: Double?
        public var decodeError: String?
        /// Moved to the Trash by the user. Kept in the index so the next sync doesn't copy it back.
        public var deleted: Bool?

        enum CodingKeys: String, CodingKey {
            case size, crc32, started, ogg, caf, seconds
            case syncedAt = "synced_at"
            case decodeError = "decode_error"
            case deleted
        }
    }

    public struct Item: Identifiable, Hashable {
        public let session: UInt32
        public let entry: Entry
        public let folder: URL
        public var id: UInt32 { session }
        public init(session: UInt32, entry: Entry, folder: URL) { self.session = session; self.entry = entry; self.folder = folder }
        public var started: Date { Date(timeIntervalSince1970: TimeInterval(session)) }
        public var oggURL: URL? { entry.ogg.map { folder.appendingPathComponent($0) } }
        public var cafURL: URL? { entry.caf.map { folder.appendingPathComponent($0) } }
        public var playableURL: URL? { cafURL ?? oggURL }
    }

    public let folder: URL
    private let lock = NSLock()
    private var index: [String: Entry] = [:]
    private var indexURL: URL { folder.appendingPathComponent("index.json") }

    public init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: indexURL) {
            index = (try? JSONDecoder().decode([String: Entry].self, from: d)) ?? [:]
        }
    }

    public func has(_ session: UInt32) -> Bool { lock.lock(); defer { lock.unlock() }; return index[String(session)] != nil }

    public var items: [Item] {
        lock.lock(); defer { lock.unlock() }
        return index.compactMap { k, v in v.deleted == true ? nil : UInt32(k).map { Item(session: $0, entry: v, folder: folder) } }
            .sorted { $0.session > $1.session }
    }

    /// Move a recording's files on this Mac to the Trash. Nothing is sent to the pin.
    public func trash(_ session: UInt32) throws {
        let fm = FileManager.default
        let prefix = "plaud_\(session)."
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(prefix) {
            try? fm.trashItem(at: folder.appendingPathComponent(name), resultingItemURL: nil)
        }
        lock.lock(); index[String(session)]?.deleted = true; let snapshot = index; lock.unlock()
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(snapshot).write(to: indexURL, options: .atomic)
    }

    /// Save one downloaded recording: raw bytes always, then decoded copies if decoding works.
    @discardableResult
    public func save(_ r: PinRecording, raw: Data, key: RSAPrivateKey) throws -> Item {
        let base = "plaud_\(r.session)"
        try raw.write(to: folder.appendingPathComponent(base + ".bin"), options: .atomic)
        // Same local-time formats as scripts/sync_all.py (fmt_sid / isoformat) so both tools share a folder.
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let g = DateFormatter(); g.locale = f.locale; g.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var e = Entry(size: raw.count, crc32: String(format: "%08x", CRC32.of(raw)),
                      started: f.string(from: r.started), syncedAt: g.string(from: Date()))
        do {
            let res = try PlaudFile.decode(raw, privateKey: key)
            try res.ogg.write(to: folder.appendingPathComponent(base + ".ogg"), options: .atomic)
            e.ogg = base + ".ogg"
            e.seconds = res.frames > 0 ? res.seconds : nil
            if !res.frameData.isEmpty, (try? OpusCAF.write(frames: res.frameData, to: folder.appendingPathComponent(base + ".caf"))) != nil {
                e.caf = base + ".caf"
            }
        } catch {
            e.decodeError = "\(error)"
        }
        lock.lock(); index[String(r.session)] = e; let snapshot = index; lock.unlock()
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(snapshot).write(to: indexURL, options: .atomic)
        return Item(session: r.session, entry: e, folder: folder)
    }
}

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }
    static func of(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in d { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }
}

/// Write mono 20 ms Opus packets into a CAF file that Apple's players decode natively.
public enum OpusCAF {
    public static func write(frames: [Data], to url: URL) throws {
        var asbd = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
                                               mBytesPerPacket: 0, mFramesPerPacket: 960, mBytesPerFrame: 0,
                                               mChannelsPerFrame: 1, mBitsPerChannel: 0, mReserved: 0)
        var file: AudioFileID?
        var st = AudioFileCreateWithURL(url as CFURL, kAudioFileCAFType, &asbd, .eraseFile, &file)
        guard st == noErr, let f = file else { throw PlaudError.decode("CAF create failed (\(st))") }
        defer { AudioFileClose(f) }
        var blob = Data()
        var descs: [AudioStreamPacketDescription] = []
        for fr in frames {
            descs.append(AudioStreamPacketDescription(mStartOffset: Int64(blob.count), mVariableFramesInPacket: 0,
                                                      mDataByteSize: UInt32(fr.count)))
            blob.append(fr)
        }
        var n = UInt32(frames.count)
        st = blob.withUnsafeBytes { buf in
            AudioFileWritePackets(f, false, UInt32(blob.count), &descs, 0, &n, buf.baseAddress!)
        }
        guard st == noErr else { throw PlaudError.decode("CAF write failed (\(st))") }
    }
}
