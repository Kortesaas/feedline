import Foundation
import Testing
@testable import FeedlineCore

@Suite struct SoundTests {
    private func wave(_ pitch: Double, rate: Double, from first: Int, count: Int, volume: Double = 0.5) -> [Float] {
        (first..<first + count).map { Float(sin(Double($0) / rate * pitch * 2 * .pi) * volume) }
    }

    @Test(arguments: [44_100.0, 48_000, 96_000, 32_000]) func everyRateKeepsPitchAndLoudness(rate: Double) {
        for pitch in [100.0, 1000, 12_000] {
            let resampler = Resampler(rate: rate)
            var output: [Float] = []
            for piece in 0..<60 {
                let sound = wave(pitch, rate: rate, from: piece * 735, count: 735)
                output += resampler.process((sound, sound), speed: 1)
            }
            let left = stride(from: 0, to: output.count, by: 2).map { output[$0] }.dropFirst(2000).dropLast(100)
            #expect(abs(Double(output.count / 2) - 60 * 735 * 48_000 / rate) < 200)
            // What is left after taking away a clean wave of this pitch must be almost nothing.
            var a = 0.0, b = 0.0
            let turn = pitch / 48_000 * 2 * .pi, count = Double(left.count)
            for (index, value) in left.enumerated() { a += Double(value) * sin(Double(index) * turn); b += Double(value) * cos(Double(index) * turn) }
            a *= 2 / count; b *= 2 / count
            let rest = left.enumerated().map { pow(Double($1) - a * sin(Double($0) * turn) - b * cos(Double($0) * turn), 2) }.reduce(0, +) / count
            #expect(abs(sqrt(a * a + b * b) - 0.5) < 0.01, "\(rate) \(pitch)")
            #expect(sqrt(rest) < 0.002, "\(rate) \(pitch)")
        }
    }

    /// Five minutes of a sender whose clock is wrong and whose pieces come unevenly. Without
    /// correction it would be 60 ms off by then.
    @Test(arguments: [0.9998, 1.0002, 0.9998, 1.0002, 0.9998, 1.0002]) func soundNeverBreaksWhenClocksDiffer(speed: Double) throws {
        let buffer = SoundBuffer(), piece = 800, start: UInt64 = 1_000_000_000_000
        var random = SystemRandomNumberGenerator()
        var readAt = start + 200_000_000, last: Float = 0, steepest: Float = 0, silent = 0, count = 0
        let sound = wave(480, rate: 48_000, from: 0, count: piece)
        for index in 0..<(60 * 60 * 5) {
            // Up to 4 ms late, like on a busy network.
            let arrival = start + UInt64(Double(index * piece) / (48_000 * speed) * 1e9) + UInt64.random(in: 0...4_000_000, using: &random)
            while readAt < arrival {
                // The encoder asks 61 ms ahead.
                let part = try #require(buffer.read(at: readAt + 40_000_000, count: 1024, now: readAt))
                if count > 48_000 {
                    for value in stride(from: 0, to: part.count, by: 2).map({ part[$0] }) {
                        steepest = max(steepest, abs(value - last))
                        silent = value == 0 && last == 0 ? silent + 1 : 0
                        #expect(silent < 3)
                        last = value
                    }
                } else { last = part[2046] }
                count += 1024
                readAt += 21_333_333
            }
            sound.withUnsafeBufferPointer { buffer.write(left: $0.baseAddress!, right: $0.baseAddress!, count: piece, rate: 48_000, at: arrival) }
        }
        // A 480 Hz wave this loud never moves faster than this from one sample to the next.
        #expect(steepest < 0.033, "\(steepest)")
        #expect(buffer.gaps == 0 && buffer.delay < 75, "\(buffer.gaps) \(buffer.delay)")
    }

    @Test func aLatePieceIsHeardAsAShortPauseAndTheDelayComesBackDown() throws {
        let buffer = SoundBuffer(), start: UInt64 = 1_000_000_000_000
        let sound = [Float](repeating: 0.5, count: 800)
        func run(_ seconds: Range<Int>, late: UInt64 = 0) {
            for index in seconds.lowerBound * 60..<seconds.upperBound * 60 {
                let now = start + UInt64(index) * 16_666_667 + (index == seconds.lowerBound * 60 ? late : 0)
                _ = buffer.read(at: now + 44_000_000, count: 1024, now: now)
                sound.withUnsafeBufferPointer { buffer.write(left: $0.baseAddress!, right: $0.baseAddress!, count: 800, rate: 48_000, at: now) }
            }
        }
        run(0..<20)
        let usual = buffer.delay, gaps = buffer.gaps
        run(20..<21, late: 25_000_000)
        #expect(buffer.gaps == gaps + 1 && buffer.delay > usual + 8)
        run(21..<320)
        #expect(buffer.gaps == gaps + 1 && buffer.delay < usual + 1)
        // Once nothing comes any more, the bridge gets silence.
        #expect(buffer.isAlive(at: start + 320_000_000_000) && buffer.read(at: start, count: 1024, now: start + 322_000_000_000) == nil)
    }

    @Test func tooLoudSoundIsTurnedDownAndNonsenseIsSilent() throws {
        let buffer = SoundBuffer(), start: UInt64 = 1_000_000_000_000
        for index in 0..<120 {
            let sound = index == 60 ? [Float](repeating: .nan, count: 800) : wave(1000, rate: 48_000, from: index * 800, count: 800, volume: index == 0 ? 0.5 : 8)
            sound.withUnsafeBufferPointer { buffer.write(left: $0.baseAddress!, right: $0.baseAddress!, count: 800, rate: 48_000, at: start + UInt64(index) * 16_666_667) }
        }
        let now = start + 119 * 16_666_667, sound = try #require(buffer.read(at: now - 500_000_000, count: 24_000, now: now))
        #expect(sound.allSatisfy { $0.isFinite && abs($0) < 1.1 } && sound.max()! > 0.95)
        #expect(buffer.level(at: now).left > 0.95 && buffer.level(at: now + 3_000_000_000).left < 0.002)
    }

    /// The fader must change the volume without a click, and bringing quiet sound up must not distort loud sound.
    @Test func volumeMovesSmoothlyAndNeverDistorts() throws {
        let buffer = SoundBuffer(), start: UInt64 = 1_000_000_000_000
        func write(_ pieces: Range<Int>, _ value: Float) throws -> [Float] {
            let sound = [Float](repeating: value, count: 800)
            for index in pieces { sound.withUnsafeBufferPointer { buffer.write(left: $0.baseAddress!, right: $0.baseAddress!, count: 800, rate: 48_000, at: start + UInt64(index) * 16_666_667) } }
            let now = start + UInt64(pieces.upperBound - 1) * 16_666_667
            return try #require(buffer.read(at: now - 300_000_000, count: 14_400, now: now))
        }
        _ = try write(0..<60, 0.2)
        buffer.volume = 0.5
        let down = try write(60..<72, 0.2)
        #expect(abs(down.first! - 0.2) < 0.001 && abs(down.last! - 0.1) < 0.001)
        #expect(zip(down, down.dropFirst(2)).allSatisfy { abs($0 - $1) < 0.001 })
        buffer.volume = 4
        #expect(try abs(write(72..<100, 0.2).last! - 0.8) < 0.001)
        #expect(try write(100..<140, 0.5).allSatisfy { $0 <= 1.05 })
        #expect(buffer.level(at: start + 139 * 16_666_667).left > 0.95)
        buffer.volume = 0
        #expect(try write(140..<200, 0.5).allSatisfy { abs($0) < 0.0001 })
    }

    private final class Tone: VideoSource {
        let value: Float
        init(_ value: Float) { self.value = value; super.init(kind: .bars) }
        override func sound(at time: UInt64, count: Int) -> [Float]? { [Float](repeating: value, count: count * 2) }
    }

    /// A cut from one sound to another, or to a source without any, must not click.
    @Test func cutsDontClick() throws {
        let output = try BridgeOutput(settings: .init()), one = Tone(0.8), two = Tone(-0.8), silent = VideoSource(kind: .sync)
        var last: Float = 0.8, time = HostTime.now
        func next() -> Float {
            let sound = output.sound(at: time, count: 1024) ?? [Float](repeating: 0, count: 2048)
            time += 21_333_333
            var steepest: Float = 0
            for index in stride(from: 0, to: 2048, by: 2) { steepest = max(steepest, abs(sound[index] - last)); last = sound[index] }
            return steepest
        }
        for source in [one, two, silent, one] as [VideoSource] {
            output.show(source)
            if source === one, last == 0.8 { _ = next() }
            #expect(next() < 0.01)
            #expect(next() < 0.01)
            #expect(last == ((source as? Tone)?.value ?? 0))
        }
        output.setBlack(true, duration: 0)
        #expect(next() < 0.01 && last < 0.01)
    }

    @Test func oldShowsStaySilent() throws {
        let old = #"{"sources":[{"id":"B0000000-0000-0000-0000-000000000001","name":"PC","kind":{"ndi":{"name":"PC (Out)"}}}]}"#
        #expect(try JSONDecoder().decode(SavedState.self, from: Data(old.utf8)).sources.first?.sound == nil)
    }
}
