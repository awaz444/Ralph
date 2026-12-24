import SwiftUI
import CoreText

enum Type {
    static func register() {
        guard let directory = Bundle.main.resourceURL?.appendingPathComponent("Fonts"), let files = try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) else { return }
        for file in files where file.pathExtension == "ttf" { CTFontManagerRegisterFontsForURL(file as CFURL,.process,nil) }
    }
    static func body(size: CGFloat = 13,weight: Font.Weight = .regular,design: Font.Design = .default) -> Font {
        let face: String
        switch weight { case .black,.heavy: face = "ExtraBold"; case .bold: face = "Bold"; case .semibold: face = "SemiBold"; case .medium: face = "Medium"; default: face = "Regular" }
        let font = Font.custom("PlusJakartaSans-" + face,size:size)
        return design == .monospaced ? font.monospacedDigit():font
    }
    /// Pixeled is a display face: logo, page titles and section headings (≥ 11pt) only.
    static func pixel(_ size: CGFloat) -> Font {
        NSFont(name:"Pixeled",size:size) == nil ? .system(size:size,weight:.heavy,design:.rounded) : .custom("Pixeled",size:size)
    }
    /// Ticket ids, paths and timers.
    static func code(_ size: CGFloat,weight: Font.Weight = .regular) -> Font { .system(size:size,weight:weight,design:.monospaced) }
}
