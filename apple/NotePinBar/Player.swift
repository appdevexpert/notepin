import AVFoundation
import PlaudKit
import SwiftUI

/// One player for the app. Plays the CAF (Opus) copy of a recording.
@MainActor
final class Player: ObservableObject {
    static let shared = Player()

    @Published private(set) var session: UInt32?
    @Published private(set) var playing = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var rate: Float = 1 { didSet { audio?.rate = rate } }

    private var audio: AVAudioPlayer?
    private var ticker: Timer?

    func load(_ item: RecordingStore.Item) {
        guard session != item.session else { return }
        stop()
        session = item.session
        time = 0
        duration = item.entry.seconds ?? 0
        guard let url = item.cafURL ?? item.playableURL, let a = try? AVAudioPlayer(contentsOf: url) else { return }
        a.enableRate = true
        a.rate = rate
        a.prepareToPlay()
        audio = a
        if a.duration > 0 { duration = a.duration }
    }

    func play(session s: UInt32, from t: Double? = nil) {
        if session != s, let item = SyncController.shared.items.first(where: { $0.session == s }) { load(item) }
        if let t { seek(t) }
        resume()
    }

    func toggle() { playing ? pause() : resume() }

    func resume() {
        guard let audio else { return }
        if audio.currentTime >= audio.duration - 0.05 { audio.currentTime = 0 }
        audio.play()
        playing = true
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let p = Player.shared
                guard let a = p.audio else { return }
                p.time = a.currentTime
                if !a.isPlaying { p.playing = false; p.ticker?.invalidate() }
            }
        }
        Analytics.track("audio_played")
    }

    func pause() { audio?.pause(); playing = false; ticker?.invalidate() }

    func seek(_ t: Double) {
        let v = max(0, min(t, duration))
        audio?.currentTime = v
        time = v
    }

    func skip(_ d: Double) { seek(time + d) }

    func stop() { audio?.stop(); audio = nil; playing = false; ticker?.invalidate(); session = nil; time = 0 }

    func cycleRate() { rate = rate == 1 ? 1.5 : rate == 1.5 ? 2 : 1 }
}

/// Loudness peaks for the waveform, cached as plaud_<session>.wave.json.
enum Waveform {
    static let bars = 160

    static func url(_ item: RecordingStore.Item) -> URL { item.folder.appendingPathComponent("plaud_\(item.session).wave.json") }

    static func cached(_ item: RecordingStore.Item) -> [Float]? {
        guard let d = try? Data(contentsOf: url(item)) else { return nil }
        return try? JSONDecoder().decode([Float].self, from: d)
    }

    static func compute(_ item: RecordingStore.Item) async -> [Float]? {
        if let c = cached(item) { return c }
        guard let src = item.cafURL ?? item.playableURL else { return nil }
        let out: [Float]? = await Task.detached(priority: .utility) {
            guard let f = try? AVAudioFile(forReading: src) else { return nil }
            let fmt = f.processingFormat
            let total = f.length
            guard total > 0 else { return nil }
            let per = max(1, total / Int64(bars))
            var peaks: [Float] = []
            let chunk = AVAudioFrameCount(min(per, 48000 * 4))
            guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: chunk) else { return nil }
            for b in 0..<bars {
                f.framePosition = Int64(b) * per
                var sum: Float = 0, n = 0
                var left = per
                while left > 0 {
                    buf.frameLength = 0
                    let want = AVAudioFrameCount(min(Int64(chunk), left))
                    do { try f.read(into: buf, frameCount: want) } catch { break }
                    if buf.frameLength == 0 { break }
                    if let ch = buf.floatChannelData?[0] {
                        for i in stride(from: 0, to: Int(buf.frameLength), by: 8) { sum += ch[i] * ch[i]; n += 1 }
                    }
                    left -= Int64(buf.frameLength)
                    if per > 48000 * 4 { break }   // long recordings: sample the start of each slice
                }
                peaks.append(n > 0 ? sqrt(sum / Float(n)) : 0)
            }
            let top = max(peaks.max() ?? 1, 0.0001)
            return peaks.map { min(1, pow($0 / top, 0.7)) }
        }.value
        if let out, let d = try? JSONEncoder().encode(out) { try? d.write(to: url(item)) }
        return out
    }
}

/// The player bar under the notes and transcript: ±15, play, clock, waveform with yellow playhead, length, speed.
struct PlayerBar: View {
    let item: RecordingStore.Item
    @EnvironmentObject var player: Player
    @State private var peaks: [Float] = []

    private var active: Bool { player.session == item.session }
    private var t: Double { active ? player.time : 0 }
    private var length: Double { active && player.duration > 0 ? player.duration : item.entry.seconds ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(OP.line).frame(height: 1)
            HStack(spacing: 16) {
                IconButton(symbol: "gobackward.15", size: 18, box: 30, color: OP.ink, help: "Back 15 seconds") { ensure(); player.skip(-15) }
                Button { ensure(); player.toggle() } label: {
                    Circle().fill(OP.btn).frame(width: 38, height: 38)
                        .overlay(Image(systemName: active && player.playing ? "pause.fill" : "play.fill").font(.system(size: 16)).foregroundStyle(OP.btnText))
                }
                .buttonStyle(.plain).help("Play or pause (Space)")
                IconButton(symbol: "goforward.15", size: 18, box: 30, color: OP.ink, help: "Forward 15 seconds") { ensure(); player.skip(15) }
                Text(Stamp.clock(t)).font(.sf(12, .medium)).monospacedDigit().foregroundStyle(OP.ink).frame(minWidth: 36, alignment: .leading)
                WaveView(peaks: peaks, progress: length > 0 ? t / length : 0) { f in ensure(); player.seek(f * length); if !player.playing { player.resume() } }
                    .frame(height: 44)
                Text(Stamp.clock(length)).font(.sf(12)).monospacedDigit().foregroundStyle(OP.mid)
                Button { player.cycleRate() } label: {
                    Text(player.rate == 1 ? "1×" : player.rate == 1.5 ? "1.5×" : "2×").font(.sf(12, .medium)).foregroundStyle(OP.ink).frame(width: 34, height: 24)
                }
                .buttonStyle(.plain).help("Playback speed")
            }
            .padding(.horizontal, 24)
            .frame(height: 76)
        }
        .task(id: item.session) {
            peaks = Waveform.cached(item) ?? []
            if peaks.isEmpty { peaks = await Waveform.compute(item) ?? [] }
        }
    }

    private func ensure() { if !active { player.load(item) } }
}

struct WaveView: View {
    let peaks: [Float]
    let progress: Double
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            let n = max(1, Int(g.size.width / 5))
            let bars = Self.resample(peaks, n)
            ZStack(alignment: .leading) {
                Canvas { ctx, size in
                    for (i, v) in bars.enumerated() {
                        let h = max(3, CGFloat(v) * 30)
                        let r = CGRect(x: CGFloat(i) * 5, y: (size.height - h) / 2, width: 3, height: h)
                        let played = Double(i) / Double(bars.count) < progress
                        ctx.fill(Path(roundedRect: r, cornerRadius: 1), with: .color(played ? OP.ink : OP.wave))
                    }
                }
                RoundedRectangle(cornerRadius: 2).fill(OP.mark).frame(width: 3, height: 44)
                    .offset(x: max(0, min(g.size.width - 3, g.size.width * progress - 1.5)))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onEnded { v in seek(max(0, min(1, v.location.x / g.size.width))) })
        }
    }

    static func resample(_ p: [Float], _ n: Int) -> [Float] {
        guard !p.isEmpty else { return Array(repeating: 0.08, count: n) }
        return (0..<n).map { i in p[min(p.count - 1, i * p.count / n)] }
    }
}
