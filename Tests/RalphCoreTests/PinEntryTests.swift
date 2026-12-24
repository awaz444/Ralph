import Foundation
import Testing
@testable import RalphCore

struct PinEntryTests {
    @Test func keepsDigitsOnly() {
        var entry = PinEntry()
        entry.type("1a2")
        #expect(entry.digits == "12"); #expect(!entry.isComplete)
    }
    @Test func stopsAtFour() {
        var entry = PinEntry()
        entry.type("123456")
        #expect(entry.digits == "1234"); #expect(entry.isComplete)
        entry.type("9")
        #expect(entry.digits == "1234")
    }
    @Test func backspaceRemovesLast() {
        var entry = PinEntry()
        entry.type("123"); entry.backspace()
        #expect(entry.digits == "12")
        entry.clear(); entry.backspace()
        #expect(entry.digits.isEmpty)
    }
    @Test func pasteKeepsDigits() {
        var entry = PinEntry()
        entry.type(" 12-34 ")
        #expect(entry.digits == "1234"); #expect(entry.isComplete)
    }
    @Test func newPinIsFourDigits() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at:root) }
        let vault = PinVault(root:root)
        #expect(throws:(any Error).self) { try vault.set("123") }
        #expect(throws:(any Error).self) { try vault.set("12345") }
        try vault.set("1234")
        #expect(try vault.verify("1234"))
    }
}
