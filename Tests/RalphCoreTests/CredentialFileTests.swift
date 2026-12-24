import Testing
import Foundation
@testable import RalphCore

@Suite struct CredentialFileTests {
    /// A fresh, not-yet-existing folder per test, like a Mac that has never saved a login.
    private func file() -> CredentialFile {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ralph-credentials-\(UUID().uuidString)", isDirectory: true)
        return CredentialFile(url: folder.appendingPathComponent("credentials.json"))
    }
    private func mode(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }

    @Test func savesPrivately() throws {
        let logins = file()
        try logins.save("abc", account: "linear")
        #expect(logins.read("linear") == "abc")
        #expect(try mode(logins.url) == 0o600)
        #expect(try mode(logins.url.deletingLastPathComponent()) == 0o700)
        #expect(try logins.url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    }

    @Test func removeKeepsOthers() throws {
        let logins = file()
        try logins.save("c-token", account: "linear")
        try logins.save("g-token", account: "github")
        try logins.remove("linear")
        #expect(logins.read("linear") == nil)
        #expect(logins.read("github") == "g-token")
    }

    @Test func adoptCopiesOnce() {
        let logins = file()
        var calls = 0
        let fallback = { calls += 1; return Optional("tok") }
        #expect(logins.adopt("linear", from: fallback) == "tok")
        #expect(logins.adopt("linear", from: fallback) == "tok")
        #expect(calls == 1)
        #expect(logins.read("linear") == "tok")
    }

    @Test func adoptSkipsEmpty() {
        let logins = file()
        #expect(logins.adopt("linear") { nil } == nil)
        #expect(logins.adopt("linear") { "" } == nil)
        #expect(logins.read("linear") == nil)
    }

    @Test func corruptFileIsEmpty() throws {
        let logins = file()
        try FileManager.default.createDirectory(at: logins.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: logins.url)
        #expect(logins.read("linear") == nil)
        try logins.save("x", account: "linear")
        #expect(logins.read("linear") == "x")
    }
}
