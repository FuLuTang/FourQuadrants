// Recompose the headline area of existing 1320x2868 store screenshots without
// resampling the captured app UI. Run from the repository root:
// swift docs/app-store/1.0.1/reheadline.swift <source-directory> <output-directory>
import AppKit

guard CommandLine.arguments.count == 3 else {
    fatalError("Usage: reheadline.swift <source-directory> <output-directory>")
}

let source = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let destination = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let width: CGFloat = 1320
let height: CGFloat = 2868
let headerHeight: CGFloat = 460
let labels: [String: [(String, String)]] = [
    "zh-Hans": [
        ("已有任务，无需重录", "与 Microsoft To Do 双向同步"),
        ("一份清单，双向同步", "在项限勾选完成，To Do 同步更新"),
        ("给今天要做的事留出时间", "把待办安排进今日时间轴")
    ],
    "en-US": [
        ("Skip the retyping", "Microsoft To Do tasks sync both ways"),
        ("One list, two-way sync", "Check it off here. It updates in To Do."),
        ("Make time for it", "Give your priorities a place in today’s schedule")
    ],
    "fr-FR": [
        ("Vos tâches, sans ressaisie", "Synchronisation dans les deux sens avec Microsoft To Do"),
        ("Une seule liste", "Cochez ici, la tâche est aussi terminée dans To Do."),
        ("Place aux priorités", "Réservez un créneau pour chaque tâche")
    ]
]
let backgrounds: [Int] = [0xC6DCFF, 0xBBEBD9, 0xFFDEBD]

func color(_ value: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
            green: CGFloat((value >> 8) & 255) / 255,
            blue: CGFloat(value & 255) / 255,
            alpha: 1)
}

func centered(_ text: String, size: CGFloat, weight: NSFont.Weight,
              top: CGFloat, tint: NSColor) {
    var pointSize = size
    while pointSize > 20 {
        let line = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: pointSize, weight: weight),
            .foregroundColor: tint
        ])
        let bounds = line.size()
        if bounds.width < width - 112 {
            line.draw(at: CGPoint(x: (width - bounds.width) / 2,
                                  y: height - top - bounds.height / 2))
            return
        }
        pointSize -= 1
    }
    fatalError("Headline does not fit: \(text)")
}

for (locale, copy) in labels {
    let localeSource = source.appendingPathComponent(locale, isDirectory: true)
    let localeDestination = destination.appendingPathComponent(locale, isDirectory: true)
    try FileManager.default.createDirectory(at: localeDestination,
                                            withIntermediateDirectories: true)

    for index in 0..<3 {
        let input = localeSource.appendingPathComponent(String(format: "%02d.png", index + 1))
        guard let image = NSImage(contentsOf: input),
              let sourceRep = image.representations.first,
              sourceRep.pixelsWide == Int(width), sourceRep.pixelsHigh == Int(height),
              let sourceImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { fatalError("Expected a 1320x2868 source image at \(input.path)") }

        let context = CGContext(data: nil, width: Int(width), height: Int(height),
                                bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        context.draw(sourceImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let header = CGRect(x: 0, y: height - headerHeight, width: width, height: headerHeight)
        context.saveGState()
        context.clip(to: header)
        NSGradient(starting: color(backgrounds[index]), ending: color(0xF5F7FF))!
            .draw(in: CGRect(x: 0, y: 0, width: width, height: height), angle: 90)
        context.restoreGState()

        for quadrant in 0..<4 {
            color([0xEC7564, 0x5484E9, 0x47A57E, 0xE6AD51][quadrant]).setFill()
            NSBezierPath(roundedRect: CGRect(x: 625 + (quadrant % 2) * 39,
                                             y: 2754 - (quadrant / 2) * 39,
                                             width: 31, height: 31),
                         xRadius: 9, yRadius: 9).fill()
        }

        centered(copy[index].0, size: 110, weight: .bold, top: 252, tint: color(0x12244A))
        centered(copy[index].1, size: 46, weight: .medium, top: 370, tint: color(0x344D72))

        let representation = NSBitmapImageRep(cgImage: context.makeImage()!)
        let data = representation.representation(using: .png, properties: [:])!
        try data.write(to: localeDestination.appendingPathComponent(String(format: "%02d.png", index + 1)))
    }
}

print("Wrote preview screenshots to \(destination.path)")
