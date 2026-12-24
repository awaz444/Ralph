import Foundation

/// Ralph's saved logins (GitHub, Linear), in a file only this Mac account can read.
///
/// Why not the Keychain: without an Apple-issued certificate, macOS ties a Keychain item's approval to
/// one build's code hash, so every Ralph update asked for the password again. This file never asks. Any program running as you could read it.
///
/// Kept out of everything that copies Ralph's data: backups and notebook sync copy named files only,
/// the install ZIP holds none of it, and the file is excluded from Time Machine.
public struct CredentialFile {
    public let url: URL
    public init(url: URL) { self.url = url }
    public static var standard: CredentialFile {
        CredentialFile(url: StateRepository.defaultRoot.appendingPathComponent("credentials.json"))
    }

    public func read(_ account: String) -> String? {
        guard let value = load()[account], !value.isEmpty else { return nil }
        return value
    }
    public func save(_ value: String, account: String) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var logins = load(); logins[account] = value; try write(logins)
    }
    public func remove(_ account: String) throws {
        Self.lock.lock(); defer { Self.lock.unlock() }
        var logins = load()
        guard logins.removeValue(forKey: account) != nil else { return }
        try write(logins)
    }
    /// The saved login, or the fallback's (an older Keychain copy), which is then kept here so the
    /// fallback is never asked again.
    public func adopt(_ account: String, from fallback: () -> String?) -> String? {
        if let value = read(account) { return value }
        guard let value = fallback(), !value.isEmpty else { return nil }
        try? save(value, account: account)
        return value
    }

    /// Background refreshes and the launch move can save at the same moment; one at a time, so
    /// neither drops the other's login.
    private static let lock = NSLock()
    /// An unreadable or hand-broken file counts as empty: callers fall back to the Keychain, and the
    /// next save writes a valid file.
    private func load() -> [String:String] {
        guard let data = try? Data(contentsOf: url),
              let logins = try? JSONDecoder().decode([String:String].self, from: data) else { return [:] }
        return logins
    }
    private func write(_ logins: [String:String]) throws {
        let fm = FileManager.default, folder = url.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(logins).write(to: url, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        var target = url; try target.setResourceValues(values)
    }
}
