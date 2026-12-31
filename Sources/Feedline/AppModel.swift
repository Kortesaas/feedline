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
    /// The place on the panel, counted from 0.
    var key: Int
    var hasPicture = false
    /// Whether the source's own sound is sent along.
    var hasSoundOn: Bool { didSet { source.sendsSound = hasSoundOn } }
    /// The volume of that sound in dB. The lowest one is silence.
    var volume: Double { didSet { source.soundVolume = Self.factor(volume) } }
    static let volumes = -60.0...12.0
    static func factor(_ decibels: Double) -> Float { decibels <= volumes.lowerBound ? 0 : Float(pow(10, min(decibels, volumes.upperBound) / 20)) }
    @ObservationIgnored let source: VideoSource

    init(id: UUID = UUID(), name: String, kind: SourceKind, key: Int = 0, sound: Bool = false, volume: Double = 0, source shared: VideoSource? = nil) {
        self.key = key
        self.id = id
        self.name = name
        self.kind = kind
        source = shared ?? VideoSource.make(kind)
        hasSoundOn = sound
        source.sendsSound = sound
        self.volume = volume
        source.soundVolume = Self.factor(volume)
        hasPicture = shared?.hasPicture ?? false
    }
}

@MainActor @Observable
final class BridgeItem: Identifiable {
    let id: String
    var status: BridgeStatus?
    var state = BridgeOutput.State.off
    var settings: BridgeOutput.Settings
    var sourceID: UUID?
    /// The multiview this bridge always shows. The source keys leave it alone until this is nil again.
    var multiviewID: UUID?
    /// The source on this bridge, unless it shows a multiview instead.
    var switchedID: UUID? { multiviewID == nil ? sourceID : nil }
    /// What is shown while the source has no picture.
    var fallbackID: UUID?
    var isBlack = false
    /// Seen on the network, but not answering this app.
    var isUnanswered = false
    /// How long the bridge has said it gets nothing although a stream is running.
    @ObservationIgnored var deafSeconds = 0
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

    var name: String { status.map(\.name).flatMap { $0.isEmpty ? nil : $0 } ?? lastName }
    var isOn: Bool { state != .off }
    var isOnAir: Bool { if case .onAir = state { true } else { false } }
}

@MainActor @Observable
final class AppModel {
    static let slots = 16
    enum Transition { case cut, mix }
    enum Page: CaseIterable { case switcher, bridges, multiview, sources }

    var page = Page.switcher { didSet { updateActivity() } }
    /// The number keys and B work only where their effect can be seen.
    var keysSwitch: Bool { page == .switcher || page == .bridges }
    let editor = MultiviewEditor()
    let remote = RemoteControl()
    /// Normally a source has only one key. This belongs to the Mac, not to a show.
    var allowsDuplicates = UserDefaults.standard.bool(forKey: "allowsDuplicates") {
        didSet { UserDefaults.standard.set(allowsDuplicates, forKey: "allowsDuplicates") }
    }

    // MARK: Listening

    @ObservationIgnored let monitor = SoundMonitor()
    /// The device to listen on, or nil for none. Like its volume it belongs to this Mac, not to a show.
    var monitorDevice = UserDefaults.standard.string(forKey: "monitorDevice") {
        didSet {
            UserDefaults.standard.set(monitorDevice, forKey: "monitorDevice")
            if monitorDevice == nil { listening = nil }
            monitor.use(monitorDevice)
        }
    }
    /// The name of that device, for when it isn't connected.
    private var monitorName = UserDefaults.standard.string(forKey: "monitorName") {
        didSet { UserDefaults.standard.set(monitorName, forKey: "monitorName") }
    }
    /// In dB, like the volume of a source.
    var monitorVolume = min(max(UserDefaults.standard.object(forKey: "monitorVolume") as? Double ?? 0, SourceItem.volumes.lowerBound), SourceItem.volumes.upperBound) {
        didSet {
            UserDefaults.standard.set(monitorVolume, forKey: "monitorVolume")
            monitor.volume = SourceItem.factor(monitorVolume)
        }
    }
    private(set) var soundDevices: [SoundDevice] = []
    private(set) var isMonitorRunning = false
    /// The source that is listened to, or nil for what the selected bridge sends.
    var listening: UUID? { didSet { updateMonitor() } }
    @ObservationIgnored private var heard: AnyObject?

    /// The devices to choose from. One that isn't connected stays in the list.
    var monitorDevices: [(String?, String)] {
        var list: [(String?, String)] = [(nil, "Off"), (SoundDevice.system, "System Output")] + soundDevices.map { ($0.id, $0.name) }
        if let monitorDevice, !list.contains(where: { $0.0 == monitorDevice }) { list.append((monitorDevice, "\(monitorName ?? "Device") (not connected)")) }
        return list
    }

    /// Listens to one source, or to the selected bridge again.
    func toggleListening(to item: SourceItem) { listening = listening == item.id ? nil : item.id }

    /// Only a change starts something new, because that is faded.
    private func updateMonitor() {
        if let id = listening {
            guard let item = sources.first(where: { $0.id == id && $0.kind.isAudible }) else { listening = nil; return }
            let source = item.source
            guard heard !== source else { return }
            heard = source
            monitor.listen { [weak source] in source?.listen(at: $0, count: $1) }
        } else {
            let output = selected?.output
            guard heard !== output else { return }
            heard = output
            monitor.listen(to: output?.listener())
        }
    }

    private func checkMonitor() {
        monitor.check()
        let devices = monitor.devices, isRunning = monitor.isRunning
        if devices != soundDevices { soundDevices = devices }
        if isRunning != isMonitorRunning { isMonitorRunning = isRunning }
        if let name = devices.first(where: { $0.id == monitorDevice })?.name, name != monitorName { monitorName = name }
    }

    /// In use already, so it can't be added again.
    func isTaken(_ kind: SourceKind) -> Bool { !allowsDuplicates && sources.contains { $0.kind == kind } }

    /// The source whose name is being changed.
    var renaming: SourceItem?
    private(set) var layouts: [MultiviewLayout] = []
    private(set) var texts: [TextCard] = []
    /// True while a request of the remote control is carried out.
    @ObservationIgnored var isRemote = false
    /// The text that is open for changes.
    var editingText: TextCard?

    private(set) var sources: [SourceItem] = []
    /// Every saved layout, ready for a bridge without having a key. The ids are those of the layouts.
    private(set) var multiviews: [SourceItem] = []
    private var everything: [SourceItem] { sources + multiviews }
    private(set) var bridges: [BridgeItem] = []
    var selectedID: String? { didSet { updateActivity(); save() } }
    var transition = Transition.cut { didSet { save() } }
    var duration = 1.0 { didSet { save() } }

    /// The network adapter to use, or nil to leave it to the system.
    var adapter: String? {
        didSet {
            guard adapter != oldValue else { return }
            for bridge in bridges { use(adapter, for: bridge) }
            sortOut()
            save()
        }
    }
    private(set) var adapters: [NetworkAdapter] = []

    @ObservationIgnored private var results: Set<NWBrowser.Result> = []
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var seconds = 0
    @ObservationIgnored private var saved = SavedState()
    /// The bridge that was selected last time, until it turns up.
    @ObservationIgnored private var preferred: String?
    @ObservationIgnored private var activity: NSObjectProtocol?
    /// Bridges that were on air when Feedline was cut off.
    @ObservationIgnored private var resume: Set<String> = []
    @ObservationIgnored private var isLoaded = false

    func select(_ bridge: BridgeItem) {
        preferred = nil
        selectedID = bridge.id
    }

    var selected: BridgeItem? { bridges.first { $0.id == selectedID } }

    // MARK: Start

    func start(discovers: Bool = !CommandLine.arguments.contains("--no-discovery")) {
        guard !isLoaded else { return }
        load()
        isLoaded = true
        for host in saved.hosts { addBridge(host: host) }
        if discovers { browse() }
        startTimer()
        startRemote()
    }

    private func browse() {
        let browser = NWBrowser(for: .bonjour(type: "_bmd_streaming._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.found(results) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.everySecond() }
        }
        RunLoop.main.add(timer!, forMode: .common)
        for item in everything { item.source.refresh() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.wokeUp() }
        }
        syncMultiviews()
        monitor.volume = SourceItem.factor(monitorVolume)
        monitor.use(monitorDevice)
        monitor.check()
        updateMonitor()
    }

    private func wokeUp() {
        for item in everything { item.source.reconnect() }
        for bridge in bridges where bridge.isOn { bridge.output.reconnect() }
    }

    func shutDown() {
        saved.onAir = []
        write()
        isLoaded = false
        remote.server.stop()
        monitor.use(nil)
        for bridge in bridges { bridge.output.stop() }
        for item in everything { item.source.stop() }
        Thread.sleep(forTimeInterval: 0.2)
    }

    private func everySecond() {
        seconds += 1
        let adapters = NetworkAdapters.shared.list()
        if adapters != self.adapters { self.adapters = adapters }
        remote.update(adapters)
        if seconds % 2 == 0 { checkMonitor() }
        sortOut()
        for item in everything {
            if seconds % 2 == 0 { item.source.refresh() }
            if item.hasPicture != item.source.hasPicture { item.hasPicture = item.source.hasPicture }
        }
        for bridge in bridges {
            let statistics = bridge.output.statistics()
            bridge.statistics = statistics
            watch(bridge)
            if let statistics { bridge.history = (bridge.history + [statistics.megabitsPerSecond]).suffix(60) } else if !bridge.history.isEmpty { bridge.history = [] }
        }
    }

    /// A bridge can take a stream and still show nothing. Starting over helps.
    private func watch(_ bridge: BridgeItem) {
        guard bridge.isOnAir, let status = bridge.status, !status.isReceiving else { bridge.deafSeconds = 0; return }
        bridge.deafSeconds += 1
        guard bridge.deafSeconds >= 8 else { return }
        bridge.deafSeconds = 0
        bridge.output.reconnect()
    }

    // MARK: Bridges

    /// Addresses on this Mac itself don't depend on an adapter.
    private func use(_ adapter: String?, for bridge: BridgeItem) {
        let adapter = bridge.manualHost?.hasPrefix("127.") == true ? nil : adapter
        bridge.control.use(adapter: adapter)
        bridge.output.use(adapter: adapter)
    }

    private func isInReach(_ result: NWBrowser.Result) -> Bool { adapter == nil || result.interfaces.contains { $0.name == adapter } }

    private func found(_ results: Set<NWBrowser.Result>) {
        self.results = results
        sortOut()
    }

    /// Adds what was found on the chosen network and takes away what has gone. Settings are kept.
    private func sortOut() {
        guard isLoaded else { return }
        let names = results.filter(isInReach).compactMap { if case .service(let name, _, _, _) = $0.endpoint { "bonjour:\(name)" } else { nil } }
        for bridge in bridges where bridge.manualHost == nil && !names.contains(bridge.id) && !bridge.isOn && bridge.status == nil {
            bridge.output.show(nil)
            bridge.output.pause()
            bridge.control.stop()
            bridges.removeAll { $0 === bridge }
            if selectedID == bridge.id { preferred = bridge.id; selectedID = bridges.first?.id }
        }
        for result in results where isInReach(result) {
            guard case .service(let name, _, let domain, _) = result.endpoint else { continue }
            let control = NWEndpoint.service(name: name, type: "_bmd_blockcfg._tcp", domain: domain, interface: nil)
            addBridge(id: "bonjour:\(name)", name: name, manualHost: nil, control: BridgeControl(endpoint: control))
        }
    }

    func addBridge(host: String) {
        let host = host.trimmingCharacters(in: .whitespaces)
        guard !host.isEmpty else { return }
        // A port is only for simulated bridges, which use the same one for control and stream.
        let parts = host.split(separator: ":")
        if parts.count == 2, let port = UInt16(parts[1]), port > 0 {
            addBridge(id: "host:\(host)", name: host, manualHost: host, control: BridgeControl(host: String(parts[0]), port: port), port: port)
        } else {
            addBridge(id: "host:\(host)", name: host, manualHost: host, control: BridgeControl(host: host))
        }
        if !saved.hosts.contains(host) { saved.hosts.append(host); save() }
    }

    private func addBridge(id: String, name: String, manualHost: String?, control: BridgeControl, port: UInt16 = 1935) {
        guard !bridges.contains(where: { $0.id == id }) else { return }
        let memory = saved.bridges[id]
        let settings = memory?.settings ?? .init()
        guard let output = try? BridgeOutput(settings: settings, port: port) else { return }
        let bridge = BridgeItem(id: id, name: name, manualHost: manualHost, settings: settings, output: output, control: control)
        control.onStatus = { [weak bridge] status in
            Task { @MainActor [weak self] in
                guard let bridge else { return }
                self?.heard(from: bridge, status, isNew: memory == nil)
            }
        }
        output.onState = { [weak self, weak bridge] state in
            Task { @MainActor [weak self] in
                bridge?.state = state
                self?.updateActivity()
            }
        }
        use(adapter, for: bridge)
        control.start()
        bridges.append(bridge)
        bridge.sourceID = (sources.first { $0.id == memory?.source } ?? sources.first)?.id
        bridge.multiviewID = multiviews.first { $0.id == memory?.multiview }?.id
        output.show(shown(on: bridge)?.source)
        fallBack(bridge, to: sources.first { $0.id == memory?.fallback })
        if selected == nil || id == preferred { selectedID = id } else { updateActivity() }
    }

    private func heard(from bridge: BridgeItem, _ status: BridgeStatus?, isNew: Bool) {
        let isFirst = bridge.status == nil
        guard bridges.contains(where: { $0 === bridge }) else { return }
        bridge.isUnanswered = status == nil && bridge.manualHost == nil
        guard bridge.status != status else { return }
        let oldName = bridge.name
        bridge.status = status
        guard let status else { return }
        if isFirst {
            // One bridge can turn up twice: found and typed in, or under its old and new name.
            if bridges.contains(where: { $0 !== bridge && $0.status?.uniqueID == status.uniqueID }) {
                if !bridge.isOn { remove(bridge) }
                return
            }
            if isNew, let memory = saved.bridges["unit:\(status.uniqueID)"] {
                if memory.settings != bridge.settings { apply(memory.settings, to: bridge) }
                if let item = sources.first(where: { $0.id == memory.source }) { show(item, on: [bridge], cut: true) }
                fallBack(bridge, to: sources.first { $0.id == memory.fallback })
                if let layout = layouts.first(where: { $0.id == memory.multiview }) { setMultiview(layout, on: [bridge]) }
            }
        }
        if !status.address.isEmpty {
            if bridge.isOn || resume.contains(bridge.id) { goOnAir(bridge, status.address) }
            resume.remove(bridge.id)
        }
        if bridge.name != oldName { syncMultiviews() }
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

    /// Puts every one of these bridges on air, or takes them off if they all are.
    func toggleOnAir(_ targets: [BridgeItem]) { setOnAir(targets, !targets.allSatisfy(\.isOn)) }

    func setOnAir(_ targets: [BridgeItem], _ on: Bool) {
        if !on {
            for bridge in targets where bridge.isOn {
                note("off air", bridge)
                bridge.output.stop()
                bridge.state = .off
            }
        } else {
            for bridge in targets where !bridge.isOn {
                note("on air", bridge)
                if let host = bridge.status?.address, !host.isEmpty { goOnAir(bridge, host) }
            }
        }
        updateActivity()
        save()
    }

    private func goOnAir(_ bridge: BridgeItem, _ host: String) {
        bridge.output.start(host: host)
        // The state callback arrives a moment later; show the change at once.
        if !bridge.isOn { bridge.state = .connecting }
        updateActivity()
    }

    func apply(_ settings: BridgeOutput.Settings, to bridge: BridgeItem) {
        bridge.settings = settings
        bridge.output.apply(settings)
        updateActivity()
        save()
    }

    // MARK: Switching

    /// What a bridge shows: its multiview, or else its source.
    func shown(on bridge: BridgeItem) -> SourceItem? {
        multiviews.first { $0.id == bridge.multiviewID } ?? sources.first { $0.id == bridge.sourceID }
    }

    func show(_ item: SourceItem, on targets: [BridgeItem], cut: Bool = false) {
        for bridge in targets where bridge.multiviewID == nil && bridge.sourceID != item.id {
            note("source \(item.key + 1)", bridge)
            bridge.sourceID = item.id
            bridge.output.show(item.source, duration: transition == .mix && !cut ? duration : 0)
        }
        updateActivity()
        save()
    }

    /// Fixes bridges to a multiview, or gives them back to the source keys.
    func setMultiview(_ layout: MultiviewLayout?, on targets: [BridgeItem]) {
        let item = layout.flatMap { layout in multiviews.first { $0.id == layout.id } }
        for bridge in targets where bridge.multiviewID != item?.id {
            note(item == nil ? "multiview off" : "multiview", bridge)
            bridge.multiviewID = item?.id
            bridge.output.show(shown(on: bridge)?.source, duration: transition == .mix ? duration : 0)
        }
        updateActivity()
        save()
    }

    func setFallback(_ item: SourceItem?, for bridge: BridgeItem) {
        fallBack(bridge, to: item)
        updateActivity()
        save()
    }

    private func fallBack(_ bridge: BridgeItem, to item: SourceItem?) {
        bridge.fallbackID = item?.id
        bridge.output.fallBack(to: item?.source)
    }

    /// The source of a bridge, if it should be giving a picture and doesn't.
    func missing(on bridge: BridgeItem) -> SourceItem? { sources.first { $0.id == bridge.switchedID && !$0.hasPicture } }

    func toggleBlack(_ targets: [BridgeItem]) { setBlack(targets, !targets.allSatisfy(\.isBlack)) }

    func setBlack(_ targets: [BridgeItem], _ black: Bool) {
        for bridge in targets where bridge.isBlack != black {
            note(black ? "black" : "not black", bridge)
            bridge.isBlack = black
            bridge.output.setBlack(black, duration: duration)
        }
    }

    /// Every switch is logged with where it came from. Numbers only, because names can be private.
    private func note(_ what: String, _ bridge: BridgeItem) {
        let number = (bridges.firstIndex { $0 === bridge } ?? -1) + 1
        let event = NSApp?.currentEvent?.type
        let from = isRemote ? "remote" : event == .leftMouseDown || event == .leftMouseUp ? "click" : event == .keyDown ? "key" : "app"
        Log.switching.notice("Bridge \(number): \(what, privacy: .public) (\(from, privacy: .public))")
    }

    var selection: [BridgeItem] { selected.map { [$0] } ?? [] }

    /// Runs only what is needed: bridges on air, bridges on screen and what their multiviews show.
    func updateActivity() {
        guard isLoaded else { return }
        var live = Set<UUID>(), running = Set<String>()
        func use(_ boxes: [MultiviewLayout.Box]) {
            for box in boxes {
                switch box.content {
                case .source(let id)?: live.insert(id)
                case .program(let id)?: run(id)
                case nil: break
                }
            }
        }
        func run(_ id: String) {
            guard running.insert(id).inserted, let bridge = bridges.first(where: { $0.id == id }), let source = shown(on: bridge) else { return }
            live.insert(source.id)
            if let spare = sources.first(where: { $0.id == bridge.fallbackID }) {
                live.insert(spare.id)
                if let layout = layout(of: spare.kind) { use(layout.boxes) }
            }
            if let layout = layout(of: source.kind) { use(layout.boxes) }
        }
        for bridge in bridges where bridge.isOn || bridge.id == selectedID || page == .bridges || remote.clients > 0 { run(bridge.id) }
        if page == .multiview, let draft = editor.draft { use(draft.boxes) }
        for bridge in bridges { if running.contains(bridge.id) { bridge.output.run() } else { bridge.output.pause() } }
        let used = Set(everything.filter { live.contains($0.id) }.map { ObjectIdentifier($0.source) })
        for item in everything { item.source.isLive = used.contains(ObjectIdentifier(item.source)) }
        syncMultiviews()
        updateRemotePictures()
        updateMonitor()
        stayAwake(bridges.contains(where: \.isOn))
    }

    /// Keeps the Mac and its screens awake while on air. Screen capture stops when a display sleeps.
    private func stayAwake(_ on: Bool) {
        if on, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled, .latencyCritical], reason: "On air")
        } else if !on, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
    }

    // MARK: Multiviews

    func layout(of kind: SourceKind) -> MultiviewLayout? {
        guard case .multiview(let id) = kind else { return nil }
        return layouts.first { $0.id == id }
    }

    /// The first key a layout is on.
    func item(for layout: MultiviewLayout) -> SourceItem? { sources.first { $0.kind == .multiview(id: layout.id) } }

    /// A source is marked when a bridge on air shows it, but never because of a bridge fixed to a multiview.
    func tiles(_ layout: MultiviewLayout) -> [MultiviewSource.Tile] {
        let live = Set(bridges.filter { $0.isOnAir && (layout.tally == nil || layout.tally == $0.id) }.compactMap(\.switchedID))
        return layout.stack.map { box in
            var tile = MultiviewSource.Tile(rect: box.rect, fills: box.fills, picture: { _ in nil })
            switch box.content {
            case .source(let id)?:
                guard let item = sources.first(where: { $0.id == id }) else { break }
                tile = .init(rect: box.rect, fills: box.fills, label: item.name, isOnAir: live.contains(id), source: item.source)
            case .program(let id)?:
                guard let bridge = bridges.first(where: { $0.id == id }) else { break }
                tile = .init(rect: box.rect, fills: box.fills, label: bridge.name, isOnAir: bridge.isOnAir, key: id, picture: { [weak output = bridge.output] _ in output?.program })
            case nil: break
            }
            tile.flipsX = box.flipsX
            tile.flipsY = box.flipsY
            if !layout.showsNames { tile.label = nil }
            if !layout.showsTally { tile.isOnAir = false }
            return tile
        }
    }

    func syncMultiviews() {
        for item in everything {
            if let layout = layout(of: item.kind) { (item.source as? MultiviewSource)?.update(tiles(layout)) }
            if let card = text(of: item.kind) { (item.source as? TextSource)?.update(card) }
        }
        editor.preview.update(editor.draft.map(tiles) ?? [])
    }

    func saveLayout(_ layout: MultiviewLayout) {
        if let index = layouts.firstIndex(where: { $0.id == layout.id }) {
            for item in sources where item.kind == .multiview(id: layout.id) && item.name == layouts[index].name { item.name = layout.name }
            multiviews.first { $0.id == layout.id }?.name = layout.name
            layouts[index] = layout
        } else {
            layouts.append(layout)
            multiviews.append(multiview(layout))
        }
        updateActivity()
        save()
    }

    func deleteLayout(_ layout: MultiviewLayout) {
        setMultiview(nil, on: bridges.filter { $0.multiviewID == layout.id })
        while let item = item(for: layout) { remove(item) }
        layouts.removeAll { $0.id == layout.id }
        let gone = multiviews.filter { $0.id == layout.id }
        multiviews.removeAll { $0.id == layout.id }
        for item in gone { stopIfUnused(item.source) }
        updateActivity()
        save()
    }

    // MARK: Texts

    func saveText(_ card: TextCard) {
        if let index = texts.firstIndex(where: { $0.id == card.id }) {
            texts[index] = card
            syncMultiviews()
            save()
        } else {
            var card = card
            let line = card.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            card.name = line.isEmpty ? card.style.rawValue.capitalized : String(line.prefix(24))
            texts.append(card)
            add(name: card.name, kind: .text(id: card.id))
        }
    }

    func deleteText(_ card: TextCard) {
        texts.removeAll { $0.id == card.id }
        save()
    }

    func isOnAir(_ layout: MultiviewLayout) -> Bool {
        bridges.contains { $0.isOn && shown(on: $0)?.kind == .multiview(id: layout.id) }
    }

    // MARK: Sources

    func source(at key: Int) -> SourceItem? { sources.first { $0.key == key } }

    private var freeKey: Int? { (0..<Self.slots).first { source(at: $0) == nil } }

    /// The same source on several keys is received only once.
    private func make(id: UUID = UUID(), name: String, kind: SourceKind, key: Int, sound: Bool? = nil, volume: Double? = nil) -> SourceItem {
        let shared = everything.first { $0.kind == kind }
        return SourceItem(id: id, name: name, kind: kind, key: key, sound: shared?.hasSoundOn ?? sound ?? kind.carriesSound, volume: shared?.volume ?? volume ?? 0, source: shared?.source)
    }

    private func multiview(_ layout: MultiviewLayout) -> SourceItem { make(id: layout.id, name: layout.name, kind: .multiview(id: layout.id), key: -1) }

    /// "Bars", then "Bars 2" and so on.
    private func unusedName(_ name: String, except item: SourceItem? = nil) -> String {
        let taken = Set(sources.filter { $0 !== item }.map(\.name))
        return taken.contains(name) ? (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) }! : name
    }

    private func stopIfUnused(_ source: VideoSource) {
        if !everything.contains(where: { $0.source === source }) { source.stop() }
    }

    /// On a certain key, or on the first free one.
    func add(name: String, kind: SourceKind, at wanted: Int? = nil) {
        guard !isTaken(kind), let key = wanted ?? freeKey, source(at: key) == nil else { return }
        let item = make(name: unusedName(name), kind: kind, key: key)
        sources = (sources + [item]).sorted { $0.key < $1.key }
        item.source.refresh()
        updateActivity()
        save()
    }

    /// Puts something new on a key. If there is a source already, bridges and multiviews that use it
    /// go on with the new one as soon as it has a picture.
    func put(name: String, kind: SourceKind, at key: Int) {
        guard let old = source(at: key), let index = sources.firstIndex(where: { $0 === old }) else { add(name: name, kind: kind, at: key); return }
        guard old.kind != kind, !isTaken(kind) else { return }
        let item = make(id: old.id, name: unusedName(name, except: old), kind: kind, key: key)
        sources[index] = item
        updateActivity()
        item.source.refresh()
        save()
        Task { @MainActor in
            for _ in 0..<40 where !item.source.hasPicture { try? await Task.sleep(for: .milliseconds(50)) }
            // It may have been replaced again in the meantime.
            if sources.contains(where: { $0 === item }) {
                item.hasPicture = item.source.hasPicture
                for bridge in bridges {
                    if bridge.switchedID == item.id { bridge.output.show(item.source) }
                    if bridge.fallbackID == item.id { fallBack(bridge, to: item) }
                }
            }
            stopIfUnused(old.source)
        }
    }

    func remove(_ item: SourceItem) {
        for bridge in bridges where bridge.sourceID == item.id {
            bridge.sourceID = nil
            if bridge.multiviewID == nil { bridge.output.show(nil) }
        }
        for bridge in bridges where bridge.fallbackID == item.id { fallBack(bridge, to: nil) }
        sources.removeAll { $0.id == item.id }
        stopIfUnused(item.source)
        updateActivity()
        save()
    }

    func rename(_ item: SourceItem, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        item.name = name
        syncMultiviews()
        save()
    }

    /// Switches the sound of a source on or off, on every key it has.
    func setSound(_ on: Bool, for item: SourceItem) {
        guard item.kind.carriesSound else { return }
        for other in sources where other.source === item.source { other.hasSoundOn = on }
        save()
    }

    /// Sets the volume of a source, on every key it has. While a fader moves, nothing is saved yet.
    func setVolume(_ decibels: Double, for item: SourceItem, isFinal: Bool = true) {
        guard item.kind.carriesSound, decibels.isFinite else { return }
        let value = min(max(decibels, SourceItem.volumes.lowerBound), SourceItem.volumes.upperBound)
        for other in sources where other.source === item.source && other.volume != value { other.volume = value }
        if isFinal { save() }
    }

    /// Puts a source on another key. If that is in use, the two swap places.
    func move(_ id: UUID, to key: Int) {
        guard let item = sources.first(where: { $0.id == id }), item.key != key, (0..<Self.slots).contains(key) else { return }
        source(at: key)?.key = item.key
        item.key = key
        sources.sort { $0.key < $1.key }
        updateActivity()
        save()
    }

    /// Moves a source one key to the left or right.
    func shift(_ item: SourceItem, by step: Int) { move(item.id, to: item.key + step) }

    func canShift(_ item: SourceItem, by step: Int) -> Bool { (0..<Self.slots).contains(item.key + step) }

    // MARK: Saving

    private func load() {
        let store = UserDefaults.standard
        guard let data = store.data(forKey: "state") else {
            sources = [SourceItem(name: "Bars", kind: .bars)]
            return
        }
        do {
            saved = try JSONDecoder().decode(SavedState.self, from: data)
        } catch {
            // Kept, so that nothing is lost for good.
            store.set(data, forKey: "unreadable state")
        }
        apply()
    }

    /// Takes over what was saved, except for the bridges.
    private func apply() {
        layouts = saved.layouts
        texts = saved.texts
        sources = []
        for source in saved.sources.filter({ source in
            switch source.kind {
            case .multiview(let id): layouts.contains { $0.id == id }
            case .text(let id): texts.contains { $0.id == id }
            default: true
            }
        }) {
            let own = source.key.flatMap { (0..<Self.slots).contains($0) && self.source(at: $0) == nil ? $0 : nil }
            guard let key = own ?? freeKey, !sources.contains(where: { $0.id == source.id }) else { continue }
            sources.append(make(id: source.id, name: source.name, kind: source.kind, key: key, sound: source.sound ?? false, volume: source.volume.map { min(max($0, SourceItem.volumes.lowerBound), SourceItem.volumes.upperBound) }))
        }
        sources.sort { $0.key < $1.key }
        multiviews = []
        multiviews = layouts.map(multiview)
        transition = saved.mixes ? .mix : .cut
        duration = saved.duration
        adapter = saved.adapter
        adapters = NetworkAdapters.shared.list()
        resume = Set(saved.onAir)
        preferred = saved.selected
    }

    /// Everything as it is now, for a show file.
    func snapshot() -> SavedState {
        save()
        return saved
    }

    /// Opens another show. The bridges are looked for again, so each gets what the show has for it.
    func replace(with show: SavedState) {
        for bridge in bridges {
            bridge.output.stop()
            bridge.output.show(nil)
            bridge.output.pause()
            bridge.control.stop()
        }
        for item in everything { item.source.stop() }
        isLoaded = false
        editor.open(nil)
        bridges = []
        selectedID = nil
        let own = adapter
        saved = show
        saved.adapter = own
        saved.onAir = []
        apply()
        isLoaded = true
        for item in sources { item.source.refresh() }
        for host in saved.hosts { addBridge(host: host) }
        sortOut()
        updateActivity()
        save()
    }

    private func save() {
        guard isLoaded else { return }
        saved.sources = sources.map { .init(id: $0.id, name: $0.name, kind: $0.kind, key: $0.key, sound: $0.kind.carriesSound ? $0.hasSoundOn : nil,
                                             volume: $0.kind.carriesSound && $0.volume != 0 ? $0.volume : nil) }
        for bridge in bridges {
            let memory = SavedState.Bridge(settings: bridge.settings, source: bridge.sourceID, fallback: bridge.fallbackID, multiview: bridge.multiviewID)
            saved.bridges[bridge.id] = memory
            if let unit = bridge.status?.uniqueID, !unit.isEmpty { saved.bridges["unit:\(unit)"] = memory }
        }
        saved.layouts = layouts
        saved.texts = texts
        saved.onAir = bridges.filter(\.isOn).map(\.id) + resume
        saved.selected = selectedID
        saved.adapter = adapter
        saved.mixes = transition == .mix
        saved.duration = duration
        write()
    }

    private func write() {
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "state") }
    }
}
