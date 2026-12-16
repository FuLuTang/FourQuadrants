import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "build/101/Store/iPhone", isDirectory: true)
let output = root.appendingPathComponent("Overview.png")
let locales = ["zh-Hans", "en-US", "fr-FR"]
let screenshots = ["01.png", "02.png", "03.png"] // board, list, timeline
let cellW = 440, cellH = 956, gap = 28, pad = 48, labelH = 64
let width = pad * 2 + cellW * 3 + gap * 2
let height = pad * 2 + (cellH + labelH) * 3 + gap * 2
let color = NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 1)
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
color.setFill(); NSBezierPath(rect: NSRect(x: 0, y: 0, width: width, height: height)).fill()
let titles = ["看板", "列表", "时间轴"]
for (row, locale) in locales.enumerated() {
    for (col, filename) in screenshots.enumerated() {
        let url = root.appendingPathComponent(locale).appendingPathComponent(filename)
        guard let image = NSImage(contentsOf: url) else { fatalError("Missing screenshot: \(url.path)") }
        let x = pad + col * (cellW + gap)
        let top = pad + row * (cellH + labelH + gap)
        let y = height - top - labelH - cellH
        image.draw(in: NSRect(x: x, y: y, width: cellW, height: cellH))
        let caption = "\(locale) · \(titles[col])"
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24, weight: .semibold), .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 1)]
        let text = NSAttributedString(string: caption, attributes: attrs)
        text.draw(at: NSPoint(x: CGFloat(x), y: CGFloat(y + cellH) + (CGFloat(labelH) - text.size().height) / 2))
    }
}
NSGraphicsContext.restoreGraphicsState()
let data = bitmap.representation(using: .png, properties: [:])!
try data.write(to: output)
print("Wrote \(output.path)")
