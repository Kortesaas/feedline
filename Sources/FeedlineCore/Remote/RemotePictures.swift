import CoreGraphics
import Foundation
import ImageIO
import VideoToolbox

/// Makes small JPEG pictures for the remote control, away from the pictures on air. One a second is enough
/// to see what is where, and leaves the control network free.
public final class RemotePictures {
    public struct Item {
        public let id: String, width: Int, picture: () -> SourceFrame?
        public init(id: String, width: Int = 240, picture: @escaping () -> SourceFrame?) { self.id = id; self.width = width; self.picture = picture }
    }

    private let queue = DispatchQueue(label: "Feedline remote pictures", qos: .utility)
    private let compositor: Compositor?
    private let lock = NSLock()
    private var items: [Item] = []
    private var timer: DispatchSourceTimer?
    private var times: [String: UInt64] = [:]
    private var last: [String: Data] = [:]
    private let send: (String, Data) -> Void

    public init(send: @escaping (String, Data) -> Void) {
        self.send = send
        compositor = try? Compositor(width: 960, height: 540)
    }

    deinit { timer?.cancel() }

    /// An empty list stops the work.
    public func show(_ items: [Item]) {
        lock.withLock { self.items = items }
        queue.async { [weak self] in
            guard let self else { return }
            if items.isEmpty {
                self.timer?.cancel()
                self.timer = nil
                (self.times, self.last) = ([:], [:])
            } else if self.timer == nil {
                let timer = DispatchSource.makeTimerSource(queue: self.queue)
                timer.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(100))
                timer.setEventHandler { [weak self] in self?.work() }
                timer.resume()
                self.timer = timer
            }
        }
    }

    private func work() {
        for item in lock.withLock({ items }) {
            autoreleasepool {
                guard let frame = item.picture() else {
                    last[item.id] = nil
                    if times.removeValue(forKey: item.id) != nil { send(item.id, Data()) }
                    return
                }
                // A picture that hasn't changed isn't sent again.
                guard times[item.id] != frame.time, let small = compositor?.compose(to: frame), let data = Self.jpeg(small, width: item.width) else { return }
                times[item.id] = frame.time
                // Many sources give the same picture again and again.
                guard last[item.id] != data else { return }
                last[item.id] = data
                send(item.id, data)
            }
        }
    }

    static func jpeg(_ buffer: CVPixelBuffer, width: Int = 480) -> Data? {
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr, let image else { return nil }
        // Halved twice, first by the GPU and then here. In one step fine lines would flicker.
        let height = width * 9 / 16
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: 0.5] as CFDictionary)
        return CGImageDestinationFinalize(output) ? data as Data : nil
    }
}
