import Foundation
import Testing
@testable import RalphCore

@Suite struct WorkGroupingTests {
    @Test func groupsByProjectAndWorkspace() {
        let tasks = [WorkItem(id:"a",title:"Task",workspace:.linear,project:" Portal "),
                     WorkItem(id:"b",title:"Task",workspace:.linear,project:"Portal"),
                     WorkItem(id:"c",title:"Task",workspace:.personal,project:"Portal")]
        let groups = WorkItemGroup.groups(tasks)
        #expect(groups.count == 2)
        #expect(groups.first { $0.workspace == .linear }?.items.map(\.id) == ["a","b"])
    }
}
