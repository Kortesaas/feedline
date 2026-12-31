import FeedlineCore
import SwiftUI

/// Every bridge with its own picture and its own keys.
struct BridgesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            if model.bridges.isEmpty {
                Text("Looking for Streaming Bridges").font(.system(size: 13)).foregroundStyle(Look.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        ForEach(model.bridges) { BridgeStrip(bridge: $0) }
                    }
                    .padding(18)
                }
            }
            Rectangle().fill(.black).frame(height: 1)
            HStack(alignment: .top, spacing: 10) {
                TransitionPanel()
                if model.bridges.count > 1 {
                    Spacer(minLength: 0)
                    Text("All Bridges").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Look.title).frame(height: 160)
                    SourcePanel(bridges: model.bridges)
                    BlackPanel(bridges: model.bridges)
                    StreamPanel(bridges: model.bridges)
                }
            }
            .frame(maxWidth: 1240)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .background(Look.side)
        }
    }
}

private struct BridgeStrip: View {
    @Environment(AppModel.self) private var model
    let bridge: BridgeItem

    var body: some View {
        let isSelected = model.selectedID == bridge.id
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    BridgeLamp(bridge: bridge)
                    Text(bridge.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(isSelected ? Look.orange : Look.title).lineLimit(1)
                    Spacer(minLength: 0)
                    if bridge.status != nil || bridge.isOn, model.missing(on: bridge) != nil {
                        Text("No picture").font(.system(size: 10.5)).foregroundStyle(Look.yellow)
                    } else if let numbers = bridge.statistics, bridge.isOnAir {
                        Text(String(format: "%.1f Mb/s   %.0f ms", numbers.megabitsPerSecond, numbers.delay))
                            .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Look.dim).lineLimit(1)
                    } else if bridge.status == nil {
                        Text("Not reachable").font(.system(size: 10.5)).foregroundStyle(Look.dim)
                    }
                }
                .frame(height: 16)
                let output = bridge.output
                Monitor(rate: 30) { output.program }
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay(Rectangle().strokeBorder(bridge.isOnAir ? Look.red : Color(white: 0.30), lineWidth: bridge.isOnAir ? 2 : 0.5))
            }
            .frame(width: 300)
            .contentShape(Rectangle())
            .onTapGesture { model.select(bridge) }
            Spacer(minLength: 0)
            SourcePanel(bridges: [bridge])
            BlackPanel(bridges: [bridge])
            StreamPanel(bridges: [bridge])
        }
        .padding(14)
        .frame(maxWidth: 1240)
        .background(RoundedRectangle(cornerRadius: 5).fill(Look.side))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isSelected ? Look.orange.opacity(0.75) : .black.opacity(0.5)))
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(bridge.name)
    }
}

struct BridgeLamp: View {
    let bridge: BridgeItem

    var body: some View {
        Circle().fill(color).frame(width: 8, height: 8).shadow(color: color.opacity(0.8), radius: 3)
    }

    private var color: Color {
        switch bridge.state {
        case .onAir: Look.red
        case .connecting: Look.yellow
        case .off: bridge.status == nil ? Color(white: 0.32) : Look.green
        }
    }
}
