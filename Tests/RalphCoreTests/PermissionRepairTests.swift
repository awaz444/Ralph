import Testing
@testable import RalphCore

@Suite struct PermissionRepairTests {
    @Test func sameSignatureNeverResets() {
        #expect(PermissionRepair.services(previous: "certificate leaf = H\"R\"", current: "certificate leaf = H\"R\"", accessibilityTrusted: false, microphoneDenied: true) == [])
    }
    @Test func changedSignatureLeavesWorkingAlone() {
        #expect(PermissionRepair.services(previous: "A", current: "certificate leaf = H\"B\"", accessibilityTrusted: true, microphoneDenied: false) == [])
    }
    @Test func changedSignatureResetsBroken() {
        #expect(PermissionRepair.services(previous: "A", current: "certificate leaf = H\"B\"", accessibilityTrusted: false, microphoneDenied: true) == ["Accessibility", "Microphone"])
    }
    /// The first launch of a Ralph that records its signature (or any build on a Mac that ran an
    /// ad-hoc one): only what doesn't work is cleared.
    @Test func firstRunResetsOnlyBroken() {
        #expect(PermissionRepair.services(previous: nil, current: "certificate leaf = H\"B\"", accessibilityTrusted: false, microphoneDenied: false) == ["Accessibility"])
    }
    /// A bundle left with the linker's ad-hoc signature (packaging stopped before signing) must not
    /// clear the installed Ralph's working grants.
    @Test func adHocNeverResets() {
        #expect(PermissionRepair.services(previous: "identifier \"dev.localcompanion.quest\" and certificate leaf = H\"abcdef01\"",
                                          current: "cdhash H\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"",
                                          accessibilityTrusted: false, microphoneDenied: true) == [])
    }
    @Test func onlyCertificateSignaturesCount() {
        #expect(PermissionRepair.isAppSignature("identifier \"dev.localcompanion.quest\" and certificate leaf = H\"abcdef01\""))
        #expect(PermissionRepair.isAppSignature("identifier \"x\" and anchor apple generic and certificate leaf[subject.CN] = \"Apple Development: A (B)\""))
        #expect(!PermissionRepair.isAppSignature("cdhash H\"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\""))
    }
    @Test func unsignedNeverResets() {
        #expect(PermissionRepair.services(previous: "A", current: nil, accessibilityTrusted: false, microphoneDenied: true) == [])
    }
}
