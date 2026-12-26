import Foundation
import Testing
@testable import RalphCore

@Suite struct TicketReviewTests {
    let now = Dates.parse("2026-12-24T12:00:00Z")!
    let issueID = "10000000-0000-0000-0000-000000000001"
    let stateID = "10000000-0000-0000-0000-000000000002"

    func item(_ id:String = "APP-7",days:Int = 7) -> WorkItem {
        var item = WorkItem(id:"linear:"+id,identifier:id,title:"Test",workspace:.linear,status:"Doing",statusType:"started",updatedAt:now.addingTimeInterval(-Double(days)*86400))
        item.assignedToMe = true
        item.linearID = issueID
        return item
    }

    @Test func ageAndAssignmentAreRequired() {
        var state = AppState()
        var closed = item("APP-1"); closed.statusType = "completed"
        var other = item("APP-2"); other.assignedToMe = false
        var unknown = item("APP-3"); unknown.updatedAt = .distantPast
        let blocked = item("APP-4"), later = item("APP-5")
        state.items = [closed,other,unknown,blocked,later,item("APP-6",days:6),item(),WorkItem(title:"Local",updatedAt:.distantPast)]
        state.overlays[blocked.id] = ItemOverlay(); state.overlays[blocked.id]?.blocked = true
        state.overlays[later.id] = ItemOverlay(); state.overlays[later.id]?.snoozedUntil = now.addingTimeInterval(60)
        #expect(TicketReview.candidates(in:state,now:now).map(\.item.identifier) == ["APP-7"])
        state.preferences.staleDays = 6
        #expect(TicketReview.candidates(in:state,now:now).count == 2)
    }

    @Test func reviewDeferralDoesNotChangeTodayAndSurvivesRestart() throws {
        var state = AppState()
        let task = item()
        state.items = [task]
        var overlay = ItemOverlay(); overlay.reviewAfter = now.addingTimeInterval(86400)
        state.overlays[task.id] = overlay
        state = try StateRepository.decode(JSONEncoder().encode(state))
        #expect(TicketReview.candidates(in:state,now:now).isEmpty)
        #expect(PriorityEngine.ranked(state.items,overlays:state.overlays,preferences:state.preferences,now:now).count == 1)
        #expect(TicketReview.candidates(in:state,now:now.addingTimeInterval(86400)).count == 1)
    }

    @Test func observingUndatedWorkResetsAfterChange() {
        var state = AppState()
        var task = item(); task.updatedAt = .distantPast; task.unchangedSince = now.addingTimeInterval(-10*86400)
        state.items = [task]
        state.replaceItems([task],workspace:.linear)
        #expect(TicketReview.candidates(in:state,now:now).first?.days == 10)
        task.title = "Changed"
        let before = Date()
        state.replaceItems([task],workspace:.linear)
        #expect((state.items[0].unchangedSince ?? .distantPast) >= before)
    }

    @Test func mergedKeyMatchIsExactAndOpenWorkLosesPrecedence() throws {
        var state = AppState()
        state.items = [item("APP-1",days:30),item("APP-7",days:1),item("APP-70",days:2)]
        var pr = PullRequest(id:"p",title:"[app-7] Fix demo",repository:"example/app",number:1,url:"https://github.com/example/app/pull/1")
        pr.mergedAt = now
        #expect(TicketReview.candidates(in:state,now:now,merged:[pr]).map(\.item.identifier) == ["APP-7","APP-1"])
        state.pullRequests = [pr]
        #expect(TicketReview.candidates(in:state,now:now,merged:[pr]).map(\.item.identifier) == ["APP-1"])
        state.pullRequests = []
        pr.title = "XAPP-7 unrelated"
        #expect(TicketReview.candidates(in:state,now:now,merged:[pr]).count == 1)
    }

    @Test func linkedMergeWithoutTicketKeyIsVisibleAndPrivate() throws {
        var state = AppState()
        var task = item(days:1)
        let metadata = ["status":"merged","title":"PRIVATE LINK","mergedAt":"2026-12-23T10:00:00Z","updatedAt":"2026-12-23T11:00:00Z"]
        task.linkedPRs = LinearService.pullRequests(["attachments":["nodes":[["url":"https://github.com/example/app/pull/42","metadata":metadata]]]])
        state.items = [task]
        let rows = TicketReview.candidates(in:state,now:now)
        #expect(rows.first?.mergedPR?.number == 42)
        let snapshot = AgentSnapshot.build(state:state,device:"Test",appVersion:"test")
        #expect(try !CodexAsk.prompt(snapshot:snapshot).contains("PRIVATE LINK"))
    }

    private func checkData() -> String {
        """
        {"data":{"issue":{"id":"\(issueID)","title":"Test","identifier":"APP-7","updatedAt":"2026-12-17T12:00:00Z","state":{"name":"Doing","type":"started"},"assignee":{"isMe":true},"team":{"states":{"nodes":[{"id":"\(stateID)","type":"completed","name":"Done"}]}}}}}
        """
    }

    @Test @MainActor func onlyAnUnchangedTicketCanBeClosed() async throws {
        let task = item()
        var calls = 0
        let result = try await LinearCompletion.finish(task,send:{ query,variables in
            calls += 1
            if calls == 1 {
                #expect(query.hasPrefix("query ") && variables["id"] == issueID)
                return Data(checkData().utf8)
            }
            #expect(query.hasPrefix("mutation ") && variables == ["id":issueID,"state":stateID])
            return Data("""
            {"data":{"issueUpdate":{"success":true,"issue":{"id":"\(issueID)","identifier":"APP-7","updatedAt":"2026-12-24T12:00:00Z","state":{"name":"Done","id":"\(stateID)","type":"completed"}}}}}
            """.utf8)
        },stillAllowed:{ true })
        #expect(calls == 2 && result.isClosed && !task.isClosed)
    }

    @Test @MainActor func noWriteForReassignedChangedLockedOrMissingDone() async {
        for (from,to) in [("true","false"),("2026-12-17","2026-12-18"),("Done","Released"),("Test","Renamed"),("locked","locked")] {
            var reads = 0
            do {
                _ = try await LinearCompletion.finish(item(),send:{ query,_ in
                    #expect(!query.contains("mutation"))
                    reads += 1
                    return Data(checkData().replacingOccurrences(of:from,with:to).utf8)
                },stillAllowed:{ from != "locked" })
                Issue.record("Invalid completion succeeded")
            } catch { #expect(reads == 1) }
        }
    }

    @Test @MainActor func serverFailureNeverLooksLikeSuccess() async {
        var calls = 0
        do {
            _ = try await LinearCompletion.finish(item(),send:{ _,_ in
                calls += 1
                return Data((calls == 1 ? checkData() : #"{"data":null,"errors":[{"message":"Forbidden"}]}"#).utf8)
            },stillAllowed:{ true })
            Issue.record("A rejected write appeared successful")
        } catch { #expect(calls == 2) }
    }

    @Test func chatSharesOnlyOpenSummaries() throws {
        var mine = item()
        mine.detail = "hidden description"
        mine.assigneeNames = ["secret name"]
        mine.url = "https://example.org/private-link"
        var closed = item("APP-13")
        closed.statusType = "completed"
        var other = item("APP-14")
        other.assignedToMe = false
        let chat = TicketChat(items:[mine,closed,other],blocked:[],stale:[],findings:[:])
        let prompt = try chat.prompt([.init(.user,"What should I do?")])
        #expect(prompt.contains("APP-7") && prompt.contains("What should I do?"))
        for field in ["APP-13","APP-14","hidden description","secret name","private-link",issueID] {
            #expect(!prompt.contains(field))
        }
        let sample = #"{"text":"Review this move.","moves":[{"row":1,"destination":"In Review"}]}"#
        let answer = try chat.decode(Data(sample.utf8))
        #expect(answer.moves.count == 1 && answer.moves.first?.item == mine)
        #expect(answer.moves.first?.destination == "In Review")
    }

    @Test func chatRejectsInvalidAndDuplicateMoves() throws {
        let task = item()
        var imported = item("APP-99")
        imported.linearID = nil
        let chat = TicketChat(items:[task,imported],blocked:[],stale:[],findings:[:])
        let valid = #"{"row":1,"destination":"Done"}"#
        for bad in [valid+","+valid,valid.replacingOccurrences(of:"1",with:"0"),valid.replacingOccurrences(of:"1",with:"2"),
                    valid.replacingOccurrences(of:"1",with:"999"),valid.replacingOccurrences(of:"Done",with:"Delete")] {
            let json = #"{"text":"Check","moves":[\#(bad)]}"#
            #expect(throws: Error.self) { try chat.decode(Data(json.utf8)) }
        }
        let blocked = TicketChat(items:[task],blocked:[task.id],stale:[],findings:[:])
        #expect(throws: Error.self) { try blocked.decode(Data(#"{"text":"Check","moves":[{"row":1,"destination":"Done"}]}"#.utf8)) }
    }

    @Test @MainActor func confirmedLinearReviewUsesLiveTeamState() async throws {
        let check = checkData().replacingOccurrences(of:"completed",with:"started").replacingOccurrences(of:"Done",with:"In Review")
        var writes = 0
        let result = try await LinearCompletion.finish(item(),to:.review,send:{ query,variables in
            if query.hasPrefix("query") { return Data(check.utf8) }
            writes += 1
            #expect(variables["state"] == stateID)
            return Data("""
            {"data":{"issueUpdate":{"success":true,"issue":{"id":"\(issueID)","identifier":"APP-7","updatedAt":"2026-12-24T12:00:00Z","state":{"name":"In Review","id":"\(stateID)","type":"started"}}}}}
            """.utf8)
        },stillAllowed:{ true })
        #expect(writes == 1 && result.status == "In Review")
        #expect(!result.isClosed && result.completedAt == nil && result.closedFirstSeenAt == nil)
    }

    @Test func automaticMovesRequireClearIntentAndAnOpenDestination() throws {
        var task = item()
        task.linearWorkflow = [.init(rawValue:"QA",type:"started"), .done,
                               .init(rawValue:"Recently Done",type:"completed"),
                               .init(rawValue:"Canceled",type:"canceled"),
                               .init(rawValue:"Duplicate",type:"duplicate")]
        let chat = TicketChat(items:[task],blocked:[],stale:[],findings:[:])
        func automatic(_ destination:String, _ text:String, prior:String = "") throws -> Bool {
            let json = #"{"text":"Check","moves":[{"row":1,"destination":"\#(destination)"}]}"#
            return try chat.decode(Data(json.utf8),history:[.init(.ralph,prior),.init(.user,text)]).moves.first?.automatic == true
        }
        #expect(try automatic("QA","Please move APP-7 to QA"))
        #expect(try automatic("QA","Move that one to QA",prior:"APP-7 has a linked PR."))
        for question in ["Move APP-70 to QA","Don't move APP-7 to QA","Should I move APP-7 to QA?","Describe APP-7","Move APP-7 to Done"] {
            #expect(try !automatic("QA",question))
        }
        for name in ["Done","Recently Done","Canceled","Duplicate"] {
            #expect(try !automatic(name,"Move APP-7 to " + name))
        }
    }

    @Test func closedTicketOnlyIncludedWhenNamed() throws {
        var task = item()
        task.status = "Done"
        task.statusType = "completed"
        let request = "Reopen APP-7 in Backlog"
        let chat = TicketChat(items:[task],blocked:[],stale:[],findings:[:],request:request)
        let json = #"{"text":"Check","moves":[{"row":1,"destination":"Backlog"}]}"#
        let reply = try chat.decode(Data(json.utf8),history:[.init(.user,request)])
        #expect(reply.moves.first?.automatic == true)
    }

    @Test @MainActor func customStateChangingTypeStopsBeforeMutation() async {
        var calls = 0
        do {
            _ = try await LinearCompletion.finish(item(),to:.init(rawValue:"QA",type:"started"),send:{ query,_ in
                calls += 1
                #expect(!query.contains("mutation"))
                return Data(checkData().replacingOccurrences(of:"Done",with:"QA").utf8)
            },stillAllowed:{ true })
            Issue.record("A changed workflow should be rejected")
        } catch { #expect(calls == 1) }
    }
}
