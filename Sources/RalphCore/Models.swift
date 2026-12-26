import Foundation

public enum Workspace: String, Codable, CaseIterable, Identifiable {
    case linear = "Linear", personal = "Personal"
    public var id: String { rawValue }
    public var displayName: String { rawValue }
}

public struct WorkItem: Codable, Identifiable, Equatable {
    public var id: String
    public var identifier: String
    public var title: String
    public var workspace: Workspace
    public var project: String
    public var status: String
    public var statusType: String
    public var priority: Int
    public var dueDate: String?
    /// Stable server identity, present only for authenticated Linear reads.
    public var linearID: String?
    public var linearWorkflow: [LinearCompletion.Destination]?
    public var linkedPRs: [PullRequest]?
    /// Local observation time for sources that do not return a modification timestamp.
    public var unchangedSince: Date?
    public var updatedAt: Date
    public var url: String?
    public var detail: String
    public var assignedToMe: Bool?
    public var createdByMe: Bool?
    public var assigneeNames: [String]?
    public var isMyWork: Bool { (workspace == .personal || assignedToMe == true) }
    public var assigneeLabel: String {
        if let names = assigneeNames { return names.isEmpty ? "Unassigned" : names.joined(separator: ", ") }
        return assignedToMe == true ? "Assigned to you" : "Assignee unavailable"
    }
    public var completedAt: Date?
    public var closedFirstSeenAt: Date?
    public var isClosed: Bool { ["completed", "canceled", "duplicate"].contains(statusType) }
    public var awaitingReview: Bool { ["under review","shipped","in review","review"].contains(status.lowercased()) }
    public var priorityName: String { [1:"Urgent",2:"High",3:"Medium",4:"Low"][priority] ?? "Unprioritized" }
    public init(id: String = UUID().uuidString, identifier: String = "LOCAL", title: String, workspace: Workspace = .personal, project: String = "Personal", status: String = "To do", statusType: String = "unstarted", priority: Int = 0, dueDate: String? = nil, updatedAt: Date = Date(), url: String? = nil, detail: String = "") {
        self.id = id; self.identifier = identifier; self.title = title; self.workspace = workspace; self.project = project
        self.status = status; self.statusType = statusType; self.priority = priority; self.dueDate = dueDate
        self.updatedAt = updatedAt; self.url = url; self.detail = detail
    }
}

public struct ItemOverlay: Codable, Equatable {
    public var pinned = false
    public var blocked = false
    public var snoozedUntil: Date?
    public var reviewAfter: Date?
    public var note = ""
    public init() {}
}

public struct Meeting: Codable, Identifiable, Equatable {
    public var id = UUID().uuidString
    public var title = "Untitled meeting"
    public var workspace: Workspace = .linear
    public var date = Date()
    public var transcript = ""
    public var notes = ""
    public var actions = ""
    public var audioFile: String?
    public var audioRecordedAt: Date?
    public var transcriptUpdatedAt: Date?
    public var updatedAt: Date?
    public var segments: [TranscriptSegment]?
    /// Your mic and the meeting audio as separate files, kept (like audioFile, on this Mac only)
    /// so each side can be transcribed with its own speaker label.
    public var voices: VoiceTracks?
    /// The name the transcript uses for the other side ("Others" until you rename it).
    public var otherSpeaker: String?
    public init(title: String = "Untitled meeting") { self.title = title }
    /// Every recording file this meeting points to.
    public var audioFiles: [String] { [audioFile, voices?.me, voices?.others].compactMap { $0 } }
}

public struct VoiceTracks: Codable, Equatable {
    public var me: String
    public var others: String
    /// Seconds the meeting audio started after the mic (negative: before).
    public var othersOffset: Double
    public init(me: String, others: String, othersOffset: Double) { self.me = me; self.others = others; self.othersOffset = othersOffset }
}

public struct TranscriptSegment: Codable, Equatable, Identifiable {
    public var id: Int
    public var start: Double
    public var text: String
    public var end: Double?
    /// SpeakerTranscript.me or .others; nil for a recording without separate tracks.
    public var speaker: Int?
    public init(id: Int, start: Double, text: String, end: Double? = nil, speaker: Int? = nil) {
        self.id = id; self.start = start; self.text = text; self.end = end; self.speaker = speaker
    }
}

public struct PromptCard: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var symbol: String
    public var body: String
    /// Typed shortcut such as ";why". nil means never set (built-ins then get their default); "" means none.
    public var shortcut: String?
    /// The "aim high" paragraph for this prompt. It goes where the body says {{aim}}, or first.
    public var aim: String?
    /// Whether the aim paragraph is included. nil means off.
    public var aimHigh: Bool?
    public init(id: String = UUID().uuidString, title: String, subtitle: String, symbol: String = "sparkles", body: String, shortcut: String? = nil, aim: String? = nil, aimHigh: Bool? = nil) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.symbol = symbol; self.body = body; self.shortcut = shortcut; self.aim = aim; self.aimHigh = aimHigh
    }
    public static let aimToken = "{{aim}}"
    public static let transcriptToken = "{{transcript}}"
    public static let transcriptPlaceholder = "[Paste the meeting transcript here, or name the file it's in.]"
    /// The aim paragraph when it is switched on and not empty.
    public var activeAim: String? {
        guard aimHigh == true, let aim = aim?.trimmingCharacters(in: .whitespacesAndNewlines), !aim.isEmpty else { return nil }
        return aim
    }
    /// The body with {{aim}} filled in (or removed when Aim high is off).
    public var composedBody: String {
        guard body.contains(Self.aimToken) else { return activeAim.map { $0 + "\n\n" + body } ?? body }
        var text = body.replacingOccurrences(of: Self.aimToken, with: activeAim ?? "")
        while text.contains("\n\n\n") { text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        return text
    }
    public func rendered(context: String, transcript: String? = nil) -> String {
        composedBody
            .replacingOccurrences(of: Self.transcriptToken, with: transcript.flatMap { $0.isEmpty ? nil : $0 } ?? Self.transcriptPlaceholder)
            .replacingOccurrences(of: "{{context}}", with: context.isEmpty ? "[Add the task, ticket link, repository, and relevant constraints here.]" : context)
    }
}

public struct PullRequest: Codable, Identifiable, Equatable {
    public var id: String
    public var title: String
    public var repository: String
    public var number: Int
    public var url: String
    public var updatedAt: Date
    public var mergedAt: Date?
    public var reviewRequested: Bool
    public var draft: Bool
    public init(id: String, title: String, repository: String, number: Int, url: String, updatedAt: Date = Date(), reviewRequested: Bool = false, draft: Bool = false) {
        self.id = id; self.title = title; self.repository = repository; self.number = number; self.url = url
        self.updatedAt = updatedAt; self.reviewRequested = reviewRequested; self.draft = draft
    }
}

public struct SyncStamp: Codable, Equatable {
    public var date: Date
    public var label: String
    public var count: Int
    public init(date: Date = Date(), label: String, count: Int) { self.date = date; self.label = label; self.count = count }
}

public struct Preferences: Codable, Equatable {
    public var staleDays = 7
    public var nightStart = 22
    public var nightEnd = 6
    public var timeZone = TimeZone.current.identifier
    public var shiftMode = "Automatic"
    public var refreshMinutes = 15
    /// No longer read: Linear always uses the personal API key. Kept so older state files decode.
    public var linearMode = "Personal API key"
    public var githubUsername = ""
    public var whisperExecutable = "/opt/homebrew/bin/whisper-cli"
    public var whisperModel = ""
    public var transcriptionLanguage = "auto"
    public var includeCreatedTasks = false // Legacy preference; personal queues always require assignment.
    public var audioRetentionDays = 7
    public var streakDates: [String] = []
    public var soundsEnabled = true
    public var offerMeetingRecording = true
    public var captureMode = "Meeting audio + mic"
    public var backupDirectory = ""
    public var backupIncludeAudio = false
    public var backupKeepCount = 7
    public var lastAutoBackup: Date?
    public var sharedDirectory = ""
    public var deviceID = UUID().uuidString
    public var pinPolicy = "Urgent first"
    public var lockAfterMinutes = 5
    /// "Follow shift" switches to the dusk theme during the night shift; "Day" and "Dusk" pin one theme.
    public var appearance = "Follow shift"
    /// A workday can run past midnight.
    public var workdayStart = 14
    public var workdayEnd = 8
    /// Watch typing in other apps for prompt shortcuts. Needs Accessibility access, so it starts off.
    public var typedShortcuts = false
    /// Mirror shortcut prompts as Codex skills on this Mac.
    public var codexSkills = false
    /// Your name on your lines in transcripts. Empty shows "Me".
    public var transcriptName = ""
    /// Global shortcut: tap for the quick bar (record a call, paste a prompt), hold to dictate.
    public var quickBarShortcut = "⌥Space"
    /// Holding the quick-bar shortcut dictates into the app you're in (Ralph's Handy replacement).
    public var holdToDictate = true
    /// One press starts a meeting recording, the next stops it.
    public var meetingShortcut = "⌃⌥⌘M"
    /// High or low reasoning effort for a recommendation.
    public var takeSpeed = "Thorough"
    /// Built-in prompts already put into this library, so a new built-in arrives once. A library
    /// saved before this existed counts as having had `PromptLibrary.original`.
    public var offeredPrompts = PromptLibrary.defaults.map(\.id)
    /// Writes a read-only work snapshot (no transcripts or private notes) for ChatGPT.
    public var agentSnapshot = true
    /// One-time automatic choice of iCloud Drive/Ralph as the shared folder.
    public var cloudFolderOffered = false
    /// Project weights 1–10 (see ProjectWeights). Missing keys fall back to the defaults.
    public var projectWeights = ProjectWeights.defaults
    public init() {}
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone) ?? .current
        return calendar
    }
    static func within(_ hour: Int, from start: Int, to end: Int) -> Bool {
        start == end ? true : start < end ? (hour >= start && hour < end) : (hour >= start || hour < end)
    }
    public func hour(at date: Date) -> Int { calendar.component(.hour, from: date) }
    /// Night shift hours, independent of the manual shift override on Today.
    public func isNight(at date: Date) -> Bool { Self.within(hour(at: date), from: nightStart, to: nightEnd) }
    public func isDusk(at date: Date) -> Bool { appearance == "Dusk" || (appearance == "Follow shift" && isNight(at: date)) }
    public func isWorkHours(at date: Date) -> Bool { Self.within(hour(at: date), from: workdayStart, to: workdayEnd) }
    /// Next occurrence of `hour`:00 strictly after `date`, in the preference time zone.
    public func next(hour target: Int, after date: Date) -> Date {
        calendar.nextDate(after: date, matching: DateComponents(hour: target, minute: 0, second: 0), matchingPolicy: .nextTime) ?? date.addingTimeInterval(86400)
    }
    public func activeWorkspace(at date: Date) -> Workspace? {
        if shiftMode == "All work" { return nil }
        if shiftMode == "Linear" { return .linear }
        if shiftMode == "Personal" { return .personal }
        return isNight(at: date) ? .linear : .personal
    }
}

public struct AppState: Codable, Equatable {
    public var schemaVersion = 2
    public var items: [WorkItem] = []
    public var overlays: [String: ItemOverlay] = [:]
    public var meetings: [Meeting] = []
    public var prompts = PromptLibrary.defaults
    public var pullRequests: [PullRequest] = []
    public var sync: [String: SyncStamp] = [:]
    public var preferences = Preferences()
    public init() {}
    public mutating func replaceItems(_ incoming: [WorkItem], workspace: Workspace) {
        let previous = Dictionary(uniqueKeysWithValues:items.filter { $0.workspace == workspace }.map { ($0.id,$0) })
        items.removeAll { $0.workspace == workspace }
        var seen = Set<String>()
        items.append(contentsOf: incoming.filter { $0.workspace == workspace && seen.insert($0.id).inserted }.map { value in
            var item = value
            if item.updatedAt == .distantPast {
                let old = previous[item.id]
                item.unchangedSince = old.flatMap { item.matchesObservation($0) ? $0.unchangedSince : nil } ?? Date()
            }
            if item.isClosed { item.closedFirstSeenAt = previous[item.id]?.closedFirstSeenAt ?? Date() }
            return item
        })
    }
}

public enum AppError: LocalizedError {
    case message(String)
    public var errorDescription: String? { switch self { case .message(let text): return text } }
}

public enum Dates {
    public static func parse(_ value: String?) -> Date? {
        guard let value else { return nil }
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return format.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
    public static func day(_ value: String, timeZone: String = TimeZone.current.identifier) -> Date? {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = TimeZone(identifier: timeZone); format.dateFormat = "yyyy-MM-dd"; format.isLenient = false
        guard let date = format.date(from: value), format.string(from: date) == value else { return nil }; return date
    }
    public static func dayString(_ date: Date = Date(), timeZone: String = TimeZone.current.identifier) -> String {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: timeZone); format.dateFormat = "yyyy-MM-dd"; return format.string(from: date)
    }
}
