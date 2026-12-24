import Foundation

/// Folder names written by builds before 0.3.1. They exist only so folders made by an
/// older build move to the current names. Delete this file once every Mac runs 0.3.1+.
enum LegacyNames {
    static let cloudFolder = "Pigeon"
    static let notebook = "Quest-Shared"
    static let backups = "Quest-Backups"
}

public enum FolderMigration {
    /// Moves `old` into `new`. When both hold the same entry, the newer file wins: every
    /// file in these folders is written by exactly one Mac, so the older copy is a stale
    /// duplicate. A file/folder clash is left untouched. Returns true if `old` existed.
    @discardableResult
    public static func merge(_ old: URL, into new: URL) throws -> Bool {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: old.path, isDirectory: &isDirectory), isDirectory.boolValue else { return false }
        if !fm.fileExists(atPath: new.path) {
            try fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: old, to: new)
            return true
        }
        for name in try fm.contentsOfDirectory(atPath: old.path) {
            let from = old.appendingPathComponent(name), to = new.appendingPathComponent(name)
            var fromDirectory: ObjCBool = false, toDirectory: ObjCBool = false
            _ = fm.fileExists(atPath: from.path, isDirectory: &fromDirectory)
            guard fm.fileExists(atPath: to.path, isDirectory: &toDirectory) else { try fm.moveItem(at: from, to: to); continue }
            if fromDirectory.boolValue && toDirectory.boolValue { try merge(from, into: to); continue }
            guard fromDirectory.boolValue == toDirectory.boolValue else { continue }
            if modified(from) > modified(to) { _ = try fm.replaceItemAt(to, withItemAt: from) }
            else { try fm.removeItem(at: from) }
        }
        if (try? fm.contentsOfDirectory(atPath: old.path))?.isEmpty == true { try fm.removeItem(at: old) }
        return true
    }

    /// Points a shared folder left at the old iCloud name to iCloud Drive/Ralph, moving its contents.
    /// Returns true when the preference changed.
    public static func migrateSharedFolder(_ preferences: inout Preferences, cloudRoot: URL = CloudDrive.root) throws -> Bool {
        let legacy = cloudRoot.appendingPathComponent(LegacyNames.cloudFolder, isDirectory: true)
        guard !preferences.sharedDirectory.isEmpty,
              URL(fileURLWithPath: preferences.sharedDirectory).standardizedFileURL.path == legacy.standardizedFileURL.path else { return false }
        let current = cloudRoot.appendingPathComponent(CloudDrive.folderName, isDirectory: true)
        // Another Mac may already have renamed it; iCloud then delivers only the new folder.
        if !(try merge(legacy, into: current)) {
            try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        preferences.sharedDirectory = current.path
        return true
    }

    static func legacyNotebook(in sharedRoot: URL) -> URL { sharedRoot.appendingPathComponent(LegacyNames.notebook, isDirectory: true) }
    static func legacyBackups(in destination: URL) -> URL { destination.appendingPathComponent(LegacyNames.backups, isDirectory: true) }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }
}
