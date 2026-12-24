import Foundation

/// A read-only picture of the user's own queue, written for an AI assistant (ChatGPT) to judge.
/// It never contains transcripts, meeting notes, private task notes, ticket
/// descriptions or credentials. Ownership rules match Today: assigned work plus local tasks.
public struct AgentSnapshot: Codable, Equatable {
    public struct Task: Codable, Equatable {
        public var rank: Int
        public var id: String
        public var identifier: String
        public var title: String
        public var workspace: String
        public var product: String
        public var status: String
        public var statusType: String?
        public var priority: String
        /// Project weight 1–10.
        public var weight: Int
        public var due: String?
        public var url: String?
        public var score: Int
        public var reasons: [String]
        public var pinned: Bool
        public var blocked: Bool
        public var awaitingReview: Bool
        public var assignees: String
    }
    public struct PR: Codable, Equatable {
        public var title: String
        public var repository: String
        public var number: Int
        public var url: String
        public var reviewRequested: Bool
        public var draft: Bool
    }
    public struct Source: Codable, Equatable {
        public var name: String
        public var label: String
        public var count: Int
        public var at: Date
    }
    public struct Shift: Codable, Equatable {
        public var timeZone: String
        public var localTime: String
        public var night: Bool
        public var nightHours: String
        public var workday: String
        public var boost: String
        public var mode: String
    }
    public var schemaVersion = 1
    public var generatedAt: Date
    public var device: String
    public var appVersion: String
    public var shift: Shift
    public var focus: String?
    /// Project weights in effect, by display name.
    public var weights: [String: Int]
    public var counts: [String: Int]
    public var queue: [Task]
    public var pullRequests: [PR]
    public var sources: [Source]
    public var problems: [String]

    public static func build(state: AppState, now: Date = Date(), device: String, appVersion: String, focusID: String? = nil, focusEnds: Date? = nil, problems: [String: String] = [:]) -> AgentSnapshot {
        let p = state.preferences
        let ranked = PriorityEngine.ranked(state.items, overlays: state.overlays, preferences: p, now: now)
        let queue = ranked.enumerated().map { index, rank -> Task in
            let item = rank.item, overlay = state.overlays[item.id] ?? ItemOverlay()
            return Task(rank: index + 1, id: item.id, identifier: item.identifier, title: item.title, workspace: item.workspace.displayName,
                        product: item.projectGroupName, status: item.status, statusType: item.statusType, priority: item.priorityName, weight: p.weight(for: item), due: item.dueDate, url: item.url,
                        score: rank.score, reasons: rank.reasons, pinned: overlay.pinned, blocked: overlay.blocked,
                        awaitingReview: item.awaitingReview, assignees: item.assigneeLabel)
        }
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: p.timeZone); format.dateFormat = "yyyy-MM-dd HH:mm"
        let hours = { (a: Int, b: Int) in String(format: "%02d:00–%02d:00", a, b) }
        let mode = p.shiftMode
        let shift = Shift(timeZone: p.timeZone, localTime: format.string(from: now), night: p.isNight(at: now),
                          nightHours: hours(p.nightStart, p.nightEnd), workday: hours(p.workdayStart, p.workdayEnd),
                          boost: p.activeWorkspace(at: now)?.displayName ?? "All work", mode: mode)
        var focus: String?
        if let focusID, let item = state.items.first(where: { $0.id == focusID }) {
            focus = "\(item.identifier) \(item.title)" + (focusEnds.map { " until " + format.string(from: $0) } ?? "")
        }
        let mine = state.items.filter(\.isMyWork)
        let cutoff = now.addingTimeInterval(-7 * 86400)
        var counts: [String: Int] = [:]
        counts["open"] = queue.count
        counts["inProgress"] = queue.filter { $0.statusType == "started" && !$0.awaitingReview }.count
        counts["awaitingReview"] = queue.filter(\.awaitingReview).count
        counts["blocked"] = queue.filter(\.blocked).count
        counts["pinned"] = queue.filter(\.pinned).count
        counts["snoozed"] = mine.filter { item -> Bool in
            guard !item.isClosed, let until = state.overlays[item.id]?.snoozedUntil else { return false }
            return until > now
        }.count
        counts["closedLast7Days"] = mine.filter { item -> Bool in
            let closedAt: Date = item.completedAt ?? item.closedFirstSeenAt ?? .distantPast
            return item.isClosed && closedAt >= cutoff
        }.count
        counts["reviewRequests"] = state.pullRequests.filter(\.reviewRequested).count
        let prs = state.pullRequests.map { PR(title: $0.title, repository: $0.repository, number: $0.number, url: $0.url, reviewRequested: $0.reviewRequested, draft: $0.draft) }
        let names = ["Linear": "Linear", "GitHub": "GitHub"]
        let sources = names.keys.sorted().compactMap { key in state.sync[key].map { Source(name: names[key]!, label: $0.label, count: $0.count, at: $0.date) } }
        // Backup and storage errors can name private paths or amounts; only work-source problems are shared.
        let shareable = ["Linear", "GitHub"]
        let problemList = problems.filter { shareable.contains($0.key) }.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }
        let weights = Dictionary(uniqueKeysWithValues: ProjectWeights.rows(for: state.items).map { ($0.key.hasPrefix("project:") ? "Linear / " + $0.name : $0.name, p.projectWeights[$0.key] ?? ProjectWeights.defaults[$0.key] ?? p.projectWeights["linear"] ?? 10) })
        return AgentSnapshot(generatedAt: now, device: device, appVersion: appVersion, shift: shift, focus: focus, weights: weights, counts: counts,
                             queue: queue, pullRequests: prs, sources: sources, problems: problemList)
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601; return encoder
    }
    /// Content identity without the timestamp, so unchanged queues don't churn iCloud.
    public var fingerprint: Data {
        var copy = self; copy.generatedAt = Date(timeIntervalSince1970: 0); copy.shift.localTime = ""
        return (try? Self.encoder().encode(copy)) ?? Data()
    }

    public func markdown(take: JudgeTake? = nil, takeStatus: TakeStatus? = nil) -> String {
        func clean(_ text: String) -> String { text.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ") }
        var lines = [
            "# Ralph — what to work on now", "",
            "Generated \(shift.localTime) (\(shift.timeZone)) on \(device) · Ralph \(appVersion)",
            "Shift: \(shift.night ? "night shift" : "outside night shift") (night \(shift.nightHours), work day \(shift.workday)). Ranking boost: \(shift.boost) (\(shift.mode)).",
            "Focus: \(focus ?? "none")",
            "Project weights (1–10): " + weights.keys.sorted().map { "\($0) \(weights[$0] ?? 5)" }.joined(separator: " · ") + ". Urgent/overdue only interrupts at weight 7+.",
            "Open \(counts["open"] ?? 0) · in progress \(counts["inProgress"] ?? 0) · awaiting review \(counts["awaitingReview"] ?? 0) · blocked \(counts["blocked"] ?? 0) · pinned \(counts["pinned"] ?? 0) · snoozed \(counts["snoozed"] ?? 0) · review requests \(counts["reviewRequests"] ?? 0)",
            "", "Read-only. Assigned work and local tasks only — no transcripts, private notes or descriptions. Open the ticket URL for detail.", ""
        ]
        if let take {
            lines += ["## Current take on screen", "", "\(take.headline) — written \(Self.local(take.writtenAt, shift.timeZone)), status: \(takeStatus.map { "\($0)" } ?? "unknown")", ""]
        }
        lines += ["## Ralph's ranking (deterministic)", ""]
        for task in queue.prefix(12) {
            var flags: [String] = []
            if task.pinned { flags.append("pinned") }; if task.blocked { flags.append("BLOCKED") }; if task.awaitingReview { flags.append("awaiting review") }
            lines.append("\(task.rank). **\(task.identifier)** \(clean(task.title))")
            lines.append("   \(task.workspace) / \(task.product) (weight \(task.weight)) · \(task.status) · \(task.priority)\(task.due.map { " · due \($0)" } ?? "")\(flags.isEmpty ? "" : " · " + flags.joined(separator: ", ")) · id `\(task.id)`")
            lines.append("   Why: \(task.reasons.joined(separator: "; "))")
            if let url = task.url { lines.append("   \(url)") }
        }
        if queue.count > 12 {
            lines += ["", "## Rest of the open queue (\(queue.count - 12))", "", "| # | Ticket | Title | Where | Weight | Status | Priority | Due | Flags |", "|---|---|---|---|---|---|---|---|---|"]
            for task in queue.dropFirst(12).prefix(300) {
                let flags = [task.pinned ? "pinned" : nil, task.blocked ? "blocked" : nil, task.awaitingReview ? "review" : nil].compactMap { $0 }.joined(separator: ", ")
                lines.append("| \(task.rank) | \(task.identifier) | \(clean(task.title)) | \(task.workspace) / \(clean(task.product)) | \(task.weight) | \(task.status) | \(task.priority) | \(task.due ?? "") | \(flags) |")
            }
            if queue.count > 312 { lines += ["", "…\(queue.count - 312) more in now.json"] }
        }
        if queue.isEmpty { lines.append("Nothing assigned and open.") }
        lines += ["", "## Pull requests", ""]
        let reviews = pullRequests.filter(\.reviewRequested), mine = pullRequests.filter { !$0.reviewRequested }
        lines += reviews.isEmpty ? ["- No review requests."] : reviews.map { "- Review requested: \(clean($0.title)) (\($0.repository)#\($0.number)) \($0.url)" }
        lines += mine.map { "- Yours\($0.draft ? ", draft" : ""): \(clean($0.title)) (\($0.repository)#\($0.number)) \($0.url)" }
        lines += ["", "## Sources", ""] + (sources.isEmpty ? ["- No live reads yet."] : sources.map { "- \($0.name): \($0.label) · \($0.count) items · \(Self.local($0.at, shift.timeZone))" })
        if !problems.isEmpty { lines += ["", "## Problems", ""] + problems.map { "- \($0)" } }
        lines += ["", "## Leave a take", "", "See README.md in this folder. Write take.json; it shows on Today as “ChatGPT's take” until the next \(shift.workday.suffix(5)).", ""]
        return lines.joined(separator: "\n")
    }
    static func local(_ date: Date, _ zone: String) -> String {
        let format = DateFormatter(); format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: zone); format.dateFormat = "MMM d HH:mm"; return format.string(from: date)
    }
}

/// "ChatGPT's take": an optional, untrusted, display-only judgment written by an assistant.
/// It can never change tickets, pins or ranking. Ralph shows it as text next to its own pick.
public struct JudgeTake: Codable, Equatable {
    public var version: Int
    public var writtenAt: Date
    public var author: String?
    public var headline: String
    public var pick: String?
    public var reasons: [String]
    public var order: [String]?
    public init(writtenAt: Date, headline: String, pick: String? = nil, reasons: [String] = [], order: [String]? = nil, author: String? = "ChatGPT") {
        self.version = 1; self.writtenAt = writtenAt; self.headline = headline; self.pick = pick; self.reasons = reasons; self.order = order; self.author = author
    }
    public var displayAuthor: String {
        switch author {
        case "ChatGPT", "Codex": return "ChatGPT"
        case "Claude": return "Claude"
        default: return "Assistant"
        }
    }
    public static func decode(_ data: Data) throws -> JudgeTake {
        guard data.count <= 64 * 1024 else { throw AppError.message("Take file is too large.") }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = Dates.parse(text) else { throw AppError.message("Take date must be ISO 8601.") }
            return date
        }
        let take = try decoder.decode(JudgeTake.self, from: data)
        let headline = take.headline.trimmingCharacters(in: .whitespacesAndNewlines)
        guard take.version == 1, (1...240).contains(headline.count), take.reasons.count <= 8, take.reasons.allSatisfy({ $0.count <= 400 }),
              (take.author ?? "").count <= 40, (take.pick ?? "").count <= 200, (take.order ?? []).count <= 60 else {
            throw AppError.message("Take file doesn't match the expected format.")
        }
        return take
    }
    /// A take covers one work day: it lasts until the next work-day end (08:00 by default).
    public func expiry(_ p: Preferences) -> Date { p.next(hour: p.workdayEnd, after: writtenAt) }
    /// A take written before the night shift is flagged when the shift starts, because Linear joins the ranking.
    public func shiftChange(_ p: Preferences) -> Date? {
        guard !p.isNight(at: writtenAt) else { return nil }
        let start = p.next(hour: p.nightStart, after: writtenAt)
        return start < expiry(p) ? start : nil
    }
    public func pickedItem(in items: [WorkItem]) -> WorkItem? {
        guard let pick else { return nil }
        return items.first { $0.id == pick } ?? items.first { $0.identifier.caseInsensitiveCompare(pick) == .orderedSame }
    }
    public func status(now: Date, preferences p: Preferences, items: [WorkItem]) -> TakeStatus {
        if now >= expiry(p) || writtenAt > now.addingTimeInterval(300) { return .expired }
        if pick != nil {
            guard let item = pickedItem(in: items), item.isMyWork, !item.isClosed else { return .pickClosed }
        }
        if let change = shiftChange(p), now >= change { return .shiftChanged }
        return .fresh
    }
}

public enum TakeStatus: String, Equatable { case fresh, shiftChanged, pickClosed, expired }

public enum AgentFiles {
    public static func localFolder(_ root: URL) -> URL { root.appendingPathComponent("agent", isDirectory: true) }
    public static func sharedFolder(_ shared: URL) -> URL { shared.appendingPathComponent("Agent", isDirectory: true) }
    public static func takeURLs(localRoot: URL, sharedRoot: URL?) -> [URL] {
        [localFolder(localRoot).appendingPathComponent("take.json")] + (sharedRoot.map { [sharedFolder($0).appendingPathComponent("take.json")] } ?? [])
    }
    /// Stable, filename-safe device label, e.g. "Desk-Mac-1A2B3C".
    public static func deviceLabel(name: String, deviceID: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let words = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " }
        let base = String(words).split(separator: " ").joined(separator: "-")
        return String((base.isEmpty ? "Mac" : base).prefix(40)) + "-" + String(deviceID.prefix(6)).uppercased()
    }
    public static func newestTake(localRoot: URL, sharedRoot: URL?) -> JudgeTake? {
        if let sharedRoot { CloudDrive.requestDownloads(in: sharedFolder(sharedRoot)) }
        return takeURLs(localRoot: localRoot, sharedRoot: sharedRoot).compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JudgeTake.decode($0) }
        }.max { $0.writtenAt < $1.writtenAt }
    }
    /// Writes now.md/now.json locally (0600) and, when the shared folder is reachable, under Agent/Macs/<device>/.
    @discardableResult
    public static func write(_ snapshot: AgentSnapshot, markdown: String, localRoot: URL, sharedRoot: URL?, deviceLabel: String) throws -> [URL] {
        let fm = FileManager.default
        let json = try AgentSnapshot.encoder().encode(snapshot), md = Data(markdown.utf8), readme = Data(Self.readme.utf8)
        var written: [URL] = []
        func put(_ data: Data, _ url: URL, onlyIfChanged: Bool = false) throws {
            if onlyIfChanged, (try? Data(contentsOf: url)) == data { return }
            try data.write(to: url, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            written.append(url)
        }
        let local = localFolder(localRoot)
        try fm.createDirectory(at: local, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try put(json, local.appendingPathComponent("now.json")); try put(md, local.appendingPathComponent("now.md"))
        try put(readme, local.appendingPathComponent("README.md"), onlyIfChanged: true)
        if let sharedRoot, fm.fileExists(atPath: sharedRoot.path) {
            let shared = sharedFolder(sharedRoot), mac = shared.appendingPathComponent("Macs", isDirectory: true).appendingPathComponent(deviceLabel, isDirectory: true)
            try fm.createDirectory(at: mac, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try put(json, mac.appendingPathComponent("now.json")); try put(md, mac.appendingPathComponent("now.md"))
            try put(readme, shared.appendingPathComponent("README.md"), onlyIfChanged: true)
        }
        return written
    }

    public static let readme = """
    # Ralph agent folder

    Ralph writes a read-only snapshot of your queue here so an assistant (ChatGPT) can judge what to work on now.

    ## Files

    - `now.md` — human/LLM-readable ranking, shift context, PRs, sources. Read this first.
    - `now.json` — the same data, structured (`schemaVersion` 1). `queue[].id` is the id to use in a take.
    - Shared iCloud folder: `Agent/Macs/<mac>/now.md`. Several Macs may write; use the newest `generatedAt`.
    - `take.json` — optional, written by the assistant (see below), either in a Codex session or by Ralph's
      "Ask ChatGPT" button, which runs Codex with your ChatGPT sign-in and saves the checked answer here.

    Snapshots include only work assigned to you plus local tasks. They never include meeting
    transcripts, private notes, ticket descriptions, recordings or credentials. Open the ticket URL for details.

    ## Leaving a take ("ChatGPT's take" on Today)

    Write `take.json` in the shared `Agent/` folder when it exists (both Macs see it), otherwise in the local
    `agent/` folder. Ralph shows only the newest valid take. It is display-only: it never edits tickets,
    pins or Ralph's own ranking.

    ```json
    {
      "version": 1,
      "writtenAt": "2026-11-20T23:10:00+05:00",
      "author": "ChatGPT",
      "headline": "Finish ENG-128 before the review",
      "pick": "<queue[].id or ticket identifier>",
      "reasons": ["Due today and already in progress", "Blocks the review request on #128"],
      "order": ["<id>", "<id>"]
    }
    ```

    Limits: headline ≤ 240 characters, ≤ 8 reasons (≤ 400 characters each), ≤ 60 ids in `order`.

    You work several tickets at once, so there is no single "current task". `pick` is what to take on
    next. `order` ranks everything in progress (queue rows whose status is started and not awaiting review):
    Today lists In progress in exactly that order, with `pick` first. Rows left out of `order` follow in
    Ralph's own priority order.

    ## How to judge

    Urgency is relative to the project. Use the weights, current shift, blockers and deadlines
    in the snapshot. Work awaiting a reviewer belongs outside the in-progress list.
    Give a concrete reason for the next task you recommend.

    ## How long a take lasts

    The workday and shift times are in the snapshot.
    A take expires at the next workday end. Ralph flags it if the night shift starts
    or the chosen task closes or is reassigned. A newer take replaces an older one.
    """
}
