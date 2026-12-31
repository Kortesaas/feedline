import AppKit

/// The built-in test patterns that don't move.
public enum Pattern: String, CaseIterable, Codable, Sendable {
    case grid, focus, checkerboard, ramps, steps, white, grey, black, red, green, blue

    public var title: String {
        switch self {
        case .grid: "Grid"
        case .focus: "Focus"
        case .checkerboard: "Checkerboard"
        case .ramps: "Colour Ramps"
        case .steps: "Grey Steps"
        case .white: "White"
        case .grey: "Grey"
        case .black: "Black"
        case .red: "Red"
        case .green: "Green"
        case .blue: "Blue"
        }
    }

    private static let width = 1920, height = 1080

    func image() -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Self.width, height: Self.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        let pen = Pen(context: context)
        switch self {
        case .grid: grid(pen)
        case .focus: focus(pen)
        case .checkerboard:
            pen.fill(0, 0, 1920, 1080, 0)
            for row in 0..<9 { for column in 0..<16 where (row + column) % 2 == 0 { pen.fill(column * 120, row * 120, 120, 120, 1) } }
        case .ramps:
            for (row, color) in [(1.0, 1.0, 1.0), (1, 0, 0), (0, 1, 0), (0, 0, 1)].enumerated() {
                for level in 0..<256 {
                    let value = Double(level) / 255, x = level * 1920 / 256
                    pen.fill(x, row * 270, (level + 1) * 1920 / 256 - x, 270, color.0 * value, color.1 * value, color.2 * value)
                }
            }
        case .steps:
            for step in 0..<16 {
                pen.fill(step * 120, 0, 120, 540, Double(step) / 15)
                pen.fill(step * 120, 540, 120, 540, Double(15 - step) / 15)
            }
        case .white: pen.fill(0, 0, 1920, 1080, 1)
        case .grey: pen.fill(0, 0, 1920, 1080, 0.5)
        case .black: pen.fill(0, 0, 1920, 1080, 0)
        case .red: pen.fill(0, 0, 1920, 1080, 1, 0, 0)
        case .green: pen.fill(0, 0, 1920, 1080, 0, 1, 0)
        case .blue: pen.fill(0, 0, 1920, 1080, 0, 0, 1)
        }
        return context.makeImage()
    }

    /// Squares, circles and a one pixel edge: shows what is cut off, stretched or crooked.
    private func grid(_ pen: Pen) {
        pen.fill(0, 0, 1920, 1080, 0.08)
        for x in stride(from: 0, through: 1920, by: 120) { pen.fill(x - 1, 0, 2, 1080, 0.55) }
        for y in stride(from: 60, through: 1020, by: 120) { pen.fill(0, y - 1, 1920, 2, 0.55) }
        pen.fill(959, 0, 2, 1080, 1)
        pen.fill(0, 539, 1920, 2, 1)
        pen.circle(960, 540, 480, 3, .white)
        for (x, y) in [(180, 180), (1740, 180), (180, 900), (1740, 900)] { pen.circle(CGFloat(x), CGFloat(y), 120, 3, .white) }
        // The outermost pixel on every side.
        let orange = (1.0, 0.5, 0.0)
        for (x, y, width, height) in [(0, 0, 1920, 1), (0, 1079, 1920, 1), (0, 0, 1, 1080), (1919, 0, 1, 1080)] {
            pen.fill(x, y, width, height, orange.0, orange.1, orange.2)
        }
        pen.fill(780, 490, 360, 100, 0.08)
        pen.text("1920 × 1080", 56, 960, 540)
    }

    /// A star and lines one to four pixels wide: shows blur and scaling.
    private func focus(_ pen: Pen) {
        pen.fill(0, 0, 1920, 1080, 1)
        pen.star(960, 540, 420)
        for (x, y) in [(200, 200), (1720, 200), (200, 880), (1720, 880)] { pen.star(CGFloat(x), CGFloat(y), 160) }
        for (index, size) in [1, 2, 3, 4].enumerated() {
            let y = 400 + index * 72
            for (left, lies) in [(60, false), (210, true), (1580, false), (1730, true)] {
                for offset in stride(from: 0, to: 120, by: size * 2) {
                    if !lies { pen.fill(left + offset, y, size, 60, 0) } else if offset + size <= 60 { pen.fill(left, y + offset, 120, size, 0) }
                }
            }
        }
    }

    /// Draws with the origin at the top left, on whole pixels.
    private struct Pen {
        let context: CGContext

        func fill(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ grey: Double) { fill(x, y, width, height, grey, grey, grey) }

        func fill(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ red: Double, _ green: Double, _ blue: Double) {
            context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: 1))
            context.fill(CGRect(x: x, y: Pattern.height - y - height, width: width, height: height))
        }

        func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ line: CGFloat, _ color: CGColor) {
            context.setStrokeColor(color)
            context.setLineWidth(line)
            context.strokeEllipse(in: CGRect(x: x - radius, y: CGFloat(Pattern.height) - y - radius, width: radius * 2, height: radius * 2))
        }

        func star(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            let center = CGPoint(x: x, y: CGFloat(Pattern.height) - y), rays = 36
            context.setFillColor(.black)
            for ray in 0..<rays {
                let start = CGFloat(ray) * 2 * .pi / CGFloat(rays)
                context.move(to: center)
                context.addArc(center: center, radius: radius, startAngle: start, endAngle: start + .pi / CGFloat(rays), clockwise: false)
                context.closePath()
            }
            context.fillPath()
        }

        func text(_ string: String, _ size: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            let font = NSFont.systemFont(ofSize: size, weight: .medium)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white]))
            let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
            context.textPosition = CGPoint(x: x - bounds.width / 2, y: CGFloat(Pattern.height) - y - font.capHeight / 2)
            CTLineDraw(line, context)
        }
    }
}
