import AVFoundation
import FeedlineCore
@preconcurrency import ScreenCaptureKit
import SwiftUI

/// Everything available on the left, the sources in use on the right.
struct SourcesView: View {
    @Environment(AppModel.self) private var model
    @State private var library = Library()

    var body: some View {
        HStack(spacing: 0) {
            LibraryView(library: library).frame(width: 268)
            Rectangle().fill(.black).frame(width: 1)
            SlotGrid(library: library)
        }
        .alert("Picture", isPresented: Binding { library.problem != nil } set: { if !$0 { library.problem = nil } }) {
            Button("OK") {}
        } message: {
            Text(library.problem ?? "")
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

struct LibraryItem: Identifiable, Hashable, Codable {
    let kind: SourceKind
    let name: String
    var id: SourceKind { kind }

    /// How an item travels while it is dragged.
    var token: String { "library:" + ((try? JSONEncoder().encode(self))?.base64EncodedString() ?? "") }

    init(kind: SourceKind, name: String) { self.kind = kind; self.name = name }

    init?(token: String) {
        guard token.hasPrefix("library:"), let data = Data(base64Encoded: String(token.dropFirst(8))),
              let item = try? JSONDecoder().decode(LibraryItem.self, from: data) else { return nil }
        self = item
    }
}

/// What can be dropped on a key: a picture file, or something from this page.
enum Dropped: Transferable {
    case file(URL), token(String)
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (url: URL) in Dropped.file(url) })
        ProxyRepresentation(importing: { (text: String) in Dropped.token(text) })
    }
}

@MainActor @Observable
final class Library {
    enum Group: String, CaseIterable {
        case multiviews = "Multiviews", screens = "Displays", syphon = "Syphon", ndi = "NDI", cameras = "Cameras", pictures = "Pictures", texts = "Texts and Countdowns", patterns = "Test Patterns", windows = "Windows"

        var symbol: String {
            switch self {
            case .multiviews: "rectangle.3.group.fill"
            case .screens: "display"
            case .syphon: "square.3.layers.3d"
            case .windows: "macwindow"
            case .cameras: "video.fill"
            case .ndi: "network"
            case .pictures: "photo"
            case .texts: "textformat"
            case .patterns: "tv"
            }
        }
    }

    var items: [Group: [LibraryItem]] = [:]
    var needsScreenAccess = false
    var needsCameraAccess = false
    var hasAskedForScreen = false
    var problem: String?
    private(set) var selected: LibraryItem?
    private(set) var preview: VideoSource?

    func select(_ item: LibraryItem?, tiles: [MultiviewSource.Tile]? = nil) {
        guard item != selected else { return }
        preview?.stop()
        preview = nil
        selected = item
        // An extra display only exists once it is added, so there is nothing to look at yet.
        guard let item, item.kind != .extraDisplay else { return }
        preview = VideoSource.make(item.kind)
        preview?.refresh()
        if let tiles { (preview as? MultiviewSource)?.update(tiles) }
    }

    private static func pictures() -> [LibraryItem] {
        Pictures.shared.list().map { LibraryItem(kind: .picture(file: $0), name: Pictures.title($0)) }
    }

    /// Copies pictures into the library and returns them. What can't be read is told to the user.
    @discardableResult func addPictures(_ urls: [URL]) -> [LibraryItem] {
        var added: [LibraryItem] = []
        for url in urls {
            do {
                let file = try Pictures.shared.add(url)
                added.append(LibraryItem(kind: .picture(file: file), name: Pictures.title(file)))
            } catch {
                problem = error.localizedDescription
            }
        }
        items[.pictures] = Self.pictures()
        if let last = added.last { select(last) }
        return added
    }

    func deletePicture(_ item: LibraryItem) {
        guard case .picture(let file) = item.kind else { return }
        if selected == item { select(nil) }
        do { try Pictures.shared.remove(file) } catch { problem = error.localizedDescription }
        items[.pictures] = Self.pictures()
    }

    /// NDI names look like "MACHINE.LOCAL (Program - Output)".
    private static func shortName(_ name: String) -> String {
        guard let open = name.firstIndex(of: "("), name.hasSuffix(")") else { return name }
        return String(name[name.index(after: open)...].dropLast())
    }

    func reload() async {
        var found: [Group: [LibraryItem]] = [
            .patterns: [LibraryItem(kind: .bars, name: "Bars"), LibraryItem(kind: .sync, name: "Sync")] + Pattern.allCases.map { LibraryItem(kind: .pattern($0), name: $0.title) },
            .pictures: Self.pictures(),
        ]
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
                    ForEach(Library.Group.allCases, id: \.self) { group in
                        if group != .multiviews || !model.layouts.isEmpty { section(group) }
                    }
                }
                .padding(.horizontal, 8)
            }
            Rectangle().fill(.black).frame(height: 1)
            HStack {
                Text("Preview").font(Look.body).foregroundStyle(Look.dim)
                Spacer()
                Button("Add") { add(library.selected) }
                    .buttonStyle(TextKeyStyle())
                    .disabled(library.selected.map { model.isTaken($0.kind) } ?? true)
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
        .dropDestination(for: URL.self) { urls, _ in !library.addPictures(urls.filter(\.isFileURL)).isEmpty }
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
            ForEach(items(group)) { item in
                if group == .pictures {
                    row(item).contextMenu {
                        Button("Move to Trash") { library.deletePicture(item) }
                            .disabled(model.sources.contains { $0.kind == item.kind })
                    }
                } else if let card = model.text(of: item.kind) {
                    row(item).contextMenu {
                        Button("Edit Text…") { model.editingText = card }
                        Button("Delete") { library.select(nil); model.deleteText(card) }
                            .disabled(model.sources.contains { $0.kind == item.kind })
                    }
                } else {
                    row(item)
                }
            }
            if group == .texts {
                Button("New Text…") { model.newText() }.buttonStyle(TextKeyStyle()).padding(.leading, 35).padding(.vertical, 4)
                    .disabled(model.sources.count >= AppModel.slots)
            }
            if group == .pictures {
                Button("Add Pictures…") { choosePictures() }.buttonStyle(TextKeyStyle()).padding(.leading, 35).padding(.vertical, 4)
            }
        }
    }

    private func items(_ group: Library.Group) -> [LibraryItem] {
        if group == .multiviews { return model.layouts.map { LibraryItem(kind: .multiview(id: $0.id), name: $0.name) } }
        if group == .texts { return model.texts.map { LibraryItem(kind: .text(id: $0.id), name: $0.name) } }
        return library.items[group] ?? []
    }

    @ViewBuilder private func row(_ item: LibraryItem) -> some View {
        let isSelected = library.selected == item
        let isTaken = model.isTaken(item.kind)
        let row = Text(item.name)
            .font(Look.body)
            .foregroundStyle((isSelected ? Look.orange : Look.text).opacity(isTaken ? 0.4 : 1))
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.leading, 37)
            .frame(maxWidth: .infinity, minHeight: 23, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 3).fill(isSelected ? Look.field : .clear))
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { add(item) }
            .simultaneousGesture(TapGesture().onEnded {
                library.select(item, tiles: model.layout(of: item.kind).map(model.tiles))
                (library.preview as? TextSource)?.update(model.text(of: item.kind))
            })
            .accessibilityAddTraits(.isButton)
            .help(isTaken ? "\(item.name) is on a key already" : item.name)
        if isTaken { row } else {
            row.draggable(item.token) { Text(item.name).font(Look.body).foregroundStyle(Look.title).padding(6).background(Look.field) }
        }
    }

    private func add(_ item: LibraryItem?) {
        guard let item else { return }
        model.add(name: item.name, kind: item.kind)
    }

    private func choosePictures() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.begin { if $0 == .OK { library.addPictures(panel.urls) } }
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
    let library: Library
    @State private var selected: UUID?
    /// The window something is being dragged over.
    @State private var target: Int?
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
                if let item = current, let card = model.text(of: item.kind) {
                    if card.style == .timer {
                        Button(card.started == nil ? "Start Timer" : "Reset Timer") { model.runTimer(item, card.started == nil) }
                    }
                    Button("Edit Text…") { model.editingText = card }
                }
                Button("Rename…") { model.renaming = current }
                Button("Remove") { if let item = current { model.remove(item); selected = nil } }
            }
            .buttonStyle(TextKeyStyle())
            .disabled(current == nil)
            .padding(12)
        }
    }

    private var current: SourceItem? { model.sources.first { $0.id == selected } }

    @ViewBuilder private func slot(_ index: Int) -> some View {
        let item = model.source(at: index)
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
            .overlay { if target == index { RoundedRectangle(cornerRadius: 5).strokeBorder(Look.orange, lineWidth: 3).padding(-3) } }
            HStack(spacing: 8) {
                Text(String(format: "%02d", index + 1))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Look.dim)
                    .padding(.horizontal, 4)
                    .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Color(white: 0.30)))
                Text(item?.name ?? "").font(Look.body).foregroundStyle(isSelected ? Look.orange : Look.text).lineLimit(1)
                Spacer(minLength: 0)
                if let item, item.kind.isAudible, model.monitorDevice != nil { ListenKey(item: item) }
                if let item, item.kind.carriesSound { SoundKey(item: item) }
            }
            .frame(height: 18)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.renaming = item }
        .simultaneousGesture(TapGesture().onEnded { selected = item?.id })
        .contextMenu {
            if let item {
                SourceMenu(item: item)
                Divider()
                Button("Remove") { model.remove(item) }
            }
        }
        .modifier(Movable(library: library, item: item, key: index) { isOver in
            if isOver { target = index } else if target == index { target = nil }
        })
        // On top of all that, so that moving the fader never drags the source.
        .overlay {
            if let item, item.kind.carriesSound {
                GeometryReader { area in
                    SoundFader(item: item)
                        .frame(height: max(area.size.width * 9 / 16 - 12, 20))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(6)
                }
            }
        }
    }

    /// Drag a source to put it on another key.
    /// Something from the library replaces what is there.
    private struct Movable: ViewModifier {
        @Environment(AppModel.self) private var model
        let library: Library, item: SourceItem?, key: Int
        let isTargeted: (Bool) -> Void

        func body(content: Content) -> some View {
            let target = content
                .dropDestination(for: Dropped.self) { dropped, _ in
                    let files = dropped.compactMap { if case .file(let url) = $0, url.isFileURL { url } else { nil } }
                    if !files.isEmpty {
                        // The first one goes here, the others on the next free keys.
                        let added = library.addPictures(files)
                        for (index, picture) in added.enumerated() {
                            if index == 0 { model.put(name: picture.name, kind: picture.kind, at: key) } else { model.add(name: picture.name, kind: picture.kind) }
                        }
                        return !added.isEmpty
                    }
                    guard case .token(let token)? = dropped.first else { return false }
                    if let new = LibraryItem(token: token) {
                        guard !model.isTaken(new.kind) else { return false }
                        model.put(name: new.name, kind: new.kind, at: key)
                    } else {
                        guard let id = UUID(uuidString: token) else { return false }
                        model.move(id, to: key)
                    }
                    return true
                } isTargeted: { isTargeted($0) }
            if let item { target.draggable(item.id.uuidString) { DragStill(item: item) } } else { target }
        }
    }
}

/// What hangs on the pointer while a source is dragged. Live pictures can't be drawn there, so it's a still.
struct DragStill: View {
    let item: SourceItem

    var body: some View {
        Group {
            if let image = Snapshot.image(of: item.source.frame(at: HostTime.now)) {
                Image(decorative: image, scale: 1).resizable()
            } else {
                Color.black
            }
        }
        .frame(width: 192, height: 108)
        .overlay(alignment: .bottom) {
            Text(item.name).font(.system(size: 10, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                .padding(.horizontal, 7).padding(.vertical, 2).background(.black.opacity(0.72)).padding(5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 3))
        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Look.orange, lineWidth: 2))
    }
}
