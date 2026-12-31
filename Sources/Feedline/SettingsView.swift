import FeedlineCore
import SwiftUI

/// What is set up once and belongs to this Mac, laid out like the settings of ATEM Software Control.
struct SettingsView: View {
    enum Tab: String, CaseIterable { case general = "General", sound = "Sound", network = "Network", remote = "Remote" }
    @Environment(AppModel.self) private var model
    @State var tab = Tab.general

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button { tab = item } label: {
                        Text(item.rawValue)
                            .font(.system(size: 12, weight: tab == item ? .semibold : .regular))
                            .foregroundStyle(tab == item ? Look.title : Look.text)
                            .padding(.horizontal, 10)
                            .frame(height: 38)
                            .overlay(alignment: .bottom) { if tab == item { Rectangle().fill(Look.orange).frame(height: 2) } }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                    .padding(.trailing, 26)
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [Color(white: 0.11), Look.window], startPoint: .top, endPoint: .bottom))
            Rectangle().fill(.black.opacity(0.6)).frame(height: 1)
            Group {
                switch tab {
                case .general: GeneralSettings()
                case .sound: SoundSettings()
                case .network: NetworkSettings()
                case .remote: RemoteSettings()
                }
            }
            .padding(.horizontal, 30)
            .padding(.top, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 720, height: 500)
        .background(Look.window)
        .background(TitleBar())
        .focusEffectDisabled()
        .preferredColorScheme(.dark)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsSection(title: "Sources") {
            SettingsLine("Keys") {
                Checkbox(title: "Allow the same source on several keys", isOn: Binding { model.allowsDuplicates } set: { model.allowsDuplicates = $0 })
            }
        }
    }
}

private struct SoundSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsSection(title: "Monitoring") {
            SettingsLine("Listen on") {
                Dropdown(label: "Listen on", options: model.monitorDevices, selection: Binding { model.monitorDevice } set: { model.monitorDevice = $0 }).frame(width: 280)
            }
        }
    }
}

private struct NetworkSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        SettingsSection(title: "Network") {
            SettingsLine("Video to the bridges") {
                Dropdown(label: "Video to the bridges", options: model.networks(model.adapter, none: "Automatic"), selection: Binding { model.adapter } set: { model.adapter = $0 }).frame(width: 280)
            }
            SettingsLine("Remote control") {
                Dropdown(label: "Remote control", options: model.networks(model.remote.adapter, none: "All networks"), selection: Binding { model.remote.adapter } set: { model.remote.adapter = $0 }).frame(width: 280)
            }
        }
    }
}

/// A heading on the left and lines below it.
struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Look.title)
            VStack(alignment: .leading, spacing: 9) { content }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The names end where the controls begin.
struct SettingsLine<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        HStack(spacing: 10) {
            Text("\(title):").font(Look.body).foregroundStyle(Look.text).frame(width: 170, alignment: .trailing)
            content
        }
        .frame(minHeight: 24)
    }
}

struct SettingsDivider: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.black.opacity(0.5)).frame(height: 1)
            Rectangle().fill(.white.opacity(0.06)).frame(height: 1)
        }
        .padding(.vertical, 18)
    }
}

struct Checkbox: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2).fill(Look.field).frame(width: 14, height: 14)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(.black.opacity(0.7)))
                    .overlay { if isOn { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Look.orange) } }
                Text(title).font(Look.body).foregroundStyle(Look.title)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(title, isOn: $isOn) }
    }
}

/// Makes the title bar of a window black.
private struct TitleBar: NSViewRepresentable {
    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.titlebarAppearsTransparent = true
            window.backgroundColor = .black
            window.title = "Settings"
        }
    }

    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { if view.window?.title != "Settings" { view.window?.title = "Settings" } }
}
