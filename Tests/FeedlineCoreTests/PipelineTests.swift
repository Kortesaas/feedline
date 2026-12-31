import CoreVideo
import Foundation
import Testing
@testable import FeedlineCore

@Suite struct PipelineTests {
    @Test func pictureGoesThroughMixerAndEncoder() throws {
        let pattern = TestPattern()
        let frame = try #require(pattern.frame(at: HostTime.now))
        let picture = try #require(try Compositor().compose(to: frame))
        var encoded: [EncodedFrame] = []
        let lock = NSLock()
        let encoder = try VideoEncoder(.init()) { frame in lock.withLock { encoded.append(frame) } }
        for _ in 0..<5 {
            encoder.encode(picture, time: HostTime.now)
            encoder.finish()
        }
        #expect(encoded.count == 5)
        #expect(encoded.map(\.isKey) == [true, false, false, false, false])

        // What the bridge needs: Main profile, and exactly one slice per picture.
        let first = try #require(encoded.first).accessUnit
        let units = first.indices.dropLast(4).filter { first[$0..<$0 + 3] == [0, 0, 1] }.map { $0 + 3 }
        #expect(units.map { first[$0] & 0x1F } == [9, 7, 8, 5])
        #expect(units.count > 1 && first[units[1] + 1] == 77)
    }

    @Test func clockTicksAtTheRequestedRate() {
        let lock = NSLock()
        var ticks: [UInt64] = []
        let clock = FrameClock(format: .p60) { time in lock.withLock { ticks.append(time) } }
        clock.start()
        Thread.sleep(forTimeInterval: 0.5)
        clock.stop()
        let count = lock.withLock { ticks.count }
        #expect((27...31).contains(count))
    }
}
