import Foundation

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

public enum HTTP {
    public static func endpoint(_ value: String) throws -> URL {
        guard let url = URL(string: value), let host = url.host, url.user == nil, url.password == nil,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1", "::1"].contains(host)) else {
            throw AppError.message("Use an HTTPS endpoint, or HTTP on localhost for a local bridge.")
        }; return url
    }
    public static func request(url: URL, token: String?, body: Any? = nil, headers: [String:String] = [:], responseID: Int? = nil) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url); request.timeoutInterval = 45
        request.httpMethod = body == nil ? "GET" : "POST"
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty { request.setValue(token, forHTTPHeaderField: "Authorization") }
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 45; configuration.timeoutIntervalForResource = 90
        let session = URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        guard let response = response as? HTTPURLResponse else { throw AppError.message("No HTTP response received.") }
        guard (200...299).contains(response.statusCode) else {
            if response.statusCode == 400, let message = try? await errorMessage(bytes) { throw AppError.message(message) }
            if response.statusCode == 401 { throw AppError.message("Access expired or was rejected. Reconnect in Settings; your cached data is still available.") }
            if response.statusCode == 403 { throw AppError.message("This connection doesn't have permission to read the requested data.") }
            if response.statusCode == 429 { throw AppError.message("The service is rate limiting requests. Try again later.") }
            throw AppError.message("Service returned HTTP \(response.statusCode). Cached data was kept.")
        }
        if response.statusCode == 202 || response.statusCode == 204 { return (Data(), response) }
        let maximum = 20 * 1024 * 1024
        if response.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true {
            var event = "", count = 0
            for try await line in bytes.lines {
                try Task.checkCancellation(); count += line.utf8.count
                guard count < maximum else { throw AppError.message("The service response exceeded 20 MB.") }
                if line.hasPrefix("data:") {
                    event += String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces) + "\n"
                    if let data = event.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data) as? [String:Any],
                       responseID == nil || (object["id"] as? Int) == responseID { return (data, response) }
                } else if line.isEmpty { event = "" }
            }
            throw AppError.message("The event stream closed before its response arrived.")
        }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > maximum { throw AppError.message("The service response exceeded 20 MB.") }
        }
        return (data, response)
    }
    /// The first error message in a small JSON error body (GraphQL `errors[0].message`, or `error`).
    private static func errorMessage(_ bytes: URLSession.AsyncBytes) async throws -> String? {
        var data = Data()
        for try await byte in bytes { data.append(byte); if data.count > 16_384 { return nil } }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String:Any] else { return nil }
        let text = ((object["errors"] as? [[String:Any]])?.first?["message"] as? String) ?? (object["error"] as? String)
        return text.map { "The service rejected the request: " + String($0.prefix(300)) }
    }
}

public actor MCPClient {
    private let endpoint: URL
    private let token: String
    private var sessionID: String?
    private var version = "2025-06-18"
    private var requestID = 0
    private var initialized = false
    public init(endpoint: URL, token: String) { self.endpoint = endpoint; self.token = token }
    private func rpc(_ method: String, params: [String:Any], notification: Bool = false) async throws -> [String:Any] {
        requestID += 1
        var body: [String:Any] = ["jsonrpc":"2.0", "method":method, "params":params]
        if !notification { body["id"] = requestID }
        var headers = ["MCP-Protocol-Version": version]
        if let sessionID { headers["Mcp-Session-Id"] = sessionID }
        let (data, response) = try await HTTP.request(url: endpoint, token: "Bearer " + token, body: body, headers: headers, responseID: requestID)
        if let id = response.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionID = id }
        if notification { return [:] }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String:Any] else { throw AppError.message("Invalid MCP response.") }
        if let error = object["error"] as? [String:Any] { throw AppError.message("MCP: \(error["message"] as? String ?? "Request failed")") }
        guard let result = object["result"] as? [String:Any] else { throw AppError.message("MCP result is missing.") }
        return result
    }
    private func initialize() async throws {
        if initialized { return }
        let result = try await rpc("initialize", params: ["protocolVersion":version,"capabilities":[:],"clientInfo":["name":"LocalCompanion","version":"0.2.0"]])
        version = result["protocolVersion"] as? String ?? version
        _ = try await rpc("notifications/initialized", params: [:], notification: true)
        initialized = true
    }
    public func readTool(_ name: String, arguments: [String:Any]) async throws -> [String:Any] {
        // An explicit, code-reviewed read allowlist. No arbitrary tools, prompts, or remote mutations.
        guard endpoint.host == "mcp.linear.app", name == "list_issues" else {
            throw AppError.message("This MCP tool is outside the app's read-only allowlist.")
        }
        try await initialize()
        let result = try await rpc("tools/call", params: ["name":name,"arguments":arguments])
        if result["isError"] as? Bool == true {
            let message = ((result["content"] as? [[String:Any]])?.first?["text"] as? String) ?? "Read failed."
            throw AppError.message(String(message.prefix(500)))
        }
        if let data = result["structuredContent"] as? [String:Any] { return data }
        for part in result["content"] as? [[String:Any]] ?? [] {
            if let text = part["text"] as? String, let data = text.data(using: .utf8), let value = try? JSONSerialization.jsonObject(with: data) as? [String:Any] { return value }
        }
        throw AppError.message("MCP returned an unsupported data shape. Cached data was kept.")
    }
}

public enum LinearService {
    public static func fetchMCP(token: String, includeCreated: Bool = false) async throws -> [WorkItem] {
        let client = MCPClient(endpoint:URL(string:"https://mcp.linear.app/mcp")!,token:token)
        var items: [String:WorkItem] = [:]
        for role in includeCreated ? ["assignee","creator"] : ["assignee"] {
            for status in ["started","unstarted","backlog","triage","completed","canceled","duplicate"] {
                var cursor: String?; var seen = Set<String>()
                repeat {
                    var arguments: [String:Any] = [role:"me","state":status,"includeArchived":false,"limit":100,
                        "fields":["id","title","description","priority","url","updatedAt","completedAt","canceledAt","dueDate","status","statusType","project"]]
                    if status == "completed" { arguments["completedAt"] = "-P7D" }
                    if ["canceled","duplicate"].contains(status) { arguments["updatedAt"] = "-P7D" }
                    if let cursor { arguments["cursor"] = cursor }
                    let page = try await client.readTool("list_issues",arguments:arguments)
                    guard let issues = page["issues"] as? [[String:Any]] else { throw AppError.message("Linear did not return an issues array.") }
                    for row in issues {
                        var item = try SnapshotParser.item(row,workspace:.linear)
                        item.assignedToMe = role == "assignee" || items[item.id]?.assignedToMe == true
                        item.createdByMe = role == "creator" || items[item.id]?.createdByMe == true
                        items[item.id] = item
                    }
                    if page["hasNextPage"] as? Bool == true {
                        guard let next = page["cursor"] as? String, seen.insert(next).inserted, seen.count < 100 else { throw AppError.message("Linear pagination was incomplete; old data was kept.") }
                        cursor = next
                    } else { cursor = nil }
                } while cursor != nil
            }
        }
        return Array(items.values)
    }
    /// Closed issues stay on the desk for a week, the same window as the MCP read.
    static let closedWindow: TimeInterval = 7 * 86_400

    /// Your open issues plus anything closed in the last week. Without the second filter a
    /// personal key would pull every issue you were ever assigned.
    static func apiQuery(includeCreated: Bool = false, now: Date = Date()) -> String {
        let since = ISO8601DateFormatter().string(from: now.addingTimeInterval(-closedWindow))
        let ownership = includeCreated ? "{or: [{assignee: {isMe: {eq: true}}}, {creator: {isMe: {eq: true}}}]}" : "{assignee: {isMe: {eq: true}}}"
        let current = "{or: [{state: {type: {nin: [\"completed\", \"canceled\", \"duplicate\"]}}}, {completedAt: {gt: \"\(since)\"}}, {canceledAt: {gt: \"\(since)\"}}]}"
        return """
        query MyWork($after: String) {
          issues(first: 100, after: $after, filter: { and: [\(ownership), \(current)] }) {
            nodes { id identifier title description priority dueDate updatedAt completedAt canceledAt url attachments(first: 10) { nodes { metadata url } } assignee { isMe name } creator { isMe } project { name } state { name type } team { states(first: 100) { nodes { name type } } } }
            pageInfo { hasNextPage endCursor }
          }
        }
        """
    }

    /// Maps one GraphQL page. Identifiers (ENG-123), not UUIDs, keep identity stable across connections.
    static func apiItems(_ nodes: [[String:Any]]) throws -> [WorkItem] {
        try nodes.map { node in
            var n = node; n["id"] = node["identifier"]
            n["assignedToMe"] = (node["assignee"] as? [String:Any])?["isMe"] as? Bool ?? false
            n["createdByMe"] = (node["creator"] as? [String:Any])?["isMe"] as? Bool ?? false
            n["assigneeNames"] = ((node["assignee"] as? [String:Any])?["name"] as? String).map { [$0] } ?? []
            var item = try SnapshotParser.item(n,workspace:.linear)
            item.linearID = node["id"] as? String
            if let team = node["team"] as? [String:Any], let states = team["states"] as? [String:Any],
               let rows = states["nodes"] as? [[String:Any]] {
                item.linearWorkflow = rows.compactMap { row in
                    guard let name = row["name"] as? String, let type = row["type"] as? String else { return nil }
                    return .init(rawValue:name,type:type)
                }
            }
            item.linkedPRs = pullRequests(node)
            return item
        }
    }

    /// Reads with a Linear personal API key (Settings → Security & access). Keys don't expire.
    public static func fetchAPI(token: String, includeCreated: Bool = false) async throws -> [WorkItem] {
        // Personal keys go in the header as-is; a pasted "Bearer " prefix would be rejected.
        let key = token.hasPrefix("Bearer ") ? String(token.dropFirst(7)) : token
        let query = apiQuery(includeCreated: includeCreated)
        var cursor: String?; var items: [WorkItem] = []; var seen = Set<String>()
        repeat {
            let (data, _) = try await HTTP.request(url: URL(string: "https://api.linear.app/graphql")!, token: key, body: ["query":query,"variables":["after":cursor as Any? ?? NSNull()]])
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String:Any] else { throw AppError.message("Invalid Linear response.") }
            if let errors = root["errors"] as? [[String:Any]], !errors.isEmpty { throw AppError.message("Linear: \(errors.first?["message"] as? String ?? "Query failed")") }
            guard let connection = (root["data"] as? [String:Any])?["issues"] as? [String:Any],
                  let nodes = connection["nodes"] as? [[String:Any]], let page = connection["pageInfo"] as? [String:Any] else { throw AppError.message("Linear issue data is missing.") }
            items += try apiItems(nodes)
            if page["hasNextPage"] as? Bool == true {
                guard let next = page["endCursor"] as? String, seen.insert(next).inserted, seen.count < 100 else { throw AppError.message("Linear pagination could not complete.") }; cursor = next
            } else { cursor = nil }
        } while cursor != nil
        return items
    }
}

public enum GitHubService {
    public static func fetch(token: String, username: String) async throws -> [PullRequest] {
        guard username.range(of: "^[A-Za-z0-9-]{1,39}$", options: .regularExpression) != nil else { throw AppError.message("Enter a GitHub username in Settings.") }
        var requests: [String:PullRequest] = [:]
        for reviews in [false, true] {
            var page = 1
            while true {
                var url = URLComponents(string: "https://api.github.com/search/issues")!
                url.queryItems = [URLQueryItem(name:"q",value:"is:pr is:open \(reviews ? "review-requested" : "author"):\(username)"),URLQueryItem(name:"per_page",value:"100"),URLQueryItem(name:"page",value:String(page))]
                let (data, _) = try await HTTP.request(url: url.url!, token: "Bearer " + token, headers: ["Accept":"application/vnd.github+json","X-GitHub-Api-Version":"2022-11-28"])
                guard let object = try JSONSerialization.jsonObject(with: data) as? [String:Any], let rows = object["items"] as? [[String:Any]], let total = object["total_count"] as? Int, object["incomplete_results"] as? Bool != true else { throw AppError.message("GitHub returned incomplete search results.") }
                for row in rows {
                    guard let id = SnapshotParser.string(row["id"]), let title = row["title"] as? String, let link = row["html_url"] as? String, let number = row["number"] as? Int else { throw AppError.message("Invalid GitHub pull request.") }
                    let repository = (row["repository_url"] as? String ?? "").replacingOccurrences(of:"https://api.github.com/repos/",with:"")
                    requests[id] = PullRequest(id:id,title:title,repository:repository,number:number,url:link,updatedAt:Dates.parse(row["updated_at"] as? String) ?? Date(),reviewRequested:reviews || (requests[id]?.reviewRequested ?? false),draft:row["draft"] as? Bool ?? false)
                }
                if page * 100 >= total { break }
                guard page < 10, !rows.isEmpty else { throw AppError.message("GitHub search exceeded its page limit. Narrow the account scope.") }; page += 1
            }
        }
        return requests.values.sorted { $0.reviewRequested != $1.reviewRequested ? $0.reviewRequested : $0.updatedAt > $1.updatedAt }
    }
}
