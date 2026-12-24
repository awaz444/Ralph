import Testing
import Foundation
@testable import RalphCore

@Suite struct AgentTests {
    // 2026-11-20 in UTC+5.
    func pkt(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Dates.parse(String(format: "2026-11-%02dT%02d:%02d:00+05:00", day, hour, minute))!
    }

    @Test func snapshotLeavesOutPrivateDataAndOthersWork() throws {
        var state = AppState(); state.preferences = shiftPreferences()
        var mine = WorkItem(id: "c:1", identifier: "APP-1", title: "Assigned to me", workspace: .linear, project: "Studio App", priority: 2)
        mine.assignedToMe = true; mine.detail = "SECRET-DETAIL"
        var creatorOnly = WorkItem(id: "c:2", identifier: "APP-2", title: "Made for someone else", workspace: .linear, project: "Studio App", priority: 1)
        creatorOnly.assignedToMe = false; creatorOnly.createdByMe = true
        var closed = WorkItem(id: "c:3", identifier: "APP-3", title: "Already done", workspace: .linear, project: "Ledger", statusType: "completed", priority: 1)
        closed.assignedToMe = true
        let local = WorkItem(id: "p:1", identifier: "P-1", title: "Local task", priority: 3)
        state.items = [mine, creatorOnly, closed, local]
        var overlay = ItemOverlay(); overlay.note = "SECRET-NOTE"; overlay.blocked = true
        state.overlays["p:1"] = overlay
        var meeting = Meeting(title: "Sync"); meeting.transcript = "SECRET-TRANSCRIPT"; meeting.notes = "SECRET-MEETING-NOTE"
        state.meetings = [meeting]
        let snapshot = AgentSnapshot.build(state: state, now: pkt(20, 23), device: "Mac", appVersion: "test",
                                           problems: ["Storage": "SECRET-LOCAL-ERROR", "Linear": "Timed out"])
        let text = String(decoding: try AgentSnapshot.encoder().encode(snapshot), as: UTF8.self) + snapshot.markdown()
        for secret in ["SECRET-DETAIL", "SECRET-NOTE", "SECRET-TRANSCRIPT", "SECRET-MEETING-NOTE", "SECRET-LOCAL-ERROR"] {
            #expect(!text.contains(secret), "\(secret) leaked into the agent snapshot")
        }
        #expect(snapshot.queue.map(\.id) == ["c:1", "p:1"])   // blocked local task ranks last
        #expect(snapshot.queue.last?.blocked == true)
        #expect(snapshot.problems == ["Linear: Timed out"])
        #expect(snapshot.shift.night && snapshot.shift.boost == "Linear")
    }

    @Test func fingerprintIgnoresOnlyTheClock() {
        var state = AppState(); state.items = [WorkItem(id: "p:1", title: "Local")]
        let a = AgentSnapshot.build(state: state, now: pkt(20, 15, 0), device: "Mac", appVersion: "t")
        let b = AgentSnapshot.build(state: state, now: pkt(20, 15, 5), device: "Mac", appVersion: "t")
        #expect(a.fingerprint == b.fingerprint)
        state.items[0].title = "Changed"
        #expect(AgentSnapshot.build(state: state, now: pkt(20, 15, 5), device: "Mac", appVersion: "t").fingerprint != a.fingerprint)
    }

    @Test func nightTakeLastsUntilEightAM() {
        let p = shiftPreferences(), take = JudgeTake(writtenAt: pkt(20, 23), headline: "Ship it")
        #expect(take.expiry(p) == pkt(21, 8))
        #expect(take.shiftChange(p) == nil)
        #expect(take.status(now: pkt(21, 7, 59), preferences: p, items: []) == .fresh)
        #expect(take.status(now: pkt(21, 8), preferences: p, items: []) == .expired)
        // After-shift tail: a take at 07:30 still ends at 08:00 the same morning.
        #expect(JudgeTake(writtenAt: pkt(21, 7, 30), headline: "x").expiry(p) == pkt(21, 8))
    }

    @Test func afternoonTakeIsFlaggedWhenTheNightShiftStarts() {
        let p = shiftPreferences(), take = JudgeTake(writtenAt: pkt(20, 14), headline: "Linear first")
        #expect(take.expiry(p) == pkt(21, 8))
        #expect(take.shiftChange(p) == pkt(20, 22))
        #expect(take.status(now: pkt(20, 21, 59), preferences: p, items: []) == .fresh)
        #expect(take.status(now: pkt(20, 22), preferences: p, items: []) == .shiftChanged)
        #expect(take.status(now: pkt(21, 8), preferences: p, items: []) == .expired)
    }

    @Test func takePickMustStillBeMineAndOpen() {
        let p = shiftPreferences()
        var item = WorkItem(id: "c:9", identifier: "APP-9", title: "Pick", workspace: .linear); item.assignedToMe = true
        let byID = JudgeTake(writtenAt: pkt(20, 23), headline: "Do APP-9", pick: "c:9")
        let byIdentifier = JudgeTake(writtenAt: pkt(20, 23), headline: "Do APP-9", pick: "app-9")
        #expect(byID.status(now: pkt(20, 23, 30), preferences: p, items: [item]) == .fresh)
        #expect(byIdentifier.status(now: pkt(20, 23, 30), preferences: p, items: [item]) == .fresh)
        item.statusType = "completed"
        #expect(byID.status(now: pkt(20, 23, 30), preferences: p, items: [item]) == .pickClosed)
        #expect(byID.status(now: pkt(20, 23, 30), preferences: p, items: []) == .pickClosed)
    }

    @Test func takeFilesAreValidatedAndNewestWins() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Ralph-agent-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = root.appendingPathComponent("local"), shared = root.appendingPathComponent("shared")
        for url in [AgentFiles.localFolder(local), AgentFiles.sharedFolder(shared)] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try Data(#"{"version":1,"writtenAt":"2026-11-20T22:00:00+05:00","headline":"Older","reasons":[]}"#.utf8).write(to: AgentFiles.localFolder(local).appendingPathComponent("take.json"))
        try Data(#"{"version":1,"writtenAt":"2026-11-20T23:00:00+05:00","headline":"Newer","reasons":["a"]}"#.utf8).write(to: AgentFiles.sharedFolder(shared).appendingPathComponent("take.json"))
        #expect(AgentFiles.newestTake(localRoot: local, sharedRoot: shared)?.headline == "Newer")
        #expect(throws: (any Error).self) { try JudgeTake.decode(Data(#"{"version":2,"writtenAt":"2026-11-20T23:00:00Z","headline":"x","reasons":[]}"#.utf8)) }
        #expect(throws: (any Error).self) { try JudgeTake.decode(Data(#"{"version":1,"writtenAt":"2026-11-20T23:00:00Z","headline":"","reasons":[]}"#.utf8)) }
        #expect(throws: (any Error).self) { try JudgeTake.decode(Data(#"{"version":1,"writtenAt":"yesterday","headline":"x","reasons":[]}"#.utf8)) }
    }

    @Test func snapshotFilesStayPrivateLocallyAndOnlyReachAvailableSharedFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Ralph-agent-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let local = root.appendingPathComponent("local"), shared = root.appendingPathComponent("shared")
        try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        let snapshot = AgentSnapshot.build(state: AppState(), device: "Mac", appVersion: "t")
        let label = AgentFiles.deviceLabel(name: "Alex’s Mac mini", deviceID: "1a2b3c4d-0000-0000-0000-000000000000")
        #expect(label == "Alex-s-Mac-mini-1A2B3C")
        _ = try AgentFiles.write(snapshot, markdown: snapshot.markdown(), localRoot: local, sharedRoot: shared, deviceLabel: label)
        #expect(!FileManager.default.fileExists(atPath: shared.path))   // missing shared folder is skipped, not created
        let attributes = try FileManager.default.attributesOfItem(atPath: AgentFiles.localFolder(local).appendingPathComponent("now.json").path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        _ = try AgentFiles.write(snapshot, markdown: snapshot.markdown(), localRoot: local, sharedRoot: shared, deviceLabel: label)
        #expect(FileManager.default.fileExists(atPath: AgentFiles.sharedFolder(shared).appendingPathComponent("Macs/\(label)/now.md").path))
        #expect(FileManager.default.fileExists(atPath: AgentFiles.sharedFolder(shared).appendingPathComponent("README.md").path))
    }

    @Test func duskFollowsTheShiftUnlessPinned() {
        var p = shiftPreferences()
        #expect(p.isDusk(at: pkt(20, 23)) && p.isDusk(at: pkt(21, 5)))
        #expect(!p.isDusk(at: pkt(21, 6)) && !p.isDusk(at: pkt(20, 14)))
        p.appearance = "Day"; #expect(!p.isDusk(at: pkt(20, 23)))
        p.appearance = "Dusk"; #expect(p.isDusk(at: pkt(20, 12)))
        p = shiftPreferences()
        #expect(p.isWorkHours(at: pkt(20, 14)) && p.isWorkHours(at: pkt(21, 7)) && !p.isWorkHours(at: pkt(21, 9)))
    }

    @Test func oldStateGainsNewPreferenceDefaults() throws {
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(AppState())) as! [String: Any]
        var preferences = object["preferences"] as! [String: Any]
        for key in ["appearance", "workdayStart", "workdayEnd", "agentSnapshot", "cloudFolderOffered"] { preferences.removeValue(forKey: key) }
        object["preferences"] = preferences
        let state = try StateRepository.decode(JSONSerialization.data(withJSONObject: object))
        #expect(state.preferences.appearance == "Follow shift" && state.preferences.workdayEnd == 8 && state.preferences.agentSnapshot)
    }

    @Test func automaticBackupIntoICloudNeverCopiesAudio() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Ralph-cloud-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = StateRepository(root: root.appendingPathComponent("live")); try repo.prepare()
        let cloud = root.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Backups")
        try FileManager.default.createDirectory(at: cloud, withIntermediateDirectories: true)
        #expect(CloudDrive.syncs(cloud.path) && !CloudDrive.syncs(repo.root.path))
        var meeting = Meeting(title: "Call"); meeting.audioFile = "call.m4a"
        try Data("audio".utf8).write(to: repo.audioURL.appendingPathComponent("call.m4a"))
        var state = AppState(); state.meetings = [meeting]
        state.preferences.backupDirectory = cloud.path; state.preferences.backupIncludeAudio = true
        let backup = try #require(try Maintenance.automaticBackup(state: &state, repository: repo, force: true))
        let recordings = (try? FileManager.default.contentsOfDirectory(atPath: backup.appendingPathComponent("Recordings").path)) ?? []
        #expect(recordings.isEmpty)
        #expect(try StateRepository(root: backup).load().meetings.first?.audioFile == nil)
    }
}

func shiftPreferences() -> Preferences {
    var p = Preferences()
    p.timeZone = "Etc/GMT-5"
    return p
}
