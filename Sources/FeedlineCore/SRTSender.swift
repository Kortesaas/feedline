import CSRT
import Darwin
import Foundation

public struct SRTStatistics: Sendable {
    public var roundTrip = 0.0
    public var megabitsPerSecond = 0.0
    public var retransmitted = 0
    public var dropped = 0
    public var receiverBuffer = 0
}

/// Sends transport stream packets over one SRT connection.
public final class SRTSender {
    public struct Failure: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    private static let started: Bool = {
        srt_startup()
        srt_setloglevel(2)
        return true
    }()

    private static let messageSize = 1316
    private let socket: SRTSOCKET
    private let lock = NSLock()
    private var closed = false
    public private(set) var receiverBuffer = 0

    /// Blocks until connected or timed out.
    public init(host: String, port: UInt16, latency: Int32, adapter: String? = nil, timeout: Int32 = 3000) throws {
        _ = Self.started
        socket = srt_create_socket()
        guard socket != SRT_INVALID_SOCK else { throw Self.failure() }

        func set<T>(_ option: SRT_SOCKOPT, _ value: T) {
            withUnsafeBytes(of: value) { _ = srt_setsockflag(socket, option, $0.baseAddress, Int32($0.count)) }
        }
        set(SRTO_TRANSTYPE, SRTT_LIVE)
        set(SRTO_LATENCY, latency)
        set(SRTO_CONNTIMEO, timeout)
        set(SRTO_PEERIDLETIMEO, Int32(3000))
        set(SRTO_MAXBW, Int64(-1))
        set(SRTO_SNDSYN, false)
        set(SRTO_IPTOS, Int32(0x88))

        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_DGRAM, ai_protocol: 0,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var found: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &found) == 0, let found else {
            srt_close(socket)
            throw Failure(message: "Can't find \(host)")
        }
        defer { freeaddrinfo(found) }
        if let adapter { try use(adapter) }
        guard srt_connect(socket, found.pointee.ai_addr, Int32(found.pointee.ai_addrlen)) != SRT_ERROR else {
            let failure = Self.failure()
            srt_close(socket)
            throw failure
        }
        var negotiated: Int32 = 0
        var size = Int32(MemoryLayout<Int32>.size)
        srt_getsockflag(socket, SRTO_PEERLATENCY, &negotiated, &size)
        receiverBuffer = Int(negotiated)
    }

    /// Sends through one network adapter, whatever way the system would take.
    private func use(_ adapter: String) throws {
        var index = if_nametoindex(adapter)
        let plain = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        var any = sockaddr_in()
        any.sin_family = sa_family_t(AF_INET)
        any.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        let isBound = index != 0 && plain >= 0
            && setsockopt(plain, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout<UInt32>.size)) == 0
            && withUnsafePointer(to: &any) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(plain, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } } == 0
        // From here on the plain socket belongs to SRT.
        guard isBound, srt_bind_acquire(socket, plain) != SRT_ERROR else {
            if plain >= 0 { Darwin.close(plain) }
            srt_close(socket)
            throw Failure(message: "The network adapter \(adapter) isn't connected")
        }
    }

    deinit { close() }

    public var isConnected: Bool {
        lock.withLock { !closed && srt_getsockstate(socket) == SRTS_CONNECTED }
    }

    /// Returns false once the connection is gone. Packets that don't fit the send queue are dropped.
    @discardableResult
    public func send(_ packets: [UInt8]) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return false }
        return packets.withUnsafeBytes { raw in
            let base = raw.baseAddress!.assumingMemoryBound(to: CChar.self)
            var offset = 0
            while offset < raw.count {
                let count = min(Self.messageSize, raw.count - offset)
                if srt_sendmsg2(socket, base + offset, Int32(count), nil) == SRT_ERROR {
                    return srt_getlasterror(nil) == SRT_EASYNCSND.rawValue
                }
                offset += count
            }
            return true
        }
    }

    public func statistics() -> SRTStatistics? {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return nil }
        var trace = CBytePerfMon()
        guard srt_bstats(socket, &trace, 1) != SRT_ERROR else { return nil }
        return SRTStatistics(roundTrip: trace.msRTT, megabitsPerSecond: trace.mbpsSendRate,
                             retransmitted: Int(trace.pktRetransTotal), dropped: Int(trace.pktSndDropTotal),
                             receiverBuffer: receiverBuffer)
    }

    public func close() {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        srt_close(socket)
    }

    private static func failure() -> Failure {
        Failure(message: String(cString: srt_getlasterror_str()))
    }
}
