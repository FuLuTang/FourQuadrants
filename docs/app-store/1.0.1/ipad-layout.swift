// Run from the repository root with:
// swift docs/app-store/1.0.1/ipad-layout.swift <raw-directory> <output-directory>
// Expected inputs are zh-Hans_01-quadrants.png, en-US_01-quadrants.png, and
// fr-FR_01-quadrants.png. Outputs include three iPad-sized store images and
// an 850-pixel-wide contact sheet for review.
import AppKit

guard CommandLine.arguments.count == 3 else {
    fatalError("Usage: layout.swift <raw-directory> <output-directory>")
}

let source = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
let canvasWidth: CGFloat = 2064
let canvasHeight: CGFloat = 2752
let labels: [String: (String, String)] = [
    "zh-Hans": ("已有任务，无需重录", "与 Microsoft To Do 双向同步"),
    "en-US": ("Skip the retyping", "Microsoft To Do tasks sync both ways"),
    "fr-FR": ("Vos tâches, sans ressaisie", "Synchronisation dans les deux sens avec Microsoft To Do")
]
let boardBackground = 0xC6DCFF

func color(_ value: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
            green: CGFloat((value >> 8) & 255) / 255,
            blue: CGFloat(value & 255) / 255,
            alpha: 1)
}

func centered(_ text: String, size: CGFloat, weight: NSFont.Weight,
              y: CGFloat, tint: NSColor) {
    var pointSize = size
    while pointSize >= 28 {
        let line = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: pointSize, weight: weight),
            .foregroundColor: tint
        ])
        let bounds = line.size()
        if bounds.width <= canvasWidth - 180 {
            line.draw(at: CGPoint(x: (canvasWidth - bounds.width) / 2,
                                  y: y - bounds.height / 2))
            return
        }
        pointSize -= 1
    }
    fatalError("Headline does not fit: \(text)")
}

for (locale, copy) in labels {
    let input = source.appendingPathComponent("\(locale)_01-quadrants.png")
    guard let image = NSImage(contentsOf: input),
          let bitmap = image.representations.first,
          let sourceImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    else { fatalError("Missing board capture: \(input.path)") }

    let context = CGContext(data: nil, width: Int(canvasWidth), height: Int(canvasHeight),
                            bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

    NSGradient(starting: color(boardBackground), ending: color(0xF5F7FF))!
        .draw(in: CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight), angle: 90)

    // Four colored squares echo the app icon in the iPhone screenshot treatment.
    let markSize: CGFloat = 34
    let markGap: CGFloat = 14
    let markX = (canvasWidth - markSize * 2 - markGap) / 2
    let markY: CGFloat = 2600
    for (index, tint) in [0xEC7564, 0x5484E9, 0x47A57E, 0xE6AD51].enumerated() {
        let x = markX + CGFloat(index % 2) * (markSize + markGap)
        let y = markY - CGFloat(index / 2) * (markSize + markGap)
        color(tint).setFill()
        NSBezierPath(roundedRect: CGRect(x: x, y: y, width: markSize, height: markSize),
                     xRadius: 10, yRadius: 10).fill()
    }

    centered(copy.0, size: 96, weight: .bold, y: 2477, tint: color(0x12244A))
    centered(copy.1, size: 40, weight: .medium, y: 2377, tint: color(0x344D72))

    // Keep the entire captured iPad interface visible inside a restrained device frame.
    let maxScreenWidth: CGFloat = 1630
    let maxScreenHeight: CGFloat = 2175
    let scale = min(maxScreenWidth / CGFloat(bitmap.pixelsWide),
                    maxScreenHeight / CGFloat(bitmap.pixelsHigh))
    let screenWidth = CGFloat(bitmap.pixelsWide) * scale
    let screenHeight = CGFloat(bitmap.pixelsHigh) * scale
    let screen = CGRect(x: (canvasWidth - screenWidth) / 2,
                        y: 70,
                        width: screenWidth,
                        height: screenHeight)
    let frame = screen.insetBy(dx: -18, dy: -18)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 40,
                      color: color(0x12244A).withAlphaComponent(0.20).cgColor)
    color(0x12244A).setFill()
    NSBezierPath(roundedRect: frame, xRadius: 66, yRadius: 66).fill()
    context.restoreGState()
    NSBezierPath(roundedRect: screen, xRadius: 50, yRadius: 50).addClip()
    context.draw(sourceImage, in: screen)

    NSGraphicsContext.restoreGraphicsState()
    let imageData = NSBitmapImageRep(cgImage: context.makeImage()!)
        .representation(using: .png, properties: [:])!
    let localeDirectory = output.appendingPathComponent(locale, isDirectory: true)
    try FileManager.default.createDirectory(at: localeDirectory,
                                            withIntermediateDirectories: true)
    try imageData.write(to: localeDirectory.appendingPathComponent("01.png"))
    print("Wrote \(locale)/01.png from \(bitmap.pixelsWide)x\(bitmap.pixelsHigh) capture")
}

let overviewWidth = 850
let cardWidth = 242
let cardHeight = 323
let sidePadding = 32
let cardGap = 20
let headerHeight = 38
let overviewHeight = sidePadding * 2 + headerHeight + cardHeight
let overview = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: overviewWidth,
                                pixelsHigh: overviewHeight, bitsPerSample: 8,
                                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                colorSpaceName: .deviceRGB, bytesPerRow: 0,
                                bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: overview)
color(0xF5F7FB).setFill()
NSBezierPath(rect: CGRect(x: 0, y: 0, width: overviewWidth, height: overviewHeight)).fill()

for (index, locale) in ["zh-Hans", "en-US", "fr-FR"].enumerated() {
    let imageURL = output.appendingPathComponent(locale).appendingPathComponent("01.png")
    guard let image = NSImage(contentsOf: imageURL) else {
        fatalError("Missing rendered image: \(imageURL.path)")
    }
    let x = sidePadding + index * (cardWidth + cardGap)
    let y = sidePadding
    image.draw(in: CGRect(x: x, y: y, width: cardWidth, height: cardHeight))
    let title = NSAttributedString(string: locale, attributes: [
        .font: NSFont.systemFont(ofSize: 17, weight: .semibold),
        .foregroundColor: color(0x22314E)
    ])
    title.draw(at: CGPoint(x: x, y: y + cardHeight + 8))
}
NSGraphicsContext.restoreGraphicsState()

let overviewData = overview.representation(using: .png, properties: [:])!
try overviewData.write(to: output.appendingPathComponent("Overview-850.png"))
print("Wrote Overview-850.png")
