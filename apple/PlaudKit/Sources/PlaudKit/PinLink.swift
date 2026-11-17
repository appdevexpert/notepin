import CoreBluetooth
import Foundation

/// One-shot continuation wrapper: whichever of (event, timeout, disconnect) comes first wins.
final class Once<T>: @unchecked Sendable {
    private var c: CheckedContinuation<T, Error>?
    private let lock = NSLock()
    init(_ c: CheckedContinuation<T, Error>) { self.c = c }
    func resume(_ r: Result<T, Error>) {
        lock.lock(); let cc = c; c = nil; lock.unlock()
        cc?.resume(with: r)
    }
}

/// Ordered inbox of frames from the pin (decrypted once the link is encrypted).
final class PacketInbox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Data] = []
    private var waiter: Once<Data>?
    private var failure: Error?

    func push(_ d: Data) {
        lock.lock()
        if let w = waiter { waiter = nil; lock.unlock(); w.resume(.success(d)); return }
        items.append(d); lock.unlock()
    }

    func fail(_ e: Error) {
        lock.lock(); failure = e; let w = waiter; waiter = nil; lock.unlock()
        w?.resume(.failure(e))
    }

    func reset() { lock.lock(); items.removeAll(); failure = nil; lock.unlock() }

    func next(timeout: Double, what: String) async throws -> Data {
        try await withCheckedThrowingContinuation { c in
            let o = Once(c)
            lock.lock()
            if !items.isEmpty { let d = items.removeFirst(); lock.unlock(); o.resume(.success(d)); return }
            if let f = failure { lock.unlock(); o.resume(.failure(f)); return }
            waiter = o
            lock.unlock()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                self.lock.lock(); if self.waiter === o { self.waiter = nil }; self.lock.unlock()
                o.resume(.failure(PlaudError.timeout(what)))
            }
        }
    }
}

/// CoreBluetooth link to one NotePin: scan → connect → RSA unlock → encrypted handshake → list/download.
///
/// Safety: every outgoing frame passes `PlaudProtocol.guardOutgoing` (signature, handshake, state,
/// time, battery, list, download, sync-stop only). Nothing here can delete, format or flash.
public final class PinLink: NSObject, @unchecked Sendable {
    public typealias Log = @Sendable (String) -> Void

    public let keys: KeyBundle
    public var log: Log
    public var verbose = false
    /// iOS: called when a pending (background) connection completes without an operation waiting on it.
    public var onUnsolicitedConnect: (() -> Void)?
    public private(set) var handshakeInfo: HandshakeInfo?
    public private(set) var peripheralID: UUID?

    private let q = DispatchQueue(label: "PlaudKit.PinLink")
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var batteryChar: CBCharacteristic?
    private var gattBatteryWaiter: Once<Int?>?
    private var cipher: SessionCipher?
    private let inbox = PacketInbox()
    private let t0 = Date()

    private var poweredOnWaiter: Once<Void>?
    private var scanWaiter: Once<CBPeripheral>?
    private var connectWaiter: Once<Void>?
    private var readyWaiter: Once<Void>?
    private var writeWaiter: Once<Void>?
    private var disconnectWaiter: Once<Void>?
    /// From the pin's own record start/stop notifications (cmd 20–23) and the state query.
    private var recordingSession: UInt32?
    private var stopCount = 0
    private var stopWaiter: Once<Void>?

    public init(keys: KeyBundle, restoreIdentifier: String? = nil, log: @escaping Log = { print($0) }) {
        self.keys = keys
        self.log = log
        super.init()
        var opts: [String: Any] = [CBCentralManagerOptionShowPowerAlertKey: true]
        #if os(iOS)
        if let r = restoreIdentifier { opts[CBCentralManagerOptionRestoreIdentifierKey] = r }
        #endif
        central = CBCentralManager(delegate: self, queue: q, options: opts)
    }

    public var isConnected: Bool { q.sync { peripheral?.state == .connected } }
    public var isUnlocked: Bool { q.sync { cipher != nil } }

    func say(_ s: String) { log(String(format: "%8.3f  ", Date().timeIntervalSince(t0)) + s) }

    private func wait<T>(_ what: String, timeout: Double?, _ install: @escaping (Once<T>) -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            let o = Once(c)
            q.async { install(o) }
            if let t = timeout {
                q.asyncAfter(deadline: .now() + t) { o.resume(.failure(PlaudError.timeout(what))) }
            }
        }
    }

    // MARK: connect

    public func waitPoweredOn() async throws {
        do {
            try await waitPoweredOnRaw()
        } catch PlaudError.timeout {
            switch CBCentralManager.authorization {
            case .notDetermined:
                throw PlaudError.bluetooth("waiting for Bluetooth permission: click Allow on the system prompt, then Sync Now")
            case .denied, .restricted:
                throw PlaudError.bluetooth("Bluetooth permission denied: enable this app in System Settings › Privacy & Security › Bluetooth")
            default:
                throw PlaudError.bluetooth("Bluetooth did not power on (state \(q.sync { central.state.rawValue }))")
            }
        }
    }

    private func waitPoweredOnRaw() async throws {
        try await wait("Bluetooth power on", timeout: 10) { (o: Once<Void>) in
            switch self.central.state {
            case .poweredOn: o.resume(.success(()))
            case .unauthorized: o.resume(.failure(PlaudError.bluetooth("not authorized: allow Bluetooth for this app in Settings")))
            case .unsupported: o.resume(.failure(PlaudError.bluetooth("unsupported on this device")))
            case .poweredOff: o.resume(.failure(PlaudError.bluetooth("Bluetooth is off")))
            default: self.poweredOnWaiter = o
            }
        }
    }

    /// Scan for the pin by the serial in its 0x005D advertisement, connect, and enable notify.
    public func connect(scanTimeout: Double = 20) async throws {
        try await waitPoweredOn()
        if isConnected, isReady { return }
        say("scanning for NotePin \(keys.maskedSerial) …")
        let p = try await wait("NotePin not found. Keep it nearby and force-quit the Plaud app (the pin hides while that app is connected).", timeout: scanTimeout) { (o: Once<CBPeripheral>) in
            self.scanWaiter = o
            self.central.scanForPeripherals(withServices: nil, options: nil)
        }
        q.sync { central.stopScan() }
        say("found \(p.identifier.uuidString) \(p.name ?? "?")")
        try await wait("connect", timeout: 15) { (o: Once<Void>) in
            self.connectWaiter = o
            self.peripheral = p
            self.peripheralID = p.identifier
            p.delegate = self
            self.central.connect(p)
        }
        try await setUp()
    }

    private var isReady: Bool { q.sync { writeChar != nil } }

    /// Discover 1910 / 2BB0 / 2BB1 and enable notifications.
    func setUp() async throws {
        try await wait("GATT setup", timeout: 15) { (o: Once<Void>) in
            guard let p = self.peripheral else { o.resume(.failure(PlaudError.bluetooth("no peripheral"))); return }
            self.readyWaiter = o
            p.delegate = self
            p.discoverServices([CBUUID(string: "180F"), CBUUID(string: PlaudProtocol.service)])
        }
        say("connected, notify on 2BB0, max write \(q.sync { peripheral?.maximumWriteValueLength(for: .withResponse) ?? 0 }) B")
    }

    /// Ask iOS to connect whenever the pin becomes reachable (no timeout; survives backgrounding).
    public func armPendingConnect(to id: UUID) {
        q.async {
            guard let p = self.central.retrievePeripherals(withIdentifiers: [id]).first else { return }
            self.peripheral = p
            self.peripheralID = id
            p.delegate = self
            if p.state != .connected { self.central.connect(p) }
        }
    }

    /// Finish setup after an unsolicited (pending) connection.
    public func adoptConnection() async throws {
        try await waitPoweredOn()
        if !isReady { try await setUp() }
    }

    public func disconnect() async {
        _ = try? await wait("disconnect", timeout: 3) { (o: Once<Void>) in
            guard let p = self.peripheral, p.state != .disconnected else { o.resume(.success(())); return }
            self.disconnectWaiter = o
            self.central.cancelPeripheralConnection(p)
        }
        q.sync { cipher = nil; writeChar = nil }
        inbox.reset()
        say("disconnected")
    }

    // MARK: send / receive

    func send(_ frame: Data, _ label: String) async throws {
        let encrypted = q.sync { cipher != nil }
        try PlaudProtocol.guardOutgoing(frame, encrypted: encrypted, allowPublicKey: false)
        try await wait("write \(label)", timeout: 10) { (o: Once<Void>) in
            guard let p = self.peripheral, let w = self.writeChar else {
                o.resume(.failure(PlaudError.bluetooth("not connected"))); return
            }
            var wire = frame
            if self.cipher != nil {
                do {
                    let (seq, ct) = try self.cipher!.encrypt(frame)
                    wire = ct
                    // Never log the bind token: show the handshake header only.
                    let shown = PlaudProtocol.cmdID(frame) == PlaudProtocol.Cmd.handshake.rawValue
                        ? frame.prefix(6).hex + " <token \(frame.count - 6)B>" : frame.short()
                    self.say("-> PLAIN seq \(seq) \(frame.count)B  \(shown)  \(label)")
                } catch { o.resume(.failure(error)); return }
            } else {
                self.say("-> RAW \(frame.count)B  \(frame.short())  \(label)")
            }
            self.writeWaiter = o
            p.writeValue(wire, for: w, type: .withResponse)
        }
    }

    func recv(_ timeout: Double, _ what: String) async throws -> Data {
        let d = try await inbox.next(timeout: timeout, what: what)
        if !isUnlocked, d.count >= 2, d.u16(0) == PlaudProtocol.Pre.ecdh.rawValue {
            throw PlaudError.stop("pin started an ECDH session (0xFE30): protocol 30, not supported")
        }
        return d
    }

    func recvCmd(_ want: Set<UInt16>, _ timeout: Double, _ what: String) async throws -> Data {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { throw PlaudError.timeout(what) }
            let p = try await recv(left, what)
            if let c = PlaudProtocol.cmdID(p), want.contains(c) { return p }
        }
    }

    // MARK: unlock + handshake

    /// Protocol-20 RSA unlock. Stops (does not answer) if the pin asks for our public key (0xFE11).
    public func unlock() async throws {
        let sig = keys.signature
        let priv = try keys.privateKey()
        say("unlock: SN signature \(sig.count)B fp \(fingerprint(sig))")
        for (i, c) in PlaudProtocol.preChunks(.signature, sig).enumerated() {
            try await send(c, "[sig \(i + 1)/3]")
        }
        var chunks: [Int: Data] = [:]
        var total: Int?
        while total == nil || chunks.count < total! {
            let p = try await recv(10, "session secret (0xFE12) from pin")
            guard p.count >= 4 else { continue }
            switch p.u16(0) {
            case PlaudProtocol.Pre.accepted.rawValue:
                throw PlaudError.stop("pin asked for our public key (0xFE11): it may be bound to another account. Not answering.")
            case PlaudProtocol.Pre.publicKey.rawValue:
                total = Int(p.byte(2)); chunks[Int(p.byte(3))] = p.sub(4)
            default:
                say("   (ignored pre-unlock packet \(p.short(8)))")
            }
        }
        let blob = (0..<total!).compactMap { chunks[$0] }.reduce(Data(), +)
        let material: Data
        do { material = try priv.decryptPKCS1(blob) } catch {
            throw PlaudError.stop("RSA decrypt of the session secret failed: the pin holds a different public key. Raw \(blob.short())")
        }
        let c = try SessionCipher(material: material)
        q.sync { cipher = c }
        say("unlocked: seal PLAUD.AI ok, session key fp \(c.keyFingerprint)")
    }

    public func handshake() async throws -> HandshakeInfo {
        try await send(PlaudProtocol.handshake(token: keys.bindToken, mode: 0), "[handshake]")
        var retried = false
        while true {
            let r = try await recvCmd([1, 2], 10, "handshake reply")
            if r.u16(1) == 2 {
                guard !retried else { throw PlaudError.stop("pin sent the serial challenge twice") }
                retried = true
                try await send(PlaudProtocol.handshake(token: keys.bindToken, mode: 1), "[handshake mode 1]")
                continue
            }
            let status = r.count > 3 ? r.byte(3) : 0xFF
            guard status == 0 else {
                throw PlaudError.stop("handshake rejected: status \(status) (\(HandshakeInfo.statusText[status] ?? "unknown")). Raw \(r.hex). Not retrying.")
            }
            let h = HandshakeInfo(r)
            handshakeInfo = h
            say("handshake OK: \(h)")
            return h
        }
    }

    /// connect + unlock + handshake
    public func open(scanTimeout: Double = 20) async throws {
        try await connect(scanTimeout: scanTimeout)
        if !isUnlocked {
            inbox.reset()
            try await unlock()
            _ = try await handshake()
        }
    }

    // MARK: list + download

    public func listRecordings() async throws -> [PinRecording] {
        let pv = handshakeInfo?.protocolVersion ?? 20
        let stride = pv == 1 ? 8 : pv < 7 ? 9 : 10
        let req = UInt32(truncatingIfNeeded: Int(Date().timeIntervalSince1970))
        try await send(PlaudProtocol.listSessions(requestID: req), "[list]")
        var entries: [Int: PinRecording] = [:]
        var total: Int?
        while total == nil || entries.count < total! {
            let p = try await recvCmd([26], 15, "recording list")
            guard p.count >= 11 else { throw PlaudError.stop("short list reply: \(p.hex)") }
            total = Int(p.u16(7))
            let offset = Int(p.u16(9))
            let body = p.sub(11)
            guard body.count % stride == 0 else { throw PlaudError.stop("list body \(body.count)B not a multiple of \(stride): \(p.hex)") }
            for i in 0..<(body.count / stride) {
                entries[offset + i] = PinRecording(session: body.u32(i * stride), size: body.u32(i * stride + 4))
            }
            if total == 0 { break }
        }
        return (0..<(total ?? 0)).compactMap { entries[$0] }
    }

    /// Download one recording's exact bytes. `progress(received, total)` runs on a background queue.
    public func download(_ r: PinRecording, progress: ((Int, Int) -> Void)? = nil) async throws -> Data {
        let size = Int(r.size)
        guard size > 0, size <= 64 << 20 else { throw PlaudError.stop("refusing size \(size)") }
        do {
            try await send(PlaudProtocol.download(session: r.session, from: 0, to: r.size), "[download \(r.session)]")
            let head = try await recvCmd([28], 15, "download start")
            guard head.count >= 8, head.u32(3) == r.session, head.byte(7) == 0 else {
                throw PlaudError.stop("download refused: \(head.hex)")
            }
            var buf = Data(capacity: size)
            let start = Date()
            while true {
                let p = try await recv(20, "recording data (stalled at \(buf.count)/\(size))")
                if PlaudProtocol.cmdID(p) == PlaudProtocol.Cmd.tail.rawValue { break }
                guard p.first == 2, p.count >= 10, p.u32(1) == r.session else { continue }
                let pos = p.u32(5), n = Int(p.byte(9))
                if pos == 0xFFFF_FFFF {
                    let code = p.count > 10 ? p.byte(10) : 0
                    if code == 1 { continue }
                    throw PlaudError.stop("pin stopped the transfer, code \(code): \(p.short())")
                }
                guard Int(pos) == buf.count, p.count == n + 10 else {
                    throw PlaudError.stop("non-contiguous data: expected \(buf.count), got \(pos) len \(n)")
                }
                buf.append(p.sub(10))
                progress?(buf.count, size)
            }
            guard buf.count == size else { throw PlaudError.stop("tail at \(buf.count) of \(size) bytes") }
            let dt = Date().timeIntervalSince(start)
            say(String(format: "downloaded %d B in %.1f s (%.1f KiB/s)", size, dt, Double(size) / max(dt, 0.001) / 1024))
            return buf
        } catch {
            if isConnected, isUnlocked {
                try? await send(PlaudProtocol.command(.tail), "[sync stop]")
                _ = try? await recvCmd([30], 3, "sync-stop ack")
            }
            throw error
        }
    }

    // MARK: recording state

    /// The pin's reply to cmd 3. Layout from plaudio (Note Pro):
    /// `01 03 00 <state u32> <00> <key u8> <00 00> <session u32>`, state 0x1003 = recording.
    public struct PinState: Sendable, CustomStringConvertible {
        public let raw: Data
        public var rawState: UInt32 { raw.count >= 7 ? raw.u32(3) : 0 }
        public var keyState: Int { raw.count > 8 ? Int(raw.byte(8)) : -1 }
        public var session: UInt32? { raw.count >= 15 ? raw.u32(11) : nil }
        public var recording: Bool { rawState == 0x1003 }
        public var description: String {
            String(format: "state 0x%04X key %d", rawState, keyState) + (recording ? " (recording, session \(session.map(String.init) ?? "?"))" : "")
        }
    }

    /// Read-only device state (cmd 3). Nothing is changed on the pin.
    public func state() async throws -> PinState {
        try await send(PlaudProtocol.command(.state), "[state]")
        let r = try await recvCmd([PlaudProtocol.Cmd.state.rawValue], 4, "state reply")
        let st = PinState(raw: r)
        if st.recording { q.sync { recordingSession = st.session ?? recordingSession ?? 0 } }
        say("state: \(st)")
        return st
    }

    /// When the current recording started, if the pin has told us it is recording.
    public var recordingSince: Date? {
        q.sync { recordingSession.flatMap { $0 > 0 ? Date(timeIntervalSince1970: TimeInterval($0)) : nil } }
    }
    /// Count of record-stop notifications seen on this link. Compare before/after to catch a stop in between.
    public var recordingStops: Int { q.sync { stopCount } }

    /// Stay connected until the pin reports that a recording stopped (after `count` earlier stops).
    public func waitForRecordingStop(after count: Int, timeout: Double) async throws {
        try await wait("recording to stop", timeout: timeout) { (o: Once<Void>) in
            if self.stopCount > count { o.resume(.success(())); return }
            self.stopWaiter = o
        }
    }

    /// Runs on `q`. 20 start, 21 pause, 22 resume, 23 stop: `01 17 00 <session> <reason> <01> <size u32>`.
    private func recordEvent(_ c: UInt16, _ f: Data) {
        let sid = f.count >= 7 ? f.u32(3) : 0
        switch c {
        case 20, 22:
            recordingSession = sid
            say("pin: recording \(c == 20 ? "started" : "resumed") (session \(sid))")
        case 21:
            say("pin: recording paused (session \(sid))")
        default:
            recordingSession = nil
            stopCount += 1
            let size = f.count >= 13 && f.byte(8) == 1 ? "\(f.u32(9)) B" : "size ?"
            say("pin: recording stopped (session \(sid), \(size), reason \(f.count > 7 ? f.byte(7) : 0))")
            stopWaiter?.resume(.success(())); stopWaiter = nil
        }
    }

    // MARK: battery

    public struct Battery: Codable, Equatable, Sendable {
        /// From the pin's own command 9 (`01 09 00 <status> <percent>`).
        public let percent: Int
        public let status: Int
        /// Standard GATT Battery Level (0x2A19), kept for comparison: on the NotePin it disagreed with cmd 9.
        public let gattPercent: Int?
    }

    /// Read-only: cmd 9 over the encrypted link, plus a GATT read of 0x2A19.
    public func battery() async throws -> Battery {
        try await send(PlaudProtocol.command(.battery), "[battery]")
        let r = try await recvCmd([PlaudProtocol.Cmd.battery.rawValue], 5, "battery reply")
        guard r.count >= 5 else { throw PlaudError.stop("short battery reply: \(r.hex)") }
        let g = await readGattBattery()
        let b = Battery(percent: Int(r.byte(4)), status: Int(r.byte(3)), gattPercent: g)
        say("battery: \(b.percent)% (cmd 9, status \(b.status)); GATT 2A19: \(g.map { "\($0)%" } ?? "n/a")")
        return b
    }

    func readGattBattery() async -> Int? {
        let v = try? await wait("GATT battery read", timeout: 3) { (o: Once<Int?>) in
            guard let p = self.peripheral, let c = self.batteryChar else { o.resume(.success(nil)); return }
            self.gattBatteryWaiter = o
            p.readValue(for: c)
        }
        return v ?? nil
    }

    // MARK: delegate plumbing

    private func failAll(_ e: Error) {
        for o in [connectWaiter, readyWaiter, writeWaiter, stopWaiter] { o?.resume(.failure(e)) }
        connectWaiter = nil; readyWaiter = nil; writeWaiter = nil; stopWaiter = nil
        inbox.fail(e)
    }
}

extension PinLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    public func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn { poweredOnWaiter?.resume(.success(())); poweredOnWaiter = nil }
        else if c.state == .unauthorized || c.state == .poweredOff {
            poweredOnWaiter?.resume(.failure(PlaudError.bluetooth(c.state == .poweredOff ? "Bluetooth is off" : "not authorized")))
            poweredOnWaiter = nil
        }
    }

    #if os(iOS)
    public func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        if let ps = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral], let p = ps.first {
            peripheral = p; peripheralID = p.identifier; p.delegate = self
        }
    }
    #endif

    public func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        guard let mfr = ad[CBAdvertisementDataManufacturerDataKey] as? Data,
              let (serial, _) = PlaudProtocol.advertisedSerial(mfr), serial == keys.serial.uppercased() else { return }
        peripheral = p
        scanWaiter?.resume(.success(p)); scanWaiter = nil
    }

    public func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        if let w = connectWaiter { connectWaiter = nil; w.resume(.success(())) }
        else { say("pending connection completed"); onUnsolicitedConnect?() }
    }

    public func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        connectWaiter?.resume(.failure(PlaudError.bluetooth("connect failed: \(error?.localizedDescription ?? "?")"))); connectWaiter = nil
    }

    public func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        cipher = nil; writeChar = nil; batteryChar = nil; recordingSession = nil
        gattBatteryWaiter?.resume(.success(nil)); gattBatteryWaiter = nil
        disconnectWaiter?.resume(.success(())); disconnectWaiter = nil
        failAll(PlaudError.bluetooth("pin disconnected\(error.map { ": \($0.localizedDescription)" } ?? "")"))
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let b = p.services?.first(where: { $0.uuid == CBUUID(string: "180F") }) {
            p.discoverCharacteristics([CBUUID(string: "2A19")], for: b)
        }
        guard let s = p.services?.first(where: { $0.uuid == CBUUID(string: PlaudProtocol.service) }) else {
            readyWaiter?.resume(.failure(PlaudError.bluetooth("service 1910 not found"))); readyWaiter = nil; return
        }
        p.discoverCharacteristics([CBUUID(string: PlaudProtocol.notifyChar), CBUUID(string: PlaudProtocol.writeChar)], for: s)
    }

    public func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        let chars = s.characteristics ?? []
        if s.uuid == CBUUID(string: "180F") {
            batteryChar = chars.first { $0.uuid == CBUUID(string: "2A19") }
            return
        }
        guard let n = chars.first(where: { $0.uuid == CBUUID(string: PlaudProtocol.notifyChar) }),
              let w = chars.first(where: { $0.uuid == CBUUID(string: PlaudProtocol.writeChar) }) else {
            readyWaiter?.resume(.failure(PlaudError.bluetooth("2BB0/2BB1 not found"))); readyWaiter = nil; return
        }
        writeChar = w
        p.setNotifyValue(true, for: n)
    }

    public func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if let e = error { readyWaiter?.resume(.failure(PlaudError.bluetooth("notify: \(e.localizedDescription)"))) }
        else { readyWaiter?.resume(.success(())) }
        readyWaiter = nil
    }

    public func peripheral(_ p: CBPeripheral, didWriteValueFor ch: CBCharacteristic, error: Error?) {
        if let e = error { writeWaiter?.resume(.failure(PlaudError.bluetooth("write: \(e.localizedDescription)"))) }
        else { writeWaiter?.resume(.success(())) }
        writeWaiter = nil
    }

    public func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        if ch.uuid == CBUUID(string: "2A19") {
            gattBatteryWaiter?.resume(.success(ch.value?.first.map(Int.init))); gattBatteryWaiter = nil
            return
        }
        guard let raw = ch.value, !raw.isEmpty else { return }
        guard cipher != nil else {
            say("<- RAW \(raw.count)B  \(raw.short())")
            inbox.push(raw)
            return
        }
        switch cipher!.decrypt(raw) {
        case .frame(let seq, let f):
            if f.first != 2 || verbose { say("<- PLAIN seq \(seq) \(f.count)B  \(f.short())") }
            // Record notifications arrive unasked, so keep them out of the request/reply inbox.
            if let c = PlaudProtocol.cmdID(f), (20...23).contains(c) { recordEvent(c, f); return }
            inbox.push(f)
        case .replay(let seq): say("<- replayed seq \(seq), dropped")
        case .bad: say("<- UNDECRYPTABLE \(raw.count)B  \(raw.short())")
        }
    }
}
