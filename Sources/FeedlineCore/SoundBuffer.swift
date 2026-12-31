import Accelerate
import Foundation

/// The loudest moment of each side, from 0 to 1. It falls slowly, so the eye can follow.
public struct SoundLevel: Equatable, Sendable {
    public var left: Float = 0, right: Float = 0
    public init(left: Float = 0, right: Float = 0) { self.left = left; self.right = right }
}

/// Holds live sound until a bridge needs it.
///
/// Sound comes in pieces, whenever the network delivers them, and is asked for by the time on this
/// Mac's clock. The sender's clock never runs at quite the same speed. So the sound is played a tiny
/// bit faster or slower, far too little to hear, which keeps the delay from growing over hours.
final class SoundBuffer {
    static let rate = 48_000.0
    private static let size = 1 << 17
    private static let smallestMargin = 0.012 * rate, largestMargin = 0.12 * rate

    private let lock = NSLock()
    /// Left and right in turn. A sample's place follows from its time.
    private var ring = [Float](repeating: 0, count: size * 2)
    /// The sample after the newest one, and the oldest one that may be used.
    private var end: Int64 = 0, begin: Int64 = 0
    /// Up to where sound has been asked for.
    private var asked: Int64 = 0
    /// How far ahead of the clock sound is asked for. The encoder needs it early.
    private var ahead = 0.062 * rate
    /// What is kept in reserve for pieces that come late. It grows when that happens and shrinks slowly.
    private var margin = smallestMargin
    private var arrival: Double?
    private var level = SoundLevel(), levelTime = 0.0
    private(set) var gaps = 0

    // Only used while writing.
    private var resampler: Resampler?
    private var error = 0.0
    private var gain: Float = 1
    /// Set by the user, 1 leaves the sound as it is.
    var volume: Float = 1
    private var lastVolume: Float = 1
    private var fade = 0

    private static func place(_ time: UInt64) -> Double { Double(time) * rate / 1e9 }

    /// True while sound keeps coming, even if it is silent.
    func isAlive(at time: UInt64 = HostTime.now) -> Bool {
        lock.withLock { arrival.map { Self.place(time) - $0 < Self.rate } ?? false }
    }

    /// How long sound waits here, in milliseconds.
    var delay: Double { lock.withLock { (ahead + margin) / Self.rate * 1000 } }

    func level(at time: UInt64 = HostTime.now) -> SoundLevel {
        lock.withLock { fallen(to: Self.place(time)) }
    }

    /// 20 dB in a second.
    private func fallen(to now: Double) -> SoundLevel {
        let part = Float(pow(10, -max(0, now - levelTime) / Self.rate))
        return SoundLevel(left: level.left * part, right: level.right * part)
    }

    /// Adds a piece that has just arrived.
    func write(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int, rate: Double, at time: UInt64 = HostTime.now) {
        guard count > 0, count <= 48_000, rate >= 8000, rate <= 192_000 else { return }
        if resampler?.rate != rate { resampler = Resampler(rate: rate) }
        guard let resampler else { return }
        let length = Double(count) / rate, now = Self.place(time)

        let (needsStart, ideal) = lock.withLock { () -> (Bool, Double) in
            let ideal = now + ahead + margin
            let isStart = arrival.map { now - $0 > Self.rate / 2 } ?? true
            return (isStart || abs(ideal - Double(end)) > Self.rate * 0.2, ideal)
        }
        if needsStart {
            resampler.reset()
            error = 0
        } else {
            // Pieces come unevenly, so only the average counts.
            error += (ideal - Double(end) - error) * min(1, length / 3)
        }
        let speed = 1 - max(-0.002, min(0.002, error / Self.rate / 4))
        var sound = resampler.process(tame(left, right, count, length), speed: speed)
        let made = sound.count / 2
        guard made > 0 else { return }

        var late: Int64 = 0
        lock.withLock {
            if needsStart {
                move(to: Int64(ideal))
            } else if asked > end {
                // Too late for what was needed already. From now on there is a little more in reserve.
                gaps += 1
                late = asked - end
                let missing = late + 192
                margin = min(margin + Double(missing), Self.largestMargin)
                move(to: end + missing)
            }
            margin = max(Self.smallestMargin, margin - length * Self.rate / 10_000)
            arrival = now
            for index in 0..<min(fade, made) {
                let part = 1 - Float(fade - index) / 240
                sound[index * 2] *= part
                sound[index * 2 + 1] *= part
            }
            fade = max(0, fade - made)

            var peak = SoundLevel(), done = 0
            sound.withUnsafeBufferPointer { sound in
                vDSP_maxmgv(sound.baseAddress!, 2, &peak.left, vDSP_Length(made))
                vDSP_maxmgv(sound.baseAddress! + 1, 2, &peak.right, vDSP_Length(made))
                while done < made {
                    let place = Int((end + Int64(done)) & Int64(Self.size - 1)), part = min(made - done, Self.size - place)
                    ring.withUnsafeMutableBufferPointer { ($0.baseAddress! + place * 2).update(from: sound.baseAddress! + done * 2, count: part * 2) }
                    done += part
                }
            }
            end += Int64(made)
            let old = fallen(to: now)
            level = SoundLevel(left: max(old.left, peak.left), right: max(old.right, peak.right))
            levelTime = now
        }
        if late > 0 { Log.stream.notice("Sound came \(late * 1000 / Int64(Self.rate)) ms too late") }
    }

    /// Goes on at another place, with silence in between, and fades in there.
    private func move(to place: Int64) {
        if place > end, place - end < Int64(Self.size) / 2 {
            for index in end..<place {
                let slot = Int(index & Int64(Self.size - 1))
                ring[slot * 2] = 0
                ring[slot * 2 + 1] = 0
            }
        } else {
            begin = place
        }
        end = place
        fade = 240
    }

    /// Left and right in turn, or nil when no sound is coming in. Someone who only listens in has no
    /// influence on how long sound waits here.
    func read(at time: UInt64, count: Int, onlyListens: Bool = false, now clock: UInt64 = HostTime.now) -> [Float]? {
        guard isAlive(at: clock) else { return nil }
        let start = Int64(Self.place(time).rounded()), stop = start + Int64(count), now = Self.place(clock)
        return lock.withLock {
            if !onlyListens {
                asked = max(asked, stop)
                ahead = min(max(ahead, Double(stop) - now), 0.15 * Self.rate)
            }
            var sound = [Float](repeating: 0, count: count * 2)
            let first = max(start, begin, end - Int64(Self.size)), last = min(stop, end)
            guard first < last else { return sound }
            for index in first..<last {
                let slot = Int(index & Int64(Self.size - 1)), place = Int(index - start)
                sound[place * 2] = ring[slot * 2]
                sound[place * 2 + 1] = ring[slot * 2 + 1]
            }
            if last < stop {
                // It ends in the middle. Without this there would be a click.
                for index in max(first, last - 96)..<last {
                    let part = Float(last - index) / 96, place = Int(index - start)
                    sound[place * 2] *= part
                    sound[place * 2 + 1] *= part
                }
            }
            return sound
        }
    }

    /// Sets the volume, and turns down what is then louder than a bridge can take, instead of cutting it off.
    private func tame(_ first: UnsafePointer<Float>, _ second: UnsafePointer<Float>, _ count: Int, _ length: Double) -> (left: [Float], right: [Float]) {
        var left = Array(UnsafeBufferPointer(start: first, count: count)), right = Array(UnsafeBufferPointer(start: second, count: count))
        if volume != 1 || lastVolume != 1 {
            // Spread over the whole piece, so that moving the fader makes no noise.
            var start = lastVolume, other = lastVolume, step = (volume - lastVolume) / Float(count)
            vDSP_vrampmul(left, 1, &start, &step, &left, 1, vDSP_Length(count))
            vDSP_vrampmul(right, 1, &other, &step, &right, 1, vDSP_Length(count))
            lastVolume = volume
        }
        var a: Float = 0, b: Float = 0
        vDSP_maxmgv(left, 1, &a, vDSP_Length(count))
        vDSP_maxmgv(right, 1, &b, vDSP_Length(count))
        let peak = max(a, b)
        // Broken numbers from a sender must not stay in the encoder.
        guard peak.isFinite else { return ([Float](repeating: 0, count: count), [Float](repeating: 0, count: count)) }
        let old = gain, limit = peak > 1 ? 1 / peak : 1
        gain = limit < old ? limit : min(limit, old + Float(length) / 2)
        if old == 1, gain == 1 { return (left, right) }
        let ramp = gain < old ? min(64, count) : count
        func apply(_ side: [Float]) -> [Float] {
            (0..<count).map { index in
                let part = index < ramp ? old + (gain - old) * Float(index + 1) / Float(ramp) : gain
                return max(-1, min(1, side[index] * part))
            }
        }
        return (apply(left), apply(right))
    }
}

/// Changes any sample rate to 48 kHz. The speed can move a little while it runs.
final class Resampler {
    let rate: Double
    private static let phases = 256
    private let taps: Int
    private let kernel: [Float]
    private var left: [Float] = [], right: [Float] = []
    private var position = 0.0

    init(rate: Double) {
        self.rate = rate
        let ratio = max(1, rate / SoundBuffer.rate)
        let taps = Int((48 * ratio / 8).rounded(.up)) * 8, cutoff = 0.92 / ratio
        self.taps = taps
        func bessel(_ x: Double) -> Double {
            var sum = 1.0, term = 1.0
            for k in 1..<30 { term *= (x / 2 / Double(k)) * (x / 2 / Double(k)); sum += term }
            return sum
        }
        var kernel: [Float] = []
        for phase in 0...Self.phases {
            let shift = Double(phase) / Double(Self.phases)
            let row = (0..<taps).map { index -> Double in
                let x = Double(index - taps / 2 + 1) - shift, edge = x / Double(taps / 2)
                let wave = x == 0 ? 1 : sin(.pi * x * cutoff) / (.pi * x * cutoff)
                return wave * bessel(8 * sqrt(max(0, 1 - edge * edge)))
            }
            let sum = row.reduce(0, +)
            kernel += row.map { Float($0 / sum) }
        }
        self.kernel = kernel
        reset()
    }

    func reset() {
        left = [Float](repeating: 0, count: taps)
        right = left
        position = 0
    }

    /// Gives back left and right in turn.
    func process(_ sound: (left: [Float], right: [Float]), speed: Double) -> [Float] {
        left += sound.left
        right += sound.right
        let step = rate / SoundBuffer.rate * speed, last = Double(left.count - taps)
        var output: [Float] = []
        output.reserveCapacity((Int(Double(sound.left.count) / step) + 2) * 2)
        kernel.withUnsafeBufferPointer { kernel in
            left.withUnsafeBufferPointer { left in
                right.withUnsafeBufferPointer { right in
                    while position < last {
                        let whole = Int(position), exact = (position - Double(whole)) * Double(Self.phases), phase = Int(exact), part = Float(exact - Double(phase))
                        let row = kernel.baseAddress! + phase * taps
                        for side in [left.baseAddress! + whole, right.baseAddress! + whole] {
                            var a: Float = 0, b: Float = 0
                            vDSP_dotpr(side, 1, row, 1, &a, vDSP_Length(taps))
                            vDSP_dotpr(side, 1, row + taps, 1, &b, vDSP_Length(taps))
                            output.append(a + (b - a) * part)
                        }
                        position += step
                    }
                }
            }
        }
        let used = min(Int(position), left.count)
        left.removeFirst(used)
        right.removeFirst(used)
        position -= Double(used)
        return output
    }
}
