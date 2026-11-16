import Foundation

/// "Sync everything new": one connection, pull every recording not yet in the store, oldest first.
/// Never deletes anything on the pin. A failed file stops the run; files already saved are kept.
public final class SyncEngine: @unchecked Sendable {
    public enum Phase: Equatable, CustomStringConvertible {
        case idle, connecting, unlocking, listing
        case downloading(index: Int, count: Int, received: Int, total: Int)
        case done(pulled: Int, onPin: Int)
        case failed(String)

        public var description: String {
            switch self {
            case .idle: return "Idle"
            case .connecting: return "Looking for the pin…"
            case .unlocking: return "Unlocking…"
            case .listing: return "Reading recording list…"
            case let .downloading(i, n, rx, total):
                return "Downloading \(i)/\(n) · \(total > 0 ? rx * 100 / total : 0)%"
            case let .done(pulled, onPin):
                return pulled == 0 ? "Up to date (\(onPin) on pin)" : "Pulled \(pulled) new recording\(pulled == 1 ? "" : "s")"
            case .failed(let s): return "Failed: \(s)"
            }
        }
    }

    public let link: PinLink
    public let store: RecordingStore
    private var running = false
    private let lock = NSLock()

    public init(link: PinLink, store: RecordingStore) {
        self.link = link
        self.store = store
    }

    /// Returns the items saved in this run. `phase` is called from background queues.
    @discardableResult
    public func run(scanTimeout: Double = 20, disconnectAfter: Bool = true,
                    battery: @escaping (PinLink.Battery) -> Void = { _ in },
                    phase: @escaping (Phase) -> Void = { _ in }) async throws -> [RecordingStore.Item] {
        let acquired = lock.withLock { () -> Bool in
            if running { return false }
            running = true; return true
        }
        guard acquired else { throw PlaudError.stop("a sync is already running") }
        defer { lock.withLock { running = false } }

        var saved: [RecordingStore.Item] = []
        do {
            let key = try link.keys.privateKey()
            phase(.connecting)
            if link.isConnected { try await link.adoptConnection() } else { try await link.connect(scanTimeout: scanTimeout) }
            if !link.isUnlocked {
                phase(.unlocking)
                try await link.unlock()
                _ = try await link.handshake()
            }
            // Battery is informational: a missing reply never fails the sync.
            if let b = try? await link.battery() { battery(b) }
            phase(.listing)
            let all = try await link.listRecordings()
            let new = all.filter { !store.has($0.session) }.sorted { $0.session < $1.session }
            link.say("\(all.count) on pin, \(all.count - new.count) already synced, \(new.count) new")
            for (i, r) in new.enumerated() {
                phase(.downloading(index: i + 1, count: new.count, received: 0, total: Int(r.size)))
                let raw = try await link.download(r) { rx, total in
                    phase(.downloading(index: i + 1, count: new.count, received: rx, total: total))
                }
                let item = try store.save(r, raw: raw, key: key)
                if let err = item.entry.decodeError { link.say("decode failed (raw kept): \(err)  first 64 B \(raw.prefix(64).hex)") }
                saved.append(item)
            }
            if disconnectAfter { await link.disconnect() }
            phase(.done(pulled: saved.count, onPin: all.count))
            return saved
        } catch {
            link.say("STOP: \(error)")
            await link.disconnect()
            phase(.failed("\(error)"))
            throw error
        }
    }
}
