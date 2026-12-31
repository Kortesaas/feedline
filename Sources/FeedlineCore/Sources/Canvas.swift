import AppKit
import CoreVideo

/// Pictures that are drawn new all the time, in turn, so one that is still being sent isn't changed.
final class Canvas {
    static let width = 1920, height = 1080
    private var buffers: [CVPixelBuffer] = []
    private var next = 0

    init() {
        for _ in 0..<8 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, Self.width, Self.height, kCVPixelFormatType_32BGRA, [
                kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any], kCVPixelBufferMetalCompatibilityKey: true,
            ] as CFDictionary, &buffer)
            if let buffer { buffers.append(buffer) }
        }
    }

    /// Draws the same into every picture.
    func prepare(_ body: (CGContext) -> Void) { for buffer in buffers { draw(buffer, body) } }

    func draw(at time: UInt64, _ body: (CGContext) -> Void) -> SourceFrame? {
        guard !buffers.isEmpty else { return nil }
        let buffer = buffers[next]
        next = (next + 1) % buffers.count
        draw(buffer, body)
        return GPU.frame(buffer, time: time)
    }

    private func draw(_ buffer: CVPixelBuffer, _ body: (CGContext) -> Void) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        if let context = Self.context(CVPixelBufferGetBaseAddress(buffer), rowBytes: CVPixelBufferGetBytesPerRow(buffer)) { body(context) }
    }

    static func image(_ body: (CGContext) -> Void) -> CGImage? {
        guard let context = context(nil, rowBytes: 0) else { return nil }
        body(context)
        return context.makeImage()
    }

    private static func context(_ data: UnsafeMutableRawPointer?, rowBytes: Int) -> CGContext? {
        CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: rowBytes, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    static func text(_ string: String, size: CGFloat, center: CGPoint, in context: CGContext) {
        let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .medium)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: NSColor.white]))
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        context.textPosition = CGPoint(x: center.x - bounds.width / 2, y: center.y - font.capHeight / 2)
        CTLineDraw(line, context)
    }
}
