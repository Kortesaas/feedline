import AppKit

/// A hand that goes round once a second, with a flash and a beep each time it is at the top.
public final class SyncPattern: VideoSource {
    private static let second: UInt64 = 1_000_000_000
    private static let beep = 0.06, pitch = 1000.0
    private static let dial = CGPoint(x: 960, y: 670), radius: CGFloat = 320
    private static let scale = CGRect(x: 160, y: 190, width: 1600, height: 70)

    private let canvas = Canvas()
    private let background: CGImage?
    private let lock = NSLock()
    private var last: (time: UInt64, frame: SourceFrame)?

    public init() {
        background = Canvas.image(Self.drawBackground)
        super.init(kind: .sync)
        canvas.prepare { if let background { $0.draw(background, in: CGRect(x: 0, y: 0, width: 1920, height: 1080)) } }
    }

    public override func stop() {}
    public override var hasPicture: Bool { true }
    public override var hasSound: Bool { true }

    static func isFlashing(at time: UInt64) -> Bool {
        // The picture nearest to the full second is the first bright one.
        (time + 8_000_000) % second < 100_000_000
    }

    public override func frame(at time: UInt64) -> SourceFrame? {
        lock.lock()
        defer { lock.unlock() }
        if let last, last.time == time { return last.frame }
        let part = CGFloat(time % Self.second) / CGFloat(Self.second)
        guard let frame = canvas.draw(at: time, { context in
            let dial = Self.dial, radius = Self.radius, scale = Self.scale
            context.saveGState()
            context.clip(to: [CGRect(x: dial.x - radius - 10, y: dial.y - radius - 10, width: radius * 2 + 20, height: radius * 2 + 20), scale.insetBy(dx: -10, dy: -10)])
            if let background { context.draw(background, in: CGRect(x: 0, y: 0, width: 1920, height: 1080)) }
            context.restoreGState()

            if Self.isFlashing(at: time) {
                context.setFillColor(.white)
                context.fillEllipse(in: CGRect(x: dial.x - 220, y: dial.y - 220, width: 440, height: 440))
            }
            let orange = CGColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1), angle = .pi / 2 - part * 2 * .pi
            context.setStrokeColor(orange)
            context.setLineWidth(12)
            context.move(to: dial)
            context.addLine(to: CGPoint(x: dial.x + cos(angle) * (radius - 14), y: dial.y + sin(angle) * (radius - 14)))
            context.strokePath()
            // The marker passes zero at the full second.
            let place = part < 0.5 ? part + 0.5 : part - 0.5
            context.setFillColor(orange)
            context.fill(CGRect(x: scale.minX + place * scale.width - 5, y: scale.minY, width: 10, height: scale.height))
        }) else { return nil }
        last = (time, frame)
        return frame
    }

    public override func sound(at time: UInt64, count: Int) -> [Float]? {
        let start = Double(time % Self.second) / Double(Self.second)
        return (0..<count).flatMap { index -> [Float] in
            let moment = (start + Double(index) / SoundEncoder.rate).truncatingRemainder(dividingBy: 1)
            guard moment < Self.beep else { return [0, 0] }
            let edge = min(1, moment / 0.001, (Self.beep - moment) / 0.005)
            let value = Float(sin(moment * Self.pitch * 2 * .pi) * 0.5 * edge)
            return [value, value]
        }
    }

    private static func drawBackground(_ context: CGContext) {
        context.setFillColor(CGColor(gray: 0.06, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
        context.setStrokeColor(.white)
        context.setLineWidth(4)
        context.strokeEllipse(in: CGRect(x: dial.x - radius, y: dial.y - radius, width: radius * 2, height: radius * 2))
        for step in 0..<20 {
            let angle = CGFloat(step) / 20 * 2 * .pi, length: CGFloat = step % 2 == 0 ? 36 : 18
            context.move(to: CGPoint(x: dial.x + cos(angle + .pi / 2) * radius, y: dial.y + sin(angle + .pi / 2) * radius))
            context.addLine(to: CGPoint(x: dial.x + cos(angle + .pi / 2) * (radius - length), y: dial.y + sin(angle + .pi / 2) * (radius - length)))
        }
        context.strokePath()
        context.setFillColor(.white)
        for step in 0...20 {
            let isLarge = step % 2 == 0, x = scale.minX + CGFloat(step) / 20 * scale.width
            context.fill(CGRect(x: x - (step == 10 ? 4 : 2), y: scale.minY, width: step == 10 ? 8 : 4, height: step == 10 ? scale.height : isLarge ? 40 : 20))
            if isLarge { Canvas.text(step == 10 ? "0" : String(format: "%+d", step * 50 - 500), size: 30, center: CGPoint(x: x, y: scale.minY - 40), in: context) }
        }
        Canvas.text("ms", size: 30, center: CGPoint(x: scale.maxX + 90, y: scale.minY - 40), in: context)
    }
}
