import AppKit
import FeedlineCore
import Metal
import QuartzCore
import SwiftUI

/// Draws the newest picture of a source or an output.
struct Monitor: NSViewRepresentable {
    var rate: Float = 60
    let frame: () -> SourceFrame?

    func makeNSView(context: Context) -> MonitorView { MonitorView() }

    func updateNSView(_ view: MonitorView, context: Context) {
        view.frameProvider = frame
        view.rate = rate
    }
}

final class MonitorView: NSView {
    var frameProvider: (() -> SourceFrame?)?
    var rate: Float = 60 { didSet { link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(rate, 10), maximum: rate, preferred: rate) } }
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var lastTime: UInt64?

    override init(frame: NSRect) {
        super.init(frame: frame)
        metal.device = GPU.device
        metal.pixelFormat = .bgra8Unorm
        metal.isOpaque = true
        metal.backgroundColor = CGColor(gray: 0, alpha: 1)
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer = metal
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(refresh(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(rate, 10), maximum: rate, preferred: rate)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    override func layout() {
        super.layout()
        let scale = window?.backingScaleFactor ?? 2
        let size = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
        if metal.drawableSize != size { metal.drawableSize = size; lastTime = nil }
        metal.contentsScale = scale
    }

    @objc private func refresh(_ link: CADisplayLink) {
        guard (window?.sheetParent ?? window)?.occlusionState.contains(.visible) == true, bounds.width > 1 else { return }
        let frame = frameProvider?()
        let time = frame?.time ?? 0
        guard time != lastTime, let drawable = metal.nextDrawable() else { return }
        lastTime = time
        MonitorRenderer.shared.draw(frame, in: drawable)
    }
}

final class MonitorRenderer {
    static let shared = MonitorRenderer()
    private struct Uniforms { var scale: SIMD2<Float>, layout: Int32, flipped: Int32 }
    private let queue = GPU.device.makeCommandQueue()!
    private let pipeline: MTLRenderPipelineState

    private init() {
        let library = try! GPU.device.makeLibrary(source: Self.shader, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "corner")
        descriptor.fragmentFunction = library.makeFunction(name: "picture")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try! GPU.device.makeRenderPipelineState(descriptor: descriptor)
    }

    func draw(_ frame: SourceFrame?, in drawable: CAMetalDrawable) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        if let frame {
            let source = Float(frame.color.width) / Float(max(frame.color.height, 1))
            let target = Float(drawable.texture.width) / Float(max(drawable.texture.height, 1))
            let scale = source > target ? SIMD2<Float>(1, target / source) : SIMD2<Float>(source / target, 1)
            var uniforms = Uniforms(scale: scale, layout: frame.layout.rawValue, flipped: frame.isFlipped ? 1 : 0)
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentTexture(frame.color, index: 0)
            encoder.setFragmentTexture(frame.chroma ?? frame.color, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        commands.present(drawable)
        commands.addCompletedHandler { _ in withExtendedLifetime(frame) {} }
        commands.commit()
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms { float2 scale; int layout; int flipped; };
    struct Corner { float4 position [[position]]; float2 uv; };

    vertex Corner corner(uint id [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        float2 p = float2(id & 1, id >> 1);
        Corner out;
        out.position = float4((p * 2 - 1) * u.scale, 0, 1);
        out.uv = float2(p.x, u.flipped ? p.y : 1 - p.y);
        return out;
    }

    fragment float4 picture(Corner in [[stage_in]], constant Uniforms &u [[buffer(0)]],
                            texture2d<float> color [[texture(0)]], texture2d<float> chroma [[texture(1)]]) {
        constexpr sampler linear(filter::linear);
        if (u.layout == 0) return float4(color.sample(linear, in.uv).rgb, 1);
        float y = color.sample(linear, in.uv).r;
        float2 c = chroma.sample(linear, in.uv).rg - 128.0 / 255.0;
        if (u.layout == 1) { y = (y - 16.0 / 255.0) * 255.0 / 219.0; c *= 255.0 / 224.0; }
        return float4(saturate(float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x)), 1);
    }
    """
}
