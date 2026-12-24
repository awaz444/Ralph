/// Which of Ralph's own macOS privacy entries to clear at launch.
///
/// macOS stores each grant with the signature of the build that got it. A grant made for an earlier,
/// differently signed build (an ad-hoc one, say) stays listed and can even show as switched on, but
/// does nothing for this one, and macOS won't ask again while it's there. That is what broke `;ask`
/// on the Mini. Clearing it lets macOS ask once, cleanly. A grant that works is never touched.
public enum PermissionRepair {
    /// Whether a designated requirement names a certificate, as every packaged Ralph's does. A
    /// `cdhash` requirement is an ad-hoc or unfinished build (packaging stopped before signing): such a
    /// copy must never reset the grants of the real, installed Ralph, which share its bundle identifier.
    public static func isAppSignature(_ requirement: String) -> Bool {
        requirement.contains("certificate leaf") || requirement.contains("anchor apple")
    }
    /// `tccutil` service names, in the order to reset them.
    /// - Parameters:
    ///   - previous: the designated requirement Ralph saw at its last launch on this Mac, if any.
    ///   - current: this build's designated requirement; nil for an unsigned or dev build.
    public static func services(previous: String?, current: String?, accessibilityTrusted: Bool, microphoneDenied: Bool) -> [String] {
        guard let current, isAppSignature(current), previous != current else { return [] }
        var services: [String] = []
        if !accessibilityTrusted { services.append("Accessibility") }
        if microphoneDenied { services.append("Microphone") }
        return services
    }
}
