import CoreGraphics
import VideoToolbox

/// A small still of a picture, for example to show what is being dragged.
@MainActor public enum Snapshot {
    private static let compositor = try? Compositor(width: 480, height: 270)

    public static func image(of frame: SourceFrame?) -> CGImage? {
        guard let frame, let buffer = compositor?.compose(to: frame) else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        // A copy, because the compositor uses the buffer again.
        guard let image, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}
