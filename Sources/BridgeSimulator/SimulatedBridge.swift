import CSRT
import FeedlineCore
import Foundation
import Network

/// Stands in for a Streaming Bridge: answers on the control port, takes a stream and checks it.
/// It says nothing about how a real bridge decodes the picture.
public final class SimulatedBridge: @unchecked Sendable {
    public struct Report: Sendable {
        /// Streams accepted since the start.
        public var connections = 0
        public var bytes = 0
        public var pictures = 0
        /// Lost or repeated transport stream packets.
        public var faults = 0
        /// Pictures whose time did not move forward.
        public var stalePictures = 0
        /// The longest time between two pictures of one stream, in milliseconds.
        public var longestGap = 0.0
        public var isReceiving = false
        public init() {}
    }

    public struct Failure: LocalizedError {
        public let message: String
        public var errorDescription: String? { message }
    }

    public let address: String
    public let controlPort: UInt16
    public let streamPort: UInt16
    private let uniqueID: String
    private let queue = DispatchQueue(label: "Simulated bridge")
    private let lock = NSLock()
    private var label: String
    private var listener: NWListener?
    private var clients: [NWConnection] = []
    private var parsers: [ObjectIdentifier: BlockParser] = [:]
    private var server = SRT_INVALID_SOCK
    private var stream = SRT_INVALID_SOCK
    private var numbers = Report()
    private var deaf = false

    /// When set, everything that arrives is also written here.
    public var recording: FileHandle?

    public init(name: String, address: String = "127.0.0.1", controlPort: UInt16 = BridgeControl.port, streamPort: UInt16 = 1935) {
        label = name
        uniqueID = "SIMULATED-\(address)-\(controlPort)"
        self.address = address
        self.controlPort = controlPort
        self.streamPort = streamPort
        srt_startup()
        srt_setloglevel(2)
    }

    deinit { unplug() }

    public var name: String { lock.withLock { label } }
    public var report: Report { lock.withLock { numbers } }
    public func resetGap() { lock.withLock { numbers.longestGap = 0 } }

    /// Takes the stream but reports itself as idle, as a hung decoder would.
    public var isDeaf: Bool {
        get { lock.withLock { deaf } }
        set { lock.withLock { deaf = newValue }; sendState() }
    }

    // MARK: Power

    public func plugIn() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: NWEndpoint.Port(rawValue: controlPort)!)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
        self.listener = listener

        let socket = srt_create_socket()
        func set<T>(_ option: SRT_SOCKOPT, _ value: T) {
            withUnsafeBytes(of: value) { _ = srt_setsockflag(socket, option, $0.baseAddress, Int32($0.count)) }
        }
        set(SRTO_TRANSTYPE, SRTT_LIVE)
        set(SRTO_LATENCY, Int32(20))
        set(SRTO_RCVTIMEO, Int32(500))
        var place = sockaddr_in()
        place.sin_family = sa_family_t(AF_INET)
        place.sin_port = streamPort.bigEndian
        inet_pton(AF_INET, address, &place.sin_addr)
        let bound = withUnsafePointer(to: &place) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { srt_bind(socket, $0, Int32(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound != SRT_ERROR, srt_listen(socket, 1) != SRT_ERROR else {
            let message = String(cString: srt_getlasterror_str())
            srt_close(socket)
            listener.cancel()
            throw Failure(message: "\(address):\(streamPort) \(message)")
        }
        lock.withLock { server = socket }
        let thread = Thread { [weak self] in Self.serve(socket) { self } }
        // So that a busy Mac doesn't look like a late stream.
        thread.qualityOfService = .userInteractive
        thread.name = "Simulated bridge"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Goes away without a word to anyone, like a pulled power cable.
    public func unplug() {
        let (server, stream) = lock.withLock { () -> (SRTSOCKET, SRTSOCKET) in
            defer { self.server = SRT_INVALID_SOCK; self.stream = SRT_INVALID_SOCK }
            return (self.server, self.stream)
        }
        if stream != SRT_INVALID_SOCK { srt_close(stream) }
        if server != SRT_INVALID_SOCK { srt_close(server) }
        listener?.cancel()
        listener = nil
        queue.async { [clients] in clients.forEach { $0.forceCancel() } }
        queue.async { [weak self] in self?.clients = [] }
    }

    /// Ends the stream but stays on.
    public func dropStream() {
        let stream = lock.withLock { self.stream }
        if stream != SRT_INVALID_SOCK { srt_close(stream) }
    }

    // MARK: Control

    private func accept(_ connection: NWConnection) {
        clients.append(connection)
        connection.start(queue: queue)
        let text = "PROTOCOL PREAMBLE:\nVersion: 1.0\n\nIDENTITY:\nLabel: \(name)\nUnique ID: \(uniqueID)\n\nVERSION:\nSoftware Release: Simulated\n\n" + state()
        connection.send(content: Data(text.utf8), completion: .idempotent)
        read(connection)
    }

    private func read(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
            guard let self else { return }
            let key = ObjectIdentifier(connection)
            if let data {
                for block in self.parsers[key, default: BlockParser()].append(data) where block.name == "IDENTITY" {
                    guard let name = block.values["Label"] else { continue }
                    self.lock.withLock { self.label = name }
                    self.tell("ACK\n\nIDENTITY:\nLabel: \(name)\n\n")
                }
            }
            if done || error != nil {
                self.parsers[key] = nil
                self.clients.removeAll { $0 === connection }
            } else {
                self.read(connection)
            }
        }
    }

    private func state() -> String {
        lock.withLock { numbers.isReceiving && !deaf } ? "STREAM STATE:\nStatus: Streaming\nVideo Mode: 1080p60\n\n" : "STREAM STATE:\nStatus: Idle\n\n"
    }

    private func sendState() { queue.async { self.tell(self.state()) } }

    private func tell(_ text: String) {
        for client in clients { client.send(content: Data(text.utf8), completion: .idempotent) }
    }

    // MARK: Stream

    private static func serve(_ server: SRTSOCKET, _ owner: () -> SimulatedBridge?) {
        while true {
            let stream = srt_accept(server, nil, nil)
            guard stream != SRT_INVALID_SOCK else {
                if srt_getsockstate(server) == SRTS_LISTENING { continue }
                return
            }
            guard let bridge = owner() else { srt_close(stream); return }
            bridge.receive(stream)
            srt_close(stream)
        }
    }

    private func receive(_ stream: SRTSOCKET) {
        lock.withLock {
            self.stream = stream
            numbers.connections += 1
            numbers.isReceiving = true
        }
        sendState()
        var counters: [Int: UInt8] = [:]
        var lastTime: UInt64 = 0, lastArrival: UInt64 = 0
        var buffer = [UInt8](repeating: 0, count: 1500)
        while srt_getsockstate(stream) == SRTS_CONNECTED {
            let count = buffer.withUnsafeMutableBytes { srt_recvmsg(stream, $0.baseAddress!.assumingMemoryBound(to: CChar.self), Int32($0.count)) }
            guard count > 0 else {
                if srt_getlasterror(nil) == SRT_ETIMEOUT.rawValue { continue }
                break
            }
            try? recording?.write(contentsOf: buffer[0..<Int(count)])
            lock.withLock {
                numbers.bytes += Int(count)
                for start in stride(from: 0, to: Int(count) - 187, by: 188) {
                    guard buffer[start] == 0x47 else { numbers.faults += 1; continue }
                    let id = Int(buffer[start + 1] & 0x1F) << 8 | Int(buffer[start + 2])
                    let counter = buffer[start + 3] & 0x0F
                    if let last = counters[id], counter != (last + 1) & 0x0F { numbers.faults += 1 }
                    counters[id] = counter
                    guard id == 0x100, buffer[start + 1] & 0x40 != 0 else { continue }
                    numbers.pictures += 1
                    let now = HostTime.now
                    if lastArrival > 0 { numbers.longestGap = max(numbers.longestGap, Double(now - lastArrival) / 1e6) }
                    lastArrival = now
                    let body = start + 4 + (buffer[start + 3] & 0x20 != 0 ? Int(buffer[start + 4]) + 1 : 0)
                    guard body + 14 <= start + 188 else { continue }
                    let p = buffer[body + 9..<body + 14].map(UInt64.init)
                    let time = (p[0] >> 1 & 7) << 30 | p[1] << 22 | (p[2] >> 1) << 15 | p[3] << 7 | p[4] >> 1
                    if time <= lastTime { numbers.stalePictures += 1 }
                    lastTime = time
                }
            }
        }
        lock.withLock {
            if self.stream == stream { self.stream = SRT_INVALID_SOCK }
            numbers.isReceiving = false
        }
        sendState()
    }
}
