import AppKit
import CoreVideo
import Foundation

/// Colour bars with a running clock and a moving marker.
public final class TestPattern: VideoSource {
    /// Shown large in the middle; used when comparing settings on the bridge.
    public var label: String?
    /// When set, the lower part of the picture turns white while this returns true.
    public var flash: ((UInt64) -> Bool)?

    private let width = 1920, height = 1080
    private var buffers: [CVPixelBuffer] = []
    private var next = 0
    private var background: CGImage?
    private let lock = NSLock()
    private var last: (time: UInt64, frame: SourceFrame)?

    public init() {
        super.init(kind: .bars)
        for _ in 0..<4 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey: true,
            ] as CFDictionary, &buffer)
            if let buffer { buffers.append(buffer) }
        }
        background = makeBackground()
        for buffer in buffers { draw(buffer) { $0.draw(background!, in: CGRect(x: 0, y: 0, width: width, height: height)) } }
    }

    public override func stop() {}
    public override var hasPicture: Bool { true }

    public override func frame(at time: UInt64) -> SourceFrame? {
        lock.lock()
        defer { lock.unlock() }
        if let last, last.time == time { return last.frame }
        let buffer = buffers[next]
        next = (next + 1) % buffers.count
        draw(buffer) { context in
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
            text(Self.clock(), size: 96, center: CGPoint(x: 960, y: 280), in: context)
            if let label { text(label, size: 200, center: CGPoint(x: 480, y: 700), in: context) }
        }
        guard let frame = GPU.frame(buffer, time: time) else { return nil }
        last = (time, frame)
        return frame
    }

    private static func clock() -> String {
        var now = timeval(), parts = tm()
        gettimeofday(&now, nil)
        localtime_r(&now.tv_sec, &parts)
        return String(format: "%02d:%02d:%02d.%03d", parts.tm_hour, parts.tm_min, parts.tm_sec, now.tv_usec / 1000)
    }

    private func text(_ string: String, size: CGFloat, center: CGPoint, in context: CGContext) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white]))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.textPosition = CGPoint(x: center.x - bounds.width / 2, y: center.y - font.capHeight / 2)
        CTLineDraw(line, context)
    }

    private func draw(_ buffer: CVPixelBuffer, _ body: (CGContext) -> Void) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        body(context)
    }

    private func makeBackground() -> CGImage? {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        let bars: [(CGFloat, CGFloat, CGFloat)] = [(1, 1, 1), (1, 1, 0), (0, 1, 1), (0, 1, 0), (1, 0, 1), (1, 0, 0), (0, 0, 1), (0, 0, 0)]
        for (index, bar) in bars.enumerated() {
            context.setFillColor(CGColor(red: bar.0 * 0.75, green: bar.1 * 0.75, blue: bar.2 * 0.75, alpha: 1))
            context.fill(CGRect(x: index * 240, y: 360, width: 240, height: 720))
        }
        for step in 0..<16 {
            context.setFillColor(CGColor(gray: CGFloat(step) / 15, alpha: 1))
            context.fill(CGRect(x: step * 120, y: 0, width: 120, height: 200))
        }
        return context.makeImage()
    }
}
