import FeedlineCore
import Observation
import SwiftUI

/// The layout being worked on. Bridges keep showing the saved one until it is saved.
@MainActor @Observable
final class MultiviewEditor {
    private(set) var draft: MultiviewLayout?
    private var original: MultiviewLayout?
    var selection: UUID?
    @ObservationIgnored let preview = MultiviewSource(id: UUID())
    private var past: [MultiviewLayout] = []
    private var future: [MultiviewLayout] = []

    var hasChanges: Bool { draft != original }
    var isNew: Bool { draft != nil && original == nil }
    var box: MultiviewLayout.Box? { draft?.boxes.first { $0.id == selection } }

    /// Opens a saved layout, or a new one that has not been saved yet.
    func open(_ layout: MultiviewLayout?, isNew: Bool = false) {
        draft = layout
        original = isNew ? nil : layout
        past = []
        future = []
        if !(layout?.boxes.contains { $0.id == selection } ?? false) { selection = nil }
    }

    func saved() { original = draft }

    /// Remembers where things are, so that the next change can be undone.
    func mark() {
        guard let draft, past.last != draft else { return }
        past = (past + [draft]).suffix(100)
        future = []
    }

    func change(_ edit: (inout MultiviewLayout) -> Void) {
        guard var next = draft else { return }
        edit(&next)
        if next != draft { draft = next }
    }

    func undo() {
        while let last = past.popLast() {
            guard last != draft else { continue }
            if let draft { future.append(draft) }
            draft = last
            return
        }
    }

    func redo() {
        guard let next = future.popLast() else { return }
        if let draft { past.append(draft) }
        draft = next
    }

    /// Goes back to the saved layout. This can be undone too.
    func revert() {
        guard let original else { return }
        mark()
        draft = original
    }
}

extension MultiviewLayout.Content {
    /// For dragging from the list onto the picture.
    var token: String {
        switch self {
        case .source(let id): "source:\(id.uuidString)"
        case .program(let id): "program:\(id)"
        }
    }

    init?(token: String) {
        if token.hasPrefix("source:"), let id = UUID(uuidString: String(token.dropFirst(7))) { self = .source(id) }
        else if token.hasPrefix("program:") { self = .program(String(token.dropFirst(8))) }
        else { return nil }
    }
}

struct MultiviewPage: View {
    @Environment(AppModel.self) private var model
    /// What to do once the question about unsaved changes is answered.
    @State private var next: (() -> Void)?
    @State private var isDeleting = false

    var body: some View {
        let editor = model.editor
        HStack(spacing: 0) {
            LayoutList(open: open, delete: { isDeleting = true }).frame(width: 268)
            Rectangle().fill(.black).frame(width: 1)
            if editor.draft != nil {
                VStack(spacing: 0) {
                    LayoutCanvas()
                        .padding(28)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Rectangle().fill(.black).frame(height: 1)
                    LayoutBar()
                }
                Rectangle().fill(.black).frame(width: 1)
                LayoutInspector().frame(width: 262)
            } else {
                VStack(spacing: 14) {
                    Text("Several sources in one picture").font(.system(size: 13)).foregroundStyle(Look.dim)
                    TemplateGrid { template in open(model.newLayout(template), true) }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            if editor.draft == nil, let first = model.layouts.first { editor.open(first) }
            model.updateActivity()
        }
        .onChange(of: editor.draft) { old, new in
            // Moving a box needs less than showing other sources.
            if old?.boxes.map(\.content) != new?.boxes.map(\.content) { model.updateActivity() } else { model.syncMultiviews() }
        }
        .alert("Save the changes to “\(editor.draft?.name ?? "")”?", isPresented: Binding { next != nil } set: { if !$0 { next = nil } }) {
            Button("Save") { let go = next; model.saveDraft(); go?() }
            Button("Don't Save", role: .destructive) { next?() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete “\(editor.draft?.name ?? "")”?", isPresented: $isDeleting) {
            Button("Delete", role: .destructive) {
                if let draft = editor.draft { model.deleteLayout(draft) }
                editor.open(model.layouts.first)
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func open(_ layout: MultiviewLayout, _ isNew: Bool) {
        let go = { model.editor.open(layout, isNew: isNew) }
        if model.editor.hasChanges { next = go } else { go() }
    }
}

extension AppModel {
    func saveDraft() {
        guard let draft = editor.draft else { return }
        saveLayout(draft)
        editor.saved()
    }

    /// A template filled with the sources in the order of their keys.
    func newLayout(_ template: MultiviewLayout.Template) -> MultiviewLayout {
        var layout = MultiviewLayout(name: freeName("Multiview"), boxes: template.boxes)
        var contents = sources.filter { self.layout(of: $0.kind) == nil }.map { MultiviewLayout.Content.source($0.id) }
        if template == .twoAndEight || template == .oneAndFive { contents.insert(contentsOf: bridges.prefix(template == .oneAndFive ? 1 : 2).map { .program($0.id) }, at: 0) }
        for (index, content) in contents.prefix(layout.boxes.count).enumerated() { layout.boxes[index].content = content }
        return layout
    }

    func freeName(_ name: String) -> String {
        let taken = Set(layouts.map(\.name))
        return (1...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) } ?? name
    }
}

// MARK: List

private struct LayoutList: View {
    @Environment(AppModel.self) private var model
    let open: (MultiviewLayout, Bool) -> Void
    let delete: () -> Void
    @State private var isChoosing = false

    var body: some View {
        let editor = model.editor
        VStack(alignment: .leading, spacing: 0) {
            Text("Layouts").font(Look.body).foregroundStyle(Look.dim).padding(12)
            ScrollView {
                VStack(spacing: 1) {
                    if editor.isNew, let draft = editor.draft { row(draft, isNew: true) }
                    ForEach(model.layouts) { row($0, isNew: false) }
                }
                .padding(.horizontal, 8)
            }
            .frame(maxHeight: 210)
            HStack(spacing: 8) {
                Button("New…") { isChoosing = true }
                    .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
                        TemplateGrid(columns: 2) { template in isChoosing = false; open(model.newLayout(template), true) }.padding(14).background(Look.side)
                    }
                Button("Copy") {
                    guard var copy = editor.draft else { return }
                    copy.id = UUID()
                    copy.name = model.freeName(copy.name)
                    open(copy, true)
                }
                .disabled(editor.draft == nil)
                Button("Delete", action: delete).disabled(editor.draft.map { model.isOnAir($0) } ?? true)
            }
            .buttonStyle(TextKeyStyle())
            .padding(12)
            Rectangle().fill(.black).frame(height: 1)
            Text("Sources").font(Look.body).foregroundStyle(Look.dim).padding(12)
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(model.sources.filter { model.layout(of: $0.kind) == nil }) { item in
                        content(.source(item.id), item.name, "rectangle.fill")
                    }
                    ForEach(model.bridges) { bridge in content(.program(bridge.id), bridge.name, "dot.radiowaves.left.and.right") }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Look.side)
    }

    private func row(_ layout: MultiviewLayout, isNew: Bool) -> some View {
        let isOpen = model.editor.draft?.id == layout.id
        return Button { if !isOpen { open(layout, false) } } label: {
            HStack(spacing: 9) {
                Miniature(boxes: isOpen ? model.editor.draft?.boxes ?? [] : layout.boxes, color: isOpen ? Look.orange : Look.text).frame(width: 40, height: 22.5)
                Text((isOpen ? model.editor.draft?.name : nil) ?? layout.name).font(Look.body).foregroundStyle(isOpen ? Look.orange : Look.title).lineLimit(1)
                Spacer(minLength: 0)
                if isOpen && model.editor.hasChanges { Circle().fill(Look.orange).frame(width: 6, height: 6).help("Not saved yet") }
                if model.isOnAir(layout) { Circle().fill(Look.red).frame(width: 8, height: 8).shadow(color: Look.red.opacity(0.8), radius: 3).help("On air") }
            }
            .padding(.horizontal, 9)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 3).fill(isOpen ? Look.field : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private func content(_ content: MultiviewLayout.Content, _ name: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(Look.orange).frame(width: 18)
            Text(name).font(Look.body).foregroundStyle(Look.text).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .frame(height: 25)
        .contentShape(Rectangle())
        .draggable(content.token) { Text(name).font(Look.body).padding(6).background(Look.field) }
        .onTapGesture(count: 2) { model.editor.put(content) }
        .help("Drag onto the picture")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.editor.put(content) }
    }
}

extension MultiviewEditor {
    /// Fills the selected box, the first empty one, or a new one.
    func put(_ content: MultiviewLayout.Content) {
        mark()
        change { layout in
            if let index = layout.boxes.firstIndex(where: { $0.id == selection }) ?? layout.boxes.firstIndex(where: { $0.content == nil }) {
                layout.boxes[index].content = content
            } else {
                let box = MultiviewLayout.Box(x: 720, y: 405, width: 480, height: 270, content: content)
                layout.boxes.append(box)
                selection = box.id
            }
        }
    }

    func drop(_ content: MultiviewLayout.Content, x: Int, y: Int) {
        mark()
        change { layout in
            if let top = layout.stack.last(where: { $0.rect.contains(CGPoint(x: x, y: y)) }), let index = layout.boxes.firstIndex(where: { $0.id == top.id }) {
                layout.boxes[index].content = content
                selection = layout.boxes[index].id
            } else {
                let box = MultiviewLayout.Box(x: x - 240, y: y - 135, width: 480, height: 270, content: content).inside
                layout.boxes.append(box)
                selection = box.id
            }
        }
    }

    func edit(_ change: (inout MultiviewLayout.Box) -> Void) {
        guard let selection else { return }
        mark()
        self.change { layout in
            guard let index = layout.boxes.firstIndex(where: { $0.id == selection }) else { return }
            change(&layout.boxes[index])
            layout.boxes[index] = layout.boxes[index].inside
        }
    }

    func addBox() {
        mark()
        let count = draft?.boxes.count ?? 0
        let box = MultiviewLayout.Box(x: 120 + count % 8 * 60, y: 120 + count % 8 * 60, width: 640, height: 360)
        change { $0.boxes.append(box) }
        selection = box.id
    }

    func deleteBox() {
        guard let selection else { return }
        mark()
        change { $0.boxes.removeAll { $0.id == selection } }
        self.selection = nil
    }

    func arrange(toFront: Bool) {
        guard let selection else { return }
        mark()
        change { layout in
            guard let index = layout.boxes.firstIndex(where: { $0.id == selection }) else { return }
            let box = layout.boxes.remove(at: index)
            layout.boxes.insert(box, at: toFront ? layout.boxes.count : 0)
        }
    }
}

/// A small drawing of a layout.
struct Miniature: View {
    let boxes: [MultiviewLayout.Box]
    var color = Look.text

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            let scale = size.width / CGFloat(MultiviewLayout.width)
            for box in boxes {
                let rect = CGRect(x: box.rect.minX * scale, y: box.rect.minY * scale, width: box.rect.width * scale, height: box.rect.height * scale).insetBy(dx: 0.75, dy: 0.75)
                context.fill(Path(rect), with: .color(Color(white: 0.24)))
                context.stroke(Path(rect), with: .color(color), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
    }
}

struct TemplateGrid: View {
    var columns = 4
    let choose: (MultiviewLayout.Template) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(118), spacing: 12), count: columns), spacing: 12) {
            ForEach(MultiviewLayout.Template.allCases, id: \.self) { template in
                Button { choose(template) } label: {
                    VStack(spacing: 6) {
                        Miniature(boxes: template.boxes).frame(width: 112, height: 63)
                        Text(template.rawValue).font(Look.body).foregroundStyle(Look.text)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .fixedSize()
    }
}

// MARK: Picture

private struct LayoutCanvas: View {
    @Environment(AppModel.self) private var model
    @State private var start: MultiviewLayout.Box?
    @State private var column: Int?
    @State private var row: Int?
    @FocusState private var isFocused: Bool

    var body: some View {
        let editor = model.editor
        let preview = editor.preview
        GeometryReader { area in
            let scale = area.size.width / CGFloat(MultiviewLayout.width)
            ZStack(alignment: .topLeading) {
                Monitor(rate: 30) { preview.frame(at: HostTime.now / 33_333_333 * 33_333_333) }
                    .contentShape(Rectangle())
                    .onTapGesture { editor.selection = nil; isFocused = true }
                ForEach(editor.draft?.stack ?? []) { box in
                    ZStack {
                        Rectangle().fill(.white.opacity(0.001))
                        if box.content == nil, !(editor.draft?.boxes.contains { $0.content != nil && $0.rect.contains(CGPoint(x: box.rect.midX, y: box.rect.midY)) } ?? false) {
                            Image(systemName: "plus").font(.system(size: 13)).foregroundStyle(Look.dim)
                        }
                    }
                    .frame(width: box.rect.width * scale, height: box.rect.height * scale)
                    .offset(x: box.rect.minX * scale, y: box.rect.minY * scale)
                    .onTapGesture { editor.selection = box.id; isFocused = true }
                    .gesture(drag(box, .move, scale))
                    .accessibilityElement()
                    .accessibilityLabel(model.name(of: box.content))
                    .accessibilityAddTraits(editor.selection == box.id ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { editor.selection = box.id; isFocused = true }
                }
                if let column { Rectangle().fill(Look.orange).frame(width: 1, height: area.size.height).offset(x: CGFloat(column) * scale) }
                if let row { Rectangle().fill(Look.orange).frame(width: area.size.width, height: 1).offset(y: CGFloat(row) * scale) }
                if let box = editor.box { handles(box, scale) }
            }
            .dropDestination(for: String.self) { tokens, place in
                guard let content = tokens.first.flatMap(MultiviewLayout.Content.init) else { return false }
                editor.drop(content, x: Int(place.x / scale), y: Int(place.y / scale))
                return true
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(.black)
        .overlay(Rectangle().strokeBorder(Color(white: 0.30), lineWidth: 0.5).allowsHitTesting(false))
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onKeyPress(phases: [.down, .repeat], action: press)
    }

    private func handles(_ box: MultiviewLayout.Box, _ scale: CGFloat) -> some View {
        let rect = CGRect(x: box.rect.minX * scale, y: box.rect.minY * scale, width: box.rect.width * scale, height: box.rect.height * scale)
        return ZStack(alignment: .topLeading) {
            Rectangle().strokeBorder(Look.orange, lineWidth: 2)
                .frame(width: rect.width, height: rect.height).offset(x: rect.minX, y: rect.minY).allowsHitTesting(false)
            ForEach(MultiviewLayout.Handle.allCases.filter { $0 != .move }, id: \.self) { handle in
                let place = handle.place(in: rect)
                Rectangle().fill(Look.orange).frame(width: 9, height: 9)
                    .overlay(Rectangle().strokeBorder(.black.opacity(0.6), lineWidth: 1))
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
                    .offset(x: place.x - 10, y: place.y - 10)
                    .gesture(drag(box, handle, scale))
            }
        }
    }

    /// ⌘ switches snapping off, ⇧ lets go of the shape.
    private func drag(_ box: MultiviewLayout.Box, _ handle: MultiviewLayout.Handle, _ scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in
                let editor = model.editor
                if start == nil {
                    editor.mark()
                    editor.selection = box.id
                    isFocused = true
                    start = box
                }
                guard let start, let layout = editor.draft else { return }
                let keys = NSEvent.modifierFlags
                let (next, column, row) = layout.adjusted(start, handle, dx: Int(value.translation.width / scale), dy: Int(value.translation.height / scale),
                                                          keepsShape: !keys.contains(.shift), snaps: !keys.contains(.command), reach: Int(8 / scale))
                self.column = column
                self.row = row
                editor.change { layout in
                    if let index = layout.boxes.firstIndex(where: { $0.id == start.id }) {
                        layout.boxes[index].x = next.x; layout.boxes[index].y = next.y
                        layout.boxes[index].width = next.width; layout.boxes[index].height = next.height
                    }
                }
            }
            .onEnded { _ in start = nil; column = nil; row = nil }
    }

    private func press(_ key: KeyPress) -> KeyPress.Result {
        let editor = model.editor
        guard editor.box != nil else { return .ignored }
        let step = key.modifiers.contains(.shift) ? 10 : 1
        switch key.key {
        case .leftArrow: editor.edit { $0.x -= step }
        case .rightArrow: editor.edit { $0.x += step }
        case .upArrow: editor.edit { $0.y -= step }
        case .downArrow: editor.edit { $0.y += step }
        case .delete, .deleteForward: editor.deleteBox()
        case .escape: editor.selection = nil
        default: return .ignored
        }
        return .handled
    }
}

private extension MultiviewLayout.Handle {
    func place(in rect: CGRect) -> CGPoint {
        let x = switch self { case .topLeft, .left, .bottomLeft: rect.minX; case .topRight, .right, .bottomRight: rect.maxX; default: rect.midX }
        let y = switch self { case .topLeft, .top, .topRight: rect.minY; case .bottomLeft, .bottom, .bottomRight: rect.maxY; default: rect.midY }
        return CGPoint(x: x, y: y)
    }
}

extension AppModel {
    func name(of content: MultiviewLayout.Content?) -> String {
        switch content {
        case .source(let id)?: sources.first { $0.id == id }?.name ?? "Missing"
        case .program(let id)?: bridges.first { $0.id == id }?.name ?? "Missing"
        case nil: "Empty"
        }
    }
}

// MARK: Bar and inspector

private struct LayoutBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let editor = model.editor
        HStack(spacing: 10) {
            Button("Add Box") { editor.addBox() }
            Spacer()
            if let draft = editor.draft, !editor.isNew {
                Menu("Show on Bridge") {
                    ForEach(model.bridges) { bridge in
                        Toggle(bridge.name, isOn: Binding { bridge.multiviewID == draft.id } set: { on in
                            model.setMultiview(on ? model.layouts.first { $0.id == draft.id } : nil, on: [bridge])
                        })
                    }
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(model.bridges.isEmpty)
                if let item = model.item(for: draft) {
                    Text("Source \(item.key + 1)").font(Look.body).foregroundStyle(Look.dim)
                } else {
                    Button("Add to Sources") { model.add(name: draft.name, kind: .multiview(id: draft.id)) }.disabled(model.sources.count >= AppModel.slots)
                }
            }
            Button("Revert") { editor.revert() }.disabled(!editor.hasChanges || editor.isNew)
            Button("Save") { model.saveDraft() }.keyboardShortcut("s").disabled(!editor.hasChanges)
        }
        .buttonStyle(TextKeyStyle())
        .padding(12)
    }
}

private struct LayoutInspector: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""

    var body: some View {
        let editor = model.editor
        ScrollView {
            VStack(spacing: 22) {
                Palette(title: "Layout") {
                    Row(title: "Name") {
                        Field(text: $name) { rename() }
                    }
                    Row(title: "Names") { toggle(\.showsNames) }
                    Row(title: "Tally") {
                        Dropdown(label: "Tally", options: tallies, selection: tally).help("Which bridge puts a red frame around its source")
                    }
                }
                if let box = editor.box {
                    Palette(title: "Box") {
                        Row(title: "Source") {
                            Dropdown(label: "Source", options: contents, selection: Binding { box.content } set: { value in editor.edit { $0.content = value } })
                        }
                        Row(title: "Picture") {
                            TabStrip(items: [(false, "Fit"), (true, "Fill")], selection: Binding { box.fills } set: { value in editor.edit { $0.fills = value } })
                        }
                        Row(title: "Flip") {
                            HStack(spacing: 8) {
                                flip("Left to right", "arrow.left.and.right", \.flipsX, box)
                                flip("Upside down", "arrow.up.and.down", \.flipsY, box)
                            }
                        }
                        HStack(spacing: 10) { number("X", \.x); number("Y", \.y) }
                        HStack(spacing: 10) { number("W", \.width); number("H", \.height) }
                        HStack(spacing: 8) {
                            Button("Front") { editor.arrange(toFront: true) }
                            Button("Back") { editor.arrange(toFront: false) }
                            Spacer(minLength: 0)
                            Button("Delete") { editor.deleteBox() }
                        }
                        .buttonStyle(TextKeyStyle())
                        .padding(.top, 4)
                    }
                    .id(box.id)
                }
            }
            .padding(18)
        }
        .scrollIndicators(.never)
        .background(Look.side)
        .onAppear { name = editor.draft?.name ?? "" }
        .onChange(of: editor.draft?.name) { name = editor.draft?.name ?? "" }
        .onChange(of: name) { rename(isTyping: true) }
    }

    private var contents: [(MultiviewLayout.Content?, String)] {
        [(nil, "Empty")] + model.sources.filter { model.layout(of: $0.kind) == nil }.map { (.source($0.id), $0.name) } + model.bridges.map { (.program($0.id), $0.name) }
    }

    private enum Tally: Hashable { case off, all, bridge(String) }

    private var tallies: [(Tally, String)] {
        var list: [(Tally, String)] = [(.off, "Off"), (.all, "All Bridges")] + model.bridges.map { (.bridge($0.id), $0.name) }
        if case .bridge = tally.wrappedValue, !list.contains(where: { $0.0 == tally.wrappedValue }) { list.append((tally.wrappedValue, "Missing")) }
        return list
    }

    private var tally: Binding<Tally> {
        Binding {
            guard let draft = model.editor.draft, draft.showsTally else { return .off }
            return draft.tally.map(Tally.bridge) ?? .all
        } set: { value in
            model.editor.mark()
            model.editor.change { layout in
                layout.showsTally = value != .off
                if case .bridge(let id) = value { layout.tally = id } else { layout.tally = nil }
            }
        }
    }

    private func rename(isTyping: Bool = false) {
        let clean = name.trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty, clean != model.editor.draft?.name, !isTyping || clean == name else { return }
        model.editor.change { $0.name = clean }
    }

    private func toggle(_ path: WritableKeyPath<MultiviewLayout, Bool>) -> some View {
        TabStrip(items: [(true, "On"), (false, "Off")], selection: Binding { model.editor.draft?[keyPath: path] ?? true } set: { value in
            model.editor.mark()
            model.editor.change { $0[keyPath: path] = value }
        })
    }

    private func flip(_ name: String, _ symbol: String, _ path: WritableKeyPath<MultiviewLayout.Box, Bool>, _ box: MultiviewLayout.Box) -> some View {
        let isOn = box[keyPath: path]
        return Button { model.editor.edit { $0[keyPath: path].toggle() } } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isOn ? Look.orange : Look.text)
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(RoundedRectangle(cornerRadius: 3).fill(isOn ? Look.field : Color(white: 0.21)))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.7)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func number(_ title: String, _ path: WritableKeyPath<MultiviewLayout.Box, Int>) -> some View {
        HStack(spacing: 8) {
            Text(title).font(Look.body).foregroundStyle(Look.dim).frame(width: 14, alignment: .leading)
            NumberField(value: model.editor.box?[keyPath: path] ?? 0) { value in model.editor.edit { $0[keyPath: path] = value } }
        }
    }
}

struct Field: View {
    @Binding var text: String
    let submit: () -> Void

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .font(Look.body)
            .foregroundStyle(Look.title)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 3).fill(Look.field))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.6)))
            .onSubmit(submit)
    }
}

private struct NumberField: View {
    let value: Int
    let set: (Int) -> Void
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        Field(text: $text, submit: commit)
            .focused($isFocused)
            .onAppear { text = String(value) }
            .onChange(of: value) { text = String(value) }
            .onChange(of: isFocused) { if !isFocused { commit() } }
    }

    private func commit() {
        if let number = Int(text.trimmingCharacters(in: .whitespaces)), number != value { set(number) }
        text = String(value)
    }
}
