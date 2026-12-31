import Foundation
import Testing
@testable import FeedlineCore

@Suite struct TransportStreamTests {
    private func packets(_ bytes: [UInt8]) -> [[UInt8]] {
        stride(from: 0, to: bytes.count, by: 188).map { Array(bytes[$0..<min($0 + 188, bytes.count)]) }
    }

    /// Every payload size around a packet boundary has to come out whole.
    @Test(arguments: Array(1...400) + [100_000]) func payloadSurvives(size: Int) {
        var stream = TransportStream()
        var out: [UInt8] = []
        let unit = (0..<size).map { UInt8(truncatingIfNeeded: $0 &* 7) }
        stream.video(unit, pts: 0x1_2345_6789, pcr: 0x1_2345_6789 * 300, isKey: true, into: &out)
        #expect(out.count % 188 == 0)

        var payload: [UInt8] = []
        for (index, packet) in packets(out).enumerated() {
            #expect(packet[0] == 0x47)
            #expect(packet[3] & 0x0F == UInt8(index & 0x0F))
            let start = packet[3] & 0x20 != 0 ? 5 + Int(packet[4]) : 4
            payload += packet[start...]
        }
        #expect(Array(payload.dropFirst(14)) == unit)
        let p = payload[9..<14].map(UInt64.init)
        var pts: UInt64 = (p[0] >> 1) & 7
        pts = pts << 8 | p[1]
        pts = pts << 7 | p[2] >> 1
        pts = pts << 8 | p[3]
        pts = pts << 7 | p[4] >> 1
        #expect(pts == 0x1_2345_6789)
    }

    @Test func tablesHaveValidChecksums() {
        var stream = TransportStream()
        var out: [UInt8] = []
        stream.tables(into: &out)
        for packet in packets(out) {
            let length = Int(packet[6] & 0x0F) << 8 | Int(packet[7])
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in packet[5..<8 + length] {
                crc ^= UInt32(byte) << 24
                for _ in 0..<8 { crc = crc & 0x8000_0000 != 0 ? crc << 1 ^ 0x04C1_1DB7 : crc << 1 }
            }
            #expect(crc == 0)
        }
    }
}

@Suite struct BridgeProtocolTests {
    @Test func readsBlocksSplitAnywhere() {
        let text = "IDENTITY:\nLabel: Stage: Left\nUnique ID: ABC\n\nSTREAM STATE:\nStatus: Streaming\nVideo Mode: 1080p60\n\n"
        for cut in 0..<text.utf8.count {
            var parser = BlockParser()
            var status = BridgeStatus()
            let bytes = Array(text.utf8)
            for part in [bytes[..<cut], bytes[cut...]] {
                for block in parser.append(Data(part)) { status.apply(block: block.name, block.values) }
            }
            #expect(status.name == "Stage: Left")
            #expect(status.uniqueID == "ABC")
            #expect(status.isReceiving)
        }
    }
}

@Suite struct TimingTests {
    /// What a tick leaves behind for later has to go at once, or memory grows with every picture for as long as the app runs.
    @Test func theClockCleansUpAfterEveryTick() async throws {
        final class Waste: NSObject {
            static let lock = NSLock()
            nonisolated(unsafe) static var made = 0, gone = 0
            override init() { super.init(); Self.lock.withLock { Self.made += 1 } }
            deinit { Self.lock.withLock { Self.gone += 1 } }
        }
        let clock = FrameClock(format: .p60) { _ in _ = Unmanaged.passRetained(Waste()).autorelease() }
        clock.start()
        try await Task.sleep(for: .milliseconds(600))
        let (made, gone) = Waste.lock.withLock { (Waste.made, Waste.gone) }
        clock.stop()
        #expect(made > 10 && made - gone <= 1)
    }

    /// The clock should settle one margin behind new frames, whatever phase they start at.
    @Test(arguments: [0, 3, 8, 12, 16]) func phaseLockSettles(start: Int) {
        let period: UInt64 = 16_666_667
        var lock = PhaseLock(period: period)
        var tick: UInt64 = 1_000_000_000
        var arrival = tick + UInt64(start) * 1_000_000
        for _ in 0..<1200 {
            lock.arrival(arrival, nextTick: tick)
            tick = UInt64(Int64(tick + period) + lock.step())
            arrival += period
        }
        let behind = (Int64(tick) - Int64(arrival)) % Int64(period)
        let wrapped = behind < 0 ? behind + Int64(period) : behind
        #expect(abs(wrapped - lock.margin) < 400_000)
    }

    /// Frames that arrive up to 3 ms early or late still have to be shown, one per tick.
    @Test(arguments: 0..<20) func unevenSourceLosesFewFrames(run: Int) {
        let period: UInt64 = 16_666_667
        var lock = PhaseLock(period: period)
        var random = SystemRandomNumberGenerator()
        var tick: UInt64 = 1_000_000_000
        var arrivals = (0..<4000).map { 1_004_000_000 + UInt64($0) * period + UInt64.random(in: 0...6_000_000, using: &random) }[...]
        var missed = 0
        for count in 0..<3800 {
            var fresh = 0
            while let next = arrivals.first, next <= tick {
                lock.arrival(next, nextTick: tick)
                arrivals.removeFirst()
                fresh += 1
            }
            if count > 1000 && fresh == 0 { missed += 1 }
            tick = UInt64(Int64(tick + period) + lock.step())
        }
        #expect(missed < 2800 / 20)
        #expect(lock.margin < 7_000_000)
    }

    /// macOS stamps screen pictures with the time they will be shown.
    @Test func timesAheadAreNotNegative() {
        #expect(HostTime.milliseconds(since: HostTime.now + 5_000_000) == 0)
        #expect(HostTime.milliseconds(since: HostTime.now - 5_000_000) >= 5)
    }

    @Test func rampReachesItsEnd() {
        let ramp = Ramp(from: 0, to: 1, duration: 0.5)
        #expect(ramp.value(at: HostTime.now + 1_000_000_000) == 1)
        #expect(Ramp(value: 0.3).value(at: 0) == 0.3)
    }
}
