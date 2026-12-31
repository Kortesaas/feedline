import Foundation
import Testing
@testable import FeedlineCore

@Suite struct MonitorTests {
    private static let start: UInt64 = 1_000_000_000_000

    private static func wave(_ pitch: Double, _ volume: Double = 0.5) -> SoundReader {
        { time, count in
            (0..<count).flatMap { index -> [Float] in
                let value = Float(sin((Double(time - start) / 1e9 + Double(index) / 48_000) * pitch * 2 * .pi) * volume)
                return [value, value]
            }
        }
    }

    /// Plays like a device whose clock is wrong. Gives back the left side.
    private func run(_ feed: MonitorFeed, from first: Int = 0, pieces: Int, size: Int, speed: Double, at piece: ((Int) -> Void)? = nil) -> [Float] {
        var all: [Float] = [], output = [Float](repeating: 0, count: size * 2)
        let length = Double(size) / (48_000 * speed) * 1e9
        for index in first..<first + pieces {
            piece?(index)
            // Sound is asked for a little before it is heard.
            let now = Self.start + 1_000_000_000 + UInt64(Double(index) * length)
            output.withUnsafeMutableBufferPointer { feed.play(size, at: now + 12_000_000, into: $0.baseAddress!) }
            all += stride(from: 0, to: output.count, by: 2).map { output[$0] }
            feed.fill(at: now + 3_000_000)
        }
        return all
    }

    private func steepest(_ sound: some Collection<Float>) -> Float { zip(sound, sound.dropFirst()).map { abs($0 - $1) }.max() ?? 0 }

    @Test(arguments: [(0.9998, 512), (1.0002, 512), (1.0002, 128), (0.9998, 2048)]) func neverBreaksWhenTheDeviceClockDiffers(speed: Double, size: Int) {
        let feed = MonitorFeed()
        feed.listen(to: Self.wave(480))
        // Two minutes. Without correction it would be 24 ms off by then, more than there is in reserve.
        let sound = run(feed, pieces: 48_000 * 120 / size, size: size, speed: speed).dropFirst(24_000)
        #expect(steepest(sound) < 0.033, "\(steepest(sound))")
        #expect(feed.gaps <= 1 && sound.suffix(4800).max()! > 0.49)
        // The pitch stays what it was.
        let turns = zip(sound, sound.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        #expect(abs(Double(turns) / (Double(sound.count) / 48_000) - 480) < 0.3)
    }

    @Test func changingWhatIsHeardMakesNoClick() {
        let feed = MonitorFeed()
        feed.listen(to: Self.wave(480))
        let sound = run(feed, pieces: 600, size: 512, speed: 1) { index in
            if index == 200 { feed.listen(to: Self.wave(300, 0.3)) }
            if index == 300 { feed.listen(to: nil) }
            if index == 400 { feed.listen(to: Self.wave(480)) }
            if index == 500 { feed.volume = 0 }
        }
        #expect(steepest(sound.dropFirst(5000)) < 0.04, "\(steepest(sound.dropFirst(5000)))")
        #expect(sound[(350 * 512)..<(395 * 512)].allSatisfy { $0 == 0 } && sound[(450 * 512)..<(451 * 512)].max()! > 0.4)
        #expect(sound.suffix(4800).allSatisfy { $0 == 0 })
    }

    private final class Tone: VideoSource {
        override func sound(at time: UInt64, count: Int) -> [Float]? { sendsSound ? listen(at: time, count: count) : nil }
        override func listen(at time: UInt64, count: Int) -> [Float]? { [Float](repeating: 0.5, count: count * 2) }
    }

    @Test func headphonesHearWhatTheBridgeSends() throws {
        let output = try BridgeOutput(settings: .init()), tone = Tone(kind: .ndi(name: "Test")), hear = output.listener()
        tone.sendsSound = true
        output.show(tone)
        let later = HostTime.now + 1_000_000_000
        _ = hear(later, 480)
        #expect(hear(later, 480)?.allSatisfy { $0 == 0.5 } == true)
        // Listening in changes nothing for the bridge.
        #expect(output.sound(at: later, count: 480)?.allSatisfy { $0 == 0.5 } == true)
        tone.sendsSound = false
        #expect(hear(later, 480) == nil && tone.listen(at: later, count: 480) != nil)
    }

    @Test func aMissingDeviceIsNeverReplaced() async throws {
        let monitor = SoundMonitor()
        monitor.use("not a device")
        monitor.check()
        try await Task.sleep(for: .milliseconds(500))
        #expect(!monitor.isRunning && SoundDevice.find("not a device") == nil)
    }
}
