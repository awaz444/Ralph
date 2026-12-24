import Testing
import Foundation
@testable import RalphCore

@Suite struct CoreTests {
    let now = Dates.parse("2026-11-19T18:00:00Z")! // 23:00 in UTC+5
    @Test func testOvernightShiftAndBoundaries() {
        let preferences = shiftPreferences()
        expectEqual(preferences.activeWorkspace(at:now),.linear)
        expectEqual(preferences.activeWorkspace(at:Dates.parse("2026-11-19T00:59:00Z")!),.linear)
        expectEqual(preferences.activeWorkspace(at:Dates.parse("2026-11-19T01:00:00Z")!),.personal)
        expectEqual(preferences.activeWorkspace(at:Dates.parse("2026-11-19T16:59:00Z")!),.personal
        )
        expectEqual(preferences.activeWorkspace(at:Dates.parse("2026-11-19T17:00:00Z")!),.linear)
    }
    @Test func testPriorityDueDatesPinsAndBlocked() {
        let normal = WorkItem(id:"normal",title:"Normal",priority:2)
        let overdue = WorkItem(id:"overdue",title:"Late",priority:4,dueDate:"2026-11-18")
        let urgent = WorkItem(id:"urgent",title:"Urgent",priority:1)
        let items = [normal,overdue,urgent]
        expectEqual(PriorityEngine.ranked(items,overlays:[:],preferences:shiftPreferences(),now:now).first?.id,"overdue")
        var overlay = ItemOverlay(); overlay.pinned = true
        expectEqual(PriorityEngine.ranked(items,overlays:["normal":overlay],preferences:shiftPreferences(),now:now).first?.id,"overdue")
        var pinFirst = shiftPreferences(); pinFirst.pinPolicy = "Pins first"
        expectEqual(PriorityEngine.ranked(items,overlays:["normal":overlay],preferences:pinFirst,now:now).first?.id,"normal")
        overlay.pinned = false; overlay.blocked = true
        expectEqual(PriorityEngine.ranked(items,overlays:["overdue":overlay],preferences:shiftPreferences(),now:now).last?.id,"overdue")
    }
    @Test func testClosedAndSnoozedItemsExcluded() {
        let closed = WorkItem(id:"closed",title:"Done",statusType:"completed",priority:1)
        let snoozed = WorkItem(id:"snoozed",title:"Later",priority:1)
        var overlay = ItemOverlay(); overlay.snoozedUntil = now.addingTimeInterval(60)
        expectTrue(PriorityEngine.ranked([closed,snoozed],overlays:["snoozed":overlay],preferences:shiftPreferences(),now:now).isEmpty)
        expectEqual(PriorityEngine.ranked([snoozed],overlays:["snoozed":overlay],preferences:shiftPreferences(),now:now.addingTimeInterval(61)).count,1)
    }
    @Test func testImportsRejectPartialMalformedAndDuplicateSnapshots() throws {
        let partial = Data(#"{"tasks":[],"hasNextPage":true}"#.utf8)
        expectThrows(try SnapshotParser.parse(partial,workspace:.linear))
        let badDate = Data(#"{"tasks":[{"id":"1","title":"Task","dueDate":"2026-02-30"}]}"#.utf8)
        expectThrows(try SnapshotParser.parse(badDate,workspace:.linear))
        let duplicates = Data(#"{"tasks":[{"id":"1","title":"A"},{"id":"1","title":"B"}]}"#.utf8)
        expectThrows(try SnapshotParser.parse(duplicates,workspace:.linear))
        expectThrows(try SnapshotParser.parse(Data(#"{"wrong":[]}"#.utf8),workspace:.linear))
    }
    @Test func testImportPreservesOtherSourceAndPersonalOverlay() throws {
        var state = AppState(); state.items = [WorkItem(id:"personal",title:"Mine"),WorkItem(id:"old",title:"Old",workspace:.linear)]
        var overlay = ItemOverlay(); overlay.note = "My note"; state.overlays["linear:123"] = overlay
        let parsed = try SnapshotParser.parse(Data(#"{"tasks":[{"id":"123","title":"Updated","priority":2,"project":"Portal"}]}"#.utf8),workspace:.linear)
        state.replaceItems(parsed.items!,workspace:.linear)
        expectEqual(state.items.map(\.id),["personal","linear:123"])
        expectEqual(state.overlays["linear:123"]?.note,"My note")
    }
    @Test func testBackupRoundTripIncludesRecordingAndExcludesCredentials() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let repository = StateRepository(root:root.appendingPathComponent("live")); try repository.prepare()
        var state = AppState(); var meeting = Meeting(title:"Important"); meeting.audioFile = "meeting.m4a"; state.meetings = [meeting]
        try Data("audio-fixture".utf8).write(to:repository.audioURL.appendingPathComponent("meeting.m4a"))
        try repository.save(state); expectEqual(try repository.load(),state)
        let backup = root.appendingPathComponent("backup"); try repository.export(to:backup,state:state)
        expectEqual(try StateRepository(root:backup).load(),state)
        expectEqual(try Data(contentsOf:backup.appendingPathComponent("Recordings/meeting.m4a")),Data("audio-fixture".utf8))
        let raw = try String(contentsOf:repository.stateURL)
        expectFalse(raw.contains("accessToken")); expectFalse(raw.contains("refreshToken"))
    }
    @Test func testCorruptPrimaryIsNeverSilentlyOverwritten() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let repo = StateRepository(root:root); try repo.prepare(); try Data("broken".utf8).write(to:repo.stateURL)
        expectThrows(try repo.load()); expectThrows(try repo.save(AppState()))
        expectEqual(try String(contentsOf:repo.stateURL),"broken")
    }
    @Test func testFutureSchemaAndUnsafeRecordingPathsRejected() throws {
        var state = AppState(); state.schemaVersion = 99
        expectThrows(try StateRepository.decode(JSONEncoder().encode(state)))
        state.schemaVersion = 1; var meeting = Meeting(); meeting.audioFile = "../secret"; state.meetings = [meeting]
        expectThrows(try StateRepository.decode(JSONEncoder().encode(state)))
    }
    @Test func testPromptSubstitutionPreservesUntrustedContextLiterally() {
        let card = PromptCard(title:"Test",subtitle:"",body:"Task:\n{{context}}")
        expectEqual(card.rendered(context:"$(rm -rf /) `hello`"),"Task:\n$(rm -rf /) `hello`")
    }
    @Test func testEndpointValidation() {
        expectNoThrow(try HTTP.endpoint("https://mcp.linear.app/mcp"))
        expectNoThrow(try HTTP.endpoint("http://localhost:8080"))
        expectThrows(try HTTP.endpoint("http://example.com"))
        expectThrows(try HTTP.endpoint("https://user:secret@example.com"))
        expectThrows(try HTTP.endpoint("file:///etc/passwd"))
    }
    @Test func testLinearIdentityStableAcrossAdapters() throws {
        let graph: [String:Any] = ["id":UUID().uuidString,"identifier":"ENG-123","title":"Same task"]
        let mcp: [String:Any] = ["id":"ENG-123","title":"Same task"]
        expectEqual(try SnapshotParser.item(graph,workspace:.linear).id,try SnapshotParser.item(mcp,workspace:.linear).id)
    }
    @Test func testWaitingWorkDoesNotClaimToBeActiveImplementation() {
        let waiting = WorkItem(id:"waiting",title:"Review",status:"Under Review",statusType:"started",priority:2)
        let active = WorkItem(id:"active",title:"Build",status:"In Progress",statusType:"started",priority:2)
        let ranked = PriorityEngine.ranked([waiting,active],overlays:[:],preferences:shiftPreferences(),now:now)
        expectEqual(ranked.first?.id,"active")
        expectFalse(ranked.last!.reasons.contains("Already in progress"))
    }
    @Test func projectWeightsOverrideTheWorkspace() {
        var preferences = shiftPreferences()
        var item = WorkItem(title:"Example",workspace:.linear,project:"Portal",priority:1)
        item.assignedToMe = true
        #expect(preferences.weight(for:item) == 10)
        preferences.projectWeights["project:Portal"] = 4
        #expect(!preferences.canInterrupt(item))
        #expect(ProjectWeights.rows(for:[item,item]).filter { $0.key == "project:Portal" }.count == 1)
    }
    @Test func testUrgentWorkAwaitingReviewDoesNotTakeUpNext() {
        let shipped = WorkItem(id:"shipped",title:"Urgent but with reviewers",status:"Under Review",statusType:"started",priority:1)
        let mine = WorkItem(id:"mine",title:"High and mine to move",status:"In Progress",statusType:"started",priority:2)
        let urgentMine = WorkItem(id:"urgent-mine",title:"Urgent and mine",status:"Backlog",statusType:"unstarted",priority:1)
        expectEqual(PriorityEngine.ranked([shipped,mine],overlays:[:],preferences:shiftPreferences(),now:now).first?.id,"mine")
        expectEqual(PriorityEngine.ranked([shipped,mine,urgentMine],overlays:[:],preferences:shiftPreferences(),now:now).first?.id,"urgent-mine")
        let waiting = PriorityEngine.ranked([shipped],overlays:[:],preferences:shiftPreferences(),now:now)
        expectEqual(waiting.count,1) // still open and listed
        expectFalse(waiting[0].reasons.contains("Urgent / overdue can interrupt this shift"))
    }
    @Test func testMCPRejectsWriteToolsBeforeNetwork() async {
        let client = MCPClient(endpoint:URL(string:"https://mcp.linear.app/mcp")!,token:"not-used")
        do { _ = try await client.readTool("update_issue",arguments:[:]); Issue.record("Write tool was accepted") }
        catch { expectTrue(error.localizedDescription.contains("allowlist")) }
    }
}

private func expectEqual<T: Equatable>(_ actual: @autoclosure () throws -> T, _ expected: @autoclosure () throws -> T, sourceLocation: SourceLocation = #_sourceLocation) {
    do { let a = try actual(), b = try expected(); if a != b { Issue.record("Expected \(String(describing: b)); got \(String(describing: a))", sourceLocation: sourceLocation) } }
    catch { Issue.record(error, sourceLocation: sourceLocation) }
}
private func expectTrue(_ condition: @autoclosure () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) { if !condition() { Issue.record("Expected true", sourceLocation: sourceLocation) } }
private func expectFalse(_ condition: @autoclosure () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) { if condition() { Issue.record("Expected false", sourceLocation: sourceLocation) } }
private func expectThrows<T>(_ body: @autoclosure () throws -> T, sourceLocation: SourceLocation = #_sourceLocation) { do { _ = try body(); Issue.record("Expected an error", sourceLocation: sourceLocation) } catch {} }
private func expectNoThrow<T>(_ body: @autoclosure () throws -> T, sourceLocation: SourceLocation = #_sourceLocation) { do { _ = try body() } catch { Issue.record(error, sourceLocation: sourceLocation) } }
