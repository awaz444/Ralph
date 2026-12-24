import Foundation

public struct TicketReview: Identifiable, Equatable {
    public var id: String { item.id }
    public let item: WorkItem
    public let days: Int
    public let since: Date
    public let observed: Bool
    public let openPR: PullRequest?
    public let mergedPR: PullRequest?

    /// Match whole Linear keys in titles. ENG-5 must not match ENG-50 or MYENG-5.
    private static let ticketKey = try! NSRegularExpression(pattern:#"(?i)(?<![A-Z0-9])[A-Z][A-Z0-9]*-[0-9]+(?![A-Z0-9])"#)
    private static func index(_ prs: [PullRequest]) -> [String:PullRequest] {
        var result = [String:PullRequest]()
        for pr in prs {
            let text = pr.title as NSString
            for match in ticketKey.matches(in:pr.title,range:NSRange(location:0,length:text.length)) {
                let key = text.substring(with:match.range).uppercased()
                if result[key] == nil || result[key]!.updatedAt < pr.updatedAt { result[key] = pr }
            }
        }
        return result
    }

    public static func candidates(in state: AppState, now: Date, merged:[PullRequest] = []) -> [TicketReview] {
        let openByKey = index(state.pullRequests), mergedByKey = index(merged)
        let limit = max(1,state.preferences.staleDays)
        var reviews = [TicketReview]()
        for item in state.items where item.isMyWork && !item.isClosed && item.workspace != .personal {
            let overlay = state.overlays[item.id] ?? ItemOverlay()
            guard !overlay.blocked, (overlay.snoozedUntil ?? .distantPast) <= now,
                  (overlay.reviewAfter ?? .distantPast) <= now else { continue }
            let observed = item.updatedAt == .distantPast
            guard let date = observed ? item.unchangedSince : item.updatedAt, date <= now, date > .distantPast else { continue }
            let days = Int(now.timeIntervalSince(date) / 86400)
            let key = item.identifier.uppercased()
            let titleMatch = item.workspace == .linear ? openByKey[key] : nil
            let linked = item.workspace == .linear ? mergedByKey[key] : nil
            let direct = item.linkedPRs ?? []
            let open = direct.first { $0.mergedAt == nil } ?? titleMatch
            let directMerge = direct.filter { $0.mergedAt != nil }.max { $0.updatedAt < $1.updatedAt }
            // A title-only match older than the latest ticket edit is weak evidence.
            let mergedPR = directMerge ?? linked.flatMap { ($0.mergedAt ?? .distantPast) >= date ? $0 : nil }
            guard days >= limit || (mergedPR != nil && open == nil) else { continue }
            reviews.append(TicketReview(item:item,days:days,since:date,observed:observed,openPR:open,mergedPR:mergedPR))
        }
        return reviews.sorted { ($0.tier, $0.since, $0.id) < ($1.tier, $1.since, $1.id) }
    }
    private var tier: Int {
        if openPR != nil { return 4 }
        if mergedPR != nil { return 0 }
        if item.awaitingReview { return 2 }
        return item.statusType == "started" ? 1 : 3
    }
}

extension WorkItem {
    func matchesObservation(_ previous: WorkItem) -> Bool {
        id == previous.id && title == previous.title && status == previous.status &&
        statusType == previous.statusType && priority == previous.priority && dueDate == previous.dueDate &&
        assignedToMe == previous.assignedToMe && detail == previous.detail
    }
}

extension GitHubService {
    /// Only requested while reviewing tickets. Never place private merged PRs in the agent snapshot.
    public static func recentMerges(token:String,username:String) async throws -> [PullRequest] {
        guard username.range(of:"^[A-Za-z0-9-]{1,39}$", options:.regularExpression) != nil else {
            throw AppError.message("Check your GitHub username.")
        }
        var url = URLComponents(string:"https://api.github.com/search/issues")!
        url.queryItems = [URLQueryItem(name:"q",value:"is:pr is:merged author:\(username) sort:updated-desc"),
                          URLQueryItem(name:"per_page",value:"100")]
        let data = try await HTTP.request(url:url.url!,token:"Bearer " + token,headers:["Accept":"application/vnd.github+json"]).0
        return try parseMerges(data)
    }
    static func parseMerges(_ data: Data) throws -> [PullRequest] {
        guard let root = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              root["incomplete_results"] as? Bool == false, let rows = root["items"] as? [[String:Any]] else {
            throw AppError.message("GitHub returned an incomplete result.")
        }
        return rows.compactMap { row -> PullRequest? in
            guard let title = row["title"] as? String, let id = SnapshotParser.string(row["id"]),
                  let pr = row["pull_request"] as? [String:Any], let merged = Dates.parse(pr["merged_at"] as? String),
                  let number = row["number"] as? Int, let url = row["html_url"] as? String, url.hasPrefix("https://github.com/"),
                  let repo = row["repository_url"] as? String else { return nil }
            var result = PullRequest(id:id,title:title,repository:repo.replacingOccurrences(of:"https://api.github.com/repos/",with:""),
                                     number:number,url:url,updatedAt:merged)
            result.mergedAt = merged
            return result
        }
    }
}

extension LinearService {
    /// Keep just GitHub PR display fields. Linear attachment metadata can include unrelated details.
    static func pullRequests(_ node: [String:Any]) -> [PullRequest]? {
        guard let connection = node["attachments"] as? [String:Any],
              let rows = connection["nodes"] as? [[String:Any]] else { return nil }
        return rows.compactMap { attachment in
            guard let link = attachment["url"] as? String, let url = URL(string:link),
                  url.scheme == "https", url.host == "github.com", url.user == nil, url.password == nil,
                  url.pathComponents.count == 5, url.pathComponents[3] == "pull", let number = Int(url.pathComponents[4]),
                  let metadata = attachment["metadata"] as? [String:Any],
                  let status = (metadata["status"] as? String)?.lowercased(), ["open","merged"].contains(status),
                  let updated = Dates.parse(metadata["updatedAt"] as? String) else { return nil }
            var pr = PullRequest(id:link,title:metadata["title"] as? String ?? "Linked pull request",
                                 repository:url.pathComponents[1...2].joined(separator:"/"),number:number,
                                 url:link,updatedAt:updated,draft:metadata["draft"] as? Bool ?? false)
            if status == "merged" {
                guard let date = Dates.parse(metadata["mergedAt"] as? String) else { return nil }
                pr.mergedAt = date
            }
            return pr
        }
    }
}
