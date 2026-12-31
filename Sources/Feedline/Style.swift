import SwiftUI

enum Look {
    static let window = Color(white: 0.157)
    static let side = Color(white: 0.172)
    static let well = Color(white: 0.112)
    static let field = Color(white: 0.095)
    static let line = Color(white: 0.055)
    static let title = Color(white: 0.86)
    static let text = Color(white: 0.76)
    static let dim = Color(white: 0.50)
    static let orange = Color(red: 0.93, green: 0.48, blue: 0.16)
    static let red = Color(red: 1.00, green: 0.17, blue: 0.13)
    static let green = Color(red: 0.36, green: 0.86, blue: 0.16)
    static let yellow = Color(red: 1.00, green: 0.84, blue: 0.12)
    static let body = Font.system(size: 12)
}

/// The app icon as a line drawing, with the name beside it.
struct Logo: View {
    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 2.5) {
                RoundedRectangle(cornerRadius: 2.5).strokeBorder(Look.title, lineWidth: 1.8).frame(height: 14)
                HStack(spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 1.5).fill(index == 1 ? Look.orange : Look.title)
                    }
                }
                .frame(height: 5)
            }
            .frame(width: 25)
            Text("Feedline").font(.system(size: 18, weight: .medium)).tracking(0.3).foregroundStyle(Look.title)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Feedline")
    }
}

/// A back-lit panel button.
struct Keycap: View {
    enum Light { case empty, off, white, red, green, yellow }
    var light: Light
    var pressed = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5).fill(.black).padding(-1.5)
            RoundedRectangle(cornerRadius: 4)
                .fill(LinearGradient(colors: bezel, startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 3)
                .fill(RadialGradient(colors: cap, center: .center, startRadius: 4, endRadius: 36))
                .padding(3)
            Circle().strokeBorder(.white.opacity(isDark ? 0.05 : 0.35), lineWidth: 1).padding(6)
            RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(isDark ? 0.05 : 0.30), lineWidth: 0.5).padding(3)
        }
        .brightness(pressed ? -0.10 : 0)
        .shadow(color: glow, radius: 8)
    }

    private var isDark: Bool { light == .empty || light == .off }

    private var bezel: [Color] {
        switch light {
        case .empty, .off: [Color(white: 0.42), Color(white: 0.27)]
        case .white: [Color(white: 0.80), Color(white: 0.55)]
        case .red: [Color(red: 0.86, green: 0.36, blue: 0.33), Color(red: 0.60, green: 0.10, blue: 0.08)]
        case .green: [Color(red: 0.60, green: 0.84, blue: 0.48), Color(red: 0.22, green: 0.52, blue: 0.12)]
        case .yellow: [Color(red: 0.93, green: 0.84, blue: 0.46), Color(red: 0.64, green: 0.50, blue: 0.08)]
        }
    }

    private var cap: [Color] {
        switch light {
        case .empty, .off: [Color(white: 0.35), Color(white: 0.29)]
        case .white: [Color(white: 0.96), Color(white: 0.80)]
        case .red: [Color(red: 1, green: 0.36, blue: 0.31), Color(red: 0.95, green: 0.11, blue: 0.08)]
        case .green: [Color(red: 0.55, green: 0.96, blue: 0.33), Color(red: 0.30, green: 0.76, blue: 0.12)]
        case .yellow: [Color(red: 1, green: 0.93, blue: 0.42), Color(red: 0.97, green: 0.76, blue: 0.07)]
        }
    }

    private var glow: Color {
        switch light {
        case .red: Look.red.opacity(0.65)
        case .green: Look.green.opacity(0.5)
        case .yellow: Look.yellow.opacity(0.45)
        default: .clear
        }
    }
}

struct PanelKey: View {
    static let size: CGFloat = 52
    let label: String
    var light = Keycap.Light.white
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    /// Small enough that the longest word fits on one line.
    private var size: CGFloat {
        let longest = label.split(separator: " ").map(\.count).max() ?? 0
        return min(10.5, max(7, 74 / CGFloat(max(longest, 1))))
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: size, weight: .bold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .foregroundStyle(isEnabled && light != .off ? .black.opacity(0.86) : .black.opacity(0.42))
                .padding(5)
        }
        .buttonStyle(CapStyle(light: isEnabled ? light : .off))
    }

    private struct CapStyle: ButtonStyle {
        let light: Keycap.Light
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .frame(width: PanelKey.size, height: PanelKey.size)
                .background(Keycap(light: light, pressed: configuration.isPressed))
                .contentShape(Rectangle())
        }
    }
}

/// A recessed group of keys with its name above.
struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(Look.body).foregroundStyle(Look.dim).padding(.leading, 8)
            content
                .padding(11)
                .background(RoundedRectangle(cornerRadius: 5).fill(Look.well))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.black.opacity(0.5)))
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.06)).frame(height: 1).padding(.horizontal, 4).offset(y: 1) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Orange digits in a black window.
struct Readout: View {
    let text: String
    var width: CGFloat = 52
    var isLit = true

    var body: some View {
        Text(text)
            .font(.system(size: 14).monospacedDigit())
            .foregroundStyle(isLit ? Look.orange : Look.dim)
            .frame(width: width, height: 26)
            .background(RoundedRectangle(cornerRadius: 3).fill(.black))
    }
}

struct TextKeyStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Look.body)
            .foregroundStyle(isEnabled ? Look.title : Look.dim.opacity(0.6))
            .padding(.horizontal, 14)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color(white: configuration.isPressed ? 0.15 : 0.21)))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.7)))
            .contentShape(Rectangle())
    }
}

/// A row of joined tabs; the chosen one is orange.
struct TabStrip<Item: Hashable>: View {
    let items: [(Item, String)]
    @Binding var selection: Item

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                let isOn = items[index].0 == selection
                Button { selection = items[index].0 } label: {
                    Text(items[index].1)
                        .font(Look.body)
                        .foregroundStyle(isOn ? Look.orange : Look.text)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(isOn ? Look.field : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                if index < items.count - 1 { Rectangle().fill(.black.opacity(0.7)).frame(width: 1) }
            }
        }
        .frame(height: 24)
        .background(LinearGradient(colors: [Color(white: 0.25), Color(white: 0.20)], startPoint: .top, endPoint: .bottom))
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(.black.opacity(0.75)))
    }
}

/// A named section in the right-hand column.
struct Palette<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Look.title)
            VStack(spacing: 0) {
                Rectangle().fill(.black.opacity(0.7)).frame(height: 1)
                Rectangle().fill(.white.opacity(0.06)).frame(height: 1)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Row<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 10) {
            Text("\(title):").font(Look.body).foregroundStyle(Look.dim).frame(width: 66, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 24)
    }
}

struct Dropdown<Value: Hashable>: View {
    let label: String
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        Menu {
            Picker(label, selection: $selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack {
                Text(options.first { $0.0 == selection }?.1 ?? "").font(Look.body).foregroundStyle(Look.title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "arrowtriangle.down.fill").font(.system(size: 6)).foregroundStyle(Look.text)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 3).fill(Look.field))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.6)))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel(label)
        .accessibilityValue(options.first { $0.0 == selection }?.1 ?? "")
    }
}
