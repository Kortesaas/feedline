import FeedlineCore
import SwiftUI

/// Changes a text, clock or countdown. What is on air follows only after Save.
struct TextSheet: View {
    @Environment(AppModel.self) private var model
    @State var card: TextCard
    @State private var preview: TextSource

    init(card: TextCard) {
        _card = State(initialValue: card)
        _preview = State(initialValue: TextSource(id: card.id))
    }

    var body: some View {
        VStack(spacing: 18) {
            let source = preview
            Monitor(rate: 30) { source.frame(at: HostTime.now) }
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay(Rectangle().strokeBorder(Color(white: 0.30), lineWidth: 0.5))
            VStack(spacing: 10) {
                TabStrip(items: TextCard.Style.allCases.map { ($0, $0.title) }, selection: $card.style)
                Row(title: "Text") {
                    TextField("", text: $card.text, axis: .vertical)
                        .lineLimit(card.style == .text ? 3...6 : 1...2)
                        .textFieldStyle(.plain)
                        .font(Look.body)
                        .foregroundStyle(Look.title)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 3).fill(Look.field))
                        .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(.black.opacity(0.6)))
                        .accessibilityLabel("Text")
                }
                if card.style == .countdown {
                    Row(title: "Ends at") {
                        DatePicker("Ends at", selection: end, displayedComponents: .hourAndMinute).labelsHidden()
                    }
                }
                if card.style == .timer {
                    Row(title: "Length") {
                        HStack(spacing: 6) {
                            number(Binding { card.length / 60 } set: { card.length = min(max($0 * 60 + card.length % 60, 1), 86_399) }, "Minutes")
                            Text("min").font(Look.body).foregroundStyle(Look.dim)
                            number(Binding { card.length % 60 } set: { card.length = min(max(card.length / 60 * 60 + min(max($0, 0), 59), 1), 86_399) }, "Seconds")
                            Text("s").font(Look.body).foregroundStyle(Look.dim)
                        }
                    }
                }
                Row(title: "Colours") {
                    HStack(spacing: 8) {
                        ColorPicker("Text", selection: shade(\.front), supportsOpacity: false)
                        ColorPicker("Background", selection: shade(\.back), supportsOpacity: false)
                    }
                    .font(Look.body)
                }
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { model.editingText = nil }.keyboardShortcut(.cancelAction)
                Button("Save") { model.saveText(card); model.editingText = nil }.keyboardShortcut("s")
            }
            .buttonStyle(TextKeyStyle())
        }
        .padding(20)
        .frame(width: 480)
        .background(Look.side)
        .preferredColorScheme(.dark)
        .onAppear { preview.update(card) }
        .onChange(of: card) { preview.update(card) }
    }

    private func number(_ value: Binding<Int>, _ label: String) -> some View {
        TextField(label, value: value, format: .number)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .font(.system(size: 13).monospacedDigit())
            .foregroundStyle(Look.orange)
            .frame(width: 48, height: 24)
            .background(RoundedRectangle(cornerRadius: 3).fill(.black))
    }

    private var end: Binding<Date> {
        Binding { Calendar.current.startOfDay(for: Date()).addingTimeInterval(Double(card.target)) } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            card.target = (parts.hour ?? 0) * 3600 + (parts.minute ?? 0) * 60
        }
    }

    private func shade(_ path: WritableKeyPath<TextCard, TextCard.Shade>) -> Binding<Color> {
        Binding { Color(.sRGB, red: card[keyPath: path].red, green: card[keyPath: path].green, blue: card[keyPath: path].blue) } set: { color in
            guard let color = NSColor(color).usingColorSpace(.sRGB) else { return }
            card[keyPath: path] = .init(color.redComponent, color.greenComponent, color.blueComponent)
        }
    }
}

private extension TextCard.Style {
    var title: String {
        switch self {
        case .text: "Text"
        case .clock: "Clock"
        case .countdown: "Countdown"
        case .timer: "Timer"
        }
    }
}

extension AppModel {
    func text(of kind: SourceKind) -> TextCard? {
        guard case .text(let id) = kind else { return nil }
        return texts.first { $0.id == id }
    }

    /// Starts a timer from its full length, or puts it back there.
    func runTimer(_ item: SourceItem, _ starts: Bool) {
        guard var card = text(of: item.kind), card.style == .timer else { return }
        card.started = starts ? Date() : nil
        saveText(card)
    }

    func newText() {
        var card = TextCard()
        card.text = "Text"
        editingText = card
    }

    // MARK: Shows

    func saveShow() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.feedlineShow]
        panel.nameFieldStringValue = "Show"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try ShowFile(snapshot()).write(to: url) } catch { complain(error) }
    }

    func chooseShow() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.feedlineShow]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openShow(url)
    }

    func openShow(_ url: URL) {
        do {
            let show = try ShowFile(contentsOf: url)
            let alert = NSAlert()
            alert.messageText = "Open “\(url.deletingPathExtension().lastPathComponent)”?"
            alert.informativeText = bridges.contains(where: \.isOn) ? "Feedline is on air. Every bridge loses its picture, and the current sources and multiviews are replaced."
                : "The current sources and multiviews are replaced."
            alert.addButton(withTitle: "Open")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            replace(with: try show.unpack())
        } catch { complain(error) }
    }

    private func complain(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "Show"
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
