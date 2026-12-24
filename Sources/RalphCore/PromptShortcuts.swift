import Foundation

/// Typed shortcuts: type a prompt's shortcut (like `;why`) in any app and Ralph swaps it for the
/// whole prompt. This file is the pure logic; the keyboard watcher lives in the app target.
public enum PromptShortcuts {
    /// Shortcuts the built-in prompts start with. A prompt whose shortcut was cleared keeps "".
    public static let defaults: [String:String] = [
        "ask-first": ";ask", "why": ";why", "safe": ";safe", "catchup": ";catchup", "left": ";left", "meet": ";meet"
    ]
    static let token = "{{context}}"
    static let pointer = "(see Context at the end)"

    /// Gives built-in prompts saved before shortcuts existed their default shortcut.
    public static func fillDefaults(_ prompts: inout [PromptCard]) {
        for index in prompts.indices where prompts[index].shortcut == nil {
            if let trigger = defaults[prompts[index].id] { prompts[index].shortcut = trigger }
        }
    }

    /// The text a shortcut pastes. The cursor ends up after the paste, so whatever you type next
    /// is the context: `{{context}}` at the end is dropped, and one elsewhere points to a
    /// "Context:" line added at the end.
    /// `{{transcript}}` becomes the given transcript, or a line asking for one.
    public static func expansion(_ body: String, transcript: String? = nil) -> String {
        let filled = body.replacingOccurrences(of: PromptCard.transcriptToken, with: transcript.flatMap { $0.isEmpty ? nil : $0 } ?? PromptCard.transcriptPlaceholder)
        let trimmed = filled.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains(token) else { return trimmed + "\n\n" }
        let atEnd = trimmed.hasSuffix(token)
        var text = atEnd ? String(trimmed.dropLast(token.count)) : trimmed
        let lines = text.components(separatedBy: "\n").map { line in
            line.trimmingCharacters(in: .whitespaces) == token ? pointer : line.replacingOccurrences(of: token, with: pointer)
        }
        text = lines.joined(separator: "\n")
        while text.contains("\n\n\n") { text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // A prompt that ends with {{context}} may still mention it earlier.
        return text + (text.contains(pointer) ? "\n\nContext:\n" : "\n\n")
    }

    /// Why a shortcut can't be used, or nil when it's fine. An empty shortcut means "none".
    public static func problem(_ shortcut: String, id: String, in prompts: [PromptCard]) -> String? {
        guard !shortcut.isEmpty else { return nil }
        if shortcut.contains(where: { $0.isWhitespace || $0.isNewline }) { return "Use one word with no spaces." }
        if shortcut.count < 2 { return "Use at least two characters, like ;go." }
        if shortcut.count > 32 { return "Keep it under 32 characters." }
        if let first = shortcut.first, first.isLetter || first.isNumber { return "Start with a symbol such as ; so normal typing never sets it off." }
        for other in prompts where other.id != id {
            guard let theirs = other.shortcut, !theirs.isEmpty else { continue }
            if theirs == shortcut { return "“\(other.title)” already uses \(shortcut)." }
            if shortcut.hasPrefix(theirs) { return "\(theirs) (“\(other.title)”) fires first, so this never would." }
            if theirs.hasPrefix(shortcut) { return "This fires before \(theirs) (“\(other.title)”) can be finished." }
        }
        return nil
    }

    /// Shortcuts that work, keyed by the typed text.
    public static func active(_ prompts: [PromptCard]) -> [String:PromptCard] {
        var result: [String:PromptCard] = [:]
        for card in prompts {
            guard let trigger = card.shortcut, !trigger.isEmpty, problem(trigger, id: card.id, in: prompts) == nil else { continue }
            result[trigger] = card
        }
        return result
    }
}

/// Remembers the last few characters typed into the focused field and spots a shortcut at the end.
/// Kept in memory only, never written anywhere, and cleared whenever focus or the cursor moves.
public struct ShortcutMatcher {
    public private(set) var typed = ""
    public var triggers: Set<String>
    static let limit = 64
    public init(triggers: Set<String> = []) { self.triggers = triggers }

    /// Adds typed characters. Returns the shortcut that was just completed, if any.
    public mutating func type(_ characters: String) -> String? {
        typed += characters
        if typed.count > Self.limit { typed = String(typed.suffix(Self.limit)) }
        // The longest match wins, and the character before it can't be a letter or digit,
        // so "word;ui" stays as typed.
        for trigger in triggers.sorted(by: { $0.count > $1.count }) where typed.hasSuffix(trigger) {
            let before = typed.dropLast(trigger.count).last
            guard before.map({ !$0.isLetter && !$0.isNumber }) ?? true else { continue }
            typed = ""
            return trigger
        }
        return nil
    }
    public mutating func backspace() { if !typed.isEmpty { typed.removeLast() } }
    public mutating func reset() { typed = "" }
}
