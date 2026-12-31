import Foundation

/// What Feedline remembers. Reading it never fails as a whole: an entry that can't be read is left
/// out, and one that is missing gets its usual value.
public struct SavedState: Codable {
    public struct Source: Codable {
        /// The key is counted from 0. Without one it takes the next free one.
        public var id: UUID, name: String, kind: SourceKind, key: Int?
        /// Missing in shows from before there was sound. They stay silent, as they were.
        public var sound: Bool?
        /// In dB, 0 leaves the sound as it is.
        public var volume: Double?
        public init(id: UUID, name: String, kind: SourceKind, key: Int? = nil, sound: Bool? = nil, volume: Double? = nil) {
            self.id = id; self.name = name; self.kind = kind; self.key = key; self.sound = sound; self.volume = volume
        }
    }

    public struct Bridge: Codable {
        public var settings: BridgeOutput.Settings, source: UUID?, fallback: UUID?
        /// The layout this bridge always shows, instead of a source.
        public var multiview: UUID?
        public init(settings: BridgeOutput.Settings, source: UUID?, fallback: UUID? = nil, multiview: UUID? = nil) {
            self.settings = settings; self.source = source; self.fallback = fallback; self.multiview = multiview
        }
    }

    public var sources: [Source] = []
    public var bridges: [String: Bridge] = [:]
    public var hosts: [String] = []
    public var layouts: [MultiviewLayout] = []
    public var texts: [TextCard] = []
    /// Bridges on air. Empty after a normal quit, so anything in here means Feedline was cut off.
    public var onAir: [String] = []
    public var selected: String?
    /// The network adapter to use, or nil to leave it to the system.
    public var adapter: String?
    public var mixes = false
    public var duration = 1.0

    public init() {}

    private enum Key: String, CodingKey { case sources, bridges, hosts, layouts, texts, onAir, selected, adapter, transition, duration }

    private struct Maybe<Value: Codable>: Codable {
        let value: Value?
        init(from decoder: Decoder) { value = try? Value(from: decoder) }
        func encode(to encoder: Encoder) throws { try value.encode(to: encoder) }
    }

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Key.self)
        func list<Value: Codable>(_ key: Key) -> [Value] { ((try? box.decode([Maybe<Value>].self, forKey: key)) ?? []).compactMap(\.value) }
        sources = list(.sources)
        bridges = ((try? box.decode([String: Maybe<Bridge>].self, forKey: .bridges)) ?? [:]).compactMapValues(\.value)
        hosts = list(.hosts)
        layouts = list(.layouts)
        texts = list(.texts)
        onAir = list(.onAir)
        selected = try? box.decode(String.self, forKey: .selected)
        adapter = try? box.decode(String.self, forKey: .adapter)
        mixes = (try? box.decode(String.self, forKey: .transition)) == "mix"
        duration = min(max((try? box.decode(Double.self, forKey: .duration)) ?? 1, 0.1), 10)
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: Key.self)
        try box.encode(sources, forKey: .sources)
        try box.encode(bridges, forKey: .bridges)
        try box.encode(hosts, forKey: .hosts)
        try box.encode(layouts, forKey: .layouts)
        try box.encode(texts, forKey: .texts)
        try box.encode(onAir, forKey: .onAir)
        try box.encodeIfPresent(selected, forKey: .selected)
        try box.encodeIfPresent(adapter, forKey: .adapter)
        try box.encode(mixes ? "mix" : "cut", forKey: .transition)
        try box.encode(duration, forKey: .duration)
    }
}
