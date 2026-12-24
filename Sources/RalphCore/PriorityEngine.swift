import Foundation

public struct RankedItem: Identifiable {
    public let item: WorkItem
    public let score: Int
    public let reasons: [String]
    public var id: String { item.id }
}

public enum PriorityEngine {
    public static func ranked(_ items: [WorkItem], overlays: [String: ItemOverlay], preferences: Preferences, now: Date = Date()) -> [RankedItem] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: preferences.timeZone) ?? .current
        let today = calendar.startOfDay(for: now)
        return items.filter { $0.isMyWork && !$0.isClosed && !(overlays[$0.id]?.snoozedUntil.map { $0 > now } ?? false) }.map { item in
            let overlay = overlays[item.id] ?? ItemOverlay()
            let weight = preferences.weight(for: item)
            var score = weight * ProjectWeights.pointsPerStep + ([1:100,2:65,3:35,4:10][item.priority] ?? 5)
            var reasons = ["\(item.projectGroupName) weight \(weight)/10", item.priorityName + " source priority"]
            var urgent = item.priority == 1
            if let date = item.dueDate.flatMap({ Dates.day($0, timeZone: preferences.timeZone) }) {
                let days = calendar.dateComponents([.day], from: today, to: date).day ?? 0
                if days < 0 { urgent = true; score += 140; reasons.append("Overdue by \(-days) day\(days == -1 ? "" : "s")") }
                else if days == 0 { score += 90; reasons.append("Due today") }
                else if days <= 2 { score += 50; reasons.append("Due within 2 days") }
            }
            if item.workspace == preferences.activeWorkspace(at: now) { score += 25; reasons.append("Matches your current shift") }
            let waiting = ["under review","shipped","in review","review"].contains(item.status.lowercased())
            if waiting {
                // Sized against project weights (30/step): waiting work ranks after work you can move.
                score -= 250; reasons.append("Awaiting review or follow-up")
            } else if item.statusType == "started" { score += 15; reasons.append("Already in progress") }
            if overlay.pinned { score += 1000; reasons.insert("Pinned by you", at: 0) }
            // Work already handed to reviewers can't be moved by you, so it never interrupts the shift.
            // It stays open and visible; it just doesn't take "Up next".
            // Urgency is relative to the project: only projects weighted 7+ may interrupt.
            if urgent && !waiting && preferences.pinPolicy == "Urgent first" {
                if weight >= ProjectWeights.interruptAt { score += 2000; reasons.insert("Urgent / overdue can interrupt this shift", at:0) }
                else { reasons.append("Marked urgent, but \(item.projectGroupName) (weight \(weight)) doesn't interrupt") }
            }
            if overlay.blocked { score -= 10000; reasons.append("Waiting on a blocker") }
            return RankedItem(item: item, score: score, reasons: reasons)
        }.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.item.updatedAt != $1.item.updatedAt { return $0.item.updatedAt > $1.item.updatedAt }
            return $0.id < $1.id
        }
    }
}
