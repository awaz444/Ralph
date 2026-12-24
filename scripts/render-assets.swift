import AppKit

// Rasterize the existing, transparent SVG without changing its artwork.
// AppKit's SVG importer supplies the native vector source; ICNS stores the sizes
// macOS expects for Finder, Dock and application switching.
let root = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
let source = root.appendingPathComponent("Assets/ralph.svg")
guard let image = NSImage(contentsOf:source), image.isValid else { fatalError("Could not load ralph.svg") }
let iconset = root.appendingPathComponent(".build/Ralph.iconset")
try FileManager.default.createDirectory(at:iconset,withIntermediateDirectories:true)
func render(_ pixels: Int,to url: URL) throws {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0), let context = NSGraphicsContext(bitmapImageRep:bitmap) else { fatalError("Could not allocate icon bitmap") }
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = context
    context.imageInterpolation = .none
    image.draw(in:NSRect(x:0,y:0,width:pixels,height:pixels),from:.zero,operation:.copy,fraction:1)
    NSGraphicsContext.restoreGraphicsState()
    // Guard against accidentally reintroducing an opaque background.
    for (x,y) in [(0,0),(pixels-1,0),(0,pixels-1),(pixels-1,pixels-1)] {
        guard bitmap.colorAt(x:x,y:y)?.alphaComponent == 0 else { fatalError("Ralph asset has an opaque corner") }
    }
    guard let data = bitmap.representation(using:.png,properties:[:]) else { fatalError("PNG encoding failed") }
    try data.write(to:url,options:.atomic)
}
try render(768,to:root.appendingPathComponent("Assets/ralph.png"))

// The app icon: Ralph as a die-cut sticker on a warm off-white tile (the app's paper colour),
// on the standard macOS grid: an 824 pt tile in a 1024 pt canvas, with its own soft shadow.
func color(_ hex: UInt32,_ alpha: CGFloat = 1) -> NSColor { NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:alpha) }
let icon = NSImage(size:NSSize(width:1024,height:1024),flipped:false) { _ in
    let tile = NSRect(x:100,y:100,width:824,height:824), shape = NSBezierPath(roundedRect:tile,xRadius:186,yRadius:186)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.28); shadow.shadowBlurRadius = 24; shadow.shadowOffset = NSSize(width:0,height:-10); shadow.set()
    color(0xF3EBDD).setFill(); shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting:color(0xFFFCF5),ending:color(0xF0E6D4))!.draw(in:shape,angle:-90)
    let rim = NSBezierPath(roundedRect:tile.insetBy(dx:6,dy:6),xRadius:180,yRadius:180); rim.lineWidth = 12; color(0x2A2433).setStroke(); rim.stroke()
    NSGraphicsContext.current?.imageInterpolation = .none
    let frame = NSRect(x:218,y:204,width:600,height:600)
    // Die-cut sticker: a white edge round the sprite and a hard warm shadow under it, so it
    // lifts off the light tile the way stickers do in the app.
    func silhouette(_ fill: NSColor) -> NSImage { NSImage(size:frame.size,flipped:false) { rect in image.draw(in:rect); fill.set(); rect.fill(using:.sourceAtop); return true } }
    let under = silhouette(color(0xD8C8AD)), cut = silhouette(.white)
    for step in 0..<64 { let angle = Double(step) / 64 * 2 * .pi; under.draw(in:frame.offsetBy(dx:19*cos(angle)+10,dy:19*sin(angle)-10)) }
    for step in 0..<64 { let angle = Double(step) / 64 * 2 * .pi; cut.draw(in:frame.offsetBy(dx:19*cos(angle),dy:19*sin(angle))) }
    image.draw(in:frame)
    return true
}
let master = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1024,pixelsHigh:1024,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:master)
icon.draw(in:NSRect(x:0,y:0,width:1024,height:1024)); NSGraphicsContext.restoreGraphicsState()
let masterImage = NSImage(size:NSSize(width:1024,height:1024)); masterImage.addRepresentation(master)
func renderIcon(_ pixels: Int,to url: URL) throws {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState(); let context = NSGraphicsContext(bitmapImageRep:bitmap)!; NSGraphicsContext.current = context
    context.imageInterpolation = .high
    masterImage.draw(in:NSRect(x:0,y:0,width:pixels,height:pixels),from:.zero,operation:.copy,fraction:1)
    NSGraphicsContext.restoreGraphicsState()
    guard bitmap.colorAt(x:0,y:0)?.alphaComponent == 0 else { fatalError("The icon must keep transparent corners") }
    try bitmap.representation(using:.png,properties:[:])!.write(to:url,options:.atomic)
}
for size in [16,32,128,256,512] {
    try renderIcon(size,to:iconset.appendingPathComponent("icon_\(size)x\(size).png"))
    try renderIcon(size*2,to:iconset.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try renderIcon(1024,to:root.appendingPathComponent("Assets/AppIcon-1024.png"))
let process = Process(); process.executableURL = URL(fileURLWithPath:"/usr/bin/iconutil")
process.arguments = ["-c","icns",iconset.path,"-o",root.appendingPathComponent("Assets/AppIcon.icns").path]
try process.run(); process.waitUntilExit()
guard process.terminationStatus == 0 else { fatalError("ICNS conversion failed") }
print("Rendered transparent Ralph, and the off-white-tile app icon in every native size, from the original SVG.")
