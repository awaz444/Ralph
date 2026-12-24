import Foundation

/// A recording keeps your microphone and the meeting audio as two tracks. Each is transcribed
/// on its own, word by word, and the words are put back together in time order, so every line
/// says who spoke: you (the mic) or the other side (everyone heard through the Mac).
public enum SpeakerTranscript {
    public static let me = 0, others = 1
    public static let defaultMe = "Me", defaultOthers = "Others"
    /// A pause longer than this starts a new line from the same person.
    static let pause = 1.0
    /// Word end times from Whisper can stretch across a silence, so a line ends at its last
    /// word's start plus this much.
    static let lastWord = 1.0

    /// Groups one track's words into lines at pauses. Whisper's placeholders for silence,
    /// music and noise are dropped.
    public static func utterances(_ words: [TranscriptSegment], speaker: Int, shift: Double = 0) -> [TranscriptSegment] {
        var lines: [TranscriptSegment] = [], text = "", start = 0.0, last = -Double.infinity
        func close() {
            let cleaned = clean(text)
            if !cleaned.isEmpty { lines.append(TranscriptSegment(id: 0, start: start, text: cleaned, end: last + lastWord, speaker: speaker)) }
            text = ""
        }
        for word in words.sorted(by: { $0.start < $1.start }) where !word.text.trimmingCharacters(in: .whitespaces).isEmpty {
            let at = word.start + shift
            if !text.isEmpty && at - last > pause { close() }
            if text.isEmpty { start = at }
            text += word.text.hasPrefix(" ") || text.isEmpty ? word.text : " " + word.text
            last = at
        }
        close()
        return lines
    }

    /// Both sides in time order. A line of yours that repeats what the other side said at the
    /// same moment is their voice leaking from your speakers into the mic, so it is dropped.
    public static func merge(me mine: [TranscriptSegment], others theirs: [TranscriptSegment]) -> [TranscriptSegment] {
        let kept = mine.filter { line in !isEcho(line, of: theirs) }
        return (kept + theirs).sorted { ($0.start, $0.speaker ?? 0) < ($1.start, $1.speaker ?? 0) }
            .enumerated().map { index, line in var line = line; line.id = index; return line }
    }

    /// "Name: words" per turn; back-to-back lines from the same person join into one turn.
    public static func text(_ lines: [TranscriptSegment], me: String, others: String) -> String {
        var turns: [(Int, String)] = []
        for line in lines {
            let speaker = line.speaker ?? Self.me
            if let lastTurn = turns.last, lastTurn.0 == speaker { turns[turns.count - 1].1 += " " + line.text }
            else { turns.append((speaker, line.text)) }
        }
        return turns.map { "\($0.0 == Self.me ? me : others): \($0.1)" }.joined(separator: "\n")
    }

    /// Relabels the other side's lines, e.g. "Others:" → "Jamie:". Only line starts change.
    public static func rename(_ transcript: String, from old: String, to new: String) -> String {
        guard !old.isEmpty, !new.isEmpty, old != new else { return transcript }
        let prefix = old + ": "
        return transcript.components(separatedBy: "\n").map { line in
            line.hasPrefix(prefix) ? new + ": " + line.dropFirst(prefix.count) : line
        }.joined(separator: "\n")
    }

    /// Whisper's text output as one tidy paragraph, for dictation.
    public static func plain(_ text: String) -> String {
        clean(text.components(separatedBy: .newlines).joined(separator: " "))
    }

    static func clean(_ text: String) -> String {
        var value = text.replacingOccurrences(of: #"\[[^\]]*\]"#, with: " ", options: .regularExpression)
        value = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        // A line that is only "(music)" or "*laughs*" is a sound, not speech.
        if value.range(of: #"^(\([^)]*\)|\*[^*]*\*)$"#, options: .regularExpression) != nil { return "" }
        return value
    }
    static func words(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    static func isEcho(_ line: TranscriptSegment, of theirs: [TranscriptSegment]) -> Bool {
        let end = line.end ?? line.start + lastWord
        let heard = Set(theirs.filter { $0.start <= end && ($0.end ?? $0.start + lastWord) >= line.start }.flatMap { words($0.text) })
        let said = words(line.text)
        guard !said.isEmpty, !heard.isEmpty else { return false }
        return Double(said.filter(heard.contains).count) / Double(said.count) >= 0.6
    }
}
