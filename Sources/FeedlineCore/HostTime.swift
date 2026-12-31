import Darwin

/// Nanoseconds on the Mac's host clock. Capture, encoding and sending all use this one clock.
public enum HostTime {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    public static var now: UInt64 { nanoseconds(fromTicks: mach_absolute_time()) }

    /// Milliseconds since `time`, or 0 if it is still to come.
    public static func milliseconds(since time: UInt64) -> Double {
        let now = now
        return now > time ? Double(now - time) / 1e6 : 0
    }

    public static func nanoseconds(fromTicks ticks: UInt64) -> UInt64 {
        let (high, low) = ticks.multipliedFullWidth(by: UInt64(timebase.numer))
        return UInt64(timebase.denom).dividingFullWidth((high, low)).quotient
    }

    public static func ticks(fromNanoseconds ns: UInt64) -> UInt64 {
        let (high, low) = ns.multipliedFullWidth(by: UInt64(timebase.denom))
        return UInt64(timebase.numer).dividingFullWidth((high, low)).quotient
    }

    public static func sleep(until ns: UInt64) {
        mach_wait_until(ticks(fromNanoseconds: ns))
    }
}
