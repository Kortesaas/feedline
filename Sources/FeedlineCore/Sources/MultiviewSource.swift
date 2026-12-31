import AppKit
import CoreText
import Metal

/// Several pictures in one, drawn when a bridge asks for it so that it adds no waiting time.
public final class MultiviewSource: VideoSource {
    public struct Tile {
        public var rect: CGRect
        public var fills: Bool
        public var flipsX = false, flipsY = false
        public var label: String?
        public var isOnAir: Bool
        /// The source this tile shows, or nil if the picture comes from elsewhere.
        public var source: VideoSource?
        /// Tells tiles apart that have no source.
        public var key: String
        public var picture: (UInt64) -> SourceFrame?

        public init(rect: CGRect, fills: Bool = false, label: String? = nil, isOnAir: Bool = false, source: VideoSource? = nil, key: String = "",
                    picture: ((UInt64) -> SourceFrame?)? = nil) {
            self.rect = rect; self.fills = fills; self.label = label; self.isOnAir = isOnAir
            self.source = source
            self.key = key
            self.picture = picture ?? { [weak source] in source?.frame(at: $0) }
        }

        func looksLike(_ other: Tile) -> Bool {
            rect == other.rect && fills == other.fills && flipsX == other.flipsX && flipsY == other.flipsY && label == other.label && isOnAir == other.isOnAir && source === other.source && key == other.key
        }
    }

    private struct Quad {
        var rect: SIMD4<Float>
        /// Part of the picture to show: origin and size.
        var part = SIMD4<Float>(0, 0, 1, 1)
        var color = SIMD4<Float>(0, 0, 0, 1)
        /// -1 is a plain colour, -2 a label, everything else a `PixelLayout`.
        var layout: Int32 = -1
        var flippedX: Int32 = 0, flippedY: Int32 = 0, padding: Int32 = 0
    }

    private static let size = SIMD2<Float>(1920, 1080)
    private static let shared: (queue: MTLCommandQueue, pipeline: MTLRenderPipelineState)? = {
        let device = GPU.device
        guard let queue = device.makeCommandQueue(), let library = try? device.makeLibrary(source: shader, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "corner")
        descriptor.fragmentFunction = library.makeFunction(name: "tile")
        let target = descriptor.colorAttachments[0]!
        target.pixelFormat = .bgra8Unorm
        target.isBlendingEnabled = true
        target.sourceRGBBlendFactor = .one
        target.sourceAlphaBlendFactor = .one
        target.destinationRGBBlendFactor = .oneMinusSourceAlpha
        target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        return (queue, pipeline)
    }()

    private let state = NSLock()
    private var tiles: [Tile] = []
    private var version = 0
    private var leader: VideoSource?

    private let drawing = NSLock()
    private var textures: [MTLTexture] = []
    private var next = 0
    private var last: SourceFrame?
    private var lastMark: [UInt64] = []
    private var labels: [String: MTLTexture] = [:]

    public init(id: UUID) { super.init(kind: .multiview(id: id)) }

    public override func stop() { update([]) }
    public override var hasPicture: Bool { state.withLock { !tiles.isEmpty } }

    /// Replaces the tiles. Does nothing if they look the same as before.
    public func update(_ tiles: [Tile]) {
        let change = state.withLock { () -> (VideoSource?, VideoSource?)? in
            guard tiles.count != self.tiles.count || zip(tiles, self.tiles).contains(where: { !$0.looksLike($1) }) else { return nil }
            self.tiles = tiles
            version += 1
            // The output runs in step with the largest picture.
            let largest = tiles.filter { $0.source != nil }.max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }?.source
            defer { leader = largest }
            return leader === largest ? nil : (leader, largest)
        }
        guard let (old, new) = change else { return }
        old?.removeListener(self)
        new?.addListener(self) { [weak self] in self?.announce($0) }
    }

    public override func frame(at time: UInt64) -> SourceFrame? {
        let (tiles, version) = state.withLock { (self.tiles, self.version) }
        guard !tiles.isEmpty else { return nil }
        let pictures = tiles.map { $0.picture(time) }
        let mark = [UInt64(version)] + pictures.map { $0?.time ?? 0 }
        return drawing.withLock {
            if let last, mark == lastMark { return last }
            guard let texture = draw(tiles, pictures) else { return last }
            let isNewLayout = lastMark.first != mark.first
            lastMark = mark
            let newest = pictures.compactMap { $0?.time }.max() ?? 0
            let frame = SourceFrame(color: texture, time: isNewLayout || newest <= last?.time ?? 0 ? max(time, (last?.time ?? 0) + 1) : newest)
            last = frame
            return frame
        }
    }

    // MARK: Drawing

    private func draw(_ tiles: [Tile], _ pictures: [SourceFrame?]) -> MTLTexture? {
        guard let (queue, pipeline) = Self.shared else { return nil }
        if textures.isEmpty {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(Self.size.x), height: Int(Self.size.y), mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            textures = (0..<8).compactMap { _ in GPU.device.makeTexture(descriptor: descriptor) }
        }
        guard !textures.isEmpty else { return nil }
        let texture = textures[next % textures.count]
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let commands = queue.makeCommandBuffer(), let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)

        func put(_ quad: Quad, _ color: MTLTexture? = nil, _ chroma: MTLTexture? = nil) {
            var quad = quad
            encoder.setVertexBytes(&quad, length: MemoryLayout<Quad>.stride, index: 0)
            encoder.setFragmentBytes(&quad, length: MemoryLayout<Quad>.stride, index: 0)
            let any = color ?? self.texture(for: " ", height: 14, limit: 100)
            encoder.setFragmentTexture(any, index: 0)
            encoder.setFragmentTexture(chroma ?? any, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        func fill(_ rect: CGRect, _ color: SIMD4<Float>) { put(Quad(rect: rect.vector, color: color)) }

        for (tile, picture) in zip(tiles, pictures) {
            let rect = tile.rect
            fill(rect, SIMD4(0, 0, 0, 1))
            if let picture {
                let shape = CGFloat(picture.color.width) / CGFloat(max(picture.color.height, 1)), box = rect.width / max(rect.height, 1)
                var quad = Quad(rect: rect.vector, layout: picture.layout.rawValue, flippedX: tile.flipsX ? 1 : 0, flippedY: tile.flipsY != picture.isFlipped ? 1 : 0)
                if tile.fills {
                    let part = shape > box ? CGSize(width: box / shape, height: 1) : CGSize(width: 1, height: shape / box)
                    quad.part = CGRect(x: (1 - part.width) / 2, y: (1 - part.height) / 2, width: part.width, height: part.height).vector
                } else {
                    let size = shape > box ? CGSize(width: rect.width, height: rect.width / shape) : CGSize(width: rect.height * shape, height: rect.height)
                    quad.rect = CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height).vector
                }
                put(quad, picture.color, picture.chroma)
            }
        }
        // Names and frames come last in their own order, so a small box on top still covers what is below it.
        for (index, tile) in tiles.enumerated() {
            let rect = tile.rect
            let covering = tiles[(index + 1)...].map(\.rect)
            func isFree(_ part: CGRect) -> Bool { !covering.contains { $0.intersects(part.insetBy(dx: 1, dy: 1)) } }
            let edge: CGFloat = tile.isOnAir ? 6 : 1
            let color: SIMD4<Float> = tile.isOnAir ? SIMD4(1, 0.17, 0.13, 1) : SIMD4(0.30, 0.30, 0.30, 1)
            if tile.isOnAir || tiles.count > 1 {
                for side in [CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: edge), CGRect(x: rect.minX, y: rect.maxY - edge, width: rect.width, height: edge),
                             CGRect(x: rect.minX, y: rect.minY, width: edge, height: rect.height), CGRect(x: rect.maxX - edge, y: rect.minY, width: edge, height: rect.height)] {
                    for piece in side.cut(by: covering) { fill(piece, color) }
                }
            }
            if let label = tile.label, !label.isEmpty {
                let height = min(max(rect.height * 0.065, 20), 36).rounded()
                if let texture = self.texture(for: label, height: Int(height), limit: Int(rect.width) - 24) {
                    let size = CGSize(width: texture.width, height: texture.height)
                    let place = CGRect(x: (rect.midX - size.width / 2).rounded(), y: rect.maxY - size.height - max(edge, 1) - 8, width: size.width, height: size.height)
                    if isFree(place) { put(Quad(rect: place.vector, layout: -2), texture) }
                }
            }
        }
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        withExtendedLifetime(pictures) {}
        guard commands.status == .completed else { return nil }
        next += 1
        return texture
    }

    /// White text on a dark plate.
    private func texture(for text: String, height: Int, limit: Int) -> MTLTexture? {
        guard limit > 20 else { return nil }
        let key = "\(height)/\(limit)/\(text)"
        if let texture = labels[key] { return texture }
        let font = NSFont.systemFont(ofSize: CGFloat(height) * 0.72, weight: .medium)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let whole = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attributes))
        let side = CGFloat(height) * 0.45
        let line = CTLineCreateTruncatedLine(whole, Double(limit) - side * 2, .end, dots) ?? whole
        let width = Int((CTLineGetTypographicBounds(line, nil, nil, nil) + side * 2).rounded(.up))
        guard width > 0, let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 0.72))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.textPosition = CGPoint(x: side, y: (CGFloat(height) - font.capHeight) / 2)
        CTLineDraw(line, context)
        guard let data = context.data, let texture = GPU.device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)
        if labels.count > 200 { labels.removeAll() }
        labels[key] = texture
        return texture
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Quad { float4 rect; float4 part; float4 color; int layout; int flippedX; int flippedY; int padding; };
    struct Corner { float4 position [[position]]; float2 uv; };

    vertex Corner corner(uint id [[vertex_id]], constant Quad &q [[buffer(0)]]) {
        float2 p = float2(id & 1, id >> 1);
        float2 place = (q.rect.xy + p * q.rect.zw) / float2(1920, 1080);
        Corner out;
        out.position = float4(place.x * 2 - 1, 1 - place.y * 2, 0, 1);
        out.uv = q.part.xy + p * q.part.zw;
        if (q.flippedX) out.uv.x = 1 - out.uv.x;
        if (q.flippedY) out.uv.y = 1 - out.uv.y;
        return out;
    }

    // Averages every pixel that ends up in this one, so small pictures don't flicker.
    static float4 shrink(texture2d<float> image, float2 uv, float2 across, float2 down) {
        constexpr sampler linear(filter::linear, address::clamp_to_edge);
        float2 size = float2(image.get_width(), image.get_height());
        int2 n = clamp(int2(ceil(max(abs(across), abs(down)) * size / 2)), 1, 8);
        float4 sum = 0;
        for (int y = 0; y < n.y; y++)
            for (int x = 0; x < n.x; x++)
                sum += image.sample(linear, uv + across * ((x + 0.5) / n.x - 0.5) + down * ((y + 0.5) / n.y - 0.5));
        return sum / (n.x * n.y);
    }

    fragment float4 tile(Corner in [[stage_in]], constant Quad &q [[buffer(0)]],
                         texture2d<float> color [[texture(0)]], texture2d<float> chroma [[texture(1)]]) {
        float2 across = dfdx(in.uv), down = dfdy(in.uv);
        if (q.layout == -1) return q.color;
        if (q.layout == -2) return shrink(color, in.uv, across, down);
        if (q.layout == 0) return float4(shrink(color, in.uv, across, down).rgb, 1);
        float y = shrink(color, in.uv, across, down).r;
        float2 c = shrink(chroma, in.uv, across, down).rg - 128.0 / 255.0;
        if (q.layout == 1) { y = (y - 16.0 / 255.0) * 255.0 / 219.0; c *= 255.0 / 224.0; }
        return float4(saturate(float3(y + 1.5748 * c.y, y - 0.1873 * c.x - 0.4681 * c.y, y + 1.8556 * c.x)), 1);
    }
    """
}

private extension CGRect {
    var vector: SIMD4<Float> { SIMD4(Float(minX), Float(minY), Float(width), Float(height)) }

    /// What is left of this rectangle outside of the others.
    func cut(by others: [CGRect]) -> [CGRect] {
        others.reduce([self]) { pieces, other in
            pieces.flatMap { piece -> [CGRect] in
                let hit = piece.intersection(other)
                guard !hit.isNull, hit.width > 0, hit.height > 0 else { return [piece] }
                return [CGRect(x: piece.minX, y: piece.minY, width: piece.width, height: hit.minY - piece.minY),
                        CGRect(x: piece.minX, y: hit.maxY, width: piece.width, height: piece.maxY - hit.maxY),
                        CGRect(x: piece.minX, y: hit.minY, width: hit.minX - piece.minX, height: hit.height),
                        CGRect(x: hit.maxX, y: hit.minY, width: piece.maxX - hit.maxX, height: hit.height)].filter { $0.width > 0 && $0.height > 0 }
            }
        }
    }
}
