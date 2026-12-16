// Run from the repository root with swift docs/app-store/1.0.1/render.swift <raw-directory>
import AppKit
let raw = URL(fileURLWithPath: CommandLine.arguments[1])
let directory = URL(fileURLWithPath: "build/101/Store/iPhone")
let labels = [
 "zh-Hans": [("已有任务，无需重录", "与 Microsoft To Do 双向同步"),
             ("一份清单，双向同步", "在项限勾选完成，To Do 同步更新"),
             ("给今天要做的事留出时间", "把待办安排进今日时间轴")],
 "en-US": [("Skip the retyping", "Microsoft To Do tasks sync both ways"),
           ("One list, two-way sync", "Check it off here. It updates in To Do."),
           ("Make time for it", "Give your priorities a place in today’s schedule")],
 "fr-FR": [("Vos tâches, sans ressaisie", "Synchronisation dans les deux sens avec Microsoft To Do"),
           ("Une seule liste", "Cochez ici, la tâche est aussi terminée dans To Do."),
           ("Place aux priorités", "Réservez un créneau pour chaque tâche")]
]
func color(_ n: Int) -> NSColor {
    NSColor(srgbRed: CGFloat(n >> 16)/255, green: CGFloat(n >> 8 & 255)/255, blue: CGFloat(n & 255)/255, alpha: 1)
}
let w: CGFloat = 1320, h: CGFloat = 2868
let files = (FileManager.default.enumerator(at: raw, includingPropertiesForKeys: nil)!.allObjects as! [URL]).filter { $0.pathExtension == "png" }
func render(_ file: URL, _ locale: String, _ index: Int) throws {
    let img = NSImage(contentsOf: file)!
    let ctx = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    let ink = color(0x12244A)
    let base = color([0xC6DCFF,0xBBEBD9,0xFFDEBD][index])
    NSGradient(starting: base, ending: color(0xF5F7FF))!.draw(in: CGRect(x:0,y:0,width:w,height:h), angle:90)
    func centered(_ string:String, _ size:CGFloat, _ weight:NSFont.Weight, _ top:CGFloat, _ tint:NSColor) {
        var fontSize = size
        while fontSize > 20 {
            let line = NSAttributedString(string:string, attributes:[.font:NSFont.systemFont(ofSize:fontSize,weight:weight),.foregroundColor:tint])
            let bounds = line.size()
            if bounds.width < w - 112 {
                line.draw(at:CGPoint(x:(w-bounds.width)/2,y:h-top-bounds.height/2))
                return
            }
            fontSize -= 1
        }
        fatalError(string)
    }
    for i in 0..<4 {
        color([0xEC7564,0x5484E9,0x47A57E,0xE6AD51][i]).setFill()
        NSBezierPath(roundedRect:CGRect(x:625+(i%2)*39,y:2754-(i/2)*39,width:31,height:31),xRadius:9,yRadius:9).fill()
    }
    let copy = labels[locale]![index]
    centered(copy.0, 110, .bold, 252, ink)
    centered(copy.1, 46, .medium, 370, color(0x344D72))
    let scale = min(1110/img.size.width, 2310/img.size.height)
    let width = img.size.width*scale, height = img.size.height*scale
    let frame = CGRect(x:(w-width)/2,y:h-478-height,width:width,height:height)
    let outline = NSBezierPath(roundedRect:frame.insetBy(dx:-10,dy:-10),xRadius:128,yRadius:128)
    ctx.saveGState()
    ctx.setShadow(offset:CGSize(width:0,height:-20),blur:45,color:ink.withAlphaComponent(0.23).cgColor)
    ink.setFill()
    outline.fill()
    ctx.restoreGState()
    NSBezierPath(roundedRect:frame,xRadius:118,yRadius:118).addClip()
    img.draw(in:frame)
    let dir = directory.appendingPathComponent(locale)
    try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
    let data = NSBitmapImageRep(cgImage:ctx.makeImage()!).representation(using:.png,properties:[:])!
    try data.write(to:dir.appendingPathComponent("0\(index+1).png"))
}
for locale in labels.keys {
    for (index, key) in ["quadrants","list","timeline"].enumerated() {
        let sourceKey = key == "list" ? "03-list" : (key == "timeline" ? "02-timeline" : "01-quadrants")
        let matches = files.filter { $0.path.contains(locale) && $0.lastPathComponent.contains(sourceKey) }
        guard matches.count == 1 else { fatalError("Expected one \(locale) \(key) capture") }
        try render(matches[0], locale, index)
    }
}
