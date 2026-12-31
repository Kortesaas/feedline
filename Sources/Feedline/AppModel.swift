import AVFoundation
import FeedlineCore
import Network
import Observation
import ScreenCaptureKit
import SwiftUI

@MainActor @Observable
final class SourceItem: Identifiable {
    let id: UUID
    var name: String
    let kind: SourceKind
    var hasPicture = false
    @ObservationIgnored let source: VideoSource

    init(id: UUID = UUID(), name: String, kind: SourceKind) {
        self.id = id
        self.name = name
        self.kind = kind
        source = VideoSource.make(kind)
    }
}

@MainActor @Observable
final class BridgeItem: Identifiable {
    let id: String
    var status: BridgeStatus?
    var state = BridgeOutput.State.off
    var settings: BridgeOutput.Settings
    var sourceID: UUID?
    var isBlack = false
    /// Seen on the network, but not answering this app.
    var isUnanswered = false
    var statistics: StreamStatistics?
    var history: [Double] = []
    var lastName: String
    let manualHost: String?
    @ObservationIgnored let output: BridgeOutput
    @ObservationIgnored let control: BridgeControl

    init(id: String, name: String, manualHost: String?, settings: BridgeOutput.Settings, output: BridgeOutput, control: BridgeControl) {
        self.id = id
        lastName = name
        self.manualHost = manualHost
        self.settings = settings
        self.output = output
        self.control = control
    }

    var name: String { status?.name ?? lastName }
    var isOn: Bool { state != .off }
    var isOnAir: Bool { if case .onAir = state { true } else { false } }
}

@MainActor @Observable
final class AppModel {
    static let slots = 16
    enum Transition: String, Codable { case cut, mix }

    private(set) var sources: [SourceItem] = []
    private(set) var bridges: [BridgeItem] = []
    var selectedID: String? { didSet { updateActivity(); save() } }
    var transition = Transition.cut { didSet { save() } }
    var duration = 1.0 { didSet { save() } }

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var seconds = 0
    @ObservationIgnored private var saved = Saved()
    @ObservationIgnored private var isLoaded = false

    var selected: BridgeItem? { bridges.first { $0.id == selectedID } }

    // MARK: Start

    func start() {
        guard !isLoaded else { return }
        load()
        isLoaded = true
        for host in saved.hosts { addBridge(host: host) }
        let browser = NWBrowser(for: .bonjour(type: "_bmd_streaming._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.found(results) }
        }
        browser.start(queue: .main)
        self.browser = browser
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.everySecond() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        for item in sources { item.source.refresh() }
    }

    func shutDown() {
        for bridge in bridges { bridge.output.stop() }
        for item in sources { item.source.stop() }
        Thread.sleep(forTimeInterval: 0.2)
    }

    private func everySecond() {
        seconds += 1
        for item in sources {
            if seconds % 2 == 0 { item.source.refresh() }
            if item.hasPicture != item.source.hasPicture { item.hasPicture = item.source.hasPicture }
        }
        for bridge in bridges {
            let statistics = bridge.output.statistics()
            bridge.statistics = statistics
            if let statistics { bridge.history = (bridge.history + [statistics.megabitsPerSecond]).suffix(60) } else if !bridge.history.isEmpty { bridge.history = [] }
        }
    }

    // MARK: Bridges

    private func found(_ results: Set<NWBrowser.Result>) {
        for result in results {
            guard case .service(let name, _, let domain, _) = result.endpoint else { continue }
            let control = NWEndpoint.service(name: name, type: "_bmd_blockcfg._tcp", domain: domain, interface: nil)
            addBridge(id: "bonjour:\(name)", name: name, manualHost: nil, control: BridgeControl(endpoint: control))
        }
    }

    func addBridge(host: String) {
        let host = host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return }
        addBridge(id: "host:\(host)", name: host, manualHost: host, control: BridgeControl(host: host))
        if !saved.hosts.contains(host) { saved.hosts.append(host); save() }
    }

    private func addBridge(id: String, name: String, manualHost: String?, control: BridgeControl) {
        guard !bridges.contains(where: { $0.id == id }) else { return }
        let memory = saved.bridges[id]
        let settings = memory?.settings ?? .init()
        guard let output = try? BridgeOutput(settings: settings) else { return }
        let bridge = BridgeItem(id: id, name: name, manualHost: manualHost, settings: settings, output: output, control: control)
        control.onStatus = { [weak bridge] status in
            Task { @MainActor in
                bridge?.status = status
                bridge?.isUnanswered = status == nil && bridge?.manualHost == nil
            }
        }
        output.onState = { [weak bridge] state in
            Task { @MainActor in bridge?.state = state }
        }
        control.start()
        bridges.append(bridge)
        if let source = sources.first(where: { $0.id == memory?.source }) ?? sources.first {
            bridge.sourceID = source.id
            output.show(source.source)
        }
        if selectedID == nil { selectedID = id } else { updateActivity() }
    }

    func remove(_ bridge: BridgeItem) {
        bridge.output.stop()
        bridge.output.show(nil)
        bridge.output.pause()
        bridge.control.stop()
        bridges.removeAll { $0.id == bridge.id }
        saved.bridges[bridge.id] = nil
        saved.hosts.removeAll { $0 == bridge.manualHost }
        if selectedID == bridge.id { selectedID = bridges.first?.id }
        updateActivity()
        save()
    }

    func toggleOnAir() {
        guard let bridge = selected else { return }
        if bridge.isOn {
            bridge.output.stop()
        } else if let host = bridge.status?.address, !host.isEmpty {
            bridge.output.start(host: host)
        }
        // The state callback arrives a moment later; show the change at once.
        bridge.state = bridge.isOn ? .off : .connecting
        updateActivity()
    }

    func apply(_ settings: BridgeOutput.Settings, to bridge: BridgeItem) {
        bridge.settings = settings
        bridge.output.apply(settings)
        updateActivity()
        save()
    }

    // MARK: Switching

    func show(_ item: SourceItem) {
        guard let bridge = selected, bridge.sourceID != item.id else { return }
        bridge.sourceID = item.id
        bridge.output.show(item.source, duration: transition == .mix ? duration : 0)
        updateActivity()
        save()
    }

    func toggleBlack() {
        guard let bridge = selected else { return }
        bridge.isBlack.toggle()
        bridge.output.setBlack(bridge.isBlack, duration: duration)
    }

    /// Runs only what is needed: the selected bridge and every bridge on air.
    private func updateActivity() {
        var live = Set<UUID>()
        for bridge in bridges {
            if bridge.isOn || bridge.id == selectedID {
                bridge.output.run()
                if let id = bridge.sourceID { live.insert(id) }
            } else {
                bridge.output.pause()
            }
        }
        for item in sources { item.source.isLive = live.contains(item.id) }
    }

    // MARK: Sources

    func add(name: String, kind: SourceKind) {
        guard sources.count < Self.slots, !sources.contains(where: { $0.kind == kind }) else { return }
        let item = SourceItem(name: name, kind: kind)
        sources.append(item)
        item.source.refresh()
        save()
    }

    func remove(_ item: SourceItem) {
        for bridge in bridges where bridge.sourceID == item.id {
            bridge.sourceID = nil
            bridge.output.show(nil)
        }
        item.source.stop()
        sources.removeAll { $0.id == item.id }
        save()
    }

    func rename(_ item: SourceItem, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        item.name = name
        save()
    }

    func move(_ id: UUID, before target: SourceItem) {
        guard let from = sources.firstIndex(where: { $0.id == id }), let to = sources.firstIndex(where: { $0.id == target.id }), from != to else { return }
        sources.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        save()
    }

    // MARK: Saving

    private struct Saved: Codable {
        struct Source: Codable { var id: UUID, name: String, kind: SourceKind }
        struct Bridge: Codable { var settings: BridgeOutput.Settings, source: UUID? }
        var sources: [Source] = []
        var bridges: [String: Bridge] = [:]
        var hosts: [String] = []
        var selected: String?
        var transition = Transition.cut
        var duration = 1.0
    }

    private func load() {
        if let data = UserDefaults.standard.data(forKey: "state"), let state = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = state
            sources = state.sources.map { SourceItem(id: $0.id, name: $0.name, kind: $0.kind) }
            transition = state.transition
            duration = state.duration
        } else {
            sources = [SourceItem(name: "Bars", kind: .bars)]
        }
    }

    private func save() {
        guard isLoaded else { return }
        saved.sources = sources.map { .init(id: $0.id, name: $0.name, kind: $0.kind) }
        for bridge in bridges { saved.bridges[bridge.id] = .init(settings: bridge.settings, source: bridge.sourceID) }
        saved.selected = selectedID
        saved.transition = transition
        saved.duration = duration
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "state") }
    }
}
