import CoreImage.CIFilterBuiltins
import FeedlineCore
import SwiftUI

/// The remote control in the browser. Its settings belong to this Mac, not to a show.
@MainActor @Observable
final class RemoteControl {
    private struct Settings: Codable {
        var isOn = false
        var adapter: String?
        var pin = RemoteControl.newPIN()
        var secret = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
    }

    private var settings = Settings()
    private(set) var isRunning = false
    /// The number of open pages.
    private(set) var clients = 0
    @ObservationIgnored var onClients: (() -> Void)?
    @ObservationIgnored let server = RemoteServer()
    @ObservationIgnored private(set) lazy var pictures = RemotePictures { [server] id, data in server.send(picture: data, for: id) }

    init() {
        if let data = UserDefaults.standard.data(forKey: "remote"), let saved = try? JSONDecoder().decode(Settings.self, from: data) { settings = saved }
        server.onClients = { [weak self] number in
            MainActor.assumeIsolated {
                self?.clients = number
                self?.onClients?()
            }
        }
    }

    var isOn: Bool { get { settings.isOn } set { change { $0.isOn = newValue } } }
    /// The network adapter it can be reached on, or nil for all of them.
    var adapter: String? { get { settings.adapter } set { change { $0.adapter = newValue } } }
    var pin: String { settings.pin }

    func renewPIN() { change { $0.pin = Self.newPIN() } }

    private nonisolated static func newPIN() -> String { String(format: "%06d", Int.random(in: 0...999_999)) }

    private func change(_ body: (inout Settings) -> Void) {
        body(&settings)
        if let data = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(data, forKey: "remote") }
        update(NetworkAdapters.shared.list())
    }

    /// Called every second, so it comes back when a cable is plugged in again. It never moves to another network by itself.
    func update(_ adapters: [NetworkAdapter]) {
        let own = adapters.first { $0.id == settings.adapter }
        if settings.isOn, settings.adapter == nil || own != nil {
            server.start(address: own?.address, pin: settings.pin, secret: settings.secret)
        } else {
            server.stop()
        }
        let running = settings.isOn && server.isRunning
        if running != isRunning { isRunning = running }
    }

    func addresses(_ adapters: [NetworkAdapter]) -> [String] {
        adapters.filter { settings.adapter == nil || $0.id == settings.adapter }.map { "http://\($0.address):\(RemoteServer.port)" }
    }
}

struct RemoteSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let remote = model.remote, addresses = remote.addresses(model.adapters)
        VStack(alignment: .leading, spacing: 0) {
            SettingsSection(title: "Browser") {
                SettingsLine("Remote control") { Checkbox(title: "On", isOn: Binding { remote.isOn } set: { remote.isOn = $0 }) }
                SettingsLine("PIN") {
                    Text(remote.pin).font(.system(size: 15).monospacedDigit()).tracking(2).foregroundStyle(Look.orange).textSelection(.enabled)
                        .frame(width: 96, height: 26).background(RoundedRectangle(cornerRadius: 3).fill(.black))
                    Button("New PIN") { remote.renewPIN() }.buttonStyle(TextKeyStyle())
                }
                SettingsLine("Address") {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(addresses, id: \.self) { Text($0).monospacedDigit().textSelection(.enabled) }
                    }
                    .font(Look.body)
                    .foregroundStyle(remote.isRunning ? Look.title : Look.dim)
                }
                SettingsLine("Status") { Text(status).font(Look.body).foregroundStyle(remote.isOn && !remote.isRunning ? Look.red : Look.text) }
            }
            .frame(minHeight: 150, alignment: .top)
            .overlay(alignment: .topTrailing) { QRCode(text: addresses.first ?? "").frame(width: 150, height: 150).opacity(remote.isRunning ? 1 : 0.1) }
            SettingsDivider()
            SettingsSection(title: "Companion and Stream Deck") {
                ForEach(Self.commands, id: \.0) { path, meaning in
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        Text(path).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(Look.title).textSelection(.enabled).frame(width: 250, alignment: .leading)
                        Text(meaning).font(.system(size: 11.5)).foregroundStyle(Look.dim)
                    }
                }
            }
        }
    }

    private static let commands = [
        ("POST /api/bridges/1/source/3", "Source 3 on bridge 1, or bridges/all"),
        ("POST /api/bridges/1/onair/on", "on, off or toggle"),
        ("POST /api/bridges/1/black/toggle", "Fade to black"),
        ("POST /api/bridges/1/multiview/1", "Multiview 1 on bridge 1, or none"),
        ("POST /api/transition/mix", "cut or mix"),
        ("POST /api/timers/4/start", "start or reset the timer on key 4"),
        ("GET /api/state", "Everything as JSON"),
        ("Authorization: Bearer \u{2039}PIN\u{203A}", "Header for every request"),
    ]

    private var status: String {
        let remote = model.remote
        if !remote.isOn { return "Off" }
        if !remote.isRunning { return remote.adapter != nil && !model.adapters.contains { $0.id == remote.adapter } ? "Network not connected" : "Port \(RemoteServer.port) is in use" }
        return remote.clients == 1 ? "1 browser connected" : remote.clients == 0 ? "Ready" : "\(remote.clients) browsers connected"
    }
}

private struct QRCode: View {
    let text: String

    var body: some View {
        if let image { Image(decorative: image, scale: 1).interpolation(.none).resizable().padding(9).background(.white).clipShape(RoundedRectangle(cornerRadius: 4)) } else { Color.clear }
    }

    private var image: CGImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}

extension AppModel {
    func networks(_ chosen: String?, none: String) -> [(String?, String)] {
        var list: [(String?, String)] = [(nil, none)] + adapters.map { ($0.id, "\($0.title)  \($0.address)") }
        if let chosen, !adapters.contains(where: { $0.id == chosen }) { list.append((chosen, "\(NetworkAdapters.title(chosen)) – not connected")) }
        return list
    }

    func startRemote() {
        remote.server.onCommand = { [weak self] command in MainActor.assumeIsolated { self?.perform(command) ?? false } }
        remote.onClients = { [weak self] in self?.updateActivity() }
        remote.update(adapters)
        mirror()
    }

    /// Sends the state each time something in it changes.
    private func mirror() {
        let state = withObservationTracking { remoteState } onChange: { [weak self] in
            Task { @MainActor in self?.mirror() }
        }
        remote.server.update(state)
    }

    private var remoteState: RemoteState {
        var state = RemoteState()
        state.sources = sources.map { item in
            .init(number: item.key + 1, id: item.id.uuidString, name: item.name, hasPicture: item.hasPicture, isOnAir: bridges.contains { $0.isOnAir && $0.switchedID == item.id },
                  timer: text(of: item.kind).flatMap { $0.style == .timer ? $0.started == nil ? "ready" : "running" : nil })
        }
        state.bridges = bridges.enumerated().map { index, bridge in
            var next = RemoteState.Bridge(number: index + 1, id: bridge.id, name: bridge.name, source: bridge.switchedID?.uuidString, stream: bridge.isOnAir ? "onair" : bridge.isOn ? "connecting" : "off",
                  isBlack: bridge.isBlack, isReachable: bridge.status != nil, megabits: ((bridge.statistics?.megabitsPerSecond ?? 0) * 10).rounded() / 10, delay: (bridge.statistics?.delay ?? 0).rounded())
            if case .onAir(let since) = bridge.state { next.seconds = max(Int(Date().timeIntervalSince(since)), 0) }
            next.lost = bridge.statistics.map { $0.transport.retransmitted + $0.transport.dropped } ?? 0
            next.history = bridge.history.map { ($0 * 10).rounded() / 10 }
            next.format = bridge.settings.format.name
            next.quality = bridge.settings.megabits
            next.multiview = bridge.multiviewID?.uuidString
            next.fallback = bridge.fallbackID?.uuidString
            next.address = bridge.status?.address ?? ""
            next.software = bridge.status?.software ?? ""
            next.input = bridge.input ?? ""
            return next
        }
        state.multiviews = layouts.enumerated().map { .init(number: $0 + 1, id: $1.id.uuidString, name: $1.name) }
        state.transition = transition == .mix ? "mix" : "cut"
        state.rate = duration
        return state
    }

    func updateRemotePictures() {
        guard remote.clients > 0 else { remote.pictures.show([]); return }
        remote.pictures.show(bridges.map { bridge in
            .init(id: "bridge:\(bridge.id)", width: 480) { [weak output = bridge.output] in output?.program }
        } + sources.map { item in
            .init(id: "source:\(item.id.uuidString)") { [weak source = item.source] in source?.frame(at: HostTime.now) }
        })
    }

    private func change(_ bridges: [BridgeItem], _ body: (inout BridgeOutput.Settings) -> Void) -> Bool {
        for bridge in bridges {
            var next = bridge.settings
            body(&next)
            if next != bridge.settings { apply(next, to: bridge) }
        }
        return !bridges.isEmpty
    }

    func perform(_ command: RemoteCommand) -> Bool {
        isRemote = true
        defer { isRemote = false }
        func targets(_ item: RemoteCommand.Item) -> [BridgeItem] {
            switch item {
            case .all: bridges
            case .number(let number): bridges.indices.contains(number - 1) ? [bridges[number - 1]] : []
            case .id(let id): bridges.filter { $0.id == id }
            }
        }
        func source(_ item: RemoteCommand.Item) -> SourceItem? {
            switch item {
            case .number(let number): self.source(at: number - 1)
            case .id(let id): sources.first { $0.id.uuidString == id }
            case .all: nil
            }
        }
        switch command {
        case .timer(let wanted, let starts):
            guard let source = source(wanted), text(of: source.kind)?.style == .timer else { return false }
            runTimer(source, starts)
        case .format(let bridge, let name):
            guard let format = VideoFormat.all.first(where: { $0.name == name }) else { return false }
            return change(targets(bridge)) { $0.format = format }
        case .quality(let bridge, let rate):
            guard BridgeOutput.Settings.rates.contains(rate) else { return false }
            return change(targets(bridge)) { $0.megabits = rate }
        case .rename(let bridge, let name):
            guard let bridge = targets(bridge).first, bridge.status != nil else { return false }
            bridge.control.rename(name)
        case .fallback(let bridge, let wanted):
            let spare = wanted.flatMap(source)
            guard !targets(bridge).isEmpty, wanted == nil || spare != nil else { return false }
            for bridge in targets(bridge) { setFallback(spare, for: bridge) }
        case .multiview(let bridge, let wanted):
            let layout: MultiviewLayout? = switch wanted {
            case .number(let number)?: layouts.indices.contains(number - 1) ? layouts[number - 1] : nil
            case .id(let id)?: layouts.first { $0.id.uuidString == id }
            default: nil
            }
            guard !targets(bridge).isEmpty, wanted == nil || layout != nil else { return false }
            setMultiview(layout, on: targets(bridge))
        case .show(let wanted, let bridge):
            guard let source = source(wanted), targets(bridge).contains(where: { $0.multiviewID == nil }) else { return false }
            show(source, on: targets(bridge))
        case .onAir(let bridge, let change):
            let all = targets(bridge)
            guard !all.isEmpty else { return false }
            setOnAir(all, change.applied(to: all.allSatisfy(\.isOn)))
            return !(change == .on && all.contains { !$0.isOn })
        case .black(let bridge, let change):
            let all = targets(bridge)
            guard !all.isEmpty else { return false }
            setBlack(all, change.applied(to: all.allSatisfy(\.isBlack)))
        case .transition(let mixes): transition = mixes ? .mix : .cut
        case .rate(let seconds): duration = (seconds * 10).rounded() / 10
        }
        return true
    }
}
