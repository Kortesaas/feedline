import CryptoKit
import Foundation
import Network

/// A small web server for the remote control: one page, a WebSocket that keeps it up to date, and
/// plain requests for other programs. Nothing but the empty page is given out without the PIN.
public final class RemoteServer: @unchecked Sendable {
    public static let port: UInt16 = 8321

    /// Does what was asked and says whether that was possible. Called on the main queue.
    public var onCommand: ((RemoteCommand) -> Bool)?
    /// The number of open pages. Called on the main queue.
    public var onClients: ((Int) -> Void)?

    private let queue = DispatchQueue(label: "Feedline remote", qos: .userInitiated)
    private let page: Data
    private let port: UInt16
    private var listener: NWListener?
    private var address: String?
    private var pin = "", secret = Data()
    private var clients: [ObjectIdentifier: Client] = [:]
    private var state = Data("{}".utf8)
    private var pictures: [String: Data] = [:]
    private var lockout = Lockout()
    private var beat: DispatchSourceTimer?
    private var lastCount = 0
    private var isReady = false

    public init(port: UInt16 = RemoteServer.port, page: String = RemotePage.html) {
        self.port = port
        self.page = Data(page.utf8)
    }

    // MARK: Control

    /// Listens on one address of this Mac only, or on all of them with nil. Calling it again with the same values
    /// only starts what has stopped.
    public func start(address: String?, pin: String, secret: Data) {
        queue.async { [self] in
            if self.pin != pin || self.secret != secret {
                self.pin = pin
                self.secret = secret
                for client in clients.values { client.close() }
            }
            guard listener == nil || self.address != address else { return }
            shut()
            self.address = address
            open()
        }
    }

    public func stop() { queue.async { self.shut() } }

    /// True while the server can be reached.
    public var isRunning: Bool { queue.sync { isReady } }

    public func update(_ next: RemoteState) {
        guard let data = try? JSONEncoder().encode(next) else { return }
        queue.async { [self] in
            guard state != data else { return }
            state = data
            for client in clients.values where client.isWelcome { client.sendState(data) }
        }
    }

    /// An empty picture means there is none any more.
    public func send(picture: Data, for id: String) {
        queue.async { [self] in
            pictures[id] = picture.isEmpty ? nil : picture
            let message = Self.message(id, picture)
            for client in clients.values where client.isWelcome && client.wanted.contains(id) {
                if !client.sendPicture(message) { client.missed.insert(id); continue }
                client.missed.remove(id)
                // Still pictures come only once, so what was left out is sent as soon as there is room.
                while let old = client.missed.first, client.sendPicture(Self.message(old, pictures[old] ?? Data())) { client.missed.remove(old) }
            }
        }
    }

    private func open() {
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        options.enableKeepalive = true
        options.keepaliveIdle = 10
        let parameters = NWParameters(tls: nil, tcp: options)
        parameters.allowLocalEndpointReuse = true
        guard let port = NWEndpoint.Port(rawValue: port) else { return }
        // Bound to the address, so that the other networks of this Mac don't even see an open port.
        if let address { parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(address), port: port) }
        guard let next = try? (address == nil ? NWListener(using: parameters, on: port) : NWListener(using: parameters)) else { return }
        next.stateUpdateHandler = { [weak self, weak next] state in
            guard let self, self.listener === next else { return }
            switch state {
            case .ready: self.isReady = true
            case .failed(let error):
                Log.remote.error("Remote control stopped: \(error.localizedDescription)")
                self.shut()
            default: break
            }
        }
        next.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener = next
        next.start(queue: queue)
        let beat = DispatchSource.makeTimerSource(queue: queue)
        beat.schedule(deadline: .now() + 5, repeating: 5)
        beat.setEventHandler { [weak self] in self?.clients.values.forEach { $0.check() } }
        beat.resume()
        self.beat = beat
    }

    private func shut() {
        isReady = false
        listener?.cancel()
        listener = nil
        beat?.cancel()
        beat = nil
        for client in clients.values { client.close() }
        clients = [:]
        count()
    }

    private func accept(_ connection: NWConnection) {
        guard clients.count < 48 else { connection.cancel(); return }
        let client = Client(connection, queue: queue)
        let id = ObjectIdentifier(client)
        clients[id] = client
        client.onEnd = { [weak self] in
            self?.clients[id] = nil
            self?.count()
        }
        client.onRequest = { [weak self] in self?.answer($0, $1) }
        client.onText = { [weak self] in self?.hear($0, $1) }
        client.start()
    }

    private func count() {
        let number = clients.values.filter(\.isWelcome).count
        guard number != lastCount else { return }
        lastCount = number
        DispatchQueue.main.async { self.onClients?(number) }
    }

    private static func message(_ id: String, _ picture: Data) -> Data {
        let name = Data(id.utf8.prefix(255))
        return Data([UInt8(name.count)]) + name + picture
    }

    // MARK: Requests

    private func answer(_ client: Client, _ request: Request) {
        switch (request.method, request.path) {
        case ("GET", "/"): client.reply(200, "text/html; charset=utf-8", page)
        case ("GET", "/socket"):
            guard let key = request.headers["sec-websocket-key"], request.headers["upgrade"]?.lowercased() == "websocket" else { client.reply(400); return }
            // Pages from elsewhere have no business here.
            if let origin = request.headers["origin"], URL(string: origin).map({ "\($0.host ?? ""):\($0.port ?? 80)" }) != request.headers["host"].map({ $0.contains(":") ? $0 : "\($0):80" }) {
                client.reply(403)
                return
            }
            client.upgrade(key)
        case (_, let path) where path.hasPrefix("/api/"):
            let given = request.headers["authorization"].map { $0.hasPrefix("Bearer ") ? String($0.dropFirst(7)) : $0 } ?? ""
            if let wait = lockout.wait(client.address) { client.reply(429, "text/plain", Data("Wait \(wait) seconds".utf8)); return }
            guard isRight(pin: given) else {
                if !given.isEmpty { lockout.failed(client.address) }
                client.reply(401)
                return
            }
            lockout.passed(client.address)
            if request.method == "GET", path == "/api/state" { client.reply(200, "application/json", state); return }
            guard request.method == "POST" else { client.reply(405); return }
            guard let command = RemoteCommand(path: String(path.dropFirst(5))) else { client.reply(404); return }
            DispatchQueue.main.async {
                let isDone = self.onCommand?(command) ?? false
                self.queue.async { client.reply(isDone ? 204 : 409) }
            }
        default: client.reply(404)
        }
    }

    /// Changes with the page, so open ones notice an update of the app.
    private static let edition = SHA256.hash(data: Data(RemotePage.html.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()

    private struct Wish: Decodable { let show: Set<String> }
    private struct Hello: Decodable { let pin: String?, token: String? }

    private func hear(_ client: Client, _ text: String) {
        if client.isWelcome {
            if text.hasPrefix("{") {
                guard let wish = try? JSONDecoder().decode(Wish.self, from: Data(text.utf8)) else { return }
                let new = wish.show.subtracting(client.wanted)
                client.wanted = wish.show
                client.missed.formIntersection(wish.show)
                for id in new { client.sendPicture(Self.message(id, pictures[id] ?? Data()), always: true) }
                return
            }
            guard let command = RemoteCommand(path: text) else { return }
            DispatchQueue.main.async { _ = self.onCommand?(command) }
            return
        }
        guard let hello = try? JSONDecoder().decode(Hello.self, from: Data(text.utf8)) else { client.close(); return }
        if let wait = lockout.wait(client.address) { client.send(text: #"{"denied":true,"wait":\#(wait)}"#); return }
        guard hello.pin.map(isRight(pin:)) ?? hello.token.map({ Self.isSame($0, token) }) ?? false else {
            // An old token isn't an attempt to guess.
            if hello.pin != nil { lockout.failed(client.address) }
            client.send(text: #"{"denied":true,"wait":\#(lockout.wait(client.address) ?? 0)}"#)
            return
        }
        lockout.passed(client.address)
        client.isWelcome = true
        client.send(text: #"{"token":"\#(token)","page":"\#(Self.edition)"}"#)
        client.sendState(state)
        count()
    }

    /// Lets a page come back without the PIN. A new PIN makes it worthless.
    private var token: String {
        HMAC<SHA256>.authenticationCode(for: Data(pin.utf8), using: SymmetricKey(data: secret)).map { String(format: "%02x", $0) }.joined()
    }

    private func isRight(pin given: String) -> Bool { !pin.isEmpty && Self.isSame(given, pin) }

    private static func isSame(_ one: String, _ two: String) -> Bool {
        let one = Array(one.utf8), two = Array(two.utf8)
        return one.count == two.count && zip(one, two).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

/// After five wrong PINs an address has to wait a minute.
struct Lockout {
    private var failures: [String: (count: Int, last: Date)] = [:]
    var now: () -> Date = { Date() }

    mutating func wait(_ address: String) -> Int? {
        guard let entry = failures[address], entry.count >= 5 else { return nil }
        let left = 60 - now().timeIntervalSince(entry.last)
        if left <= 0 { failures[address] = nil; return nil }
        return Int(left.rounded(.up))
    }

    mutating func failed(_ address: String) {
        if failures.count > 1000 { failures = failures.filter { now().timeIntervalSince($0.value.last) < 60 } }
        failures[address] = ((failures[address]?.count ?? 0) + 1, now())
    }

    mutating func passed(_ address: String) { failures[address] = nil }
}

struct Request {
    var method: String, path: String, headers: [String: String]

    /// Reads the head of a request. Returns nil if it isn't one.
    init?(head: Data) {
        guard let text = String(data: head, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n"), first = lines[0].split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { return nil }
        method = String(first[0])
        path = String(first[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)[0])
        headers = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
    }
}

/// One connection, first as plain HTTP and then, for the page, as a WebSocket.
private final class Client {
    var onRequest: ((Client, Request) -> Void)?
    var onText: ((Client, String) -> Void)?
    var onEnd: (() -> Void)?
    var isWelcome = false
    let address: String

    private let connection: NWConnection
    private let queue: DispatchQueue
    private var buffer = Data()
    private var isSocket = false, isBusy = false, isClosed = false
    private var skip = 0
    private var waiting = 0
    private var lastHeard = Date()

    init(_ connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
        address = if case .hostPort(let host, _) = connection.endpoint { "\(host)" } else { "" }
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close()
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        onEnd?()
        (onRequest, onText, onEnd) = (nil, nil, nil)
    }

    /// Called every few seconds.
    func check() {
        let quiet = Date().timeIntervalSince(lastHeard)
        if quiet > (isWelcome ? 20 : 60) || (isSocket && !isWelcome && quiet > 300) { close() } else if isSocket { frame(9, Data()) }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, !self.isClosed else { return }
            if let data {
                self.lastHeard = Date()
                self.buffer.append(data)
                self.read()
            }
            if isComplete || error != nil || self.buffer.count > 65536 { self.close() } else { self.receive() }
        }
    }

    private func read() {
        if isSocket { readFrames(); return }
        if skip > 0 {
            let part = min(skip, buffer.count)
            buffer = Data(buffer.dropFirst(part))
            skip -= part
        }
        guard skip == 0, !isBusy, let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if !isBusy, buffer.count > 16384 { close() }
            return
        }
        let head = buffer[buffer.startIndex..<end.lowerBound]
        guard let request = Request(head: head), let length = Int(request.headers["content-length"] ?? "0"), (0...65536).contains(length),
              request.headers["transfer-encoding"] == nil else { buffer = Data(); reply(400); close(); return }
        buffer = Data(buffer[end.upperBound...])
        // Commands are in the path, so a body is only stepped over.
        skip = length
        isBusy = true
        onRequest?(self, request)
    }

    func reply(_ status: Int, _ type: String = "text/plain", _ body: Data = Data()) {
        let names = [200: "OK", 204: "No Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 405: "Method Not Allowed", 409: "Conflict", 429: "Too Many Requests"]
        var head = "HTTP/1.1 \(status) \(names[status] ?? "")\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nReferrer-Policy: no-referrer\r\n"
        if status != 204 { head += "Content-Type: \(type)\r\nContent-Length: \(body.count)\r\n" }
        if type.hasPrefix("text/html") {
            head += "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src blob: data:; connect-src 'self'\r\n"
        }
        write(Data((head + "\r\n").utf8) + body)
        isBusy = false
        // Not called directly, so that many requests at once can't pile up on the stack.
        if !buffer.isEmpty { queue.async { [weak self] in if let self, !self.isClosed, !self.isBusy { self.read() } } }
    }

    // MARK: WebSocket

    func upgrade(_ key: String) {
        let hash = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        write(Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(Data(hash).base64EncodedString())\r\n\r\n".utf8))
        isSocket = true
        if !buffer.isEmpty { readFrames() }
    }

    func send(text: String) { frame(1, Data(text.utf8)) }
    func sendState(_ json: Data) { frame(1, json) }

    /// Pictures are left out while the connection is behind, so keys and lamps stay quick.
    @discardableResult func sendPicture(_ data: Data, always: Bool = false) -> Bool {
        guard always || waiting < 100_000 else { return false }
        frame(2, data)
        return true
    }

    /// The pictures the page shows, and those of them that were left out.
    var wanted = Set<String>()
    var missed = Set<String>()

    private func frame(_ kind: UInt8, _ body: Data) {
        var head = Data([0x80 | kind])
        switch body.count {
        case 0..<126: head.append(UInt8(body.count))
        case 126..<65536: head += [126, UInt8(body.count >> 8), UInt8(body.count & 255)]
        default: head.append(127); head += (0..<8).reversed().map { UInt8(truncatingIfNeeded: body.count >> ($0 * 8)) }
        }
        write(head + body)
    }

    private func write(_ data: Data) {
        guard !isClosed else { return }
        waiting += data.count
        if waiting > 8_000_000 { close(); return }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.waiting -= data.count
            if error != nil { self.close() }
        })
    }

    private func readFrames() {
        while !isClosed {
            let bytes = [UInt8](buffer.prefix(8))
            guard bytes.count >= 2 else { return }
            var length = Int(bytes[1] & 0x7F), start = 2
            // Pages only send short words, in one piece and masked as the standard asks.
            guard bytes[0] & 0xF0 == 0x80, bytes[1] & 0x80 != 0, length < 127 else { close(); return }
            if length == 126 {
                guard bytes.count >= 4 else { return }
                length = Int(bytes[2]) << 8 | Int(bytes[3])
                start = 4
            }
            guard length <= 4096 else { close(); return }
            guard buffer.count >= start + 4 + length else { return }
            let all = [UInt8](buffer.prefix(start + 4 + length)), mask = all[start..<start + 4]
            let body = all[(start + 4)...].enumerated().map { $1 ^ mask[start + $0 % 4] }
            buffer = Data(buffer.dropFirst(start + 4 + length))
            switch bytes[0] & 0x0F {
            case 1:
                guard let text = String(bytes: body, encoding: .utf8) else { close(); return }
                onText?(self, text)
            case 8: frame(8, Data(body.prefix(2))); close(); return
            case 9: frame(10, Data(body))
            case 10: break
            default: close(); return
            }
        }
    }
}
