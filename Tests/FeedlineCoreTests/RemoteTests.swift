import Foundation
import Testing
@testable import FeedlineCore

@Suite(.serialized) struct RemoteTests {
    @Test func commandsAreRead() {
        #expect(RemoteCommand(path: "bridges/1/source/3") == .show(source: .number(3), bridge: .number(1)))
        #expect(RemoteCommand(path: "bridges/bonjour%3AStage%2FLeft/source/AB-1") == .show(source: .id("AB-1"), bridge: .id("bonjour:Stage/Left")))
        #expect(RemoteCommand(path: "bridges/all/onair/on") == .onAir(bridge: .all, .on))
        #expect(RemoteCommand(path: "bridges/2/black/toggle") == .black(bridge: .number(2), .toggle))
        #expect(RemoteCommand(path: "transition/mix") == .transition(mixes: true))
        #expect(RemoteCommand(path: "transition/rate/99") == .rate(10))
        for wrong in ["", "bridges", "bridges/1/source/all", "bridges//source/1", "bridges/1/onair/maybe", "transition/rate/nan", "transition/wipe", "bridges/1/source/1/2", "../etc"] {
            #expect(RemoteCommand(path: wrong) == nil, "\(wrong)")
        }
    }

    @Test func wrongPinsLockForAMinute() {
        var time = Date(), lock = Lockout()
        lock.now = { time }
        for _ in 0..<4 { lock.failed("a") }
        #expect(lock.wait("a") == nil)
        lock.failed("a")
        #expect(lock.wait("a") == 60 && lock.wait("b") == nil)
        time += 61
        #expect(lock.wait("a") == nil)
    }

    private func server(_ port: UInt16, address: String? = "127.0.0.1") async -> (RemoteServer, () -> [RemoteCommand]) {
        let server = RemoteServer(port: port), lock = NSLock()
        var heard: [RemoteCommand] = []
        server.onCommand = { command in
            lock.withLock { heard.append(command) }
            return command != .show(source: .number(9), bridge: .number(1))
        }
        server.start(address: address, pin: "123456", secret: Data("secret".utf8))
        for _ in 0..<100 where !server.isRunning { try? await Task.sleep(for: .milliseconds(20)) }
        return (server, { lock.withLock { heard } })
    }

    private func ask(_ port: UInt16, _ path: String, _ method: String = "GET", pin: String? = nil, host: String = "127.0.0.1") async throws -> (Int, Data) {
        var request = URLRequest(url: URL(string: "http://\(host):\(port)\(path)")!, timeoutInterval: 2)
        request.httpMethod = method
        if let pin { request.setValue("Bearer \(pin)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        return ((response as! HTTPURLResponse).statusCode, data)
    }

    @Test func requestsNeedThePin() async throws {
        let (server, heard) = await server(22101)
        defer { server.stop() }
        var state = RemoteState()
        state.rate = 2.5
        server.update(state)
        #expect(try await ask(22101, "/").0 == 200)
        #expect(try await ask(22101, "/api/state").0 == 401)
        #expect(try await ask(22101, "/api/bridges/1/source/2", "POST").0 == 401)
        let answer = try await ask(22101, "/api/state", pin: "123456")
        #expect(try JSONDecoder().decode(RemoteState.self, from: answer.1) == state)
        #expect(try await ask(22101, "/api/bridges/1/source/2", "POST", pin: "123456").0 == 204)
        #expect(try await ask(22101, "/api/bridges/1/source/9", "POST", pin: "123456").0 == 409)
        // Opening an address must never switch anything.
        #expect(try await ask(22101, "/api/bridges/1/source/3", pin: "123456").0 == 405)
        #expect(try await ask(22101, "/api/nonsense", "POST", pin: "123456").0 == 404)
        #expect(heard() == [.show(source: .number(2), bridge: .number(1)), .show(source: .number(9), bridge: .number(1))])
        for _ in 0..<5 { #expect(try await ask(22101, "/api/state", pin: "000000").0 == 401) }
        #expect(try await ask(22101, "/api/state", pin: "123456").0 == 429)
    }

    private func socket(_ port: UInt16, origin: String? = nil) -> URLSessionWebSocketTask {
        var request = URLRequest(url: URL(string: "ws://127.0.0.1:\(port)/socket")!, timeoutInterval: 3)
        if let origin { request.setValue(origin, forHTTPHeaderField: "Origin") }
        let task = URLSession.shared.webSocketTask(with: request)
        task.resume()
        return task
    }

    private func text(_ task: URLSessionWebSocketTask) async throws -> String {
        while true { if case .string(let text) = try await task.receive() { return text } }
    }

    @Test func pageGetsStatePicturesAndSwitches() async throws {
        let (server, heard) = await server(22102)
        defer { server.stop() }
        server.send(picture: Data([1, 2, 3]), for: "source:x")
        let one = socket(22102, origin: "http://127.0.0.1:22102")
        // Before the PIN nothing is obeyed.
        try await one.send(.string(#"{"pin":"999999"}"#))
        #expect(try await text(one).contains("denied"))
        try await one.send(.string(#"{"pin":"123456"}"#))
        let token = try #require(JSONSerialization.jsonObject(with: Data(try await text(one).utf8)) as? [String: String])["token"]!
        _ = try await text(one)
        // Pictures come only when the page asks for them.
        server.send(picture: Data([9]), for: "source:y")
        try await one.send(.string(#"{"show":["source:x"]}"#))
        guard case .data(let picture) = try await one.receive() else { Issue.record("no picture"); return }
        #expect(picture == Data([8]) + Data("source:x".utf8) + Data([1, 2, 3]))
        try await one.send(.string("bridges/all/onair/on"))
        var state = RemoteState()
        state.transition = "mix"
        server.update(state)
        #expect(try await text(one).contains("mix"))
        #expect(heard() == [.onAir(bridge: .all, .on)])

        // The token opens the page again, until there is a new PIN.
        let two = socket(22102)
        try await two.send(.string(#"{"token":"\#(token)"}"#))
        #expect(try await text(two).contains("token"))
        server.start(address: "127.0.0.1", pin: "654321", secret: Data("secret".utf8))
        let three = socket(22102)
        try await three.send(.string(#"{"token":"\#(token)"}"#))
        #expect(try await text(three).contains("denied"))
        await #expect(throws: (any Error).self) { while true { _ = try await self.text(two) } }
        for task in [one, two, three] { task.cancel() }
    }

    @Test func otherPagesAndOldTokensStayOut() async throws {
        let (server, heard) = await server(22103)
        defer { server.stop() }
        let foreign = socket(22103, origin: "http://evil.example")
        await #expect(throws: (any Error).self) { try await foreign.send(.string("x")); _ = try await foreign.receive() }
        let silent = socket(22103)
        try await silent.send(.string("bridges/1/onair/on"))
        await #expect(throws: (any Error).self) { _ = try await silent.receive() }
        #expect(heard().isEmpty)
    }

    @Test func listensOnTheChosenAddressOnly() async throws {
        let own = try #require(NetworkAdapters.shared.list().first?.address)
        let (server, _) = await server(22104, address: own)
        defer { server.stop() }
        #expect(try await ask(22104, "/", host: own).0 == 200)
        await #expect(throws: (any Error).self) { _ = try await self.ask(22104, "/", host: "127.0.0.1") }
    }

    @Test func survivesRubbish() async throws {
        let (server, _) = await server(22105)
        defer { server.stop() }
        for text in ["\u{0}\u{1}\u{2}\r\n\r\n", "GET / HTTP/1.1\r\nContent-Length: -5\r\n\r\n", "GET\r\n\r\n", String(repeating: "A", count: 100_000),
                     "GET /socket HTTP/1.1\r\nHost: a\r\nUpgrade: websocket\r\nSec-WebSocket-Key: x\r\n\r\n\u{81}\u{7f}zzzzzzzzzzzz", "POST /api/x HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n0", String(repeating: "GET /x HTTP/1.1\r\n\r\n", count: 3000)] {
            let stream = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            var place = sockaddr_in()
            place.sin_family = sa_family_t(AF_INET)
            place.sin_port = UInt16(22105).bigEndian
            place.sin_addr.s_addr = inet_addr("127.0.0.1")
            #expect(withUnsafePointer(to: &place) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(stream, $0, 16) } } == 0)
            var no: Int32 = 1
            setsockopt(stream, SOL_SOCKET, SO_NOSIGPIPE, &no, 4)
            _ = text.withCString { Darwin.send(stream, $0, strlen($0) == 0 ? 7 : strlen($0), 0) }
            close(stream)
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await ask(22105, "/").0 == 200)
    }

    @Test func picturesAreSmallJPEGs() async throws {
        let lock = NSLock()
        var got: [String: [Data]] = [:]
        let pictures = RemotePictures { id, data in lock.withLock { got[id, default: []].append(data) } }
        let still = try #require(StillSource.load(.pattern(.grid))), moving = TestPattern()
        pictures.show([.init(id: "still") { still }, .init(id: "moving") { moving.frame(at: HostTime.now) }])
        try await Task.sleep(for: .seconds(3.4))
        pictures.show([])
        lock.withLock {
            #expect(got["still"]?.count == 1 && (got["moving"]?.count ?? 0) >= 3 && got["moving"]!.count <= 5)
            #expect(got["still"]!.allSatisfy { $0.prefix(2) == Data([0xFF, 0xD8]) && $0.count < 15_000 })
        }
    }

    @Test func readsTheSettingsOfABridge() {
        #expect(RemoteCommand(path: "bridges/1/format/1080p59.94") == .format(bridge: .number(1), "1080p59.94"))
        #expect(RemoteCommand(path: "bridges/all/quality/20") == .quality(bridge: .all, 20))
        #expect(RemoteCommand(path: "bridges/1/quality/x") == nil)
        #expect(RemoteCommand(path: "bridges/2/multiview/1") == .multiview(bridge: .number(2), .number(1)))
        #expect(RemoteCommand(path: "bridges/2/multiview/none") == .multiview(bridge: .number(2), nil))
        #expect(RemoteCommand(path: "bridges/1/fallback/none") == .fallback(bridge: .number(1), source: nil))
        #expect(RemoteCommand(path: "bridges/1/fallback/2") == .fallback(bridge: .number(1), source: .number(2)))
        #expect(RemoteCommand(path: "bridges/1/name/Hall%20A%2FB") == .rename(bridge: .number(1), "Hall A/B"))
        #expect(RemoteCommand(path: "bridges/all/name/Hall") == nil && RemoteCommand(path: "bridges/1/name/%20") == nil)
        #expect(RemoteCommand(path: "timers/4/start") == .timer(source: .number(4), starts: true) && RemoteCommand(path: "timers/all/start") == nil)
    }
}
