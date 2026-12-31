import AppKit
import Foundation

/// Colour bars with a running clock and a moving marker.
public final class TestPattern: VideoSource {
    /// Shown large in the middle; used when comparing settings on the bridge.
    public var label: String?
    /// When set, the lower part of the picture turns white while this returns true.
    public var flash: ((UInt64) -> Bool)?

    private let canvas = Canvas()
    private let lock = NSLock()
    private var last: (time: UInt64, frame: SourceFrame)?

    public init() {
        super.init(kind: .bars)
        let background = Canvas.image(Self.drawBackground)
        canvas.prepare { if let background { $0.draw(background, in: CGRect(x: 0, y: 0, width: 1920, height: 1080)) } }
    }

    public override func stop() {}
    public override var hasPicture: Bool { true }

    public override func frame(at time: UInt64) -> SourceFrame? {
        lock.lock()
        defer { lock.unlock() }
        if let last, last.time == time { return last.frame }
        guard let frame = canvas.draw(at: time, { context in
            let band = CGRect(x: 0, y: 200, width: 1920, height: 160)
            context.setFillColor(CGColor(gray: 0.06, alpha: 1))
            context.fill(band)
            if let flash {
                context.setFillColor(CGColor(gray: flash(time) ? 1 : 0, alpha: 1))
                context.fill(CGRect(x: 0, y: 360, width: 1920, height: 720))
            }
            let x = CGFloat(time / 1_000_000 % 4000) / 4000 * 1920
            context.setFillColor(CGColor(red: 1, green: 0.5, blue: 0, alpha: 1))
            context.fill(CGRect(x: x, y: 200, width: 8, height: 160))
            Canvas.text(Self.clock(), size: 96, center: CGPoint(x: 960, y: 280), in: context)
            if let label { Canvas.text(label, size: 200, center: CGPoint(x: 480, y: 700), in: context) }
        }) else { return nil }
        last = (time, frame)
        return frame
    }

    private static func clock() -> String {
        var now = timeval(), parts = tm()
        gettimeofday(&now, nil)
        localtime_r(&now.tv_sec, &parts)
        return String(format: "%02d:%02d:%02d.%03d", parts.tm_hour, parts.tm_min, parts.tm_sec, now.tv_usec / 1000)
    }

    private static func drawBackground(_ context: CGContext) {
        let bars: [(CGFloat, CGFloat, CGFloat)] = [(1, 1, 1), (1, 1, 0), (0, 1, 1), (0, 1, 0), (1, 0, 1), (1, 0, 0), (0, 0, 1), (0, 0, 0)]
        for (index, bar) in bars.enumerated() {
            context.setFillColor(CGColor(red: bar.0 * 0.75, green: bar.1 * 0.75, blue: bar.2 * 0.75, alpha: 1))
            context.fill(CGRect(x: index * 240, y: 360, width: 240, height: 720))
        }
        for step in 0..<16 {
            context.setFillColor(CGColor(gray: CGFloat(step) / 15, alpha: 1))
            context.fill(CGRect(x: step * 120, y: 0, width: 120, height: 200))
        }
    }
}
