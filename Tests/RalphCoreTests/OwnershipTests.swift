import Testing
import Foundation
@testable import RalphCore

@Suite struct OwnershipTests {
    @Test func personalRankingExcludesCreatorsOtherAssigneesAndUnknownEvenWhenPinned() {
        var mine = WorkItem(id:"mine",title:"Mine",workspace:.linear,priority:4); mine.assignedToMe = true
        var delegated = WorkItem(id:"delegated",title:"Created for a teammate",workspace:.linear,priority:1); delegated.assignedToMe = false; delegated.createdByMe = true
        let unknown = WorkItem(id:"unknown",title:"No assignment evidence",workspace:.linear,priority:1)
        let local = WorkItem(id:"local",title:"My local task")
        var pin = ItemOverlay(); pin.pinned = true
        let ranked = PriorityEngine.ranked([mine,delegated,unknown,local],overlays:["delegated":pin,"unknown":pin],preferences:Preferences())
        #expect(Set(ranked.map(\.id)) == ["mine","local"])
        #expect(!delegated.isMyWork && !unknown.isMyWork)
    }
}
