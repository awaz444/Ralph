import Testing
import Foundation
@testable import RalphCore

@Suite struct RenameTests {
    private let fm = FileManager.default
    private func temp() throws -> URL {
        let url = fm.temporaryDirectory.appendingPathComponent("Ralph-rename-" + UUID().uuidString)
        try fm.createDirectory(at: url, withIntermediateDirectories: true); return url
    }
    private func write(_ text: String, _ url: URL, age: TimeInterval = 0) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
    }

    @Test func oldICloudFolderMovesToRalphAndPreferenceFollows() throws {
        let cloud = try temp(); defer { try? fm.removeItem(at: cloud) }
        let old = cloud.appendingPathComponent(LegacyNames.cloudFolder)
        try write("notes", old.appendingPathComponent(LegacyNames.notebook).appendingPathComponent("device.json"))
        try write("snapshot", old.appendingPathComponent("Agent/Macs/mini/now.md"))
        var preferences = Preferences(); preferences.sharedDirectory = old.path
        #expect(try FolderMigration.migrateSharedFolder(&preferences, cloudRoot: cloud))
        let ralph = cloud.appendingPathComponent("Ralph")
        #expect(preferences.sharedDirectory == ralph.path)
        #expect(!fm.fileExists(atPath: old.path))
        #expect(try String(contentsOf: ralph.appendingPathComponent("Agent/Macs/mini/now.md")) == "snapshot")
        // A second launch changes nothing.
        #expect(try !FolderMigration.migrateSharedFolder(&preferences, cloudRoot: cloud))
    }

    @Test func folderAlreadyRenamedByTheOtherMacIsAdopted() throws {
        let cloud = try temp(); defer { try? fm.removeItem(at: cloud) }
        try write("from the Air", cloud.appendingPathComponent("Ralph/Agent/README.md"))
        var preferences = Preferences(); preferences.sharedDirectory = cloud.appendingPathComponent(LegacyNames.cloudFolder).path
        #expect(try FolderMigration.migrateSharedFolder(&preferences, cloudRoot: cloud))
        #expect(preferences.sharedDirectory == cloud.appendingPathComponent("Ralph").path)
        #expect(!fm.fileExists(atPath: cloud.appendingPathComponent(LegacyNames.cloudFolder).path))
    }

    @Test func customSharedFolderIsLeftAlone() throws {
        let cloud = try temp(); defer { try? fm.removeItem(at: cloud) }
        var preferences = Preferences(); preferences.sharedDirectory = cloud.appendingPathComponent("Work sync").path
        #expect(try !FolderMigration.migrateSharedFolder(&preferences, cloudRoot: cloud))
        #expect(preferences.sharedDirectory == cloud.appendingPathComponent("Work sync").path)
    }

    @Test func mergeKeepsTheNewerCopyAndRemovesTheOldFolder() throws {
        let root = try temp(); defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("old"), new = root.appendingPathComponent("new")
        try write("old newer", old.appendingPathComponent("a.json"), age: 0)
        try write("new older", new.appendingPathComponent("a.json"), age: 600)
        try write("old stale", old.appendingPathComponent("b.json"), age: 600)
        try write("new fresh", new.appendingPathComponent("b.json"), age: 0)
        try write("only old", old.appendingPathComponent("sub/c.json"))
        #expect(try FolderMigration.merge(old, into: new))
        #expect(try String(contentsOf: new.appendingPathComponent("a.json")) == "old newer")
        #expect(try String(contentsOf: new.appendingPathComponent("b.json")) == "new fresh")
        #expect(try String(contentsOf: new.appendingPathComponent("sub/c.json")) == "only old")
        #expect(!fm.fileExists(atPath: old.path))
    }

    @Test func notebookFromAnOlderBuildIsStillImported() throws {
        let root = try temp(); defer { try? fm.removeItem(at: root) }
        let shared = root.appendingPathComponent("shared"); try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        var older = AppState(); var meeting = Meeting(title: "Standup"); meeting.transcript = "Written on the old build"; older.meetings = [meeting]
        _ = try NotebookSync.sync(state: &older, sharedRoot: shared, localRoot: root.appendingPathComponent("older"))
        // Simulate the older build's folder name.
        try fm.moveItem(at: shared.appendingPathComponent("Notebook"), to: FolderMigration.legacyNotebook(in: shared))
        var current = AppState()
        _ = try NotebookSync.sync(state: &current, sharedRoot: shared, localRoot: root.appendingPathComponent("current"))
        #expect(current.meetings.contains { $0.transcript == "Written on the old build" })
        #expect(!fm.fileExists(atPath: FolderMigration.legacyNotebook(in: shared).path))
        #expect(try fm.contentsOfDirectory(atPath: shared.path) == ["Notebook"])
    }

    @Test func oldBackupsMoveIntoRalphBackupsAndStillCountTowardsTheLimit() throws {
        let root = try temp(); defer { try? fm.removeItem(at: root) }
        let repo = StateRepository(root: root.appendingPathComponent("live")); try repo.prepare()
        let ssd = root.appendingPathComponent("ssd")
        let oldBackup = FolderMigration.legacyBackups(in: ssd).appendingPathComponent("Backup-1600000000-" + UUID().uuidString)
        try write("{}", oldBackup.appendingPathComponent("state.json"))
        var state = AppState(); state.preferences.backupDirectory = ssd.path; state.preferences.backupKeepCount = 2
        _ = try Maintenance.automaticBackup(state: &state, repository: repo, now: Date(timeIntervalSince1970: 1700000000))
        #expect(try fm.contentsOfDirectory(atPath: ssd.path) == ["Ralph-Backups"])
        let names = try fm.contentsOfDirectory(atPath: ssd.appendingPathComponent("Ralph-Backups").path)
        #expect(names.count == 2 && names.contains(oldBackup.lastPathComponent))
    }
}
