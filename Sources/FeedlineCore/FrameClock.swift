import Darwin
import Foundation

/// Keeps the output tick just behind the moment new source frames arrive, so a frame never sits
/// waiting for the next tick. It moves a little at a time, which keeps the output rate steady.
public struct PhaseLock {
    /// How long after the usual arrival time the tick comes. Sources that deliver unevenly, such
    /// as NDI, get more, because a frame that just misses its tick is never shown.
    public var margin: Int64 {
        // Beyond a quarter frame the source has no rhythm to follow, and waiting would only add delay.
        1_000_000 + (lateness < Double(period) / 4 ? Int64(lateness) : 0)
    }
    public var maximumStep: Int64 = 150_000
    private let period: Int64
    private var error = 0.0
    private var hasError = false
    /// 97 of 100 frames arrive no later than this after the usual time.
    private var lateness = 0.0

    public init(period: UInt64) { self.period = Int64(period) }

    /// Tells the lock when a source frame arrived, relative to the next planned tick.
    public mutating func arrival(_ time: UInt64, nextTick: UInt64) {
        var offset = (Int64(bitPattern: time &- nextTick) + margin) % period
        if offset > period / 2 { offset -= period }
        if offset < -period / 2 { offset += period }
        if !hasError {
            error = Double(offset)
            hasError = true
            return
        }
        var change = Double(offset) - error
        if change > Double(period) / 2 { change -= Double(period) }
        if change < -Double(period) / 2 { change += Double(period) }
        error += change * 0.08
        lateness = max(0, lateness + (change > lateness ? 97_000 : -3_000))
    }

    /// How far to move the next tick.
    public mutating func step() -> Int64 {
        guard hasError else { return 0 }
        let step = max(-maximumStep, min(maximumStep, Int64(error * 0.2)))
        error -= Double(step)
        return step
    }

    public mutating func reset() { hasError = false; error = 0; lateness = 0 }
}

/// Calls back once per output frame from a real-time thread.
public final class FrameClock {
    private let format: VideoFormat
    private let tick: (UInt64) -> Void
    private let lock = NSLock()
    private var phase: PhaseLock
    private var nextTick: UInt64 = 0
    private var running = false

    public init(format: VideoFormat, tick: @escaping (UInt64) -> Void) {
        self.format = format
        self.tick = tick
        phase = PhaseLock(period: format.frameDuration)
    }

    public func start() {
        lock.withLock {
            guard !running else { return }
            running = true
            nextTick = HostTime.now + format.frameDuration
        }
        let thread = Thread { [weak self] in
            Self.makeRealTime(period: self?.format.frameDuration ?? 16_666_667)
            while let self, let due = self.due() {
                HostTime.sleep(until: due)
                // A thread of its own frees nothing by itself while it runs, and this one runs for hours.
                autoreleasepool { self.tick(due) }
                self.advance()
            }
        }
        thread.name = "Feedline clock"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    public func stop() { lock.withLock { running = false } }

    public func sourceFrameArrived(at time: UInt64) {
        lock.withLock { phase.arrival(time, nextTick: nextTick) }
    }

    public func sourceChanged() { lock.withLock { phase.reset() } }

    private func due() -> UInt64? { lock.withLock { running ? nextTick : nil } }

    private func advance() {
        lock.withLock {
            nextTick = UInt64(Int64(nextTick + format.frameDuration) + phase.step())
            let now = HostTime.now
            if now > nextTick + format.frameDuration * 3 { nextTick = now + format.frameDuration }
        }
    }

    private static func makeRealTime(period: UInt64) {
        var policy = thread_time_constraint_policy(
            period: UInt32(HostTime.ticks(fromNanoseconds: period)),
            computation: UInt32(HostTime.ticks(fromNanoseconds: 3_000_000)),
            constraint: UInt32(HostTime.ticks(fromNanoseconds: 6_000_000)), preemptible: 1)
        let count = mach_msg_type_number_t(MemoryLayout<thread_time_constraint_policy>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &policy) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_policy_set(pthread_mach_thread_np(pthread_self()), thread_policy_flavor_t(THREAD_TIME_CONSTRAINT_POLICY), $0, count)
            }
        }
    }
}
