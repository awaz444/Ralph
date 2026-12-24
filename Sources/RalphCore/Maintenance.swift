import Foundation

public enum Maintenance {
    /// Runs at launch; never removes an untranscribed recording.
    public static func expireAudio(state: inout AppState,repository: StateRepository,now: Date = Date()) throws -> Int {
        let days = max(1,state.preferences.audioRetentionDays), cutoff = now.addingTimeInterval(-Double(days)*86400)
        var expired: [String] = [], updated = state
        for index in updated.meetings.indices {
            let meeting = updated.meetings[index]
            if meeting.audioFile != nil, let transcribed = meeting.transcriptUpdatedAt, transcribed < cutoff, !meeting.transcript.isEmpty {
                expired.append(contentsOf: meeting.audioFiles); updated.meetings[index].audioFile = nil; updated.meetings[index].voices = nil
            }
        }
        guard !expired.isEmpty else { return 0 }
        try repository.save(updated); state = updated
        let stillUsed = Set(updated.meetings.flatMap(\.audioFiles))
        for file in Set(expired).subtracting(stillUsed) { let url = repository.audioURL.appendingPathComponent(file); if FileManager.default.fileExists(atPath:url.path) { try FileManager.default.removeItem(at:url) } }
        return expired.count
    }
    public static func automaticBackup(state: inout AppState,repository: StateRepository,now: Date = Date(),force: Bool = false) throws -> URL? {
        guard !state.preferences.backupDirectory.isEmpty,
              force || now.timeIntervalSince(state.preferences.lastAutoBackup ?? .distantPast) >= 86400 else { return nil }
        let destination = URL(fileURLWithPath:state.preferences.backupDirectory)
        guard FileManager.default.fileExists(atPath:destination.path) else { throw AppError.message("Backup folder is offline. Backups resume when the SSD is mounted.") }
        let root = destination.appendingPathComponent("Ralph-Backups")
        try FolderMigration.merge(FolderMigration.legacyBackups(in:destination),into:root)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let id = String(Int(now.timeIntervalSince1970)) + "-" + UUID().uuidString
        let temporary = root.appendingPathComponent(".pending-" + id), completed = root.appendingPathComponent("Backup-" + id)
        var export = state
        // Recordings never travel to an iCloud-synced destination, even when audio backups are enabled.
        if !state.preferences.backupIncludeAudio || CloudDrive.syncs(destination.path) { for index in export.meetings.indices { export.meetings[index].audioFile = nil; export.meetings[index].voices = nil } }
        do { try repository.export(to:temporary,state:export); try FileManager.default.moveItem(at:temporary,to:completed) }
        catch { try? FileManager.default.removeItem(at:temporary); throw error }
        state.preferences.lastAutoBackup = now
        let folders = try FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:[.creationDateKey,.isDirectoryKey]).filter { url in
            let suffix = String(url.lastPathComponent.dropFirst(7)).split(separator:"-",maxSplits:1)
            return url.lastPathComponent.hasPrefix("Backup-") && suffix.count == 2 && Double(suffix[0]) != nil && UUID(uuidString:String(suffix[1])) != nil && (try? url.resourceValues(forKeys:[.isDirectoryKey]).isDirectory) == true
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in folders.dropFirst(max(1,min(30,state.preferences.backupKeepCount))) { try FileManager.default.removeItem(at:old) }
        return completed
    }
}
