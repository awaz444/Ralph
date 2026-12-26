import Foundation

/// Only exact, unique names from the live team workflow can be used.
public enum LinearCompletion {
    public struct Destination: Equatable, Codable, Hashable {
        public let rawValue: String
        public let type: String
        public var closes: Bool { !["unstarted","started","backlog","triage"].contains(type) }
        public static let done = Destination(rawValue:"Done",type:"completed")
        static let review = Destination(rawValue:"In Review",type:"started")
        static func choices(for item:WorkItem) -> [Destination] {
            let states = item.linearWorkflow ?? [.done, .review, .init(rawValue:"In Progress",type:"started"),
                                                 .init(rawValue:"Todo",type:"unstarted"), .init(rawValue:"Backlog",type:"backlog")]
            let grouped = Dictionary(grouping:states) { $0.rawValue.lowercased() }
            return states.filter { !$0.rawValue.isEmpty && grouped[$0.rawValue.lowercased()]?.count == 1 &&
                $0.rawValue.lowercased() != item.status.lowercased() }
        }
    }
    public static func destinations(for item: WorkItem) -> [Destination] {
        guard let id = item.linearID, UUID(uuidString:id) != nil else { return [] }
        return Destination.choices(for:item)
    }
    struct Target: Equatable {
        let id: String
        let stateID: String
    }

    typealias Send = (String, [String:String]) async throws -> Data

    private static let check = """
    query CheckTicket($id: String!) {
      issue(id: $id) {
        id identifier title updatedAt archivedAt assignee { isMe } state { name type }
        team { states(first: 100) { nodes { id name type } } }
      }
    }
    """
    private static let update = """
    mutation FinishTicket($id: String!, $state: String!) {
      issueUpdate(id: $id, input: {stateId: $state}) {
        success issue { id identifier updatedAt completedAt state { id name type } }
      }
    }
    """
    private struct Envelope: Decodable {
        struct Result: Decodable {
            let issue: Issue?
            let issueUpdate: Update?
        }
        struct Update: Decodable { let success: Bool; let issue: Issue? }
        struct State: Decodable { let id: String?; let name: String; let type: String }
        struct Issue: Decodable {
            struct Assignee: Decodable { let isMe: Bool }
            struct Team: Decodable {
                struct States: Decodable { let nodes: [State] }
                let states: States
            }
            let id: String
            let identifier: String
            let title: String?
            let updatedAt: String
            let archivedAt: String?
            let completedAt: String?
            let assignee: Assignee?
            let state: State
            let team: Team?
        }
        let data: Result?
        struct Failure: Decodable { let message: String? }
        let errors: [Failure]?
    }

    static func transport(_ token: String) -> Send {
        { query, variables in
            let key = token.hasPrefix("Bearer ") ? String(token.dropFirst(7)) : token
            return try await HTTP.request(url:URL(string:"https://api.linear.app/graphql")!, token:key,
                                         body:["query":query,"variables":variables]).0
        }
    }

    /// Check the current owner, version and team workflow before attempting any change.
    static func preflight(_ item: WorkItem, to destination: Destination = .done, send: Send) async throws -> Target {
        let stale = AppError.message("This ticket changed or is no longer yours. Refresh and review it again.")
        guard item.workspace == .linear, item.isMyWork, item.status.lowercased() != destination.rawValue.lowercased(), let id = item.linearID, UUID(uuidString:id) != nil else {
            throw AppError.message("Refresh Linear before moving this ticket.")
        }
        let data = try await send(check,["id":id])
        let response = try JSONDecoder().decode(Envelope.self,from:data)
        guard response.errors?.isEmpty != false, let issue = response.data?.issue else {
            throw AppError.message("Couldn’t verify this ticket in Linear. Refresh or open the original.")
        }
        guard issue.id == id, issue.identifier == item.identifier, issue.title == item.title, issue.archivedAt == nil,
              issue.assignee?.isMe == true, issue.state.name == item.status, issue.state.type == item.statusType,
              let updated = Dates.parse(issue.updatedAt), abs(updated.timeIntervalSince(item.updatedAt)) < 0.001 else { throw stale }
        let states = issue.team?.states.nodes.filter { $0.type == destination.type && $0.name.lowercased() == destination.rawValue.lowercased() } ?? []
        guard states.count == 1, let stateID = states.first?.id, UUID(uuidString:stateID) != nil else {
            throw AppError.message("This team has no single \(destination.rawValue) status. Choose the right status in Linear.")
        }
        return Target(id:id,stateID:stateID)
    }

    @MainActor public static func finish(_ item: WorkItem, to destination: Destination = .done, token: String, stillAllowed: () -> Bool) async throws -> WorkItem {
        try await finish(item,to:destination,send:transport(token),stillAllowed:stillAllowed)
    }

    @MainActor static func finish(_ item: WorkItem, to destination: Destination = .done, send: Send, stillAllowed: () -> Bool) async throws -> WorkItem {
        let target = try await preflight(item,to:destination,send:send)
        guard !Task.isCancelled, stillAllowed() else { throw AppError.message("The desk or ticket changed. Review it again.") }
        let response: Envelope
        do {
            let data = try await send(update,["id":target.id, "state":target.stateID])
            response = try JSONDecoder().decode(Envelope.self,from:data)
        } catch {
            throw AppError.message("Couldn’t confirm the change. Check Linear before retrying. Moving tickets requires write access.")
        }
        guard response.errors?.isEmpty != false, let result = response.data?.issueUpdate, result.success,
              let issue = result.issue, issue.id == target.id, issue.identifier == item.identifier,
              issue.state.id == target.stateID, issue.state.type == destination.type,
              issue.state.name.lowercased() == destination.rawValue.lowercased(), let updated = Dates.parse(issue.updatedAt) else {
            throw AppError.message("Linear didn’t confirm \(destination.rawValue). Check the original ticket and your key’s write access.")
        }
        var finished = item
        finished.status = issue.state.name
        finished.statusType = issue.state.type
        finished.updatedAt = updated
        finished.completedAt = destination.type == "completed" ? (Dates.parse(issue.completedAt) ?? updated) : nil
        finished.closedFirstSeenAt = destination.closes ? updated : nil
        finished.unchangedSince = updated
        return finished
    }
}
