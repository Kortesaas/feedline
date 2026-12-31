import CSystem
import Foundation
import Metal

/// The NDI library. It can't be shipped with Feedline, but many video programs bring it along.
public final class NDIRuntime {
    public static let shared = NDIRuntime()

    let createReceiver: ndi_receive_create_fn
    let destroyReceiver: ndi_destroy_fn
    let capture: ndi_receive_capture_fn
    let free: ndi_receive_free_fn
    let freeAudio: ndi_receive_free_audio_fn?
    private let findSources: ndi_find_sources_fn
    private let finder: UnsafeMutableRawPointer
    private let lock = NSLock()

    /// The library itself, for test tools.
    public static var library: UnsafeMutableRawPointer? { shared?.library }
    private let library: UnsafeMutableRawPointer

    private init?() {
        guard let library = Self.candidates().lazy.compactMap({ dlopen($0, RTLD_NOW | RTLD_LOCAL) }).first else { return nil }
        func load<T>(_ name: String, _ type: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: type) } }
        guard let initialize = load("NDIlib_initialize", ndi_initialize_fn.self), initialize(),
              let createFinder = load("NDIlib_find_create_v2", ndi_find_create_fn.self),
              let findSources = load("NDIlib_find_get_current_sources", ndi_find_sources_fn.self),
              let createReceiver = load("NDIlib_recv_create_v3", ndi_receive_create_fn.self),
              let destroyReceiver = load("NDIlib_recv_destroy", ndi_destroy_fn.self),
              let capture = load("NDIlib_recv_capture_v2", ndi_receive_capture_fn.self),
              let free = load("NDIlib_recv_free_video_v2", ndi_receive_free_fn.self) else { return nil }
        var settings = ndi_find_settings(show_local: true, groups: nil, extra_ips: nil)
        guard let finder = createFinder(&settings) else { return nil }
        self.library = library
        self.finder = finder
        self.findSources = findSources
        self.createReceiver = createReceiver
        self.destroyReceiver = destroyReceiver
        self.capture = capture
        self.free = free
        freeAudio = load("NDIlib_recv_free_audio_v2", ndi_receive_free_audio_fn.self)
    }

    /// An installed runtime first, then the copies inside NDI Tools, Resolume, HeavyM and others.
    private static func candidates() -> [String] {
        let files = FileManager.default
        let environment = ProcessInfo.processInfo.environment
        let installed = (["NDI_RUNTIME_DIR_V6", "NDI_RUNTIME_DIR_V5"].compactMap { environment[$0] }
            + ["/usr/local/lib", "/Library/NDI SDK for Apple/lib/macOS"]).map { "\($0)/libndi.dylib" }
        let programs = ((try? files.contentsOfDirectory(atPath: "/Applications")) ?? [])
            .sorted { ($0.hasPrefix("NDI") ? 0 : 1, $0) < ($1.hasPrefix("NDI") ? 0 : 1, $1) }
        let inside = ["Contents/Frameworks/libndi.dylib", "libndi.dylib", "Contents/Frameworks/libndi_advanced.dylib"]
        let bundled = inside.flatMap { path in programs.map { "/Applications/\($0)/\(path)" } }
        return (installed + bundled).filter { files.fileExists(atPath: $0) }
    }

    public func sources() -> [String] {
        lock.withLock {
            var count: UInt32 = 0
            guard let list = findSources(finder, &count) else { return [] }
            return (0..<Int(count)).compactMap { list[$0].name.map { String(cString: $0) } }
        }
    }
}

public final class NDISource: VideoSource {
    private let lock = NSLock()
    private var running = false
    private let buffer = SoundBuffer()

    public override var hasSound: Bool { sendsSound && buffer.isAlive() }
    public override var soundLevel: SoundLevel { buffer.level() }
    public override var soundDelay: Double { buffer.delay }
    public override func sound(at time: UInt64, count: Int) -> [Float]? { sendsSound ? buffer.read(at: time, count: count) : nil }

    public override func listen(at time: UInt64, count: Int) -> [Float]? { buffer.read(at: time, count: count, onlyListens: true) }

    public override func refresh() {
        guard let runtime = NDIRuntime.shared, case .ndi(let name) = kind, lock.withLock({
            defer { running = true }
            return !running
        }) else { return }
        let thread = Thread { [weak self] in Self.receive(name, runtime) { self } }
        thread.name = "Feedline NDI"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    public override func stop() {
        lock.withLock { running = false }
        super.stop()
    }

    private static func receive(_ name: String, _ runtime: NDIRuntime, source: @escaping () -> NDISource?) {
        let receiver = name.withCString { name in
            "Feedline".withCString { own in
                var settings = ndi_receive_settings(source: ndi_source(name: name, address: nil), color_format: 0,
                                                    bandwidth: 100, allow_fields: false, name: own)
                return runtime.createReceiver(&settings)
            }
        }
        guard let receiver else { source()?.stop(); return }
        // Sound has a thread of its own, so that a large picture never holds it up.
        let quiet = DispatchSemaphore(value: 0)
        let listener = Thread { listen(receiver, runtime, source); quiet.signal() }
        listener.name = "Feedline NDI sound"
        listener.qualityOfService = .userInteractive
        listener.start()
        defer {
            quiet.wait()
            runtime.destroyReceiver(receiver)
        }
        var textures: [MTLTexture] = []
        var next = 0
        var silent = 0
        while let source = source(), source.lock.withLock({ source.running }) {
            autoreleasepool {
                var video = ndi_video()
                guard runtime.capture(receiver, &video, nil, nil, 100) == 1, let data = video.data else {
                    silent += 1
                    if silent == 20 { source.publish(nil) }
                    return
                }
                silent = 0
                guard video.width > 0, video.height > 0, video.width <= 16384, video.height <= 16384 else { runtime.free(receiver, &video); return }
                if textures.first?.width != Int(video.width) || textures.first?.height != Int(video.height) {
                    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(video.width), height: Int(video.height), mipmapped: false)
                    textures = (0..<4).compactMap { _ in GPU.device.makeTexture(descriptor: descriptor) }
                }
                guard !textures.isEmpty else { runtime.free(receiver, &video); return }
                let texture = textures[next % textures.count]
                next += 1
                texture.replace(region: MTLRegionMake2D(0, 0, Int(video.width), Int(video.height)), mipmapLevel: 0,
                                withBytes: data, bytesPerRow: Int(video.stride))
                runtime.free(receiver, &video)
                source.publish(SourceFrame(color: texture, time: HostTime.now))
            }
        }
    }

    /// Sound is received even while it is switched off, so that the meter shows it.
    private static func listen(_ receiver: UnsafeMutableRawPointer, _ runtime: NDIRuntime, _ source: () -> NDISource?) {
        guard let free = runtime.freeAudio else { return }
        while let source = source(), source.lock.withLock({ source.running }) {
            autoreleasepool {
                var audio = ndi_audio()
                guard runtime.capture(receiver, nil, &audio, nil, 100) == 2 else { return }
                let now = HostTime.now
                defer { free(receiver, &audio) }
                guard let left = audio.data, audio.channels > 0, audio.samples > 0, audio.stride >= audio.samples * 4 else { return }
                // One channel goes to both sides. Of more than two, the first two are used.
                let right = audio.channels > 1 ? left + Int(audio.stride) / 4 : left
                source.buffer.volume = source.soundVolume
                source.buffer.write(left: left, right: right, count: Int(audio.samples), rate: Double(audio.rate), at: now)
            }
        }
    }
}
