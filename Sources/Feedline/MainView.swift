import FeedlineCore
import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            Logo()
                .frame(maxWidth: .infinity)
                .frame(height: 52)
            .background(LinearGradient(colors: [Color(white: 0.075), Color(white: 0.13)], startPoint: .top, endPoint: .bottom))
            Rectangle().fill(.black).frame(height: 1)
            Group {
                switch model.page {
                case .switcher: SwitcherView()
                case .bridges: BridgesView()
                case .multiview: MultiviewPage()
                case .sources: SourcesView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(.black).frame(height: 1)
            HStack(spacing: 6) {
                ForEach(AppModel.Page.allCases, id: \.self) { item in
                    Button { model.page = item } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.symbol).font(.system(size: 13)).frame(height: 15)
                            Text(item.name).font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(model.page == item ? Look.orange : Look.text)
                        .frame(width: 86, height: 46)
                        .background(model.page == item ? Color.black.opacity(0.55) : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.page == item ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                SettingsLink {
                    Image(systemName: "gearshape.fill").font(.system(size: 13)).foregroundStyle(Look.text).frame(width: 44, height: 46).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Settings")
                .accessibilityLabel("Settings")
            }
            .background(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
        }
        .background(Look.window)
        .focusEffectDisabled()
        .ignoresSafeArea()
        .modifier(RenameSource())
        .sheet(item: Binding { model.editingText } set: { model.editingText = $0 }) { TextSheet(card: $0) }
    }
}

/// Asks for a new name, from the Sources page or a key.
private struct RenameSource: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: model.renaming?.id) { if let item = model.renaming { name = item.name } }
            .alert("Rename Source", isPresented: Binding { model.renaming != nil } set: { if !$0 { model.renaming = nil } }, presenting: model.renaming) { item in
                TextField("Name", text: $name)
                Button("Rename") { model.rename(item, to: name) }
                Button("Cancel", role: .cancel) {}
            }
    }
}

/// What a right click on a source offers. Bridges and multiviews keep their picture.
struct SourceMenu: View {
    @Environment(AppModel.self) private var model
    let item: SourceItem

    var body: some View {
        Button("Rename…") { model.renaming = item }
        if item.kind.carriesSound {
            Button(item.hasSoundOn ? "Turn Sound Off" : "Turn Sound On") { model.setSound(!item.hasSoundOn, for: item) }
        }
        if let card = model.text(of: item.kind) {
            Button("Edit Text…") { model.editingText = card }
            if card.style == .timer {
                Button("Start Timer") { model.runTimer(item, true) }
                Button("Reset Timer") { model.runTimer(item, false) }.disabled(card.started == nil)
            }
        }
        Divider()
        Button("Move Left") { model.shift(item, by: -1) }.disabled(!model.canShift(item, by: -1))
        Button("Move Right") { model.shift(item, by: 1) }.disabled(!model.canShift(item, by: 1))
    }
}

extension AppModel.Page {
    var name: String {
        switch self {
        case .switcher: "Switcher"
        case .bridges: "Bridges"
        case .multiview: "Multiview"
        case .sources: "Sources"
        }
    }

    var symbol: String {
        switch self {
        case .switcher: "square.grid.3x2.fill"
        case .bridges: "rectangle.grid.1x2.fill"
        case .multiview: "rectangle.3.group.fill"
        case .sources: "rectangle.stack.fill"
        }
    }
}

struct SwitcherView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 20) {
                Spacer(minLength: 0)
                Multiview()
                HStack(alignment: .top, spacing: 10) {
                    SourcePanel(bridges: model.selection)
                    TransitionPanel()
                    BlackPanel(bridges: model.selection)
                    StreamPanel(bridges: model.selection)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            Rectangle().fill(.black).frame(width: 1)
            SidePanel().frame(width: 288)
        }
    }
}

// MARK: Multiview

/// Program large on the left, up to eight sources beside it.
struct Multiview: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let bridge = model.selected
        let output = bridge?.output
        GeometryReader { area in
            let cell = CGSize(width: area.size.width / 6, height: area.size.height / 4)
            ZStack(alignment: .topLeading) {
                box(name: bridge?.name ?? "", border: bridge?.isOnAir == true ? Look.red : nil) {
                    Monitor(rate: 60) { output?.program }.id(bridge?.id)
                }
                .frame(width: cell.width * 4, height: cell.height * 4)
                .overlay {
                    if model.bridges.isEmpty { Text("Looking for Streaming Bridges").font(.system(size: 13)).foregroundStyle(Look.dim) }
                }
                ForEach(0..<8, id: \.self) { index in
                    let item = model.source(at: index)
                    SourceBox(item: item)
                        .frame(width: cell.width, height: cell.height)
                        .offset(x: cell.width * CGFloat(4 + index % 2), y: cell.height * CGFloat(index / 2))
                }
            }
        }
        .aspectRatio(CGFloat(6 * 16) / CGFloat(4 * 9), contentMode: .fit)
        .background(.black)
        .overlay(Rectangle().strokeBorder(Color(white: 0.30)))
    }

    private struct SourceBox: View {
        @Environment(AppModel.self) private var model
        let item: SourceItem?

        var body: some View {
            let bridge = model.selected
            let isShown = item != nil && bridge?.switchedID == item?.id
            box(name: item?.name ?? "", border: isShown ? (bridge?.isOnAir == true ? Look.red : Look.green) : nil) {
                if let item {
                    let source = item.source
                    Monitor(rate: 15) { source.frame(at: HostTime.now / 66_666_667 * 66_666_667) }.id(item.id)
                        .overlay { if !item.hasPicture { Text("No picture").font(.system(size: 10.5)).foregroundStyle(isShown ? Look.yellow : Look.dim) } }
                } else {
                    Color.black
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if let item { model.show(item, on: model.selection) } }
        }
    }
}

func box<Content: View>(name: String, border: Color?, @ViewBuilder _ content: () -> Content) -> some View {
    content()
        .overlay(alignment: .bottom) {
            if !name.isEmpty {
                Text(name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.72))
                    .padding(.bottom, 5)
                    .padding(.horizontal, 6)
            }
        }
        .overlay(Rectangle().strokeBorder(border ?? Color(white: 0.30), lineWidth: border == nil ? 0.5 : 2))
}

// MARK: Keys

struct SourcePanel: View {
    @Environment(AppModel.self) private var model
    let bridges: [BridgeItem]
    private let columns = 8
    /// Bridges fixed to a multiview don't take part.
    private var switched: [BridgeItem] { bridges.filter { $0.multiviewID == nil } }

    var body: some View {
        Panel(title: "Source") {
            Grid(horizontalSpacing: 5, verticalSpacing: 12) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = row * columns + column
                            if let item = model.source(at: index) {
                                PanelKey(label: item.name.keyLabel, light: light(item)) { model.show(item, on: bridges) }
                                    .help(item.name)
                                    .contextMenu { SourceMenu(item: item) }
                                    .accessibilityLabel(item.name)
                            } else {
                                Keycap(light: .empty).frame(width: PanelKey.size, height: PanelKey.size).accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
        }
        .disabled(switched.isEmpty)
    }

    /// Lit when every bridge shows it.
    private func light(_ item: SourceItem) -> Keycap.Light {
        guard !switched.isEmpty, switched.allSatisfy({ $0.sourceID == item.id }) else { return .white }
        return switched.contains(where: \.isOnAir) ? .red : .green
    }
}

struct TransitionPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Panel(title: "Transition") {
            VStack(spacing: 12) {
                HStack(spacing: 5) {
                    PanelKey(label: "CUT", light: model.transition == .cut ? .yellow : .white) { model.transition = .cut }
                    PanelKey(label: "MIX", light: model.transition == .mix ? .yellow : .white) { model.transition = .mix }
                }
                RateControl()
            }
        }
    }
}

struct RateControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 5) {
            VStack(spacing: 5) {
                Text("Rate").font(Look.body).foregroundStyle(Look.dim)
                Readout(text: String(format: "%.1f", model.duration))
            }
            VStack(spacing: 3) {
                step("chevron.up", 0.1)
                step("chevron.down", -0.1)
            }
            .frame(width: 52)
        }
        .frame(height: PanelKey.size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rate")
        .accessibilityValue(String(format: "%.1f seconds", model.duration))
        .accessibilityAdjustableAction { change(by: $0 == .increment ? 0.1 : -0.1) }
    }

    private func step(_ symbol: String, _ amount: Double) -> some View {
        Button { change(by: amount) } label: {
            Image(systemName: symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Look.text)
                .frame(width: 30, height: 23)
                .background(RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.21)))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
    }

    private func change(by amount: Double) {
        model.duration = min(max(((model.duration + amount) * 10).rounded() / 10, 0.1), 10)
    }
}

struct BlackPanel: View {
    @Environment(AppModel.self) private var model
    let bridges: [BridgeItem]

    var body: some View {
        Panel(title: "Fade to Black") {
            VStack(spacing: 12) {
                PanelKey(label: "FTB", light: !bridges.isEmpty && bridges.allSatisfy(\.isBlack) ? .red : .white) { model.toggleBlack(bridges) }
                Color.clear.frame(width: 72, height: PanelKey.size)
            }
        }
        .disabled(bridges.isEmpty)
    }
}

struct StreamPanel: View {
    @Environment(AppModel.self) private var model
    let bridges: [BridgeItem]

    var body: some View {
        Panel(title: "Live Stream") {
            TimelineView(.animation(minimumInterval: 0.25, paused: !bridges.contains(where: \.isOn))) { context in
                VStack(spacing: 12) {
                    PanelKey(label: "ON\nAIR", light: light(context.date)) { model.toggleOnAir(bridges) }
                        .disabled(!bridges.contains { $0.status != nil || $0.isOn })
                    if bridges.count > 1 {
                        Readout(text: "\(bridges.filter(\.isOnAir).count) / \(bridges.count)", width: 78, isLit: bridges.contains(where: \.isOnAir)).frame(height: PanelKey.size)
                    } else {
                        Readout(text: clock(context.date), width: 78, isLit: bridges.first?.isOnAir == true).frame(height: PanelKey.size)
                    }
                }
            }
        }
    }

    private func light(_ date: Date) -> Keycap.Light {
        if !bridges.isEmpty && bridges.allSatisfy(\.isOnAir) { return .red }
        return bridges.contains { $0.state == .connecting } && Int(date.timeIntervalSinceReferenceDate * 2) % 2 == 0 ? .red : .white
    }

    private func clock(_ date: Date) -> String {
        guard case .onAir(let since)? = bridges.first?.state else { return "00:00:00" }
        let seconds = max(Int(date.timeIntervalSince(since)), 0)
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

extension String {
    /// Two short lines that fit on a key.
    var keyLabel: String {
        split { $0 == " " || $0 == "-" || $0 == "–" }.prefix(2).map { $0.prefix(10) }.joined(separator: "\n")
    }
}
