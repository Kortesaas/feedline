import FeedlineCore
import Foundation
import Metal

/// Random pixels: the hardest picture to compress.
final class Noise: VideoSource {
    private var frames: [SourceFrame] = []
    private var next = 0

    init() {
        super.init(kind: .bars)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        for _ in 0..<6 {
            var pixels = [UInt8](repeating: 0, count: 1920 * 1080 * 4)
            arc4random_buf(&pixels, pixels.count)
            let texture = GPU.device.makeTexture(descriptor: descriptor)!
            texture.replace(region: MTLRegionMake2D(0, 0, 1920, 1080), mipmapLevel: 0, withBytes: pixels, bytesPerRow: 1920 * 4)
            frames.append(SourceFrame(color: texture, time: 0))
        }
    }

    override func frame(at time: UInt64) -> SourceFrame? {
        next += 1
        return frames[next % frames.count]
    }
}
