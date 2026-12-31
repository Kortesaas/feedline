import Accelerate
import AudioToolbox
import Foundation

/// Gives `count` samples from `time` on, left and right in turn.
public typealias SoundReader = (_ time: UInt64, _ count: Int) -> [Float]?

/// Plays sound on a device of this Mac. The bridges never notice, whatever happens to that device.
public final class SoundMonitor {
    let feed = MonitorFeed()
    private let work = DispatchQueue(label: "Feedline monitor", qos: .userInitiated)
    private let lock = NSLock()
    private var found: [SoundDevice] = []
    private var isPlaying = false

    // Only used on `work`.
    private var wanted: String?
    private var unit: AudioUnit?
    private var device: AudioObjectID = 0
    private var lastPlayed: Int64 = -1
    private var lastGaps = 0

    public init() {}
    deinit { close() }

    /// What can be chosen, as of the last `check`.
    public var devices: [SoundDevice] { lock.withLock { found } }
    /// False while the chosen device isn't there.
    public var isRunning: Bool { lock.withLock { isPlaying } }
    /// What is listened to, before the volume.
    public var level: SoundLevel { feed.level() }
    public var volume: Float { get { feed.volume } set { feed.volume = newValue } }

    /// Changes what is heard, without a click.
    public func listen(to reader: SoundReader?) { feed.listen(to: reader) }

    /// The device to play on, or nil for none. Another one is never used in its place.
    public func use(_ id: String?) {
        work.async {
            self.wanted = id
            self.connect()
        }
    }

    /// Called every now and then, to find devices that were plugged in or have gone.
    public func check() {
        work.async {
            let devices = SoundDevice.list()
            self.lock.withLock { self.found = devices }
            let played = self.feed.played
            // A device can stop asking for sound, for example after the Mac was asleep.
            if self.unit != nil, played == self.lastPlayed { self.close() }
            self.lastPlayed = self.unit == nil ? -1 : played
            let gaps = self.feed.gaps
            if gaps > self.lastGaps { Log.stream.notice("Monitoring ran dry \(gaps - self.lastGaps) times") }
            self.lastGaps = gaps
            self.connect()
        }
    }

    private func connect() {
        guard let wanted, let next = SoundDevice.find(wanted) else { close(); return }
        guard unit == nil || next != device else { return }
        close()
        guard let made = Self.open(next, feed) else { return }
        unit = made
        device = next
        lastPlayed = -1
        feed.start()
        guard AudioOutputUnitStart(made) == noErr else { close(); return }
        lock.withLock { isPlaying = true }
    }

    private func close() {
        lock.withLock { isPlaying = false }
        if let unit {
            AudioOutputUnitStop(unit)
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
        }
        unit = nil
        feed.stop()
    }

    private static func open(_ device: AudioObjectID, _ feed: MonitorFeed) -> AudioUnit? {
        var kind = AudioComponentDescription(componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
                                             componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
        var made: AudioUnit?
        guard let component = AudioComponentFindNext(nil, &kind), AudioComponentInstanceNew(component, &made) == noErr, let unit = made else { return nil }
        func set<Value>(_ property: AudioUnitPropertyID, _ value: Value) -> Bool {
            withUnsafePointer(to: value) { AudioUnitSetProperty(unit, property, kAudioUnitScope_Input, 0, $0, UInt32(MemoryLayout<Value>.size)) } == noErr
        }
        let format = AudioStreamBasicDescription(mSampleRate: SoundBuffer.rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        let callback = AURenderCallbackStruct(inputProc: { owner, _, time, _, count, list in
            guard let list, let buffer = UnsafeMutableAudioBufferListPointer(list).first, let data = buffer.mData else { return noErr }
            let host = time.pointee.mFlags.contains(.hostTimeValid) ? HostTime.nanoseconds(fromTicks: time.pointee.mHostTime) : HostTime.now
            Unmanaged<MonitorFeed>.fromOpaque(owner).takeUnretainedValue().play(Int(count), at: host, into: data.assumingMemoryBound(to: Float.self))
            return noErr
        }, inputProcRefCon: Unmanaged.passUnretained(feed).toOpaque())
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, [device], 4)
        AudioUnitSetProperty(unit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, [UInt32(MonitorFeed.size / 2)], 4)
        guard set(kAudioUnitProperty_StreamFormat, format), set(kAudioUnitProperty_SetRenderCallback, callback), AudioUnitInitialize(unit) == noErr else {
            AudioComponentInstanceDispose(unit)
            return nil
        }
        return unit
    }
}

/// Keeps a small reserve of sound ready for a device. The device has a clock of its own, so the sound
/// is played a tiny bit faster or slower, as in `SoundBuffer`.
final class MonitorFeed {
    static let size = 1 << 14
    private static let piece = 240, reserve = 960
    /// Sound can't be read further ahead than this, because it hasn't arrived yet.
    private static let reach = 0.055 * SoundBuffer.rate

    private let lock = NSLock()
    private var ring = [Float](repeating: 0, count: size * 2)
    private var written: Int64 = 0, read: Int64 = 0
    /// Which sample is heard when, as the device last said.
    private var anchor: (sample: Int64, place: Double)?
    private var request = 0
    private var current: Float = 0, wantedVolume: Float = 1
    private var peak = SoundLevel(), peakPlace = 0.0
    private var reader: SoundReader?, old: SoundReader?
    /// Goes up with every start and stop, so that a thread knows when it is no longer needed.
    private var turn = 0
    private var dry = 0
    var gaps: Int { lock.withLock { dry } }

    // Only used while filling.
    private let filling = NSLock()
    private var filledTurn = -1
    private let resampler = Resampler(rate: SoundBuffer.rate)
    private var position: Double?
    private var error = 0.0, lag = 0.0

    var volume: Float {
        get { lock.withLock { wantedVolume } }
        set { lock.withLock { wantedVolume = newValue } }
    }
    var played: Int64 { lock.withLock { read } }

    func level(at time: UInt64 = HostTime.now) -> SoundLevel {
        lock.withLock {
            let part = Float(pow(10, -max(0, Self.place(time) - peakPlace) / SoundBuffer.rate))
            return SoundLevel(left: peak.left * part, right: peak.right * part)
        }
    }

    func listen(to next: SoundReader?) {
        lock.withLock {
            old = reader
            reader = next
            isFading = true
        }
    }
    private var isFading = false

    private static func place(_ time: UInt64) -> Double { Double(time) * SoundBuffer.rate / 1e9 }

    func start() {
        let mine = lock.withLock { () -> Int in
            turn += 1
            anchor = nil
            written = read
            current = 0
            return turn
        }
        let thread = Thread { [weak self] in
            while let self, self.lock.withLock({ self.turn == mine }) {
                autoreleasepool { self.fill(at: HostTime.now) }
                Thread.sleep(forTimeInterval: 0.004)
            }
        }
        thread.name = "Feedline monitor"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() { lock.withLock { turn += 1 } }

    /// Called by the device. `time` is when the first of these samples will be heard.
    func play(_ count: Int, at time: UInt64, into output: UnsafeMutablePointer<Float>) {
        lock.lock()
        defer { lock.unlock() }
        let count = min(count, Self.size / 2), ready = max(0, min(count, Int(written - read)))
        for index in 0..<ready {
            let slot = Int((read + Int64(index)) & Int64(Self.size - 1))
            output[index * 2] = ring[slot * 2]
            output[index * 2 + 1] = ring[slot * 2 + 1]
        }
        for index in ready * 2..<count * 2 { output[index] = 0 }
        if ready < count, anchor != nil, ready > 0 || written > 0 { dry += 1 }
        var start = current, step = (wantedVolume - current) / Float(count)
        for side in 0..<2 {
            start = current
            vDSP_vrampmul(output + side, 2, &start, &step, output + side, 2, vDSP_Length(count))
        }
        current = wantedVolume
        var low: Float = -1, high: Float = 1
        vDSP_vclip(output, 1, &low, &high, output, 1, vDSP_Length(count * 2))
        anchor = (read, Self.place(time))
        request = count
        read += Int64(count)
        written = max(written, read)
    }

    /// Gets as much sound as the device will need next.
    func fill(at now: UInt64) {
        filling.lock()
        defer { filling.unlock() }
        while true {
            let (turn, anchor, written, missing, reader, old, isFading) = lock.withLock {
                (self.turn, self.anchor, self.written, self.read + Int64(request + Self.reserve) - self.written, self.reader, self.old, self.isFading)
            }
            guard let anchor, missing > 0 else { return }
            if filledTurn != turn {
                filledTurn = turn
                position = nil
                lag = 0
            }
            // When the next sample will be heard, on the clock of this Mac.
            let heard = anchor.place + Double(written - anchor.sample)
            lag = max(lag, heard + Double(Self.piece) - Self.place(now) - Self.reach)
            let ideal = heard - lag
            if position == nil || abs(ideal - position!) > 0.03 * SoundBuffer.rate {
                position = ideal
                error = 0
                resampler.reset()
            }
            error += (ideal - position! - error) * 0.02
            let speed = 1 + max(-0.001, min(0.001, error / SoundBuffer.rate / 2))

            let time = UInt64(max(0, position!) / SoundBuffer.rate * 1e9)
            func get(_ reader: SoundReader?) -> [Float] {
                guard let sound = reader?(time, Self.piece), sound.count == Self.piece * 2 else { return [Float](repeating: 0, count: Self.piece * 2) }
                return sound
            }
            var sound = get(reader)
            if isFading {
                let before = get(old)
                for index in 0..<Self.piece * 2 {
                    let part = Float(index / 2) / Float(Self.piece)
                    sound[index] = before[index] * (1 - part) + sound[index] * part
                }
            }
            position! += Double(Self.piece)
            let left = stride(from: 0, to: sound.count, by: 2).map { sound[$0] }, right = stride(from: 1, to: sound.count, by: 2).map { sound[$0] }
            let output = resampler.process((left, right), speed: speed), made = output.count / 2

            lock.withLock {
                if isFading { self.isFading = false; self.old = nil }
                for index in 0..<made {
                    let slot = Int((self.written + Int64(index)) & Int64(Self.size - 1))
                    ring[slot * 2] = output[index * 2]
                    ring[slot * 2 + 1] = output[index * 2 + 1]
                }
                self.written += Int64(made)
                let here = Self.place(now), part = Float(pow(10, -max(0, here - peakPlace) / SoundBuffer.rate))
                peak = SoundLevel(left: max(peak.left * part, vDSP.maximumMagnitude(left)), right: max(peak.right * part, vDSP.maximumMagnitude(right)))
                peakPlace = here
            }
        }
    }
}
