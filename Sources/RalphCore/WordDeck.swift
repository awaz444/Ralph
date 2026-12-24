import Foundation

public struct ConversationWord: Equatable, Identifiable {
    public let word, sound, part, meaning, phrase, tip, first, second, dialogue, question: String
    public var id: String { word }
    public var answer: String { dialogue.replacingOccurrences(of:"___",with:word) }

    init(_ line:Substring) {
        let f = line.components(separatedBy:"|")
        precondition(f.count == 10, "Check the bundled word entry for \(f.first ?? "")")
        (word,sound,part,meaning,phrase) = (f[0],f[1],f[2],f[3],f[4])
        (tip,first,second,dialogue,question) = (f[5],f[6],f[7],f[8],f[9])
    }
}

/// Only word identifiers and review timing are stored. No speech or typed answers.
public struct WordDeck: Codable, Equatable {
    public struct Review: Codable, Equatable {
        public var due: Date
        public var step: Int
    }
    public enum Level: String, Codable, CaseIterable {
        case advanced = "Advanced", everyday = "Everyday"
    }
    public static let cards = ConversationWord.advancedEntries.split(separator:"\n").map(ConversationWord.init)
    public static let everyday = ConversationWord.entries.split(separator:"\n").map(ConversationWord.init)
    public static let index = Dictionary(uniqueKeysWithValues:(cards + everyday).map { ($0.id,$0) })
    private static let advancedIDs = Set(cards.map(\.id))
    // Older profiles only contain the Everyday queue in "remaining".
    private var advancedRemaining: [String]?
    private var preferredLevel: Level?
    public var level: Level { preferredLevel ?? .advanced }
    public private(set) var history = [String]()
    public private(set) var saved = Set<String>()
    public private(set) var reviews = [String:Review]()
    private var remaining = [String]()

    public init() {}

    @discardableResult
    public mutating func draw(level requested: Level? = nil) -> ConversationWord {
        if let requested { preferredLevel = requested }
        let advanced = level == .advanced
        var queue = advanced ? (advancedRemaining ?? []) : remaining
        queue.removeAll { Self.index[$0] == nil || Self.advancedIDs.contains($0) != advanced }
        if queue.isEmpty {
            queue = (advanced ? Self.cards : Self.everyday).map(\.id).shuffled()
            if advanced && advancedRemaining == nil, let first = queue.firstIndex(of:"gaunt") {
                queue.swapAt(first,queue.count - 1)
            }
            if queue.count > 1, history.first == queue.last { queue.swapAt(0,queue.count - 1) }
        }
        let id = queue.removeLast()
        if advanced { advancedRemaining = queue } else { remaining = queue }
        history.removeAll { $0 == id }
        history.insert(id,at:0)
        return Self.index[id]!
    }

    public mutating func toggleSaved(_ word: ConversationWord, now:Date = Date(), calendar:Calendar = .current) {
        if saved.remove(word.id) != nil {
            reviews[word.id] = nil
        } else {
            saved.insert(word.id)
            reviews[word.id] = Review(due:calendar.date(byAdding:.day,value:1,to:now) ?? now.addingTimeInterval(86400),step:0)
        }
    }

    public func due(at now:Date) -> [ConversationWord] {
        reviews.filter { $0.value.due <= now && saved.contains($0.key) }
            .sorted { ($0.value.due,$0.key) < ($1.value.due,$1.key) }.compactMap { Self.index[$0.key] }
    }

    // A convenient default schedule. Only a successful due review advances it.
    public mutating func rate(_ word:ConversationWord, recalled:Bool, now:Date = Date(), calendar:Calendar = .current) {
        let intervals = [1,3,7,14,30]
        saved.insert(word.id)
        let old = reviews[word.id]
        var step = 0
        if recalled, let old {
            step = min(intervals.count - 1, max(0, old.step) + (old.due <= now ? 1 : 0))
        }
        let next = calendar.date(byAdding:.day,value:intervals[step],to:now) ?? now.addingTimeInterval(86400)
        reviews[word.id] = Review(due:recalled ? next : now.addingTimeInterval(600),step:step)
    }

    private static let filename = "conversation-words.json"
    public static func load(from root:URL) throws -> WordDeck {
        let file = root.appendingPathComponent(filename)
        guard FileManager.default.fileExists(atPath:file.path) else { return WordDeck() }
        return try JSONDecoder().decode(Self.self,from:Data(contentsOf:file))
    }
    public func save(to root:URL) throws {
        let file = root.appendingPathComponent(Self.filename)
        try JSONEncoder().encode(self).write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
}
