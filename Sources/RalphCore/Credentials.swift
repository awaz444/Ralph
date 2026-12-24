import Foundation
import Security

public enum Credentials {
    public static let service = "dev.ralphdesk.credentials"
    /// Logins live in `CredentialFile` (see there for why not the Keychain). One saved by an older
    /// Ralph is read from the Keychain once, which may ask one last time, and then kept in the file.
    /// Values read stay in memory for this run.
    public static func read(_ account: String, allowInteraction: Bool = true) -> String? {
        if let hit = cache.get(account) { return hit }
        let value = CredentialFile.standard.adopt(account) { readService(service, account: account, allowInteraction: allowInteraction) }
        if let value, !value.isEmpty { cache.set(account, value) }
        return value
    }
    /// Accounts an older Ralph saved in the Keychain. Reads attributes only, so it never asks.
    public static func keychainAccounts() -> [String] {
        let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecReturnAttributes as String:true,
                                   kSecMatchLimit as String:kSecMatchLimitAll,kSecUseAuthenticationUI as String:kSecUseAuthenticationUIFail]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let rows = result as? [[String:Any]] else { return [] }
        return Array(Set(rows.compactMap { $0[kSecAttrAccount as String] as? String })).sorted()
    }
    /// Moves every Keychain login not yet in the file across, asking at most once per login.
    /// The Keychain copies stay, so going back to 0.4.8 still finds them. Returns the accounts moved.
    @discardableResult public static func moveFromKeychain() -> [String] {
        let file = CredentialFile.standard
        return keychainAccounts().filter { file.read($0) == nil && read($0, allowInteraction: true) != nil }
    }
    private static let cache = TokenCache()
    /// Whether a saved item exists. Reads attributes only, so it never shows a permission prompt.
    public static func exists(_ account: String) -> Bool {
        if cache.get(account) != nil || CredentialFile.standard.read(account) != nil { return true }
        let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account,
                                   kSecReturnAttributes as String:true,kSecUseAuthenticationUI as String:kSecUseAuthenticationUIFail]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }
    public static func readService(_ service: String, account: String? = nil, allowInteraction: Bool = true) -> String? {
        var query: [String:Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecReturnData as String:true,kSecMatchLimit as String:kSecMatchLimitOne]
        if let account { query[kSecAttrAccount as String] = account }
        if !allowInteraction { query[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail }
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data:data,encoding:.utf8)
    }
    public static func save(_ value: String, account: String) throws {
        do { try CredentialFile.standard.save(value, account: account) }
        catch { throw AppError.message("Ralph could not save this connection: \(error.localizedDescription)") }
        cache.set(account, value)
    }
    /// Forgets the login everywhere Ralph kept it: the file and any older Keychain copy.
    public static func remove(_ account: String) throws {
        cache.set(account, nil)
        try CredentialFile.standard.remove(account)
        let status = SecItemDelete([kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account] as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AppError.message("Keychain could not remove this connection.") }
    }
}

private final class TokenCache: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String:String] = [:]
    func get(_ account: String) -> String? { lock.lock(); defer { lock.unlock() }; return values[account] }
    func set(_ account: String, _ value: String?) { lock.lock(); values[account] = value; lock.unlock() }
}
