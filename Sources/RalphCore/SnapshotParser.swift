import Foundation

public struct ImportedSnapshot {
    public var items: [WorkItem]?
    public var fetchedAt: Date?
    public init(items: [WorkItem]? = nil, fetchedAt: Date? = nil) {
        self.items = items; self.fetchedAt = fetchedAt
    }
}

public enum SnapshotParser {
    public static func parse(_ data: Data, workspace: Workspace) throws -> ImportedSnapshot {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AppError.message("Expected a JSON object containing tasks.") }
        if object["hasNextPage"] as? Bool == true || object["nextCursor"] is String {
            throw AppError.message("This is only one page of results. Import a complete snapshot so existing tasks aren't lost.")
        }
        var result = ImportedSnapshot(fetchedAt: Dates.parse(object["fetchedAt"] as? String))
        if let array = (object["tasks"] ?? object["issues"]) as? [[String: Any]] {
            result.items = try array.map { try item($0, workspace: workspace) }
            guard Set(result.items!.map(\.id)).count == result.items!.count else { throw AppError.message("Duplicate task IDs in snapshot.") }
        }
        guard result.items != nil else { throw AppError.message("No tasks array found.") }
        return result
    }
    public static func item(_ object: [String: Any], workspace: Workspace) throws -> WorkItem {
        let identity = workspace == .linear ? (object["identifier"] ?? object["id"]) : object["id"]
        guard let rawID = string(identity), !rawID.isEmpty, let title = object["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AppError.message("Every task needs a stable id and a title.")
        }
        let priorityObject = object["priority"] as? [String: Any]
        let priority = (object["priority"] as? Int) ?? (priorityObject?["value"] as? Int) ?? priorityNumber(object["priority"] as? String)
        guard (0...4).contains(priority) else { throw AppError.message("Priority must be 0–4.") }
        let state = object["state"] as? [String: Any]
        let status = (object["status"] as? String) ?? (state?["name"] as? String) ?? "To do"
        let type = (object["statusType"] as? String) ?? (state?["type"] as? String) ?? statusType(status)
        let due = object["dueDate"] as? String
        if let due, Dates.day(due) == nil { throw AppError.message("Invalid due date for \(rawID); expected YYYY-MM-DD.") }
        let project = (object["project"] as? String) ?? ((object["project"] as? [String: Any])?["name"] as? String) ?? "No project"
        let prefix = workspace == .linear ? "linear" : "local"
        var item = WorkItem(id: "\(prefix):\(rawID)", identifier: object["identifier"] as? String ?? rawID, title: title, workspace: workspace, project: project, status: status, statusType: type, priority: priority, dueDate: due, updatedAt: Dates.parse(object["updatedAt"] as? String) ?? .distantPast, url: object["url"] as? String, detail: object["description"] as? String ?? "")
        item.assignedToMe = object["assignedToMe"] as? Bool
        item.createdByMe = object["createdByMe"] as? Bool
        item.assigneeNames = object["assigneeNames"] as? [String]
        item.completedAt = Dates.parse(object["completedAt"] as? String) ?? Dates.parse(object["canceledAt"] as? String)
        return item
    }
    public static func string(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.stringValue }
        return nil
    }
    public static func priorityNumber(_ value: String?) -> Int {
        switch value?.lowercased() { case "urgent", "critical": return 1; case "high": return 2; case "medium", "normal": return 3; case "low": return 4; default: return 0 }
    }
    public static func statusType(_ value: String) -> String {
        switch value.lowercased().replacingOccurrences(of: "_", with: " ") {
        case "done", "completed", "closed", "recently done": return "completed"
        case "canceled", "cancelled": return "canceled"
        case "in progress", "in review", "review", "started": return "started"
        case "backlog": return "backlog"
        default: return "unstarted"
        }
    }
}

import CoreFoundation
