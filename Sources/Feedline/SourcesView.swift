import AVFoundation
import FeedlineCore
@preconcurrency import ScreenCaptureKit
import SwiftUI

/// Everything available on the left, the sources in use on the right.
struct SourcesView: View {
    @State private var library = Library()

    var body: some View {
        HStack(spacing: 0) {
            LibraryView(library: library).frame(width: 268)
            Rectangle().fill(.black).frame(width: 1)
            SlotGrid()
        }
        .task {
            while !Task.isCancelled {
                await library.reload()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onDisappear { library.select(nil) }
    }
}

struct LibraryItem: Identifiable, Hashable {
    let kind: SourceKind
    let name: String
    var id: SourceKind { kind }
}

@MainActor @Observable
final class Library {
    enum Group: String, CaseIterable {
        case screens = "Displays", syphon = "Syphon", windows = "Windows", cameras = "Cameras", ndi = "NDI", patterns = "Test Patterns"

        var symbol: String {
            switch self {
            case .screens: "display"
            case .syphon: "square.3.layers.3d"
            case .windows: "macwindow"
            case .cameras: "video.fill"
            case .ndi: "network"
            case .patterns: "tv"
            }
        }
    }

    var items: [Group: [LibraryItem]] = [:]
    var needsScreenAccess = false
    var needsCameraAccess = false
    var hasAskedForScreen = false
    private(set) var selected: LibraryItem?
    private(set) var preview: VideoSource?

    func select(_ item: LibraryItem?) {
        guard item != selected else { return }
        preview?.stop()
        preview = nil
        selected = item
        // An extra display only exists once it is added, so there is nothing to look at yet.
        guard let item, item.kind != .extraDisplay else { return }
        preview = VideoSource.make(item.kind)
        preview?.refresh()
    }

    /// NDI names look like "MACHINE.LOCAL (Program - Output)".
    private static func shortName(_ name: String) -> String {
        guard let open = name.firstIndex(of: "("), name.hasSuffix(")") else { return name }
        return String(name[name.index(after: open)...].dropLast())
    }

    func reload() async {
        var found: [Group: [LibraryItem]] = [.patterns: [LibraryItem(kind: .bars, name: "Bars")]]
        found[.syphon] = SyphonSource.servers().map {
            LibraryItem(kind: .syphon(app: $0.app, name: $0.name), name: $0.name.isEmpty || $0.name == $0.app ? $0.app : "\($0.app) \($0.name)")
        }
        needsCameraAccess = AVCaptureDevice.authorizationStatus(for: .video) != .authorized
        if !needsCameraAccess { found[.cameras] = CameraSource.devices().map { LibraryItem(kind: .camera(id: $0.uniqueID), name: $0.localizedName) } }
        found[.ndi] = (NDIRuntime.shared?.sources() ?? []).map { LibraryItem(kind: .ndi(name: $0), name: Self.shortName($0)) }
        needsScreenAccess = !CGPreflightScreenCaptureAccess()
        if !needsScreenAccess, let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) {
            found[.screens] = content.displays.filter { CGDisplayVendorNumber($0.displayID) != ExtraDisplay.vendor }.map { display in
                let screen = NSScreen.screens.first { $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == display.displayID }
                return LibraryItem(kind: .display(id: display.displayID), name: screen?.localizedName ?? "Display \(display.displayID)")
            } + [LibraryItem(kind: .extraDisplay, name: "Extra Display")]

            var seen = Set<SourceKind>()
            found[.windows] = content.windows.compactMap { window -> LibraryItem? in
                guard window.windowLayer == 0, window.frame.width > 200, window.frame.height > 120, let app = window.owningApplication,
                      app.processID != getpid(), !app.bundleIdentifier.isEmpty, let title = window.title, !title.isEmpty else { return nil }
                let name = title == app.applicationName ? title : "\(app.applicationName) – \(title)"
                return LibraryItem(kind: .window(bundle: app.bundleIdentifier, title: title), name: name)
            }
            .filter { seen.insert($0.kind).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        if items != found { items = found }
        preview?.refresh()
    }
}

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    let library: Library
    @State private var closed: Set<Library.Group> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Library").font(Look.body).foregroundStyle(Look.dim).padding(12)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Library.Group.allCases, id: \.self) { group in section(group) }
                }
                .padding(.horizontal, 8)
            }
            Rectangle().fill(.black).frame(height: 1)
            HStack {
                Text("Preview").font(Look.body).foregroundStyle(Look.dim)
                Spacer()
                Button("Add") { add(library.selected) }
                    .buttonStyle(TextKeyStyle())
                    .disabled(library.selected == nil)
            }
            .padding(12)
            let preview = library.preview
            Monitor(rate: 30) { preview?.frame(at: HostTime.now / 33_333_333 * 33_333_333) }
                .id(library.selected?.id)
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(Rectangle().strokeBorder(Color(white: 0.30), lineWidth: 0.5))
                .padding([.horizontal, .bottom], 12)
        }
        .background(Look.side)
    }

    @ViewBuilder private func section(_ group: Library.Group) -> some View {
        let isOpen = !closed.contains(group)
        Button { if isOpen { closed.insert(group) } else { closed.remove(group) } } label: {
            HStack(spacing: 7) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(Look.dim).frame(width: 10)
                Image(systemName: group.symbol).font(.system(size: 11)).foregroundStyle(Look.orange).frame(width: 18)
                Text(group.rawValue).font(Look.body).foregroundStyle(Look.title)
                Spacer()
            }
            .frame(height: 25)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if isOpen {
            if (group == .screens || group == .windows) && library.needsScreenAccess {
                Button("Allow Screen Recording…") { allowScreen() }.buttonStyle(TextKeyStyle()).padding(.leading, 35).padding(.vertical, 4)
            } else if group == .cameras && library.needsCameraAccess {
                Button("Allow Cameras…") { allowCamera() }.buttonStyle(TextKeyStyle()).padding(.leading, 35).padding(.vertical, 4)
            } else if group == .ndi && NDIRuntime.shared == nil {
                Text("No program with NDI found").font(.system(size: 11)).foregroundStyle(Look.dim).padding(.leading, 37).frame(height: 22)
            }
            ForEach(library.items[group] ?? []) { item in row(item) }
        }
    }

    private func row(_ item: LibraryItem) -> some View {
        let isSelected = library.selected == item
        return Text(item.name)
            .font(Look.body)
            .foregroundStyle(isSelected ? Look.orange : Look.text)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.leading, 37)
            .frame(maxWidth: .infinity, minHeight: 23, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 3).fill(isSelected ? Look.field : .clear))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { add(item) }
            .simultaneousGesture(TapGesture().onEnded { library.select(item) })
            .accessibilityAddTraits(.isButton)
            .help(item.name)
    }

    private func add(_ item: LibraryItem?) {
        guard let item else { return }
        model.add(name: item.name, kind: item.kind)
    }

    private func allowScreen() {
        // The first request brings up the macOS prompt, which System Settings would cover.
        if library.hasAskedForScreen {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        } else {
            library.hasAskedForScreen = true
            CGRequestScreenCaptureAccess()
        }
    }

    private func allowCamera() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { _ in }
        } else {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
        }
    }
}

/// The sources in use, in the order of their keys.
struct SlotGrid: View {
    @Environment(AppModel.self) private var model
    @State private var selected: UUID?
    @State private var renaming: SourceItem?
    @State private var name = ""
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 18), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Sources").font(Look.body).foregroundStyle(Look.dim).padding(12)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(0..<AppModel.slots, id: \.self) { index in slot(index) }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 6)
            }
            Rectangle().fill(.black).frame(height: 1)
            HStack(spacing: 10) {
                Spacer()
                Button("Rename…") { if let item = current { name = item.name; renaming = item } }
                Button("Remove") { if let item = current { model.remove(item); selected = nil } }
            }
            .buttonStyle(TextKeyStyle())
            .disabled(current == nil)
            .padding(12)
        }
        .alert("Rename Source", isPresented: Binding { renaming != nil } set: { if !$0 { renaming = nil } }) {
            TextField("Name", text: $name)
            Button("Rename") { if let item = renaming { model.rename(item, to: name) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var current: SourceItem? { model.sources.first { $0.id == selected } }

    @ViewBuilder private func slot(_ index: Int) -> some View {
        let item = index < model.sources.count ? model.sources[index] : nil
        let isSelected = item != nil && item?.id == selected
        VStack(spacing: 6) {
            Group {
                if let item {
                    let source = item.source
                    Monitor(rate: 15) { source.frame(at: HostTime.now / 66_666_667 * 66_666_667) }.id(item.id)
                } else {
                    Look.well
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(isSelected ? Look.orange : .black.opacity(0.6), lineWidth: isSelected ? 2 : 1))
            HStack(spacing: 8) {
                Text(String(format: "%02d", index + 1))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Look.dim)
                    .padding(.horizontal, 4)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color(white: 0.30)))
                Text(item?.name ?? "").font(Look.body).foregroundStyle(isSelected ? Look.orange : Look.text).lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { selected = item?.id }
        .modifier(Movable(item: item))
    }

    private struct Movable: ViewModifier {
        @Environment(AppModel.self) private var model
        let item: SourceItem?

        func body(content: Content) -> some View {
            if let item {
                content.draggable(item.id.uuidString).dropDestination(for: String.self) { ids, _ in
                    guard let id = ids.first.flatMap(UUID.init) else { return false }
                    model.move(id, before: item)
                    return true
                }
            } else {
                content
            }
        }
    }
}
