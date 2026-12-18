import AppKit
import PlaudInsights
import PlaudKit
import SwiftUI

/// Page heading used by Action Items and Daily Digest (28/700, meta 13 Mid).
struct PageHead: View {
    let title: String
    let meta: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.sf(28, .bold)).tracking(-0.3).foregroundStyle(OP.ink)
            Text(meta).t(13, OP.mid)
        }
    }
}

/// A to-do with where it came from and when it was said (Action Items, Digest).
struct BigTodo: View {
    let text: String
    let from: String
    let at: Double?
    let done: Bool
    var toggle: (() -> Void)?
    let play: () -> Void
    let openFrom: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            if let toggle { Button(action: toggle) { Tick(done: done) }.buttonStyle(.plain) }
            VStack(alignment: .leading, spacing: 2) {
                Text(text).t(15, done ? OP.mid : OP.ink, lh: 22).strikethrough(done, color: OP.mid).fixedSize(horizontal: false, vertical: true)
                Button(action: openFrom) { Text(from).t(12, OP.mid) }.buttonStyle(.plain).help("Open the recording")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let at { Stamp(seconds: at, action: play) }
        }
        .padding(.vertical, 10)
    }
}

// MARK: action items

struct ActionItemsView: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var app: AppModel
    @State private var showDone = false

    struct Row: Identifiable { let item: RecordingStore.Item; let point: RecordingNotes.Point; var id: String { "\(item.session)-\(point.id)" } }

    var body: some View {
        let _ = ai.revision
        let all = sync.items.flatMap { i in (i.insights.notes?.actions ?? []).map { Row(item: i, point: $0) } }
        let open = all.filter { !$0.point.done }
        let shown = showDone ? all : open
        let sources = Set(open.map(\.item.session)).count
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .firstTextBaseline) {
                    PageHead(title: "Action items", meta: open.isEmpty ? "Nothing open" : "\(open.count) open, from \(sources) recording\(sources == 1 ? "" : "s")")
                    Spacer()
                    if all.contains(where: \.point.done) {
                        Button { showDone.toggle() } label: { Text(showDone ? "Hide Done" : "Show Done").t(13, OP.mid) }.buttonStyle(.plain)
                    }
                }
                if shown.isEmpty {
                    empty
                } else {
                    ForEach(Library.days(shown.map(\.item).uniqued()), id: \.0) { day, items in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(day == Days.key(Date()) ? "Today" : Library.longDay(day)).t(13, OP.mid, .semibold).padding(.bottom, 4)
                            ForEach(items) { item in
                                ForEach(shown.filter { $0.item.session == item.session }) { r in
                                    BigTodo(text: r.point.text, from: Library.title(r.item), at: r.point.at, done: r.point.done,
                                            toggle: { ai.toggleAction(r.item, r.point.id); Analytics.track("action_toggled") },
                                            play: { app.open(r.item.session, at: r.point.at) },
                                            openFrom: { app.open(r.item.session) })
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 120).padding(.top, 56).padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
    }

    @ViewBuilder private var empty: some View {
        if !ai.claudeReady {
            Card {
                Text("To-dos come from notes").t(15, OP.ink, .semibold)
                Text("Set up AI and every to-do Claude finds in your recordings lands here, with the moment it was said.").t(13, OP.mid, lh: 19)
                HStack { Button("Set Up AI…") { app.openSettings(.ai) }.buttonStyle(.npPrimary) }
            }
        } else {
            Text("No open to-dos. When notes are written for a recording, its to-dos show up here.").t(15, OP.mid, lh: 24)
        }
    }
}

extension Array where Element == RecordingStore.Item {
    func uniqued() -> [RecordingStore.Item] {
        var seen = Set<UInt32>()
        return filter { seen.insert($0.session).inserted }
    }
}

extension Library {
    static func longDay(_ key: String) -> String {
        if let d = Days.date(key) {
            if Calendar.current.isDateInToday(d) { return "Today" }
            if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
            return d.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        return key
    }
}

// MARK: daily digest

struct DigestView: View {
    @EnvironmentObject var sync: SyncController
    @EnvironmentObject var ai: InsightsController
    @EnvironmentObject var app: AppModel
    @State private var showCalendar = false

    private var day: String { app.digestDay }
    private var days: [String] { Array(Set(sync.items.map(\.dayKey))).sorted() }

    var body: some View {
        let _ = ai.revision
        let all = sync.items.filter { $0.dayKey == day }
        let mins = Int((all.compactMap(\.entry.seconds).reduce(0, +) / 60).rounded())
        let digest = Digest.load(root: sync.folder, day: day)
        let notes = digest.flatMap { JSONReply.digest($0.result.text) }
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 14) {
                    PageHead(title: Library.longDay(day) == "Today" || Library.longDay(day) == "Yesterday"
                             ? "\(Library.longDay(day)), \(Days.date(day)?.formatted(.dateTime.day().month(.wide)) ?? "")"
                             : Library.longDay(day),
                             meta: all.isEmpty ? "No recordings" : "\(all.count) recording\(all.count == 1 ? "" : "s") · \(mins) min")
                    Spacer()
                    IconButton(symbol: "chevron.left", size: 15, help: "Day before") { move(-1) }.disabled(prev == nil)
                    IconButton(symbol: "calendar", size: 17, help: "Pick a day") { showCalendar.toggle() }
                        .popover(isPresented: $showCalendar, arrowEdge: .bottom) {
                            DatePicker("", selection: Binding(get: { Days.date(day) ?? Date() }, set: { app.digestDay = Days.key($0); showCalendar = false }),
                                       in: ...Date(), displayedComponents: .date)
                                .datePickerStyle(.graphical).labelsHidden().padding(12)
                        }
                    IconButton(symbol: "chevron.right", size: 15, help: "Day after") { move(1) }.disabled(next == nil)
                }
                content(all: all, digest: digest, notes: notes)
            }
            .padding(.horizontal, 120).padding(.top, 56).padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .onAppear {
            if !days.contains(day), let last = days.last { app.digestDay = last }
            Analytics.screen("digest")
        }
    }

    private var prev: String? { days.last { $0 < day } }
    private var next: String? { days.first { $0 > day } }
    private func move(_ d: Int) { if let t = d < 0 ? prev : next { app.digestDay = t } }

    @ViewBuilder
    private func content(all: [RecordingStore.Item], digest: Digest?, notes: DigestNotes?) -> some View {
        let job = InsightsController.Job.day(day)
        if all.isEmpty {
            Text("Nothing was recorded this day.").t(15, OP.mid, lh: 24)
        } else if ai.isRunning(job) {
            HStack(spacing: 10) {
                Image(systemName: "ellipsis").font(.system(size: 16)).foregroundStyle(OP.mid)
                Text("Claude is reading the day’s transcripts…").t(14, OP.mid)
                Spacer()
                Button("Stop") { ai.cancel(job) }.buttonStyle(.np)
            }
        } else if let notes, let digest {
            Text(notes.brief).t(15, OP.ink, lh: 24).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if !notes.todo.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    Text("To do").t(14, OP.ink, .semibold)
                    ForEach(Array(notes.todo.enumerated()), id: \.offset) { _, t in
                        let src = source(t, all)
                        BigTodo(text: t.text, from: src.map(Library.title) ?? t.detail ?? "", at: t.at, done: false, toggle: nil,
                                play: { if let s = src { app.open(s.session, at: t.at) } },
                                openFrom: { if let s = src { app.open(s.session) } })
                    }
                }
            }
            if !notes.keep.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Worth keeping").t(14, OP.ink, .semibold)
                    ForEach(Array(notes.keep.enumerated()), id: \.offset) { _, k in
                        let src = source(k, all)
                        HStack(alignment: .top, spacing: 10) {
                            Circle().fill(OP.mid).frame(width: 5, height: 5).padding(.top, 8.5)
                            Text(k.text).t(14, OP.ink, lh: 22).frame(maxWidth: .infinity, alignment: .leading)
                            if let at = k.at, let s = src { Stamp(seconds: at) { app.open(s.session, at: at) } }
                        }
                    }
                }
            }
            HStack(spacing: 12) {
                Text(ai.digestIsStale(digest) ? "Written before the latest recordings · " : "Written by Claude from \(digest.sessions.count) transcript\(digest.sessions.count == 1 ? "" : "s")").t(12, OP.mid)
                if ai.digestIsStale(digest) { Button { write() } label: { Text("Update").t(12, OP.ink, .medium).underline() }.buttonStyle(.plain) }
                Spacer()
                IconButton(symbol: "doc.on.doc", size: 13, box: 24, help: "Copy digest") { Clip.copy(digest.result.text) }
                IconButton(symbol: "arrow.clockwise", size: 13, box: 24, help: "Write again") { write() }
            }
        } else if let e = ai.errors[job] {
            let x = InsightsController.explain(e)
            Card {
                HStack(spacing: 9) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 16)).foregroundStyle(OP.warn)
                    Text(x.title).t(15, OP.ink, .semibold)
                }
                Text(x.body).t(13, OP.mid, lh: 19)
                HStack(spacing: 8) {
                    Button("Try Again") { write() }.buttonStyle(.npPrimary)
                    Button("AI Settings…") { app.openSettings(.ai) }.buttonStyle(.np)
                }
            }
        } else if ai.dayItems(day).isEmpty {
            Text("These recordings haven’t been transcribed yet. The digest is written from transcripts.").t(15, OP.mid, lh: 24)
            dayList(all)
        } else if !ai.claudeReady {
            Card {
                Text("A page for each day").t(15, OP.ink, .semibold)
                Text("Claude reads the day’s transcripts and writes what happened, what to do and what’s worth keeping. Only text is sent, never audio.").t(13, OP.mid, lh: 19)
                HStack { Button("Set Up AI…") { app.openSettings(.ai) }.buttonStyle(.npPrimary) }
            }
            dayList(all)
        } else {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Write this day’s digest?").t(14, OP.ink, .semibold)
                    Text("Claude reads \(ai.dayItems(day).count) transcript\(ai.dayItems(day).count == 1 ? "" : "s") and pulls out to-dos.").t(13, OP.mid)
                }
                Spacer()
                Button("Write Digest") { write() }.buttonStyle(.npPrimary)
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 12).fill(OP.side))
            dayList(all)
        }
    }

    private func dayList(_ all: [RecordingStore.Item]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recordings").t(14, OP.ink, .semibold).padding(.bottom, 4)
            ForEach(all.sorted { $0.session < $1.session }) { i in
                Button { app.open(i.session) } label: {
                    HStack {
                        Text(Library.title(i)).t(14, OP.ink)
                        Spacer()
                        Text("\(i.started.formatted(date: .omitted, time: .shortened)) · \(i.duration)").t(12, OP.mid)
                    }
                    .padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func write() { ai.writeDigest(day); Analytics.track("digest_requested") }

    private func source(_ t: DigestNotes.Item, _ all: [RecordingStore.Item]) -> RecordingStore.Item? {
        guard let s = t.session else { return nil }
        return all.first { $0.session == s }
    }
}
