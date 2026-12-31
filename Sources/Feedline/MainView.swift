import FeedlineCore
import SwiftUI

struct MainView: View {
    enum Page: CaseIterable {
        case switcher, sources
        var name: String { self == .switcher ? "Switcher" : "Sources" }
        var symbol: String { self == .switcher ? "square.grid.3x2.fill" : "rectangle.stack.fill" }
    }

    @State private var page = Page.switcher

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Feedline").font(.system(size: 23, weight: .light)).foregroundStyle(Look.title)
                Spacer()
            }
            .padding(.leading, 86)
            .frame(height: 56)
            .background(LinearGradient(colors: [Color(white: 0.075), Color(white: 0.13)], startPoint: .top, endPoint: .bottom))
            Rectangle().fill(.black).frame(height: 1)
            Group {
                switch page {
                case .switcher: SwitcherView()
                case .sources: SourcesView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(.black).frame(height: 1)
            HStack(spacing: 6) {
                ForEach(Page.allCases, id: \.self) { item in
                    Button { page = item } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.symbol).font(.system(size: 13)).frame(height: 15)
                            Text(item.name).font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(page == item ? Look.orange : Look.text)
                        .frame(width: 86, height: 46)
                        .background(page == item ? Color.black.opacity(0.55) : .clear)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.08)], startPoint: .top, endPoint: .bottom))
        }
        .background(Look.window)
        .focusEffectDisabled()
        .ignoresSafeArea()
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
                    SourcePanel()
                    TransitionPanel()
                    BlackPanel()
                    StreamPanel()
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
                    let item = index < model.sources.count ? model.sources[index] : nil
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
            let isShown = item != nil && bridge?.sourceID == item?.id
            box(name: item?.name ?? "", border: isShown ? (bridge?.isOnAir == true ? Look.red : Look.green) : nil) {
                if let item {
                    let source = item.source
                    Monitor(rate: 15) { source.frame(at: HostTime.now / 66_666_667 * 66_666_667) }.id(item.id)
                } else {
                    Color.black
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { if let item { model.show(item) } }
        }
    }
}

private func box<Content: View>(name: String, border: Color?, @ViewBuilder _ content: () -> Content) -> some View {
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
    private let columns = 8

    var body: some View {
        let bridge = model.selected
        Panel(title: "Source") {
            Grid(horizontalSpacing: 5, verticalSpacing: 12) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            let index = row * columns + column
                            if index < model.sources.count {
                                let item = model.sources[index]
                                PanelKey(label: item.name.keyLabel, light: bridge?.sourceID != item.id ? .white : bridge?.isOnAir == true ? .red : .green) { model.show(item) }
                                    .help(item.name)
                                    .accessibilityLabel(item.name)
                            } else {
                                Keycap(light: .empty).frame(width: PanelKey.size, height: PanelKey.size).accessibilityHidden(true)
                            }
                        }
                    }
                }
            }
        }
        .disabled(bridge == nil)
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

    var body: some View {
        Panel(title: "Fade to Black") {
            VStack(spacing: 12) {
                PanelKey(label: "FTB", light: model.selected?.isBlack == true ? .red : .white) { model.toggleBlack() }
                Color.clear.frame(width: 72, height: PanelKey.size)
            }
        }
        .disabled(model.selected == nil)
    }
}

struct StreamPanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let bridge = model.selected
        Panel(title: "Live Stream") {
            TimelineView(.animation(minimumInterval: 0.25, paused: bridge?.isOn != true)) { context in
                VStack(spacing: 12) {
                    PanelKey(label: "ON\nAIR", light: light(bridge, context.date)) { model.toggleOnAir() }
                        .disabled(bridge == nil || (bridge?.status == nil && bridge?.isOn != true))
                    Readout(text: clock(bridge, context.date), width: 78, isLit: bridge?.isOnAir == true).frame(height: PanelKey.size)
                }
            }
        }
    }

    private func light(_ bridge: BridgeItem?, _ date: Date) -> Keycap.Light {
        switch bridge?.state {
        case .onAir: .red
        case .connecting: Int(date.timeIntervalSinceReferenceDate * 2) % 2 == 0 ? .red : .white
        default: .white
        }
    }

    private func clock(_ bridge: BridgeItem?, _ date: Date) -> String {
        guard case .onAir(let since)? = bridge?.state else { return "00:00:00" }
        let seconds = max(Int(date.timeIntervalSince(since)), 0)
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

extension String {
    /// Two short lines that fit on a key.
    var keyLabel: String {
        split { $0 == " " || $0 == "-" || $0 == "–" }.prefix(2).map { $0.prefix(8) }.joined(separator: "\n")
    }
}
