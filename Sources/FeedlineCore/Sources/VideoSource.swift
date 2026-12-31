import Foundation

/// What a source is, in a form that can be saved and found again later.
public enum SourceKind: Hashable, Codable, Sendable {
    case bars
    case sync
    case pattern(Pattern)
    /// The name of a file among the added pictures.
    case picture(file: String)
    case display(id: UInt32)
    case extraDisplay
    case window(bundle: String, title: String)
    case syphon(app: String, name: String)
    case camera(id: String)
    case ndi(name: String)
    case multiview(id: UUID)
    case text(id: UUID)
}

/// Something that produces pictures. A source runs once and can feed any number of bridges.
open class VideoSource {
    public let kind: SourceKind
    private let lock = NSLock()
    private var newest: SourceFrame?
    private var listeners: [ObjectIdentifier: (UInt64) -> Void] = [:]
    private var lastArrival: UInt64 = 0

    public init(kind: SourceKind) { self.kind = kind }

    /// Connects to the source if it isn't connected yet. Called again every few seconds, so a
    /// program that is opened later or restarted comes back by itself.
    open func refresh() {}
    open func stop() { publish(nil) }
    /// Starts over, for example after the Mac was asleep.
    open func reconnect() { refresh() }
    /// True while at least one bridge shows this source.
    open var isLive = false

    /// The newest picture. Older ones are never queued.
    open func frame(at time: UInt64) -> SourceFrame? { lock.withLock { newest } }
    open var hasPicture: Bool { lock.withLock { newest != nil } }

    /// How long ago the last picture came.
    var quiet: Double { HostTime.milliseconds(since: lock.withLock { lastArrival }) / 1000 }

    open var hasSound: Bool { false }
    /// `count` samples at 48 kHz from `time` on, which may lie a little ahead.
    open func sound(at time: UInt64, count: Int) -> [Float]? { nil }

    public func publish(_ frame: SourceFrame?) {
        let now = HostTime.now
        let calls = lock.withLock { () -> [(UInt64) -> Void] in
            newest = frame
            guard frame != nil else { return [] }
            lastArrival = now
            return Array(listeners.values)
        }
        for call in calls { call(now) }
    }

    /// Tells the bridges that a picture has arrived in a source this one is made of.
    func announce(_ time: UInt64) {
        for call in lock.withLock({ Array(listeners.values) }) { call(time) }
    }

    public func addListener(_ owner: AnyObject, _ call: @escaping (UInt64) -> Void) {
        lock.withLock { listeners[ObjectIdentifier(owner)] = call }
    }

    public func removeListener(_ owner: AnyObject) {
        lock.withLock { _ = listeners.removeValue(forKey: ObjectIdentifier(owner)) }
    }

    public static func make(_ kind: SourceKind) -> VideoSource {
        switch kind {
        case .bars: TestPattern()
        case .sync: SyncPattern()
        case .pattern, .picture: StillSource(kind: kind)
        case .display, .extraDisplay, .window: ScreenSource(kind: kind)
        case .syphon: SyphonSource(kind: kind)
        case .camera: CameraSource(kind: kind)
        case .ndi: NDISource(kind: kind)
        case .multiview(let id): MultiviewSource(id: id)
        case .text(let id): TextSource(id: id)
        }
    }
}
