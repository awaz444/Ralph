import Foundation

/// iCloud Drive is used only as a plain synced folder. No CloudKit container or
/// entitlement is involved, so this works with the ad-hoc signed personal build.
public enum CloudDrive {
    public static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }
    public static var available: Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.path, isDirectory: &directory) && directory.boolValue
    }
    /// The shared Ralph folder both Macs pick automatically: iCloud Drive/Ralph.
    public static let folderName = "Ralph"
    public static var ralphFolder: URL { root.appendingPathComponent(folderName, isDirectory: true) }

    /// True when files written under `path` upload to iCloud: iCloud Drive itself, or
    /// Desktop & Documents sync (where the path still looks local). Recordings must never go there.
    public static func syncs(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        let url = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath()
        if url.path.contains("/Library/Mobile Documents/") { return true }
        var probe = url
        while probe.path != "/" && !probe.path.isEmpty {
            if FileManager.default.fileExists(atPath: probe.path) {
                return (try? probe.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem) == true
            }
            probe.deleteLastPathComponent()
        }
        return false
    }

    /// Asks iCloud to materialize evicted files in `folder` ("Optimize Mac Storage" on a Mac).
    /// macOS 14+ usually downloads dataless files on read; older placeholder names are handled too.
    public static func requestDownloads(in folder: URL) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasPrefix(".") && name.hasSuffix(".icloud") {
            let real = String(name.dropFirst().dropLast(".icloud".count))
            guard !real.isEmpty else { continue }
            try? fm.startDownloadingUbiquitousItem(at: folder.appendingPathComponent(real))
        }
    }
}
