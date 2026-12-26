// Read one synthetic screen per line. Output one PNG per line, in memory.
import AppKit

struct Screen: Decodable {
    let app, title: String
    let rows: [Row]
    struct Row: Decodable {
        let id, label: String
        let y: Int
        let selected, strikethrough: Bool?
        let filledStars: Int?
        let swatch: String?
    }
}

@MainActor func render(_ screen: Screen) -> String {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 540, pixelsHigh: 380,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor(white: 0.95, alpha: 1).setFill()
    NSRect(x: 0, y: 0, width: 540, height: 380).fill()
    let blue = NSColor(calibratedRed: 0.04, green: 0.32, blue: 0.83, alpha: 1)
    func text(_ s: String, _ x: Int, _ y: Int, _ size: Int, _ ink: NSColor, strike: Bool = false) {
        let font = NSFont.systemFont(ofSize: CGFloat(size), weight: .semibold)
        let point = NSPoint(x: CGFloat(x), y: CGFloat(380-y) - font.boundingRectForFont.height/2)
        (s as NSString).draw(at: point, withAttributes: [.font:font,.foregroundColor:ink,
            .strikethroughStyle: strike ? NSUnderlineStyle.thick.rawValue : 0])
    }
    text(screen.app, 24, 24, 19, blue)
    text(screen.title, 24, 65, 30, .black)
    for row in screen.rows {
        let y = row.y
        NSColor.white.setFill()
        NSBezierPath(roundedRect: NSRect(x: 16, y: 380-y-36, width: 508, height: 72),
                     xRadius: 12, yRadius: 12).fill()
        text(row.id, 32, y, 21, blue)
        text(row.label, 104, y, 26, .black, strike: row.strikethrough == true)
        if let selected = row.selected { text(selected ? "☑" : "☐", 452, y, 38, blue) }
        if let stars = row.filledStars {
            text(String(repeating: "★", count: stars) + String(repeating: "☆", count: 5-stars), 345, y, 29, .black)
        }
        if let color = row.swatch {
            (color == "blue" ? blue : NSColor.orange).setFill()
            NSBezierPath(ovalIn: NSRect(x: 448, y: 380-y-19, width: 38, height: 38)).fill()
        }
    }
    NSGraphicsContext.current?.flushGraphics()
    return bitmap.representation(using: .png, properties: [:])!.base64EncodedString()
}

for line in AnyIterator({readLine()}) {
    print(render(try JSONDecoder().decode(Screen.self, from: Data(line.utf8))))
}
