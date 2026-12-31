import CSyphon
import FeedlineCore
import Foundation
import Metal

/// Publishes the test pattern the way Resolume or HeavyM publish their output.
final class SyphonPattern: SyphonServerBase {
    private let queue = GPU.device.makeCommandQueue()!

    init() { super.init(name: "Pattern", options: nil) }

    func publish(_ frame: SourceFrame) {
        guard let surface = newSurface(forWidth: 1920, height: 1080, options: nil) else { return }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1920, height: 1080, mipmapped: false)
        guard let target = GPU.device.makeTexture(descriptor: descriptor, iosurface: surface.takeUnretainedValue(), plane: 0),
              let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { return }
        blit.copy(from: frame.color, to: target)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        surface.release()
        publish()
    }
}
