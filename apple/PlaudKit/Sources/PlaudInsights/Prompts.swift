import Foundation
import PlaudKit

/// Prompts for Claude. Transcripts go in tags; instructions come after them (better on long inputs).
public enum Prompts {
    public static let system = """
    You work on transcripts of the user's own voice recordings, made with a small wearable recorder during \
    their day and transcribed automatically on their device. Expect recognition errors, no speaker labels, \
    overlapping speech, background conversations and small talk.

    Work only from what the transcripts say. Never invent names, owners, dates, numbers or commitments. When \
    something is ambiguous or looks like a transcription error and it matters, say so briefly rather than \
    guessing. Keep names, figures and quotes exactly as transcribed.

    Write in English unless the user asks otherwise. Use Markdown: short `##` headings, `-` bullets, \
    `- [ ]` for action items, **bold** sparingly. No preamble and no closing remarks.
    """

    /// One recording, with its start time so Claude can turn [m:ss] offsets into clock times.
    public static func recording(_ item: RecordingStore.Item, _ t: Transcript, title: String? = nil) -> String {
        var attrs = "started=\"\(item.started.formatted(date: .complete, time: .shortened))\""
        if let s = item.entry.seconds { attrs += " duration=\"\(Int((s / 60).rounded())) min\"" }
        if let title { attrs += " title=\"\(title.replacingOccurrences(of: "\"", with: "'"))\"" }
        let body = t.isEmpty ? "(no speech detected)"
            : t.segments.filter { !$0.text.isEmpty }.map { "[\(Transcript.stamp($0.start))] \($0.text)" }.joined(separator: "\n")
        return "<recording \(attrs)>\n\(body)\n</recording>"
    }

    public static func user(_ kind: InsightKind, _ item: RecordingStore.Item, _ t: Transcript) -> String {
        let rec = recording(item, t)
        let lead = "Bracketed timestamps are offsets from the start of the recording.\n\n\(rec)\n\n"
        switch kind {
        case .summary:
            return lead + """
            Summarize this recording with these sections:
            ## Summary
            2–4 sentences on what it was about and why it matters.
            ## Key points
            The substantive points, decisions and facts (names, dates, times, amounts, places).
            ## Action items
            Each distinct commitment or follow-up once, as `- [ ] task — owner · due`. Add owner only when a name is said and due only when a time is said; otherwise leave them out.

            Leave out Key points or Action items if there is nothing for them. If the recording is only noise, \
            silence or small talk, reply with one line saying so.
            """
        case .actions:
            return lead + """
            List every action item, commitment, promise, request and follow-up in this recording.
            One bullet per distinct task: `- [ ] task — owner · due`. Add owner only when a name is said and due \
            only when a time is said; otherwise leave them out. Then add `## Dates & numbers` with any appointments, deadlines, amounts, phone numbers \
            or addresses mentioned. If there are no action items, reply "No action items."
            """
        case .cleanup:
            return lead + """
            Rewrite this transcript as clean, readable text. Add punctuation and paragraphs, remove filler words \
            and false starts, and fix recognition errors only where the intended word is clear from context. \
            Otherwise keep the speaker's own words. Do not summarize or drop content. Start each paragraph with \
            its [m:ss] timestamp. Write [unclear] for unintelligible words. If different speakers are clearly \
            distinguishable, prefix their paragraphs with Speaker 1:, Speaker 2: and so on. Output only the \
            cleaned transcript, in the language it was spoken.
            """
        }
    }

    public static func ask(_ question: String, _ item: RecordingStore.Item, _ t: Transcript) -> String {
        "Bracketed timestamps are offsets from the start of the recording.\n\n\(recording(item, t))\n\n\(question)"
    }

    public static func digest(day: String, _ recs: [(RecordingStore.Item, Transcript, String?)]) -> String {
        let all = recs.map { recording($0.0, $0.1, title: $0.2) }.joined(separator: "\n\n")
        return """
        These are all of the user's recordings from \(Days.title(day)) (\(day)), in order. Bracketed \
        timestamps are offsets within each recording; add them to its start time to get clock times.

        \(all)

        Write a daily digest with these sections:
        ## The day in brief
        3–5 sentences.
        ## Timeline
        One bullet per meaningful conversation or event, `- **h:mm AM/PM** — what happened`. Skip pure noise.
        ## Decisions
        ## Action items
        One bullet per distinct task, `- [ ] task — owner · due`; owner only when a name is said, due only when a time is said.
        ## Worth remembering
        People (with context), places, dates, amounts, numbers and other facts the user may want later.
        ## Open questions
        Unresolved items, and transcription errors that change the meaning of something important.

        Leave out any section other than The day in brief when there is nothing for it.
        """
    }
}
