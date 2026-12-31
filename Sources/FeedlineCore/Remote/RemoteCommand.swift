import Foundation

/// One thing the remote control can ask for. The browser page and other programs use the same words:
///
///     bridges/1/source/3        bridges/all/source/2
///     bridges/1/onair/on        on, off or toggle
///     bridges/1/black/toggle
///     transition/mix            cut or mix
///     transition/rate/1.5       seconds
///     bridges/1/format/1080p50
///     bridges/1/quality/20      Mb/s
///     bridges/1/fallback/2      or none
///     bridges/1/multiview/1     or none, the source keys then work again
///     bridges/1/name/Hall
///     timers/4/start            start or reset the timer on key 4
public enum RemoteCommand: Equatable, Sendable {
    /// Counted from 1 as on the keys, or the id from the state.
    public enum Item: Equatable, Sendable { case number(Int), id(String), all }
    public enum Change: String, Sendable {
        case on, off, toggle
        public func applied(to value: Bool) -> Bool { self == .toggle ? !value : self == .on }
    }

    case show(source: Item, bridge: Item)
    case onAir(bridge: Item, Change)
    case black(bridge: Item, Change)
    case transition(mixes: Bool)
    case rate(Double)
    case format(bridge: Item, String), quality(bridge: Item, Int), rename(bridge: Item, String)
    /// Without a source there is no fallback.
    case fallback(bridge: Item, source: Item?)
    /// Without a multiview the bridge shows its source again.
    case multiview(bridge: Item, Item?)
    case timer(source: Item, starts: Bool)

    public init?(path: String) {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map { $0.removingPercentEncoding ?? "" }
        func item(_ text: String) -> Item? {
            if text.isEmpty { return nil }
            if text == "all" { return .all }
            return Int(text).map { .number($0) } ?? .id(text)
        }
        switch (parts.first, parts.count) {
        case ("bridges", 4):
            guard let bridge = item(parts[1]) else { return nil }
            switch parts[2] {
            case "source":
                guard let source = item(parts[3]), source != .all else { return nil }
                self = .show(source: source, bridge: bridge)
            case "onair":
                guard let change = Change(rawValue: parts[3]) else { return nil }
                self = .onAir(bridge: bridge, change)
            case "black":
                guard let change = Change(rawValue: parts[3]) else { return nil }
                self = .black(bridge: bridge, change)
            case "format": self = .format(bridge: bridge, parts[3])
            case "quality":
                guard let rate = Int(parts[3]) else { return nil }
                self = .quality(bridge: bridge, rate)
            case "fallback":
                guard let source = item(parts[3]), source != .all else { return nil }
                self = .fallback(bridge: bridge, source: parts[3] == "none" ? nil : source)
            case "multiview":
                guard let layout = item(parts[3]), layout != .all else { return nil }
                self = .multiview(bridge: bridge, parts[3] == "none" ? nil : layout)
            case "name":
                let name = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, bridge != .all else { return nil }
                self = .rename(bridge: bridge, name)
            default: return nil
            }
        case ("transition", 2) where parts[1] == "cut" || parts[1] == "mix": self = .transition(mixes: parts[1] == "mix")
        case ("transition", 3) where parts[1] == "rate":
            guard let seconds = Double(parts[2]), seconds.isFinite else { return nil }
            self = .rate(min(max(seconds, 0.1), 10))
        case ("timers", 3) where parts[2] == "start" || parts[2] == "reset":
            guard let source = item(parts[1]), source != .all else { return nil }
            self = .timer(source: source, starts: parts[2] == "start")
        default: return nil
        }
    }
}

/// What the remote control shows.
public struct RemoteState: Codable, Equatable, Sendable {
    public struct Source: Codable, Equatable, Sendable {
        public var number: Int, id: String, name: String, hasPicture: Bool, isOnAir: Bool
        /// ready or running, only for a timer
        public var timer: String?
        public init(number: Int, id: String, name: String, hasPicture: Bool, isOnAir: Bool, timer: String? = nil) {
            self.timer = timer
            self.number = number; self.id = id; self.name = name; self.hasPicture = hasPicture; self.isOnAir = isOnAir
        }
    }

    public struct Bridge: Codable, Equatable, Sendable {
        public var number: Int, id: String, name: String
        /// The id of the source, or nil without one or while a multiview is set.
        public var source: String?
        /// The id of the multiview the bridge always shows.
        public var multiview: String?
        /// off, connecting or onair
        public var stream: String
        public var isBlack: Bool, isReachable: Bool
        public var megabits: Double, delay: Double
        /// Seconds on air, packets sent again or dropped, and the data rate of the last minute.
        public var seconds = 0, lost = 0, history: [Double] = []
        public var format = "", quality = 0, fallback: String?
        public var address = "", software = "", input = ""
        public init(number: Int, id: String, name: String, source: String?, stream: String, isBlack: Bool, isReachable: Bool, megabits: Double, delay: Double) {
            self.number = number; self.id = id; self.name = name; self.source = source; self.stream = stream
            self.isBlack = isBlack; self.isReachable = isReachable; self.megabits = megabits; self.delay = delay
        }
    }

    public struct Multiview: Codable, Equatable, Sendable {
        public var number: Int, id: String, name: String
        public init(number: Int, id: String, name: String) { self.number = number; self.id = id; self.name = name }
    }

    public var sources: [Source] = [], bridges: [Bridge] = [], multiviews: [Multiview] = []
    /// cut or mix
    public var transition = "cut"
    public var rate = 1.0
    public var formats = VideoFormat.all.map(\.name), qualities = BridgeOutput.Settings.rates
    public init() {}
}
