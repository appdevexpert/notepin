import Foundation
import PlaudKit
#if os(iOS)
import BackgroundTasks
import UIKit
#endif

/// App-wide state shared by the menu bar app and the iOS app: keys, folder, link, sync status.
@MainActor
final class SyncController: ObservableObject {
    static let shared = SyncController()
    nonisolated static let rearmTaskID = "com.appeneure.notepinsync.rearm"
    /// Minimum gap between automatic syncs. Stops a reconnect loop: the pin re-advertises right after we disconnect.
    static let cooldown: TimeInterval = 20 * 60
    static let macInterval: TimeInterval = 15 * 60
    /// How long a sync stays connected waiting for a recording on the pin to stop.
    static let recordingWait: TimeInterval = 4 * 60 * 60

    enum Trigger { case manual, timer, pinConnected, appOpened }

    /// What the menu bar panel shows.
    enum State: Equatable {
        case idle
        case connecting
        case copying(index: Int, count: Int, fraction: Double)
        case recording
        case notFound
        /// Copying ended early (pin moved away, or the user stopped it). What was copied is kept.
        case stopped(copied: Int, count: Int, byUser: Bool)
        case bluetoothOff
        case bluetoothDenied
        /// The pin didn't accept the key (reset pin, or moved to another Plaud account).
        case keyRejected
        case failed(String)
    }

    @Published private(set) var keys: KeyBundle?
    @Published private(set) var status = "Idle"
    @Published private(set) var progress: Double?
    @Published private(set) var busy = false
    @Published private(set) var items: [RecordingStore.Item] = []
    @Published private(set) var lastSync: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var state: State = .idle
    @Published private(set) var lastPulled = 0
    private var stopRequested = false
    private var copyPos: (Int, Int) = (0, 0)
    @Published private(set) var lines: [String] = []
    @Published private(set) var folder: URL
    @Published private(set) var battery: PinLink.Battery?
    @Published private(set) var batteryAt: Date?
    @Published var autoSync: Bool {
        didSet { defaults.set(autoSync, forKey: K.autoSync); autoSyncChanged() }
    }

    private let defaults = UserDefaults.standard
    private enum K {
        static let autoSync = "autoSync", folder = "folder", peripheral = "peripheral", lastSync = "lastSync"
        static let battery = "battery", batteryAt = "batteryAt"
    }
    private var store: RecordingStore?
    private var link: PinLink?
    private var engine: SyncEngine?
    private var timer: Timer?
    private let logHandle: FileHandle?
    let logURL: URL

    private init() {
        defaults.register(defaults: [K.autoSync: true])
        autoSync = defaults.bool(forKey: K.autoSync)
        folder = defaults.string(forKey: K.folder).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Self.defaultFolder
        lastSync = defaults.object(forKey: K.lastSync) as? Date
        battery = defaults.data(forKey: K.battery).flatMap { try? JSONDecoder().decode(PinLink.Battery.self, from: $0) }
        batteryAt = defaults.object(forKey: K.batteryAt) as? Date
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/NotePin")
        try? FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        logURL = logs.appendingPathComponent("notepin.log")
        if !FileManager.default.fileExists(atPath: logURL.path) { FileManager.default.createFile(atPath: logURL.path, contents: nil) }
        logHandle = try? FileHandle(forWritingTo: logURL)
        _ = try? logHandle?.seekToEnd()
        #if os(iOS)
        adoptDroppedKeys(initial: true)
        #endif
        keys = KeyStore.load()
        openStore()
        makeLink()
        autoSyncChanged()
        #if os(macOS)
        if autoSync, keys != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { SyncController.shared.syncNow(.timer) } }
        }
        #endif
    }

    static var defaultFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        #if os(macOS)
        return docs.appendingPathComponent("NotePin Recordings", isDirectory: true)
        #else
        return docs.appendingPathComponent("Recordings", isDirectory: true)
        #endif
    }

    // MARK: setup

    private func openStore() {
        do {
            store = try RecordingStore(folder: folder)
            items = store!.items
        } catch {
            store = nil
            lastError = "Can't open \(folder.path): \(error.localizedDescription)"
        }
        rebuildEngine()
    }

    private func makeLink() {
        link = nil
        guard let keys else { rebuildEngine(); return }
        #if os(iOS)
        let restore: String? = "NotePinSync.central"
        #else
        let restore: String? = nil
        #endif
        let l = PinLink(keys: keys, restoreIdentifier: restore) { line in
            DispatchQueue.main.async { MainActor.assumeIsolated { SyncController.shared.append(line) } }
        }
        l.onUnsolicitedConnect = {
            DispatchQueue.main.async { MainActor.assumeIsolated { SyncController.shared.syncNow(.pinConnected) } }
        }
        link = l
        rebuildEngine()
    }

    private func rebuildEngine() {
        engine = (link != nil && store != nil) ? SyncEngine(link: link!, store: store!) : nil
    }

    // MARK: sync

    func syncNow(_ trigger: Trigger = .manual) {
        guard let engine, !busy else { return }
        if trigger == .timer || trigger == .appOpened, let last = lastSync, Date().timeIntervalSince(last) < 60 { return }
        busy = true; lastError = nil; progress = nil
        state = .connecting; stopRequested = false; copyPos = (0, 0)
        let quiet = trigger != .manual
        if !quiet { Notifier.requestPermission() }   // asks once, on the first manual sync
        append("── sync (\(trigger)) ──")
        #if os(iOS)
        // Ends itself if iOS runs out of background time (a recording wait can last hours); iOS kills
        // apps that overrun. Bluetooth notifications still wake the app for the record-stop event.
        let bg = BackgroundTask("NotePin sync")
        #endif
        // On the Mac the 15-minute timer just checks back; holding the pin would hide it from the iPhone.
        #if os(macOS)
        let wait = trigger == .timer ? 0 : Self.recordingWait
        #else
        let wait = Self.recordingWait
        #endif
        let throttle = PhaseThrottle()
        Task {
            do {
                let saved = try await engine.run(scanTimeout: quiet ? 10 : 20, waitWhileRecording: wait, battery: { b in
                    DispatchQueue.main.async { MainActor.assumeIsolated { SyncController.shared.setBattery(b) } }
                }, phase: { phase in
                    guard throttle.pass(phase) else { return }
                    DispatchQueue.main.async { MainActor.assumeIsolated { SyncController.shared.apply(phase) } }
                })
                let now = Date()
                lastSync = now
                defaults.set(now, forKey: K.lastSync)
                if let id = link?.peripheralID { defaults.set(id.uuidString, forKey: K.peripheral) }
                items = store?.items ?? []
                lastPulled = saved.count
                state = stopRequested ? .stopped(copied: saved.count, count: copyPos.1, byUser: true) : .idle
                status = saved.isEmpty ? "Up to date · \(Self.time(now))"
                    : "Pulled \(saved.count) recording\(saved.count == 1 ? "" : "s") · \(Self.time(now))"
                if !saved.isEmpty {
                    #if os(macOS)
                    let willTranscribe = TranscriptionController.shared.activeModel != nil && TranscriptionController.shared.autoTranscribe
                    #else
                    let willTranscribe = false
                    #endif
                    if quiet && !willTranscribe {
                        if UserDefaults.standard.object(forKey: "notify.new") as? Bool ?? true {
                            Notifier.post("New NotePin recordings",
                                          "\(saved.count) recording\(saved.count == 1 ? "" : "s") synced from your pin.")
                        }
                    }
                    TranscriptionController.shared.newRecordings(saved)
                }
                if let bad = saved.first(where: { $0.entry.decodeError != nil }) {
                    lastError = "Saved raw, but decoding \(bad.session) failed: \(bad.entry.decodeError!)"
                }
            } catch PlaudError.recording(let why) {
                // Not a failure: the pin can't list while recording.
                status = why.contains("still") || wait == 0 ? "NotePin is recording · checked \(Self.time(Date()))" : why
                state = .recording
            } catch {
                items = store?.items ?? []
                state = Self.classify(error, manual: !quiet, stopped: stopRequested, copy: copyPos)
                if quiet, case PlaudError.timeout(let what) = error, what.hasPrefix("NotePin not found") {
                    status = "Pin not nearby · checked \(Self.time(Date()))"
                } else {
                    status = "Sync failed · \(Self.time(Date()))"
                    lastError = "\(error)"
                }
            }
            busy = false
            progress = nil
            stopRequested = false
            #if os(iOS)
            scheduleRearm()
            bg.end()
            #endif
        }
    }

    /// Stop now. Files already copied are kept; the rest copy next time.
    func stop() {
        guard busy else { return }
        stopRequested = true
        append("stop requested by user")
        Task { await link?.disconnect() }
    }

    func dismissProblem() { if !busy { state = .idle } }

    static func classify(_ error: Error, manual: Bool, stopped: Bool, copy: (Int, Int)) -> State {
        if stopped { return .stopped(copied: max(0, copy.0 - 1), count: copy.1, byUser: true) }
        let s = "\(error)"
        if case PlaudError.bluetooth(let b) = error {
            return b.contains("off") ? .bluetoothOff : (b.contains("authori") || b.contains("denied") || b.contains("permission")) ? .bluetoothDenied : .failed(b)
        }
        if s.contains("handshake rejected") || s.contains("different public key") || s.contains("bound to another account") { return .keyRejected }
        if copy.1 > 0 { return .stopped(copied: max(0, copy.0 - 1), count: copy.1, byUser: false) }
        if case PlaudError.timeout(let what) = error, what.hasPrefix("NotePin not found") { return manual ? .notFound : .idle }
        return manual ? .failed(s) : .idle
    }

    private func setBattery(_ b: PinLink.Battery) {
        battery = b
        batteryAt = Date()
        defaults.set(try? JSONEncoder().encode(b), forKey: K.battery)
        defaults.set(batteryAt, forKey: K.batteryAt)
    }

    private func apply(_ phase: SyncEngine.Phase) {
        guard busy else { return }
        switch phase {
        case let .downloading(i, n, rx, total):
            status = "Downloading \(i) of \(n)"
            progress = total > 0 ? Double(rx) / Double(total) : nil
            copyPos = (i, n)
            state = .copying(index: i, count: n, fraction: (Double(i - 1) + (progress ?? 0)) / Double(max(1, n)))
        case .recording:
            status = phase.description
            state = .recording
        case .done, .failed:
            break
        default:
            status = phase.description
            progress = nil
            if case .copying = state {} else { state = .connecting }
        }
    }

    // MARK: keys + folder

    /// Returns a message for the user.
    @discardableResult
    func importKeys(from url: URL) -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let b = try KeyBundle.load(Data(contentsOf: url))
            try KeyStore.save(b)
            keys = b
            makeLink()
            autoSyncChanged()
            lastError = nil
            status = "Keys imported for pin \(b.maskedSerial)"
            append("keys imported for pin \(b.maskedSerial)")
            return "Keys for pin \(b.maskedSerial) are stored. Delete the copy of \(url.lastPathComponent) you imported from."
        } catch {
            return "Could not import keys: \(error)"
        }
    }

    /// Keys fetched from the Plaud account during setup.
    func adopt(_ b: KeyBundle) throws {
        try KeyStore.save(b)
        keys = b
        makeLink()
        autoSyncChanged()
        lastError = nil
        state = .idle
        append("keys for pin \(b.maskedSerial) stored")
    }

    func forgetKeys() {
        KeyStore.clear()
        keys = nil
        makeLink()
        autoSyncChanged()
        status = "Keys removed"
    }

    func setFolder(_ url: URL) {
        defaults.set(url.path, forKey: K.folder)
        folder = url
        openStore()
    }

    /// Minutes between automatic checks (Settings › General).
    static var interval: TimeInterval {
        let m = UserDefaults.standard.integer(forKey: "sync.minutes")
        return TimeInterval((m > 0 ? m : 15) * 60)
    }
    func intervalChanged() { autoSyncChanged() }

    func reloadItems() { items = store?.items ?? [] }

    func trash(_ item: RecordingStore.Item) {
        do { try store?.trash(item.session); append("moved \(item.session) to the Trash (pin copy untouched)") }
        catch { append("trash \(item.session) failed: \(error)") }
        reloadItems()
    }

    #if os(iOS)
    /// Key hand-off from the Mac: scripts/push_keys_to_iphone.sh copies notepin-keys.json into this app's
    /// private Documents folder (devicectl, same Wi-Fi link Xcode uses). We move it into the Keychain and
    /// delete the file, valid or not, so the private key never stays on disk.
    @discardableResult
    func adoptDroppedKeys(initial: Bool = false) -> Bool {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("notepin-keys.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let b = try KeyBundle.load(Data(contentsOf: url))
            try KeyStore.save(b)
            append("keys for pin \(b.maskedSerial) received from Mac, stored in Keychain, file deleted")
            if !initial {
                keys = b
                makeLink()
                autoSyncChanged()
            }
            status = "Keys received from Mac for pin \(b.maskedSerial)"
            return true
        } catch {
            append("keys file from Mac rejected: \(error)")
            lastError = "Keys file from Mac rejected: \(error)"
            return false
        }
    }
    #endif

    // MARK: automatic sync

    private func autoSyncChanged() {
        #if os(macOS)
        timer?.invalidate(); timer = nil
        guard autoSync, keys != nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { _ in
            MainActor.assumeIsolated { SyncController.shared.syncNow(.timer) }
        }
        #else
        if autoSync, keys != nil { armIfCooledDown() } else { BGTaskScheduler.shared.cancelAllTaskRequests() }
        #endif
    }

    #if os(iOS)
    nonisolated static func registerBackgroundTasks() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: rearmTaskID, using: nil) { task in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    SyncController.shared.append("background refresh: re-arming pending connect")
                    SyncController.shared.armIfCooledDown()
                }
                task.setTaskCompleted(success: true)
            }
        }
    }

    func enteredBackground() { armIfCooledDown() }

    /// Ask iOS to connect to the pin whenever it is in range (works while suspended or terminated).
    func armIfCooledDown() {
        guard autoSync, let link, let s = defaults.string(forKey: K.peripheral), let id = UUID(uuidString: s) else { return }
        if let last = lastSync, Date().timeIntervalSince(last) < Self.cooldown { scheduleRearm(); return }
        Task {
            do {
                try await link.waitPoweredOn()
                link.armPendingConnect(to: id)
                append("armed: will connect when the pin is in range")
            } catch {
                append("could not arm background connect: \(error)")
            }
        }
    }

    func scheduleRearm() {
        guard autoSync else { return }
        let r = BGAppRefreshTaskRequest(identifier: Self.rearmTaskID)
        r.earliestBeginDate = Date().addingTimeInterval(Self.cooldown)
        try? BGTaskScheduler.shared.submit(r)
    }
    #endif

    // MARK: log

    func append(_ line: String) {
        lines.append(line)
        if lines.count > 600 { lines.removeFirst(lines.count - 600) }
        let stamp = Self.stamp.string(from: Date())
        logHandle?.write(Data("\(stamp) \(line)\n".utf8))
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"; return f
    }()

    static func time(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    static func duration(_ item: RecordingStore.Item) -> String {
        guard let s = item.entry.seconds else { return item.entry.decodeError != nil ? "raw only" : "" }
        let t = Int(s.rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
}

/// Drops repeated progress updates (only whole-percent changes get through).
final class PhaseThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private var last = ""
    func pass(_ p: SyncEngine.Phase) -> Bool {
        let key: String
        if case let .downloading(i, _, rx, total) = p { key = "\(i)-\(total > 0 ? rx * 100 / total : 0)" } else { key = "\(p)" }
        return lock.withLock { if key == last { return false }; last = key; return true }
    }
}

#if os(iOS)
/// A UIKit background task that is always ended exactly once, including when iOS expires it.
@MainActor
final class BackgroundTask {
    private var id: UIBackgroundTaskIdentifier = .invalid
    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) {
            MainActor.assumeIsolated { self.end() }
        }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif
