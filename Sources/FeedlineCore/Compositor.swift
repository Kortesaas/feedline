import CoreVideo
import Foundation
import Metal

public enum PixelLayout: Int32, Sendable {
    case rgb = 0
    case yuvVideoRange = 1
    case yuvFullRange = 2
}

/// One picture from a source, already on the GPU.
public struct SourceFrame {
    public let color: MTLTexture
    public let chroma: MTLTexture?
    public let layout: PixelLayout
    public let isFlipped: Bool
    public let time: UInt64
    private let backing: Any?

    public init(color: MTLTexture, chroma: MTLTexture? = nil, layout: PixelLayout = .rgb, isFlipped: Bool = false, time: UInt64, backing: Any? = nil) {
        self.color = color
        self.chroma = chroma
        self.layout = layout
        self.isFlipped = isFlipped
        self.time = time
        self.backing = backing
    }
}

public enum GPU {
    public static let device: MTLDevice = {
        guard let device = MTLCreateSystemDefaultDevice() else { fatalError("Feedline needs a Mac with Metal") }
        return device
    }()

    static let textureCache: CVMetalTextureCache = {
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        return cache!
    }()

    static func texture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat, usage: MTLTextureUsage = .shaderRead) -> (MTLTexture, CVMetalTexture)? {
        let planar = CVPixelBufferIsPlanar(buffer)
        let width = planar ? CVPixelBufferGetWidthOfPlane(buffer, plane) : CVPixelBufferGetWidth(buffer)
        let height = planar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer)
        var wrapped: CVMetalTexture?
        let attributes = [kCVMetalTextureUsage: usage.rawValue] as CFDictionary
        guard CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, buffer, attributes, format, width, height, plane, &wrapped) == kCVReturnSuccess,
              let wrapped, let texture = CVMetalTextureGetTexture(wrapped) else { return nil }
        return (texture, wrapped)
    }

    /// Wraps a captured buffer without copying it.
    public static func frame(_ buffer: CVPixelBuffer, time: UInt64) -> SourceFrame? {
        switch CVPixelBufferGetPixelFormatType(buffer) {
        case kCVPixelFormatType_32BGRA:
            guard let (color, a) = texture(buffer, plane: 0, format: .bgra8Unorm) else { return nil }
            return SourceFrame(color: color, time: time, backing: [buffer, a] as [Any])
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            guard let (luma, a) = texture(buffer, plane: 0, format: .r8Unorm),
                  let (chroma, b) = texture(buffer, plane: 1, format: .rg8Unorm) else { return nil }
            let full = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            return SourceFrame(color: luma, chroma: chroma, layout: full ? .yuvFullRange : .yuvVideoRange, time: time, backing: [buffer, a, b] as [Any])
        default:
            return nil
        }
    }
}

/// Scales one or two sources into a 1080p picture, mixes them and converts to BT.709 YUV.
public final class Compositor {
    private struct Input {
        var scale = SIMD2<Float>(1, 1)
        var layout: Int32 = -1
        var flipped: Int32 = 0
    }

    private struct Uniforms {
        var from = Input()
        var to = Input()
        var mix: Float = 1
        var level: Float = 1
    }

    private let width: Int
    private let height: Int
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private let empty: MTLTexture
    private var pool: CVPixelBufferPool?

    public init(width: Int = 1920, height: Int = 1080) throws {
        self.width = width
        self.height = height
        let device = GPU.device
        queue = device.makeCommandQueue()!
        let library = try device.makeLibrary(source: Self.shader, options: nil)
        pipeline = try device.makeComputePipelineState(function: library.makeFunction(name: "compose")!)
        empty = device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false))!
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary, [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferMetalCompatibilityKey: true, kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
        ] as CFDictionary, &pool)
    }

    /// `mix` goes from 0 (`from`) to 1 (`to`); `level` fades the result to black.
    public func compose(from: SourceFrame? = nil, to: SourceFrame?, mix: Float = 1, level: Float = 1) -> CVPixelBuffer? {
        var created: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &created) == kCVReturnSuccess, let output = created,
              let (luma, lumaRef) = GPU.texture(output, plane: 0, format: .r8Unorm, usage: .shaderWrite),
              let (chroma, chromaRef) = GPU.texture(output, plane: 1, format: .rg8Unorm, usage: .shaderWrite),
              let commands = queue.makeCommandBuffer(), let encoder = commands.makeComputeCommandEncoder() else { return nil }

        var uniforms = Uniforms(from: input(from), to: input(to), mix: mix, level: level)
        encoder.setComputePipelineState(pipeline)
        encoder.setTextures([from?.color ?? empty, from?.chroma ?? empty, to?.color ?? empty, to?.chroma ?? empty, luma, chroma], range: 0..<6)
        encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.dispatchThreads(MTLSize(width: width / 2, height: height / 2, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: 32, height: 8, depth: 1))
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        withExtendedLifetime((lumaRef, chromaRef, from, to)) {}
        guard commands.status == .completed else { return nil }

        CVBufferSetAttachment(output, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(output, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        return output
    }

    private func input(_ frame: SourceFrame?) -> Input {
        guard let frame else { return Input() }
        let source = Float(frame.color.width) / Float(max(frame.color.height, 1))
        let target = Float(width) / Float(height)
        let scale = source > target ? SIMD2<Float>(1, source / target) : SIMD2<Float>(target / source, 1)
        return Input(scale: scale, layout: frame.layout.rawValue, flipped: frame.isFlipped ? 1 : 0)
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Input { float2 scale; int layout; int flipped; };
    struct Uniforms { Input from; Input to; float mix; float level; };

    static float3 fetch(texture2d<float> color, texture2d<float> chroma, constant Input &input, float2 position) {
        constexpr sampler linear(filter::linear, address::clamp_to_edge);
        if (input.layout < 0) return float3(0);
        float2 p = (position - 0.5) * input.scale + 0.5;
        if (any(p < 0.0) || any(p > 1.0)) return float3(0);
        if (input.flipped) p.y = 1.0 - p.y;
        if (input.layout == 0) return color.sample(linear, p).rgb;
        float y = color.sample(linear, p).r;
        float2 c = chroma.sample(linear, p).rg - 128.0 / 255.0;
        if (input.layout == 1) { y = (y - 16.0 / 255.0) * 255.0 / 219.0; c *= 255.0 / 224.0; }
        return saturate(float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x));
    }

    kernel void compose(texture2d<float> fromColor [[texture(0)]], texture2d<float> fromChroma [[texture(1)]],
                        texture2d<float> toColor [[texture(2)]], texture2d<float> toChroma [[texture(3)]],
                        texture2d<float, access::write> luma [[texture(4)]], texture2d<float, access::write> chroma [[texture(5)]],
                        constant Uniforms &u [[buffer(0)]], uint2 id [[thread_position_in_grid]]) {
        float2 size = float2(luma.get_width(), luma.get_height());
        float3 sum = 0;
        for (uint i = 0; i < 4; i++) {
            uint2 pixel = id * 2 + uint2(i & 1, i >> 1);
            float2 position = (float2(pixel) + 0.5) / size;
            float3 rgb = u.mix < 1.0 ? fetch(fromColor, fromChroma, u.from, position) : float3(0);
            if (u.mix > 0.0) rgb = mix(rgb, fetch(toColor, toChroma, u.to, position), u.mix);
            rgb *= u.level;
            sum += rgb;
            luma.write((16.0 + 219.0 * dot(rgb, float3(0.2126, 0.7152, 0.0722))) / 255.0, pixel);
        }
        float3 rgb = sum / 4.0;
        float y = dot(rgb, float3(0.2126, 0.7152, 0.0722));
        float2 c = float2((rgb.b - y) / 1.8556, (rgb.r - y) / 1.5748);
        chroma.write(float4((128.0 + 224.0 * c) / 255.0, 0, 0), id);
    }
    """
}
