import SwiftUI

enum RalphMood: String {
    case idle, asleep, letter, alert, happy
    var accessibility: String {
        switch self {
        case .idle: return "Pixel Ralph wearing toast"
        case .asleep: return "Pixel Ralph asleep"
        case .letter: return "Pixel Ralph holding a letter"
        case .alert: return "Pixel Ralph raising an alarm"
        case .happy: return "Pixel Ralph looking pleased"
        }
    }
}

/// Ralph, drawn from its 24×24 pixel grid so it can change mood.
/// `base` is transcribed unchanged from Assets/ralph.svg (which still generates the app icon).
/// Mood accessories are added on top in the same palette; a die-cut border keeps it legible at dusk.
struct RalphSprite: View {
    var mood: RalphMood = .idle
    var border = true

    static let base = [
        ".......####.............",
        "......#SSSS#............",
        ".....#SSSSSS#...........",
        ".....#SS#oSS#...........",
        "....#TSSSSSSS#B.........",
        "....##SSSSSGS#TB........",
        "......#SGGGGS#TTB.......",
        "....BB#GGGGGS#.TCB......",
        "...BT#GGGGGP#.TTCB......",
        "..BTT#PPPPP#TTTBB.......",
        ".BTT#PPPPP#TTCBWW###....",
        "BCTT#SPPS#TTTBWHHIHS##..",
        "BCTT.#S##TTTBWHHHHHWWW##",
        ".BTT.##TTTCBSWHHHHHWSS#.",
        "..BTTTTCCCBSWWWHHHH###..",
        "...BCCTBBBSWWWWWHH#SSI#.",
        "....BBBSSSWWWWWWWWS#III#",
        "......##SSSWWWWWSS#.#I#.",
        ".......###IWWWS###...#..",
        "......#CCC#####.........",
        ".....#C#C#..#CC#........",
        "......#.#..#CC#.........",
        "..........#C##..........",
        "...........#............"
    ]
    static let colors: [Character: Color] = [
        "#": Color(hex:0x000000), "o": Color(hex:0xFFFFFF), "S": Color(hex:0x36405B), "I": Color(hex:0x2A273C),
        "G": Color(hex:0x0A492A), "P": Color(hex:0x4C174D), "W": Color(hex:0x7D8BA6), "H": Color(hex:0xBFBDA5),
        "T": Color(hex:0xF2CA97), "C": Color(hex:0xA95610), "B": Color(hex:0x513512), "R": Color(hex:0xB2392A),
        "w": Color(hex:0x7D8BA6), "c": Color(hex:0xC8661A)
    ]
    /// Pixels added or replaced per mood: (x, y, color key).
    /// Accessory pixel art, drawn on the same 24×24 grid. "." leaves the base sprite untouched.
    static let overlays: [RalphMood: [String]] = [
        // Closed eye, then a big Z and a small z drifting up-right.
        .asleep: [
            "...............wwww.....",
            ".................w......",
            "................w.......",
            ".........#.....wwww.....",
            "........................",
            "....................www.",
            ".....................w..",
            "....................www."],
        // A sealed letter held at the beak.
        .letter: [
            "........................",
            "#####...................",
            "#ooo#...................",
            "#oRo#...................",
            "####...................."],
        // Exclamation mark above the head and a worried brow.
        .alert: [
            ".................cc.....",
            ".................cc.....",
            "........##.......cc.....",
            "........................",
            ".................cc....."],
        // Smiling eye (^) and two sparkles.
        .happy: [
            ".................c......",
            "................ccc.....",
            ".........#.......c......",
            ".........S#.............",
            ".....................c..",
            "....................ccc.",
            ".....................c.."]
    ]
    static func accessories(_ mood: RalphMood) -> [(Int,Int,Character)] {
        var pixels: [(Int,Int,Character)] = []
        for (y,row) in (overlays[mood] ?? []).enumerated() {
            for (x,c) in row.enumerated() where c != "." { pixels.append((x,y,c)) }
        }
        return pixels
    }
    static func grid(_ mood: RalphMood) -> [[Character]] {
        var grid = base.map { Array($0) }
        for (x,y,c) in accessories(mood) where grid.indices.contains(y) && grid[y].indices.contains(x) { grid[y][x] = c }
        return grid
    }

    var body: some View {
        Canvas { context, size in
            let grid = Self.grid(mood)
            let cells: CGFloat = border ? 26 : 24, offset: CGFloat = border ? 1 : 0
            let unit = floor(min(size.width,size.height)/cells * 2)/2
            let origin = CGPoint(x:(size.width - unit*cells)/2,y:(size.height - unit*cells)/2)
            func rect(_ x: Int,_ y: Int,_ grow: CGFloat = 0) -> CGRect {
                CGRect(x:origin.x + (CGFloat(x)+offset-grow)*unit,y:origin.y + (CGFloat(y)+offset-grow)*unit,width:unit*(1+grow*2),height:unit*(1+grow*2))
            }
            if border {
                var silhouette = Path()
                for (y,row) in grid.enumerated() { for (x,c) in row.enumerated() where c != "." && !c.isLowercase || c == "o" { silhouette.addRect(rect(x,y,1)) } }
                context.fill(silhouette,with:.color(Palette.sticker),style:FillStyle(antialiased:false))
            }
            for (y,row) in grid.enumerated() { for (x,c) in row.enumerated() where c != "." {
                context.fill(Path(rect(x,y)),with:.color(Self.colors[c] ?? .clear),style:FillStyle(antialiased:false))
            } }
        }.accessibilityElement().accessibilityLabel(mood.accessibility)
    }
}

/// Ralph with a small hop whenever its mood changes. No continuous animation, to spare the M1 Air.
struct LiveRalph: View {
    var mood: RalphMood
    var border = true
    @State private var hop = false
    var body: some View {
        RalphSprite(mood:mood,border:border).offset(y:hop ? -5:0)
            .onChange(of:mood) { _,_ in
                withAnimation(.easeOut(duration:0.12)) { hop = true }
                DispatchQueue.main.asyncAfter(deadline:.now()+0.14) { withAnimation(.spring(response:0.25,dampingFraction:0.5)) { hop = false } }
            }
    }
}
