import Testing
import Foundation
@testable import RalphCore

@Suite struct LinearTests {
    @Test func apiQueryAsksForOpenWorkAndOnlyTheLastWeekOfClosedWork() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let query = LinearService.apiQuery(now: now)
        let since = ISO8601DateFormatter().string(from: now.addingTimeInterval(-7 * 86_400))
        #expect(query.contains("{assignee: {isMe: {eq: true}}}"))
        #expect(query.contains("nin: [\"completed\", \"canceled\", \"duplicate\"]"))
        #expect(query.contains("completedAt: {gt: \"\(since)\"}"))
        #expect(query.contains("canceledAt: {gt: \"\(since)\"}"))
        #expect(!query.contains("creator: {isMe"))
        #expect(LinearService.apiQuery(includeCreated: true, now: now).contains("{creator: {isMe: {eq: true}}}"))
    }

    @Test func apiNodesBecomeLinearItemsKeyedByIdentifier() throws {
        let nodes: [[String:Any]] = [
            ["id": UUID().uuidString, "identifier": "DEMO-12", "title": "Remember the selected theme", "priority": 3,
             "updatedAt": "2026-11-20T22:13:03.484Z", "url": "https://linear.app/example/issue/DEMO-12",
             "assignee": ["isMe": true, "name": "Alex"], "creator": ["isMe": false],
             "project": ["name": "Sample project"], "state": ["name": "Todo", "type": "unstarted"]],
            ["id": UUID().uuidString, "identifier": "DEMO-14", "title": "Fix the close button", "priority": 2,
             "completedAt": "2026-11-20T00:15:27.881Z", "assignee": ["isMe": true, "name": "Alex"], "creator": ["isMe": true],
             "project": NSNull(), "state": ["name": "Done", "type": "completed"]],
        ]
        let items = try LinearService.apiItems(nodes)
        #expect(items.map(\.id) == ["linear:DEMO-12", "linear:DEMO-14"])
        #expect(items[0].workspace == .linear && items[0].project == "Sample project" && items[0].statusType == "unstarted" && !items[0].isClosed)
        #expect(items[0].assignedToMe == true && items[0].createdByMe == false && items[0].assigneeNames == ["Alex"])
        #expect(items[1].isClosed && items[1].project == "No project" && items[1].createdByMe == true)
    }
}
