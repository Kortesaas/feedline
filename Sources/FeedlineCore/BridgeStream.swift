import CoreVideo
import Foundation

public struct StreamStatistics: Sendable {
    public var framesPerSecond = 0.0
    public var megabitsPerSecond = 0.0
    /// From the source drawing a picture until its last packet is handed to the network, in milliseconds.
    public var delay = 0.0
    public var transport = SRTStatistics()
    public init() {}
}

/// Encodes finished pictures and sends them to one bridge.
public final class BridgeStream {
    public struct Settings: Equatable, Sendable {
        public var encoder = VideoEncoder.Settings()
        public var latency: Int32 = 0
        /// The network adapter to use, or nil to leave it to the system.
        public var adapter: String?
        /// How far presentation runs ahead of the stream clock, in milliseconds.
        public var presentationLead = 0.0
        public init() {}
    }

    private let sender: SRTSender
    private let settings: Settings
    private var encoder: VideoEncoder!
    private var transport = TransportStream()
    private let lock = NSLock()
    private var audioClock: UInt64?
    private var lastSent: UInt64 = 0
    private var frames = 0
    private var bytes = 0
    private var delays: [Double] = []
    private var lastSourceTime: UInt64 = 0
    private var measuredSince = HostTime.now
    public private(set) var isConnected = true
    /// Asked for sound while pictures are sent. Without an answer the stream is silent.
    var sound: SoundEncoder.Generator?
    /// True once there is something to hear.
    var needsSound: (() -> Bool)?
    private var voice: SoundEncoder?
    public var onFrameSent: ((EncodedFrame) -> Void)?

    /// Blocks while connecting.
    public init(host: String, port: UInt16 = 1935, settings: Settings) throws {
        self.settings = settings
        sender = try SRTSender(host: host, port: port, latency: settings.latency, adapter: settings.adapter)
        encoder = try VideoEncoder(settings.encoder) { [weak self] in self?.send($0) }
    }

    public func submit(_ picture: CVPixelBuffer, time: UInt64, sourceTime: UInt64? = nil) {
        encoder.encode(picture, time: time, sourceTime: sourceTime)
    }

    private func send(_ frame: EncodedFrame) {
        lock.lock()
        // Stream time follows the host clock, so it stays right if a frame is skipped.
        let pts = frame.time / 1000 * 9 / 100
        let lead = UInt64(settings.presentationLead * 90)
        var packets: [UInt8] = []
        packets.reserveCapacity(frame.accessUnit.count * 106 / 100 + 1880)
        if frame.isKey { transport.tables(into: &packets) }

        // The bridge ignores a stream without audio, so silence goes along with every picture.
        var audio = audioClock ?? pts
        // After a long pause there is nothing to catch up on.
        if pts > audio + 90_000 { audio = pts }
        if voice == nil, let sound, needsSound?() == true { voice = SoundEncoder(sound) }
        while audio <= pts {
            transport.audio(voice?.frame(at: audio * 100_000 / 9) ?? TransportStream.silentAAC, pts: audio + lead, into: &packets)
            audio += 1920
        }
        audioClock = audio

        transport.video(frame.accessUnit, pts: pts + lead, pcr: pts * 300, isKey: frame.isKey, into: &packets)
        isConnected = sender.send(packets)
        let now = HostTime.now
        if lastSent > 0, now > lastSent + 60_000_000 {
            let gap = (now - lastSent) / 1_000_000
            Log.stream.notice("No picture for \(gap) ms, the last one took \(Int(HostTime.milliseconds(since: frame.time))) ms")
        }
        lastSent = now
        frames += 1
        bytes += packets.count
        // Repeated pictures say nothing about delay, so only new ones count.
        let origin = frame.sourceTime ?? frame.time
        if origin > lastSourceTime {
            lastSourceTime = origin
            // A still picture that is put on air may be hours old, which isn't delay either.
            let delay = HostTime.milliseconds(since: origin)
            if delay < 1000 { delays.append(delay) }
        }
        lock.unlock()
        onFrameSent?(frame)
    }

    /// Averages since the last call.
    public func statistics() -> StreamStatistics {
        let transportStatistics = sender.statistics() ?? SRTStatistics()
        return lock.withLock {
            var result = StreamStatistics()
            let now = HostTime.now
            let seconds = max(Double(now - measuredSince) / 1e9, 0.001)
            result.framesPerSecond = Double(frames) / seconds
            result.megabitsPerSecond = Double(bytes) * 8 / seconds / 1e6
            result.delay = delays.isEmpty ? 0 : delays.sorted()[delays.count / 2]
            result.transport = transportStatistics
            frames = 0; bytes = 0; delays.removeAll(keepingCapacity: true); measuredSince = now
            return result
        }
    }

    public func close() {
        encoder.finish()
        sender.close()
        lock.withLock { isConnected = false }
    }
}
