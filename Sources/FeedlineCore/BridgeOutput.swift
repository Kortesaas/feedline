import CoreVideo
import Foundation

/// The picture path to one bridge: picks the source, mixes transitions, and keeps the stream up.
public final class BridgeOutput {
    public enum State: Equatable, Sendable {
        case off
        case connecting
        case onAir(since: Date)
    }

    public struct Settings: Equatable, Codable, Sendable {
        public var format = VideoFormat.p60
        public var megabits = 30
        public static let rates = [45, 30, 20, 12]
        public init() {}
    }

    private let compositor: Compositor
    private let lock = NSLock()
    private let work = DispatchQueue(label: "Feedline output", qos: .userInitiated)
    private var clock: FrameClock?
    private var settings: Settings

    private var source: VideoSource?
    private var previous: VideoSource?
    private var spare: VideoSource?
    private var mix = Ramp(value: 1)
    private var level = Ramp(value: 1)
    private var picture: SourceFrame?

    private var stream: BridgeStream?
    private var host: String?
    private let port: UInt16
    private var adapter: String?
    private var state = State.off
    public var onState: ((State) -> Void)?

    public init(settings: Settings, port: UInt16 = 1935) throws {
        self.settings = settings
        self.port = port
        compositor = try Compositor()
    }

    deinit { clock?.stop() }

    // MARK: Picture

    /// Puts a source on air, straight away or over `duration` seconds.
    public func show(_ next: VideoSource?, duration: Double = 0) {
        let (old, clock) = lock.withLock { () -> (VideoSource?, FrameClock?) in
            let old = source
            guard old !== next else { return (nil, nil) }
            previous = duration > 0 ? old : nil
            source = next
            mix = duration > 0 ? Ramp(from: 0, to: 1, duration: duration) : Ramp(value: 1)
            return (old, self.clock)
        }
        old?.removeListener(self)
        clock?.sourceChanged()
        next?.addListener(self) { [weak self] time in
            guard let self else { return }
            self.lock.withLock { self.clock }?.sourceFrameArrived(at: time)
        }
    }

    /// Shown at once when the source has no picture, for as long as that lasts.
    public func fallBack(to source: VideoSource?) { lock.withLock { spare = source } }

    public func setBlack(_ black: Bool, duration: Double) {
        lock.withLock { level = Ramp(from: level.value(at: HostTime.now), to: black ? 0 : 1, duration: duration) }
    }

    /// The last picture as it is sent to the bridge.
    public var program: SourceFrame? { lock.withLock { picture } }

    /// Runs the output while someone is watching it or it is on air.
    public func run() {
        lock.withLock {
            guard clock == nil else { return }
            let clock = FrameClock(format: settings.format) { [weak self] in self?.tick($0) }
            self.clock = clock
            clock.start()
        }
    }

    public func pause() {
        lock.withLock {
            guard host == nil else { return }
            clock?.stop()
            clock = nil
            picture = nil
        }
    }

    private func tick(_ time: UInt64) {
        let (from, to, spare, mixing, brightness, stream) = lock.withLock {
            (previous, source, self.spare, mix.value(at: time), level.value(at: time), self.stream)
        }
        func newestPicture(_ source: VideoSource?) -> SourceFrame? {
            guard let source else { return nil }
            return source.frame(at: time) ?? spare?.frame(at: time)
        }
        let newest = newestPicture(to)
        let old = mixing < 1 ? newestPicture(from) : nil
        guard let output = compositor.compose(from: old, to: newest, mix: mixing, level: brightness) else { return }
        if let stream {
            stream.submit(output, time: time, sourceTime: newest.map { $0.time })
            if !stream.isConnected { lost(stream) }
        }
        let shown = GPU.frame(output, time: time)
        lock.withLock {
            picture = shown
            if mixing >= 1 { previous = nil }
        }
    }

    /// The sound of what is on air, faded together with the picture.
    private func sound(at time: UInt64, count: Int) -> [Float]? {
        let (from, to, mixing, loudness) = lock.withLock { (previous, source, mix.value(at: time), level.value(at: time)) }
        var sum: [Float]?
        for (source, part) in [(from, 1 - mixing), (to, mixing)] where part * loudness > 0 {
            guard let sound = source?.sound(at: time, count: count) else { continue }
            let old = sum ?? [Float](repeating: 0, count: count)
            sum = zip(old, sound).map { $0 + $1 * part * loudness }
        }
        return sum
    }

    // MARK: Connection

    /// Goes on air. If the bridge has moved to another address, the stream follows it.
    public func start(host: String) {
        let (isSame, old) = lock.withLock { () -> (Bool, BridgeStream?) in
            guard self.host != host else { return (true, nil) }
            self.host = host
            defer { self.stream = nil }
            return (false, self.stream)
        }
        guard !isSame else { return }
        if let old { work.async { old.close() } }
        run()
        set(.connecting)
        work.async { self.connect() }
    }

    public func stop() {
        let stream = lock.withLock { () -> BridgeStream? in
            defer { self.stream = nil }
            host = nil
            return self.stream
        }
        set(.off)
        work.async { stream?.close() }
    }

    public func apply(_ next: Settings) {
        let host = lock.withLock { () -> String? in
            guard settings != next else { return nil }
            settings = next
            clock?.stop()
            clock = nil
            return self.host
        }
        run()
        if let host {
            stop()
            start(host: host)
        }
    }

    /// Moves the stream to another network adapter.
    public func use(adapter: String?) {
        let changed = lock.withLock { () -> Bool in
            defer { self.adapter = adapter }
            return self.adapter != adapter
        }
        if changed { reconnect() }
    }

    /// Starts the stream again, for a bridge that is connected but shows nothing.
    public func reconnect() {
        if let stream = lock.withLock({ self.stream }) { lost(stream) }
    }

    public func statistics() -> StreamStatistics? { lock.withLock { stream }?.statistics() }

    private func connect() {
        let (host, settings, adapter, current) = lock.withLock { (self.host, self.settings, self.adapter, stream) }
        guard let host, current == nil else { return }
        var options = BridgeStream.Settings()
        options.encoder = .init(format: settings.format, bitrate: settings.megabits * 1_000_000)
        options.adapter = adapter
        guard let stream = try? BridgeStream(host: host, port: port, settings: options) else {
            // A bridge refuses a new stream for a moment after the last one has ended.
            work.asyncAfter(deadline: .now() + 1) { self.connect() }
            return
        }
        stream.needsSound = { [weak self] in
            guard let self else { return false }
            return self.lock.withLock { self.source }?.hasSound == true
        }
        stream.sound = { [weak self] in self?.sound(at: $0, count: $1) }
        let wanted = lock.withLock { () -> Bool in
            guard self.host == host, self.settings == settings, self.adapter == adapter, self.stream == nil else { return false }
            self.stream = stream
            return true
        }
        if wanted {
            set(.onAir(since: Date()))
        } else {
            stream.close()
            connect()
        }
    }

    private func lost(_ stream: BridgeStream) {
        let wasCurrent = lock.withLock { () -> Bool in
            guard self.stream === stream else { return false }
            self.stream = nil
            return host != nil
        }
        guard wasCurrent else { return }
        Log.stream.notice("Stream ended, connecting again")
        set(.connecting)
        work.async {
            stream.close()
            self.connect()
        }
    }

    private func set(_ next: State) {
        let changed = lock.withLock { () -> Bool in
            defer { state = next }
            return state != next
        }
        if changed { onState?(next) }
    }
}

/// A value that moves from one level to another over time.
struct Ramp {
    private let from: Float, to: Float
    private let start: UInt64, duration: UInt64

    init(value: Float) { from = value; to = value; start = 0; duration = 0 }

    init(from: Float, to: Float, duration: Double) {
        self.from = from
        self.to = to
        start = HostTime.now
        self.duration = UInt64(max(duration, 0) * 1e9)
    }

    func value(at time: UInt64) -> Float {
        guard time > start else { return duration == 0 ? to : from }
        guard duration > 0, time < start + duration else { return to }
        return from + (to - from) * Float(Double(time - start) / Double(duration))
    }
}
