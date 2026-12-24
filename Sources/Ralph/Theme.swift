import SwiftUI
import AppKit
import RalphCore

/// Every color is lifted from the Ralph sprite (ink, slate, wing, stone, toast, crust, bottle, plum).
/// Each token has a day and a dusk value; AppKit resolves it against the window appearance,
/// which follows the 22:00–06:00 shift unless pinned in Settings.
enum Palette {
    static let background = dyn(0xF7F0E3, 0x1C1A27)
    // Warm cream like the content side (the raised tone), not the old cool grey-blue.
    static let sidebar = dyn(0xF3E9D8, 0x232131)
    static let panel = dyn(0xFFFBF3, 0x2A273C)
    static let raised = dyn(0xF3E9D8, 0x353149)
    static let field = dyn(0xFFFEFA, 0x15131E)
    static let line = dyn(0xDDD0BB, 0x403B58)
    /// Sticker outlines and hard shadows.
    static let ink = dyn(0x2A273C, 0x0A0910)
    static let fieldLine = dyn(0x2A273C, 0x6C6889)
    static let text = dyn(0x2A273C, 0xF4EBDA)
    static let secondary = dyn(0x5F5A70, 0xA9A5BE)
    static let green = dyn(0x13573A, 0x6CC797)
    static let greenFill = dyn(0x17603F, 0x2E8A5B)
    static let slate = dyn(0x36405B, 0xA3B1CF)
    static let wing = Color(hex:0x7D8BA6)
    static let crust = dyn(0xA95610, 0xEBA563)
    static let plum = dyn(0x4C174D, 0xD39BD5)
    static let toast = Color(hex:0xF2CA97)
    static let onToast = Color(hex:0x2A273C)
    static let ochre = dyn(0x85580F, 0xE6BA6A)
    static let record = dyn(0xB2392A, 0xF2836F)
    /// Fill for record buttons; deep enough for white text in both themes.
    static let recordFill = dyn(0xB2392A, 0xB8402F)
    static let focus = dyn(0x17603F, 0xF2CA97)
    static let sticker = dyn(0xFFFDF7, 0xF4EBDA)

    // Older names used across views.
    static let mint = green, blue = slate, amber = ochre

    static func workspace(_ workspace: Workspace) -> Color { workspace == .linear ? slate : green }

    static func dyn(_ day: UInt, _ dusk: UInt) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? NSColor(hex:dusk) : NSColor(hex:day)
        })
    }
}

extension Color {
    init(hex: UInt) { self.init(.sRGB,red:Double((hex >> 16) & 255)/255,green:Double((hex >> 8) & 255)/255,blue:Double(hex & 255)/255,opacity:1) }
}
extension NSColor {
    convenience init(hex: UInt) { self.init(srgbRed:CGFloat((hex >> 16) & 255)/255,green:CGFloat((hex >> 8) & 255)/255,blue:CGFloat(hex & 255)/255,alpha:1) }
}

/// A rectangle with stepped "pixel" corners, like the sprite's outline.
struct PixelRect: InsettableShape {
    var notch: CGFloat = 3
    var inset: CGFloat = 0
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx:inset,dy:inset), n = max(0,min(notch,r.width/2,r.height/2))
        var p = Path()
        p.move(to:CGPoint(x:r.minX+n,y:r.minY))
        p.addLine(to:CGPoint(x:r.maxX-n,y:r.minY)); p.addLine(to:CGPoint(x:r.maxX-n,y:r.minY+n)); p.addLine(to:CGPoint(x:r.maxX,y:r.minY+n))
        p.addLine(to:CGPoint(x:r.maxX,y:r.maxY-n)); p.addLine(to:CGPoint(x:r.maxX-n,y:r.maxY-n)); p.addLine(to:CGPoint(x:r.maxX-n,y:r.maxY))
        p.addLine(to:CGPoint(x:r.minX+n,y:r.maxY)); p.addLine(to:CGPoint(x:r.minX+n,y:r.maxY-n)); p.addLine(to:CGPoint(x:r.minX,y:r.maxY-n))
        p.addLine(to:CGPoint(x:r.minX,y:r.minY+n)); p.addLine(to:CGPoint(x:r.minX+n,y:r.minY+n))
        p.closeSubpath(); return p
    }
    func inset(by amount: CGFloat) -> PixelRect { var copy = self; copy.inset += amount; return copy }
}

extension View {
    /// Die-cut sticker card: ink outline plus a hard offset shadow.
    func sticker(_ fill: Color = Palette.panel,padding: CGFloat = 20,shadow: CGFloat = 4,line: CGFloat = 2,outline: Color = Palette.ink,notch: CGFloat = 4) -> some View {
        self.padding(padding)
            .background(PixelRect(notch:notch).fill(fill))
            .overlay(PixelRect(notch:notch).strokeBorder(outline,lineWidth:line))
            .background(PixelRect(notch:notch).fill(Palette.ink).offset(x:shadow,y:shadow))
    }
    func panel(_ fill: Color = Palette.panel) -> some View { sticker(fill,padding:20,shadow:3,line:1.5) }
    func smallLabel(_ color: Color = Palette.secondary) -> some View { self.font(Type.body(size:10,weight:.bold)).tracking(0.9).foregroundStyle(color) }
}

/// Primary action: filled sticker that presses down into its shadow.
struct PixelButton: ButtonStyle {
    var color = Palette.greenFill
    var textColor = Color.white
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        StickerButtonBody(configuration:configuration,fill:color,text:textColor,compact:compact,shadow:3,line:2)
    }
}
/// Secondary action: paper sticker with an ink outline.
struct QuietButton: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        StickerButtonBody(configuration:configuration,fill:Palette.panel,text:Palette.text,compact:compact,shadow:2,line:1.5,weight:.semibold)
    }
}
private struct StickerButtonBody: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false
    let configuration: ButtonStyle.Configuration
    var fill: Color, text: Color, compact: Bool, shadow: CGFloat, line: CGFloat
    var weight: Font.Weight = .bold
    var body: some View {
        let pressed = configuration.isPressed && isEnabled, lift: CGFloat = hovering && isEnabled && !pressed ? 1 : 0
        configuration.label.font(Type.body(size:compact ? 11.5:12.5,weight:weight)).foregroundStyle(text).lineLimit(1)
            .padding(.horizontal,compact ? 10:14).frame(minHeight:compact ? 28:34)
            .background(PixelRect(notch:2).fill(pressed ? fill.opacity(0.85):fill))
            .overlay(PixelRect(notch:2).strokeBorder(Palette.ink,lineWidth:line))
            .background(PixelRect(notch:2).fill(Palette.ink).offset(x:pressed ? 0:shadow+lift,y:pressed ? 0:shadow+lift))
            .offset(x:pressed ? shadow-1:-lift,y:pressed ? shadow-1:-lift)
            .opacity(isEnabled ? 1:0.42).contentShape(Rectangle())
            .onHover { hovering = $0 }.animation(.easeOut(duration:0.08),value:pressed).animation(.easeOut(duration:0.1),value:hovering)
    }
}
/// Tertiary action: text only, tinted on hover.
struct GhostButton: ButtonStyle {
    var color = Palette.green
    func makeBody(configuration: Configuration) -> some View { GhostBody(configuration:configuration,color:color) }
    private struct GhostBody: View {
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false
        let configuration: ButtonStyle.Configuration; var color: Color
        var body: some View {
            configuration.label.font(Type.body(size:12,weight:.semibold)).foregroundStyle(color).padding(.horizontal,8).frame(minHeight:28)
                .background(PixelRect(notch:2).fill(hovering || configuration.isPressed ? Palette.raised:.clear))
                .opacity(isEnabled ? 1:0.4).contentShape(Rectangle()).onHover { hovering = $0 }
        }
    }
}

struct Badge: View {
    var text: String; var color: Color = Palette.green
    var body: some View {
        Text(text).font(Type.body(size:10,weight:.semibold)).foregroundStyle(color).lineLimit(1).padding(.horizontal,7).padding(.vertical,3)
            .background(PixelRect(notch:1.5).fill(color.opacity(0.12))).overlay(PixelRect(notch:1.5).strokeBorder(color.opacity(0.45),lineWidth:1))
    }
}
/// Solid toast tag, used for "UP NEXT" and other headline markers.
struct ToastTag: View {
    var text: String; var color = Palette.toast
    var body: some View {
        Text(text).font(Type.body(size:10,weight:.heavy)).tracking(0.8).foregroundStyle(Palette.onToast).padding(.horizontal,8).padding(.vertical,4)
            .background(PixelRect(notch:1.5).fill(color)).overlay(PixelRect(notch:1.5).strokeBorder(Palette.ink,lineWidth:1.5))
    }
}
struct PixelStar: View {
    var color = Palette.ochre
    var body: some View {
        Canvas { context, size in
            let rows = ["00100","01110","11111","01110","00100"], unit = min(size.width,size.height)/5
            for (y,row) in rows.enumerated() { for (x,value) in row.enumerated() where value == "1" {
                context.fill(Path(CGRect(x:CGFloat(x)*unit,y:CGFloat(y)*unit,width:unit,height:unit)),with:.color(color),style:FillStyle(antialiased:false))
            } }
        }.accessibilityHidden(true)
    }
}
/// Square pixel bullet used in reason lists.
struct PixelDot: View {
    var color = Palette.green
    var body: some View { Rectangle().fill(color).frame(width:5,height:5).accessibilityHidden(true) }
}
struct EmptyState: View {
    var icon: String; var title: String; var detail: String; var mood: RalphMood? = nil
    var body: some View {
        VStack(spacing:12) {
            if let mood { RalphSprite(mood:mood).frame(width:72,height:72) } else { Image(systemName:icon).font(.system(size:24,weight:.semibold)).foregroundStyle(Palette.green) }
            Text(title).font(Type.body(size:16,weight:.semibold)).foregroundStyle(Palette.text)
            Text(detail).font(Type.body(size:12.5)).foregroundStyle(Palette.secondary).multilineTextAlignment(.center).frame(maxWidth:390)
        }.frame(maxWidth:.infinity).padding(32)
    }
}
struct SectionHeading: View {
    var title: String; var trailing: String = ""
    var body: some View { HStack(alignment:.firstTextBaseline) { Text(title).font(Type.pixel(11)).foregroundStyle(Palette.text); Spacer(); Text(trailing).smallLabel() }.padding(.bottom,2) }
}
/// Thin rule used inside stickers.
struct InkRule: View { var body: some View { Rectangle().fill(Palette.line).frame(height:1) } }
