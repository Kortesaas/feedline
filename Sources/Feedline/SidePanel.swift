import FeedlineCore
import SwiftUI

struct SidePanel: View {
    enum Tab: Hashable { case output, setup }
    @Environment(AppModel.self) private var model
    @State private var tab = Tab.output

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                BridgePalette()
                if model.monitorDevice != nil { MonitorPalette() }
                if let bridge = model.selected {
                    TabStrip(items: [(Tab.output, "Output"), (.setup, "Setup")], selection: $tab)
                    switch tab {
                    case .output: OutputPalette(bridge: bridge)
                    case .setup: SetupPalette(bridge: bridge).id(bridge.id)
                    }
                }
            }
            .padding(18)
        }
        .scrollIndicators(.never)
        .background(Look.side)
    }
}

struct BridgePalette: View {
    @Environment(AppModel.self) private var model
    @State private var isAdding = false
    @State private var address = ""

    var body: some View {
        Palette(title: "Bridges") {
            if let name = missingNetwork { Text("\(name) isn't connected").font(Look.body).foregroundStyle(Look.yellow) }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(model.bridges) { bridge in BridgeRow(bridge: bridge) }
            }
            HStack {
                if model.bridges.contains(where: \.isUnanswered) {
                    Button("Network Access…") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork")!)
                    }
                    .buttonStyle(TextKeyStyle())
                }
                Spacer()
                Button("Add…") { address = ""; isAdding = true }.buttonStyle(TextKeyStyle())
            }
        }
        .alert("Add Bridge", isPresented: $isAdding) {
            TextField("Address", text: $address)
            Button("Add") { model.addBridge(host: address) }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// The network chosen in the settings, while it isn't there.
    private var missingNetwork: String? {
        guard let adapter = model.adapter, !model.adapters.contains(where: { $0.id == adapter }) else { return nil }
        return NetworkAdapters.title(adapter)
    }
}

struct BridgeRow: View {
    @Environment(AppModel.self) private var model
    let bridge: BridgeItem

    var body: some View {
        let isSelected = model.selectedID == bridge.id
        Button { model.select(bridge) } label: {
            HStack(spacing: 9) {
                BridgeLamp(bridge: bridge)
                VStack(alignment: .leading, spacing: 1) {
                    Text(bridge.name).font(Look.body).foregroundStyle(isSelected ? Look.orange : Look.title)
                    Text(detail).font(.system(size: 10.5)).foregroundStyle(isMissing ? Look.yellow : Look.dim)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 3).fill(isSelected ? Look.field : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            if bridge.manualHost != nil { Button("Remove", role: .destructive) { model.remove(bridge) } }
        }
    }

    private var isMissing: Bool { (bridge.status != nil || bridge.isOn) && model.missing(on: bridge) != nil }

    private var detail: String {
        if bridge.status == nil && !bridge.isOn { return "Not reachable" }
        if let source = model.missing(on: bridge) { return "\(source.name) has no picture" }
        return model.shown(on: bridge)?.name ?? "No source"
    }
}

struct OutputPalette: View {
    @Environment(AppModel.self) private var model
    let bridge: BridgeItem

    var body: some View {
        Palette(title: "Live Stream") {
            Row(title: "Format") {
                Dropdown(label: "Format", options: VideoFormat.all.map { ($0, $0.name) }, selection: setting(\.format))
            }
            Row(title: "Quality") {
                Dropdown(label: "Quality", options: BridgeOutput.Settings.rates.map { ($0, "\($0) Mb/s") }, selection: setting(\.megabits))
            }
            Row(title: "Multiview") {
                Dropdown(label: "Multiview", options: [(nil, "Off")] + model.layouts.map { ($0.id as UUID?, $0.name) }, selection: multiview)
                    .help("This bridge always shows the multiview. The source keys don't change it.")
            }
            Row(title: "Fallback") {
                Dropdown(label: "Fallback", options: [(nil, "None")] + model.sources.map { ($0.id as UUID?, $0.name) }, selection: fallback)
                    .help("Shown while the source has no picture")
            }
        }
        Palette(title: "Status") {
            RateGraph(values: bridge.history).frame(height: 64)
            HStack(spacing: 8) {
                reading(bridge.statistics.map { String(format: "%.1f", $0.megabitsPerSecond) }, "Mb/s", "Data rate")
                reading(bridge.statistics.flatMap { $0.delay > 0 ? String(format: "%.0f", $0.delay) : nil }, "ms", "Time a picture spends in this Mac")
                reading(bridge.statistics.map { String($0.transport.retransmitted + $0.transport.dropped) }, "lost", "Packets sent again or dropped")
            }
        }
    }

    private func setting<Value>(_ path: WritableKeyPath<BridgeOutput.Settings, Value>) -> Binding<Value> {
        Binding { bridge.settings[keyPath: path] } set: { value in
            var next = bridge.settings
            next[keyPath: path] = value
            model.apply(next, to: bridge)
        }
    }

    private var multiview: Binding<UUID?> {
        Binding { bridge.multiviewID } set: { id in model.setMultiview(model.layouts.first { $0.id == id }, on: [bridge]) }
    }

    private var fallback: Binding<UUID?> {
        Binding { bridge.fallbackID } set: { id in model.setFallback(model.sources.first { $0.id == id }, for: bridge) }
    }

    private func reading(_ value: String?, _ unit: String, _ help: String) -> some View {
        VStack(spacing: 5) {
            Readout(text: value ?? "–", width: 78, isLit: value != nil)
            Text(unit).font(.system(size: 10.5)).foregroundStyle(Look.dim)
        }
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

extension BridgeItem {
    /// What the bridge itself says it receives.
    var input: String? {
        guard let status else { return nil }
        guard status.isReceiving, let mode = status.fields["STREAM STATE"]?["Video Mode"] else { return status.streamState }
        return mode
    }
}

struct SetupPalette: View {
    let bridge: BridgeItem
    @State private var name = ""

    var body: some View {
        Palette(title: "Bridge") {
            Row(title: "Name") {
                TextField("Name", text: $name)
                    .textFieldStyle(.plain)
                    .font(Look.body)
                    .foregroundStyle(Look.title)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 3).fill(Look.field))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.6)))
                    .onSubmit(rename)
            }
            if canRename {
                HStack { Spacer(); Button("Save", action: rename).buttonStyle(TextKeyStyle()) }
            }
            Row(title: "Address") { value(bridge.status?.address) }
            Row(title: "Software") { value(bridge.status?.software) }
            Row(title: "Input") { value(bridge.input) }
        }
        .onAppear { name = bridge.name }
        .onChange(of: bridge.name) { name = bridge.name }
    }

    private var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canRename: Bool { bridge.status != nil && !clean.isEmpty && clean != bridge.name }

    private func rename() {
        if canRename { bridge.control.rename(clean) }
    }

    private func value(_ text: String?) -> some View {
        Text(text?.isEmpty == false ? text! : "–").font(Look.body).foregroundStyle(Look.text).textSelection(.enabled)
    }
}

/// The data rate of the last minute.
struct RateGraph: View {
    let values: [Double]

    var body: some View {
        Canvas { context, size in
            for line in 1..<4 {
                let y = (size.height * CGFloat(line) / 4).rounded()
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 0.5)), with: .color(.white.opacity(0.09)))
            }
            guard !values.isEmpty else { return }
            let top = max(values.max()! * 1.2, 1), step = size.width / 60
            let start = size.width - CGFloat(values.count) * step
            for (index, value) in values.enumerated() {
                let height = max(size.height * value / top, 1)
                context.fill(Path(CGRect(x: start + CGFloat(index) * step, y: size.height - height, width: max(step - 1, 1), height: height)), with: .color(Look.orange))
            }
        }
        .background(.black)
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .accessibilityHidden(true)
    }
}
