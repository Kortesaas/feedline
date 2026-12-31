import AVFoundation
import BridgeSimulator
import FeedlineCore
import Foundation
import ScreenCaptureKit

// A command-line tool for testing without the app.
let usage = """
feedline-probe --list                      show the sources on this Mac
feedline-probe --serve-syphon [--seconds n]  publish the test pattern over Syphon
feedline-probe --serve-ndi [--seconds n] [--rate-hz n] [--speed n]  a flash and a beep over NDI
feedline-probe --record <file> --source <n>|--sync|--ndi [--seconds n]  send to a pretend bridge and keep what it gets
feedline-probe --simulate <n> [--seconds n]  run n pretend bridges on 127.0.0.1, ports 21001 and up
feedline-probe <bridge> [options]          send a picture and print what the bridge reports
feedline-probe --dry [options]             the same without sending

  --source <n>       a source from --list, default is the test pattern
  --noise            random pixels, the hardest picture to compress
  --seconds <n>      --rate <60|59.94|50|30|25>   --mbit <n>
  --latency <ms>     SRT buffer to ask for
  --lead <ms>        presentation time ahead of the stream clock
  --label <text>     text in the test pattern
"""

setvbuf(stdout, nil, _IOLBF, 0)
let arguments = Array(CommandLine.arguments.dropFirst())
func has(_ name: String) -> Bool { arguments.contains(name) }
func value(_ name: String) -> String? {
    guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
    return arguments[i + 1]
}
func number(_ name: String) -> Double? { value(name).flatMap(Double.init) }
/// Waits while the main run loop keeps running, which Syphon and the extra display need.
func wait(_ seconds: Double) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

guard let first = arguments.first else { print(usage); exit(2) }

func listSources() -> [(String, SourceKind)] {
    _ = SyphonSource.servers()
    _ = NDIRuntime.shared
    wait(1)
    var list: [(String, SourceKind)] = [("Test pattern", .bars)]
    for screen in NSScreen.screens {
        if let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 { list.append(("Display: \(screen.localizedName)", .display(id: id))) }
    }
    list.append(("Extra display", .extraDisplay))
    list += SyphonSource.servers().map { ("Syphon: \($0.app) – \($0.name)", .syphon(app: $0.app, name: $0.name)) }
    list += CameraSource.devices().map { ("Camera: \($0.localizedName)", .camera(id: $0.uniqueID)) }
    list += (NDIRuntime.shared?.sources() ?? []).map { ("NDI: \($0)", .ndi(name: $0)) }
    return list
}

if first == "--list" {
    print("Screen recording allowed:", CGPreflightScreenCaptureAccess() ? "yes" : "no",
          "  Camera allowed:", AVCaptureDevice.authorizationStatus(for: .video) == .authorized ? "yes" : "no",
          "  NDI runtime:", NDIRuntime.shared == nil ? "not installed" : "found")
    for (index, item) in listSources().enumerated() { print(index, item.0) }
    exit(0)
}

let seconds = number("--seconds") ?? 10

if first == "--simulate" {
    let bridges = (1...max(Int(number("--simulate") ?? 1), 1)).map { SimulatedBridge(name: "Simulated \($0)", controlPort: 21000 + UInt16($0), streamPort: 21000 + UInt16($0)) }
    for bridge in bridges { try bridge.plugIn() }
    print("Add these in Feedline:", bridges.map { "127.0.0.1:\($0.controlPort)" }.joined(separator: "  "))
    let end = Date(timeIntervalSinceNow: seconds)
    var last = bridges.map(\.report)
    while Date() < end {
        wait(5)
        for (index, bridge) in bridges.enumerated() {
            let now = bridge.report
            print(String(format: "%@  %@  %5.1f pictures/s  %5.1f Mb/s  longest gap %4.0f ms  faults %d  stale %d  streams %d", bridge.name, now.isReceiving ? "on " : "off",
                         Double(now.pictures - last[index].pictures) / 5, Double(now.bytes - last[index].bytes) * 8 / 5e6, now.longestGap, now.faults, now.stalePictures, now.connections))
            last[index] = now
            bridge.resetGap()
        }
    }
    bridges.forEach { $0.unplug() }
    exit(0)
}
if first == "--serve-ndi" {
    guard let test = NDITest(rate: number("--rate-hz") ?? 48_000, speed: number("--speed") ?? 1, volume: Float(number("--volume") ?? 0.5)) else { print("no NDI here"); exit(1) }
    wait(seconds)
    test.stop()
    wait(0.2)
    exit(0)
}

if first == "--record", let path = value("--record") {
    FileManager.default.createFile(atPath: path, contents: nil)
    let bridge = SimulatedBridge(name: "Recorder", controlPort: 21091, streamPort: 21091)
    bridge.recording = FileHandle(forWritingAtPath: path)
    try bridge.plugIn()
    let test = has("--ndi") ? NDITest(rate: number("--rate-hz") ?? 48_000, speed: number("--speed") ?? 1) : nil
    if has("--ndi") { wait(2) }
    let kind: SourceKind = has("--ndi") ? (NDIRuntime.shared?.sources() ?? []).first { $0.contains("(\(NDITest.name))") }.map { .ndi(name: $0) } ?? .bars : .sync
    let source = VideoSource.make(kind), output = try BridgeOutput(settings: .init(), port: 21091)
    source.sendsSound = true
    source.refresh()
    output.show(source)
    wait(2)
    print("source:", kind == .bars ? "not found" : "found", " picture:", source.hasPicture, " sound:", source.hasSound, " level:", source.soundLevel.left, source.soundLevel.right)
    output.start(host: "127.0.0.1")
    wait(seconds)
    print("source sound waits \(String(format: "%.0f", source.soundDelay)) ms, faults \(bridge.report.faults)")
    output.stop(); test?.stop(); source.stop()
    wait(0.5)
    bridge.unplug()
    exit(0)
}

let pattern = TestPattern()
pattern.label = value("--label")

if first == "--serve-syphon" {
    let server = SyphonPattern()
    let clock = FrameClock(format: .p60) { time in
        if let frame = pattern.frame(at: time) { server.publish(frame) }
    }
    clock.start()
    wait(seconds)
    clock.stop()
    server.stop()
    exit(0)
}

let formats: [String: VideoFormat] = ["59.94": .p5994, "50": .p50, "30": .p30, "25": .p25]
var settings = BridgeStream.Settings()
settings.encoder = .init(format: formats[value("--rate") ?? ""] ?? .p60, bitrate: Int(number("--mbit") ?? 30) * 1_000_000)
settings.presentationLead = number("--lead") ?? 0
settings.latency = Int32(number("--latency") ?? 0)

var source: VideoSource = has("--noise") ? Noise() : pattern
if let index = value("--source").flatMap(Int.init), index > 0 {
    let list = listSources()
    guard index < list.count else { print("no source \(index)"); exit(2) }
    print("source:", list[index].0)
    source = VideoSource.make(list[index].1)
    source.refresh()
    source.isLive = true
    wait(2.5)
    if !source.hasPicture { print("the source has no picture yet") }
}

let control = first.hasPrefix("--") ? nil : BridgeControl(host: first)
var lastState: [String: String] = [:]
control?.onStatus = { status in
    guard let status else { print("bridge: not reachable"); return }
    guard let state = status.fields["STREAM STATE"], state["Status"] != lastState["Status"] || state["Video Mode"] != lastState["Video Mode"] else { return }
    lastState = state
    print("bridge:", state["Status"] ?? "", state["Status"] == "Streaming" ? state["Video Mode"] ?? "" : "")
}
control?.start()
wait(0.5)

let compositor = try Compositor()
var stream: BridgeStream?
if control != nil {
    do { stream = try BridgeStream(host: first, settings: settings) } catch { print("could not connect:", error.localizedDescription); exit(1) }
}

final class Meter {
    private let lock = NSLock()
    private var ages: [Double] = [], mixing: [Double] = [], last: UInt64 = 0, fresh = 0
    func add(_ frame: SourceFrame, tick: UInt64) {
        let now = HostTime.now
        lock.withLock {
            mixing.append(Double(now - tick) / 1e6)
            guard frame.time > last else { return }
            last = frame.time
            fresh += 1
            ages.append(HostTime.milliseconds(since: frame.time))
        }
    }
    func line() -> String {
        lock.withLock {
            defer { ages = []; mixing = []; fresh = 0 }
            func middle(_ list: [Double]) -> Double { list.isEmpty ? 0 : list.sorted()[list.count / 2] }
            return String(format: "new pictures %3d/s  age when mixed %4.1f ms  mixing %3.1f ms", fresh, middle(ages), middle(mixing))
        }
    }
}
let meter = Meter()
let clock = FrameClock(format: settings.encoder.format) { time in
    guard let frame = source.frame(at: time), let picture = compositor.compose(to: frame) else { return }
    meter.add(frame, tick: time)
    stream?.submit(picture, time: time, sourceTime: frame.time)
}
source.addListener(meter) { clock.sourceFrameArrived(at: $0) }
clock.start()
for _ in 0..<Int(seconds) {
    wait(1)
    var line = meter.line()
    if let stream {
        let s = stream.statistics()
        line += String(format: "  | %.1f fps  %.1f Mb/s  drawn-to-network %.1f ms  rtt %.2f ms  buffer %d ms  lost %d", s.framesPerSecond, s.megabitsPerSecond,
                       s.delay, s.transport.roundTrip, s.transport.receiverBuffer, s.transport.retransmitted + s.transport.dropped)
        if !stream.isConnected { print("disconnected"); break }
    }
    print(line)
}
clock.stop()
source.stop()
wait(0.1)
stream?.close()
wait(control == nil ? 0 : 1.5)
