import FeedlineCore
import SwiftUI

/// Switches the sound of a source on and off.
struct SoundKey: View {
    @Environment(AppModel.self) private var model
    let item: SourceItem

    var body: some View {
        Button { model.setSound(!item.hasSoundOn, for: item) } label: {
            Image(systemName: item.hasSoundOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .font(.system(size: 11))
                .foregroundStyle(item.hasSoundOn ? Look.orange : Look.dim)
                .frame(width: 26, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.hasSoundOn ? "Sound is on" : "Sound is off")
        .accessibilityLabel("Sound of \(item.name)")
        .accessibilityValue(item.hasSoundOn ? "On" : "Off")
    }
}

/// Left and right as two bars, grey while the sound is switched off.
struct SoundMeter: View {
    let source: VideoSource
    let isOn: Bool
    private static let bottom: Float = -60
    /// From where on a colour is used, in dB below the loudest a bridge can take.
    private static let steps: [(from: Float, color: Color)] = [(bottom, Look.green), (-18, Look.yellow), (-6, Look.red)]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20)) { _ in
            let level = source.soundLevel
            Canvas { context, size in
                for (index, value) in [level.left, level.right].enumerated() {
                    let place = CGRect(x: CGFloat(index) * 6, y: 0, width: 4, height: size.height)
                    context.fill(Path(place), with: .color(Color(white: 0.16)))
                    Self.bars(value) { low, high, color in
                        context.fill(Path(CGRect(x: place.minX, y: size.height * (1 - high), width: 4, height: size.height * (high - low))), with: .color(isOn ? color : Look.dim))
                    }
                }
            }
        }
        .frame(width: 10)
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 2).fill(.black.opacity(0.8)))
        .accessibilityHidden(true)
    }

    /// The parts of a bar that are lit, from 0 to 1.
    static func bars(_ value: Float, _ draw: (_ low: CGFloat, _ high: CGFloat, _ color: Color) -> Void) {
        let height = height(value)
        for (number, step) in steps.enumerated() {
            let low = part(step.from), high = number + 1 < steps.count ? part(steps[number + 1].from) : 1
            if height > low { draw(low, min(height, high), step.color) }
        }
    }

    static func height(_ value: Float) -> CGFloat { value > 0 ? part(20 * log10(value)) : 0 }
    private static func part(_ decibels: Float) -> CGFloat { CGFloat(min(max(1 - decibels / bottom, 0), 1)) }
}

/// The meter with a cap to move up and down. A double click brings back the normal volume.
struct SoundFader: View {
    @Environment(AppModel.self) private var model
    let item: SourceItem
    @State private var start: Double?

    var body: some View {
        GeometryReader { area in
            let height = area.size.height, place = height * (1 - Self.place(item.volume))
            ZStack(alignment: .topTrailing) {
                SoundMeter(source: item.source, isOn: item.hasSoundOn).padding(.trailing, 6)
                // Where the volume is normal.
                Rectangle().fill(Look.title.opacity(0.7)).frame(width: 4, height: 1).offset(x: -24, y: height * (1 - Self.place(0)) - 0.5)
                SoundCap().offset(x: -3, y: place - 5)
            }
            .frame(width: area.size.width, height: height, alignment: .topTrailing)
            // Laid over it, because it is wider than the meter and must not push it aside.
            .overlay(alignment: .topTrailing) {
                if start != nil {
                    Text(Self.text(item.volume))
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(Look.orange)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .background(RoundedRectangle(cornerRadius: 3).fill(.black.opacity(0.85)))
                        .fixedSize()
                        .offset(x: -34, y: min(max(place - 10, 0), height - 20))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1).onChanged { move in
                let from = start ?? item.volume
                start = from
                model.setVolume(Self.volume(at: Self.place(from) - move.translation.height / height), for: item, isFinal: false)
            }.onEnded { _ in
                start = nil
                model.setVolume(item.volume, for: item)
            })
            .onTapGesture(count: 2) { model.setVolume(0, for: item) }
        }
        .frame(width: 34)
        .help("Volume \(Self.text(item.volume))")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume of \(item.name)")
        .accessibilityValue(Self.text(item.volume))
        .accessibilityAdjustableAction { model.setVolume(item.volume + ($0 == .increment ? 1 : -1), for: item) }
    }

    /// Normal volume is at four fifths of the way, above it is up to 12 dB more.
    private static let normal = 0.8

    static func place(_ decibels: Double) -> Double {
        let range = SourceItem.volumes
        return decibels > 0 ? normal + (1 - normal) * decibels / range.upperBound : normal * (1 - decibels / range.lowerBound)
    }

    static func volume(at place: Double) -> Double {
        let range = SourceItem.volumes, place = min(max(place, 0), 1)
        let value = place > normal ? (place - normal) / (1 - normal) * range.upperBound : (1 - place / normal) * range.lowerBound
        // It stops at the normal volume, which would be hard to hit otherwise.
        return abs(value) < 0.7 ? 0 : (value * 10).rounded() / 10
    }

    static func text(_ decibels: Double) -> String {
        if decibels <= SourceItem.volumes.lowerBound { return "Silent" }
        return decibels == 0 ? "0 dB" : String(format: "%+.1f dB", decibels).replacingOccurrences(of: "-", with: "\u{2212}")
    }
}

/// Puts one source on the headphones, or the selected bridge again.
struct ListenKey: View {
    @Environment(AppModel.self) private var model
    let item: SourceItem

    var body: some View {
        let isOn = model.listening == item.id
        Button { model.toggleListening(to: item) } label: {
            Image(systemName: "headphones")
                .font(.system(size: 11))
                .foregroundStyle(isOn ? Look.orange : Look.dim)
                .frame(width: 26, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isOn ? "Listen to the selected bridge again" : "Listen to this source")
        .accessibilityLabel("Listen to \(item.name)")
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// What is heard on this Mac. None of it changes what goes to the bridges.
struct MonitorPalette: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Palette(title: "Monitoring") {
            if !model.isMonitorRunning { Text("The sound device isn't connected").font(Look.body).foregroundStyle(Look.yellow) }
            Row(title: "Listen to") {
                Dropdown(label: "Listen to", options: [(nil, "Selected bridge")] + model.sources.filter(\.kind.isAudible).map { ($0.id as UUID?, $0.name) },
                         selection: Binding { model.listening } set: { model.listening = $0 })
            }
            Row(title: "Volume") { MonitorFader() }
        }
    }
}

private struct MonitorFader: View {
    @Environment(AppModel.self) private var model
    @State private var start: Double?

    var body: some View {
        HStack(spacing: 8) {
            GeometryReader { area in
                let width = area.size.width - 10
                ZStack(alignment: .leading) {
                    LevelBars(monitor: model.monitor).frame(height: 10).padding(.horizontal, 5)
                    Rectangle().fill(Look.title.opacity(0.7)).frame(width: 1, height: 4).offset(x: 5 + width * SoundFader.place(0), y: -10)
                    SoundCap().rotationEffect(.degrees(90)).frame(width: 10, height: 22).offset(x: width * SoundFader.place(model.monitorVolume))
                }
                .frame(width: area.size.width, height: area.size.height, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 1).onChanged { move in
                    let from = start ?? model.monitorVolume
                    start = from
                    model.monitorVolume = SoundFader.volume(at: SoundFader.place(from) + move.translation.width / width)
                }.onEnded { _ in start = nil })
                .onTapGesture(count: 2) { model.monitorVolume = 0 }
            }
            .frame(height: 24)
            Text(SoundFader.text(model.monitorVolume))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(start == nil ? Look.dim : Look.orange)
                .lineLimit(1)
                .frame(width: 52, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Monitoring volume")
        .accessibilityValue(SoundFader.text(model.monitorVolume))
        .accessibilityAdjustableAction { model.monitorVolume = min(max(model.monitorVolume + ($0 == .increment ? 1 : -1), SourceItem.volumes.lowerBound), SourceItem.volumes.upperBound) }
    }

    private struct LevelBars: View {
        let monitor: SoundMonitor

        var body: some View {
            TimelineView(.animation(minimumInterval: 1 / 20)) { _ in
                let level = monitor.level
                Canvas { context, size in
                    for (index, value) in [level.left, level.right].enumerated() {
                        let y = CGFloat(index) * 5.5 + 0.5
                        context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 3.5)), with: .color(Color(white: 0.16)))
                        SoundMeter.bars(value) { low, high, color in
                            context.fill(Path(CGRect(x: size.width * low, y: y, width: size.width * (high - low), height: 3.5)), with: .color(color))
                        }
                    }
                }
            }
        }
    }
}

struct SoundCap: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(LinearGradient(colors: [Color(white: 0.92), Color(white: 0.62)], startPoint: .top, endPoint: .bottom))
            .overlay(Rectangle().fill(.black.opacity(0.75)).frame(height: 1.5))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.black.opacity(0.8)))
            .frame(width: 22, height: 10)
    }
}
