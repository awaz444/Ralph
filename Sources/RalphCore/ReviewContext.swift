import Foundation

/// Tracker text stays in the current scan. Never copy it into the work item,
/// the shared snapshot or the persisted review.
struct ReviewContext {
    var detail: String
    var evidence: [AuditEvidence] = []
    var gaps: [String] = []
    var lastComment: Date?

    static func clipped(_ raw: String) -> String {
        let clean = TicketAudit.scrub(raw)
        // Acceptance criteria and signatures often appear at the end.
        if clean.count <= 4800 { return clean }
        return String(clean.prefix(2600)) + "\n[…]\n" + String(clean.suffix(2100))
    }

    mutating func addComments(_ comments: [[String:Any]], url: String) {
        let entries = comments.compactMap { comment -> (Date,String)? in
            guard comment["internal"] as? Bool != true,
                  let date = Dates.parse((comment["at"] ?? comment["updatedAt"]) as? String),
                  let body = comment["body"] as? String else { return nil }
            return (date, String(TicketAudit.scrub(body).prefix(750)))
        }.sorted { $0.0 > $1.0 }.prefix(6)
        guard let first = entries.first else { return }
        lastComment = first.0
        let iso = ISO8601DateFormatter()
        let text = entries.map { iso.string(from:$0.0) + " " + $0.1 }.joined(separator:"\n")
        evidence.append(.init(label:"Recent ticket comments",excerpt:text,url:url,code:false,discussion:true))
    }
}

extension TicketAudit {
    private static let commentsQuery = """
    query TicketContext($id:String!) {
      issue(id:$id) {
        id identifier title description url archivedAt state { name } assignee { isMe }
        comments(first:6,orderBy:updatedAt) { nodes { updatedAt body } }
      }
    }
    """

    func discussion(_ item: WorkItem) async -> ReviewContext {
        var context = ReviewContext(detail:ReviewContext.clipped(item.detail))
        do {
            switch item.workspace {
            case .personal: return context
            case .linear:
                guard let key = linearToken, let id = item.linearID, UUID(uuidString:id) != nil else {
                    context.gaps.append("Live ticket discussion unavailable.")
                    return context
                }
                let data = try await LinearCompletion.transport(key)(Self.commentsQuery,["id":id])
                guard let json = try JSONSerialization.jsonObject(with:data) as? [String:Any], json["errors"] == nil,
                      let root = json["data"] as? [String:Any], let issue = root["issue"] as? [String:Any],
                      issue["id"] as? String == id, issue["identifier"] as? String == item.identifier,
                      issue["title"] as? String == item.title, issue["archivedAt"] is NSNull,
                      (issue["assignee"] as? [String:Any])?["isMe"] as? Bool == true,
                      (issue["state"] as? [String:Any])?["name"] as? String == item.status,
                      let url = issue["url"] as? String, url.hasPrefix("https://linear.app/"),
                      let comments = (issue["comments"] as? [String:Any])?["nodes"] as? [[String:Any]] else {
                    context.gaps.append("Refresh Linear to verify this ticket.")
                    return context
                }
                context.detail = ReviewContext.clipped(issue["description"] as? String ?? item.detail)
                context.addComments(comments,url:url)
            }
        } catch { context.gaps.append("Couldn’t read recent ticket activity.") }
        return context
    }
}
