import BridgeSimulator
import Foundation
import Testing
@testable import FeedlineCore

/// Whole streams to simulated bridges on this Mac.
@Suite(.serialized) struct ConnectionTests {
    private func until(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private func bridge(_ port: UInt16) throws -> SimulatedBridge {
        let bridge = SimulatedBridge(name: "Test", controlPort: port, streamPort: port)
        try bridge.plugIn()
        return bridge
    }

    private func output(_ port: UInt16) throws -> BridgeOutput {
        var settings = BridgeOutput.Settings()
        settings.megabits = 12
        let output = try BridgeOutput(settings: settings, port: port)
        output.show(TestPattern())
        return output
    }

    @Test func streamArrivesWhole() async throws {
        let bridge = try bridge(22001), output = try output(22001)
        output.start(host: "127.0.0.1")
        #expect(await until(8) { bridge.report.pictures > 60 })
        output.stop()
        #expect(bridge.report.faults == 0)
        #expect(bridge.report.stalePictures == 0)
        #expect(await until(6) { !bridge.report.isReceiving })
        bridge.unplug()
    }

    @Test func comesBackAfterTheStreamIsDropped() async throws {
        let bridge = try bridge(22002), output = try output(22002)
        output.start(host: "127.0.0.1")
        #expect(await until(8) { bridge.report.pictures > 30 })
        bridge.dropStream()
        #expect(await until(8) { bridge.report.connections == 2 && bridge.report.pictures > 60 })
        output.reconnect()
        #expect(await until(8) { bridge.report.connections == 3 })
        // The same bridge under another address.
        output.start(host: "localhost")
        #expect(await until(8) { bridge.report.connections == 4 && bridge.report.isReceiving })
        output.stop()
        bridge.unplug()
    }

    @Test func comesBackAfterAPowerCut() async throws {
        let first = try bridge(22003), output = try output(22003)
        output.start(host: "127.0.0.1")
        #expect(await until(8) { first.report.pictures > 30 })
        first.unplug()
        try await Task.sleep(for: .seconds(2))
        let second = try bridge(22003)
        #expect(await until(12) { second.report.pictures > 30 })
        output.stop()
        second.unplug()
    }

    @Test func bridgesDontDisturbEachOther() async throws {
        let left = try bridge(22004), right = try bridge(22005)
        let one = try output(22004), two = try output(22005)
        one.start(host: "127.0.0.1")
        two.start(host: "127.0.0.1")
        #expect(await until(8) { left.report.pictures > 30 && right.report.pictures > 30 })
        left.unplug()
        right.resetGap()
        two.show(TestPattern(), duration: 0.5)
        try await Task.sleep(for: .seconds(4))
        #expect(right.report.connections == 1)
        #expect(right.report.faults == 0)
        #expect(right.report.longestGap < 150)
        one.stop()
        two.stop()
        right.unplug()
    }

    /// Set FEEDLINE_RECORD to a path to keep the stream and look at it with another program.
    @Test func soundStartsWhileOnAir() async throws {
        let bridge = try bridge(22009), output = try output(22009)
        if let path = ProcessInfo.processInfo.environment["FEEDLINE_RECORD"] {
            FileManager.default.createFile(atPath: path, contents: nil)
            bridge.recording = FileHandle(forWritingAtPath: path)
        }
        output.start(host: "127.0.0.1")
        #expect(await until(8) { bridge.report.pictures > 60 })
        output.show(SyncPattern())
        let before = bridge.report.pictures
        #expect(await until(12) { bridge.report.pictures > before + 400 })
        output.stop()
        #expect(bridge.report.faults == 0 && bridge.report.stalePictures == 0 && bridge.report.connections == 1)
        #expect(await until(6) { !bridge.report.isReceiving })
        bridge.unplug()
    }

    @Test func staysOnTheChosenAdapter() async throws {
        let bridge = try bridge(22007), output = try output(22007)
        try await Task.sleep(for: .milliseconds(300))
        output.use(adapter: "lo0")
        output.start(host: "127.0.0.1")
        #expect(await until(8) { bridge.report.pictures > 30 })
        // An adapter that isn't there must not fall back to another one.
        let before = bridge.report.connections
        output.use(adapter: "en99")
        try await Task.sleep(for: .seconds(2.5))
        #expect(bridge.report.connections == before && !bridge.report.isReceiving)
        output.use(adapter: "lo0")
        #expect(await until(8) { bridge.report.connections == before + 1 && bridge.report.isReceiving })
        output.stop()

        let control = BridgeControl(host: "127.0.0.1", port: 22007)
        let lock = NSLock()
        var isThere = false
        control.onStatus = { status in lock.withLock { isThere = status != nil } }
        control.use(adapter: "lo0")
        control.start()
        #expect(await until(5) { lock.withLock { isThere } })
        control.use(adapter: "en99")
        #expect(await until(5) { !lock.withLock { isThere } })
        control.use(adapter: nil)
        #expect(await until(6) { lock.withLock { isThere } })
        control.stop()
        bridge.unplug()
    }

    /// Asks a real bridge for its status through one adapter and through a wrong one. Nothing is sent to it.
    /// FEEDLINE_BRIDGE="address adapter wrong-adapter"
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FEEDLINE_BRIDGE"] != nil))
    func realBridgeAnswersOnItsAdapter() async throws {
        let parts = ProcessInfo.processInfo.environment["FEEDLINE_BRIDGE"]!.split(separator: " ").map(String.init)
        try #require(parts.count == 3)
        for (adapter, answers) in [(parts[1], true), (parts[2], false)] {
            _ = NetworkAdapters.shared
            try await Task.sleep(for: .milliseconds(300))
            let control = BridgeControl(host: parts[0]), lock = NSLock()
            var isThere = false
            control.onStatus = { status in if status != nil { lock.withLock { isThere = true } } }
            control.use(adapter: adapter)
            control.start()
            #expect(await until(5) { lock.withLock { isThere } } == answers, "\(adapter)")
            control.stop()
        }
    }

    @Test func openingStreamsLeavesNoSocketsBehind() throws {
        let bridge = try bridge(22008)
        func open() -> Int { (0..<1024).filter { fcntl($0, F_GETFD) != -1 }.count }
        func cycle(_ adapter: String?) throws { try SRTSender(host: "127.0.0.1", port: 22008, latency: 0, adapter: adapter).close() }
        for _ in 0..<3 { try cycle("lo0") }
        Thread.sleep(forTimeInterval: 4)
        let before = open()
        for _ in 0..<20 { try cycle("lo0") }
        for _ in 0..<20 { #expect(throws: SRTSender.Failure.self) { try cycle("en99") } }
        Thread.sleep(forTimeInterval: 5)
        #expect(open() <= before + 4)
        bridge.unplug()
    }

    @Test func controlReadsAndRenames() async throws {
        let bridge = try bridge(22006)
        let control = BridgeControl(host: "127.0.0.1", port: 22006)
        let lock = NSLock()
        var name = ""
        control.onStatus = { status in lock.withLock { name = status?.name ?? "" } }
        control.start()
        #expect(await until(5) { lock.withLock { name } == "Test" })
        control.rename("Stage")
        #expect(await until(5) { lock.withLock { name } == "Stage" })
        control.stop()
        bridge.unplug()
    }
}
