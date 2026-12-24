import Foundation
import Security
import AVFoundation
import ApplicationServices
import RalphCore

/// At launch, notices when Ralph's signature changed since the last launch on this Mac and clears its
/// own privacy entries that no longer work, so macOS asks once, cleanly. See `PermissionRepair`.
enum SigningCheck {
    static let bundleID = "dev.ralphdesk.quest"
    private static let key = "signingRequirement"

    /// This build's designated requirement, e.g. `identifier "…" and certificate leaf = H"…"`.
    static func designatedRequirement() -> String? {
        var code: SecCode?, staticCode: SecStaticCode?, requirement: SecRequirement?, text: CFString?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement,
              SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else { return nil }
        return text as String
    }

    @MainActor static func repair(shortcuts: TypedShortcuts, typedShortcutsOn: Bool) {
        // Only a certificate-signed Ralph decides: an ad-hoc copy must not clear the installed one's grants.
        guard Bundle.main.bundleIdentifier == bundleID, let current = designatedRequirement(), PermissionRepair.isAppSignature(current) else { return }
        let services = PermissionRepair.services(previous: UserDefaults.standard.string(forKey: key), current: current,
                                                 accessibilityTrusted: AXIsProcessTrusted(),
                                                 microphoneDenied: AVCaptureDevice.authorizationStatus(for: .audio) == .denied)
        var allReset = true
        for service in services {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", service, bundleID]
            reset.standardOutput = FileHandle.nullDevice; reset.standardError = FileHandle.nullDevice
            do { try reset.run(); reset.waitUntilExit(); if reset.terminationStatus != 0 { allReset = false } }
            catch { allReset = false; NSLog("Ralph: tccutil reset \(service) failed: \(error.localizedDescription)") }
        }
        // A failed reset is tried again at the next launch.
        if allReset { UserDefaults.standard.set(current, forKey: key) }
        if services.contains("Accessibility") && typedShortcutsOn { shortcuts.requestAccess() }
    }
}
