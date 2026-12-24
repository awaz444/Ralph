import Testing
import Foundation
@testable import RalphCore

@Suite struct UpdateTests {
    @Test func incompleteWorkspaceCannotBecomeEmptyState() {
        #expect(throws:(any Error).self) { try StateRepository.decode(Data(#"{"schemaVersion":2,"preferences":{}}"#.utf8)) }
    }
    @Test func migratesVersionOneAndPreservesText() throws {
        var state = AppState(); state.items = [WorkItem(title:"Existing",workspace:.linear)]; state.meetings = [Meeting(title:"Saved meeting")]
        var object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(state)) as! [String:Any]
        object["schemaVersion"] = 1
        var prefs = object["preferences"] as! [String:Any]; prefs["nightStart"] = 20; prefs.removeValue(forKey:"deviceID"); prefs.removeValue(forKey:"audioRetentionDays"); object["preferences"] = prefs
        let migrated = try StateRepository.decode(JSONSerialization.data(withJSONObject:object))
        #expect(migrated.schemaVersion == 2); #expect(migrated.preferences.nightStart == 22)
        #expect(migrated.items[0].workspace == .linear); #expect(migrated.meetings[0].title == "Saved meeting")
        #expect(migrated.preferences.audioRetentionDays == 7); #expect(UUID(uuidString:migrated.preferences.deviceID) != nil)
    }
    @Test func pinIsSaltedAndThrottlesAcrossRestarts() throws {
        let root = temp(); defer { try? FileManager.default.removeItem(at:root) }
        let vault = PinVault(root:root), date = Date()
        try vault.set("8765")
        #expect(try vault.verify("8765")); #expect(!(try String(contentsOf:root.appendingPathComponent("pin-verifier.json"))).contains("8765"))
        for _ in 0..<5 { #expect(try !vault.verify("1111",now:date)) }
        #expect(throws:(any Error).self) { try PinVault(root:root).verify("8765",now:date.addingTimeInterval(1)) }
        #expect(try vault.verify("8765",now:date.addingTimeInterval(31)))
        let first = try Data(contentsOf:root.appendingPathComponent("pin-verifier.json")); try vault.set("8765")
        #expect(first != (try Data(contentsOf:root.appendingPathComponent("pin-verifier.json"))))
    }
    @Test func streakHonorsLocalMidnightAndYesterday() {
        let now = Dates.parse("2026-11-19T20:00:00Z")! // Nov 20 in UTC+5
        #expect(WorkStreak.count(["2026-11-18","2026-11-19"],now:now,timeZone:"Etc/GMT-5") == 2)
        #expect(WorkStreak.count(["2026-11-18"],now:now,timeZone:"Etc/GMT-5") == 0)
        #expect(WorkStreak.count(["2026-11-19","2026-11-20","2026-11-20"],now:now,timeZone:"Etc/GMT-5") == 2)
    }
    @Test func audioRetentionPreservesUntranscribedAndText() throws {
        let root = temp(); defer { try? FileManager.default.removeItem(at:root) }; let repo = StateRepository(root:root); try repo.prepare()
        let now = Date(); var state = AppState()
        var old = Meeting(title:"Transcribed"); old.audioFile = "old.m4a"; old.transcript = "Keep this text"; old.transcriptUpdatedAt = now.addingTimeInterval(-8*86400)
        var unfinished = Meeting(title:"Unfinished"); unfinished.audioFile = "unfinished.m4a"; unfinished.audioRecordedAt = now.addingTimeInterval(-30*86400)
        state.meetings = [old,unfinished]
        for file in ["old.m4a","unfinished.m4a"] { try Data("test".utf8).write(to:repo.audioURL.appendingPathComponent(file)) }
        #expect(try Maintenance.expireAudio(state:&state,repository:repo,now:now) == 1)
        #expect(state.meetings[0].transcript == "Keep this text"); #expect(state.meetings[0].audioFile == nil)
        #expect(FileManager.default.fileExists(atPath:repo.audioURL.appendingPathComponent("unfinished.m4a").path))
    }
    @Test func backupKeepsConfiguredCountAndPreservesUnrelatedFolders() throws {
        let root = temp(); defer { try? FileManager.default.removeItem(at:root) }; let repo = StateRepository(root:root.appendingPathComponent("live")); try repo.prepare()
        let ssd = root.appendingPathComponent("ssd"); try FileManager.default.createDirectory(at:ssd,withIntermediateDirectories:true)
        var state = AppState(); state.preferences.backupDirectory = ssd.path; state.preferences.backupKeepCount = 2
        for i in 0..<4 { _ = try Maintenance.automaticBackup(state:&state,repository:repo,now:Date(timeIntervalSince1970:1700000000+Double(i)*90000)) }
        let names = try FileManager.default.contentsOfDirectory(atPath:ssd.appendingPathComponent("Ralph-Backups").path)
        #expect(names.count == 2); #expect(names.allSatisfy{$0.hasPrefix("Backup-")})
        #expect(try Maintenance.automaticBackup(state:&state,repository:repo,now:state.preferences.lastAutoBackup!.addingTimeInterval(1)) == nil)
    }
    @Test func transcriptTimestampsAreMilliseconds() throws {
        let segments = try TranscriptParser.segments(Data(#"{"transcription":[{"offsets":{"from":1500,"to":3000},"text":" Hello "}]}"#.utf8))
        #expect(segments.first?.start == 1.5); #expect(segments.first?.text == "Hello")
    }
    @Test func sharedNotebookMergesOfflineEditsAndKeepsCredentialsLocal() throws {
        let root = temp(); defer { try? FileManager.default.removeItem(at:root) }; let shared = root.appendingPathComponent("shared"); try FileManager.default.createDirectory(at:shared,withIntermediateDirectories:true)
        let aRoot = root.appendingPathComponent("a"), bRoot = root.appendingPathComponent("b")
        var a = AppState(), b = AppState(); var meeting = Meeting(title:"Common"); meeting.transcript = "Original"; a.meetings = [meeting]
        _ = try NotebookSync.sync(state:&a,sharedRoot:shared,localRoot:aRoot)
        _ = try NotebookSync.sync(state:&b,sharedRoot:shared,localRoot:bRoot)
        #expect(b.meetings.first?.transcript == "Original")
        a.meetings[0].transcript = "Edit on Mini"; b.meetings[0].transcript = "Edit on Air"
        _ = try NotebookSync.sync(state:&a,sharedRoot:shared,localRoot:aRoot)
        _ = try NotebookSync.sync(state:&b,sharedRoot:shared,localRoot:bRoot)
        _ = try NotebookSync.sync(state:&a,sharedRoot:shared,localRoot:aRoot)
        _ = try NotebookSync.sync(state:&b,sharedRoot:shared,localRoot:bRoot)
        #expect(Set(a.meetings.map(\.transcript)) == ["Edit on Mini","Edit on Air"])
        #expect(Set(b.meetings.map(\.transcript)) == Set(a.meetings.map(\.transcript)))
        #expect(a.meetings.count == 2 && b.meetings.count == 2)
        let raw = try String(contentsOf:shared.appendingPathComponent("Notebook").appendingPathComponent(a.preferences.deviceID+".json"))
        #expect(!raw.contains("preferences")); #expect(!raw.contains("pullRequests")); #expect(!raw.contains("pin-verifier"))
        let index = a.meetings.firstIndex{$0.id == meeting.id}!
        a.meetings[index].transcript = "Sequential edit"
        _ = try NotebookSync.sync(state:&a,sharedRoot:shared,localRoot:aRoot)
        _ = try NotebookSync.sync(state:&b,sharedRoot:shared,localRoot:bRoot)
        #expect(b.meetings.contains{$0.id == meeting.id && $0.transcript == "Sequential edit"})
        #expect(b.meetings.count == 2)
    }
    @Test func sharedNotebookPropagatesPromptDeletion() throws {
        let root = temp(); defer { try? FileManager.default.removeItem(at:root) }; let shared = root.appendingPathComponent("shared"); try FileManager.default.createDirectory(at:shared,withIntermediateDirectories:true)
        var a = AppState(), b = AppState(); let id = a.prompts[0].id
        _ = try NotebookSync.sync(state:&a,sharedRoot:shared,localRoot:root.appendingPathComponent("a")); _ = try NotebookSync.sync(state:&b,sharedRoot:shared,localRoot:root.appendingPathComponent("b"))
        a.prompts.removeAll{$0.id == id}
        _ = try NotebookSync.sync(state:&a,sharedRoot:shared,localRoot:root.appendingPathComponent("a")); _ = try NotebookSync.sync(state:&b,sharedRoot:shared,localRoot:root.appendingPathComponent("b"))
        #expect(!b.prompts.contains{$0.id == id})
    }
}
private func temp() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("Ralph-test-"+UUID().uuidString) }
