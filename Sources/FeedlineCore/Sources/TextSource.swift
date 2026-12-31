import AppKit

/// Draws a text card, and draws it again only when something in it changes.
public final class TextSource: VideoSource {
    private let canvas = Canvas()
    private let lock = NSLock()
    private var card: TextCard?
    private var drawn: (card: TextCard, time: String?, isOver: Bool)?
    private var last: SourceFrame?

    public init(id: UUID) { super.init(kind: .text(id: id)) }

    public func update(_ card: TextCard?) { lock.withLock { self.card = card } }

    public override func stop() {}
    public override var hasPicture: Bool { lock.withLock { card != nil } }

    public override func frame(at time: UInt64) -> SourceFrame? {
        lock.withLock {
            guard let card else { return nil }
            let now = Date(), text = card.time(at: now), isOver = card.left(at: now) == 0
            if let drawn, let last, drawn.card == card, drawn.time == text, drawn.isOver == isOver { return last }
            // Later than the last one in any case, so that it counts as new.
            guard let frame = canvas.draw(at: max(time, (last?.time ?? 0) + 1), { Self.draw(card, text, isOver, in: $0) }) else { return last }
            drawn = (card, text, isOver)
            last = frame
            return frame
        }
    }

    private static func draw(_ card: TextCard, _ time: String?, _ isOver: Bool, in context: CGContext) {
        func color(_ shade: TextCard.Shade) -> NSColor { NSColor(srgbRed: shade.red, green: shade.green, blue: shade.blue, alpha: 1) }
        context.setFillColor(color(card.back).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: Canvas.width, height: Canvas.height))
        let caption = card.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let time else {
            put(caption, in: CGRect(x: 120, y: 90, width: 1680, height: 900), largest: 320, color(card.front), context)
            return
        }
        let front = isOver ? NSColor(srgbRed: 1, green: 0.2, blue: 0.15, alpha: 1) : color(card.front)
        // Fitted to zeros of the same length, so the size doesn't jump from second to second.
        let zeros = String(time.map { $0.isNumber ? "0" : $0 })
        if caption.isEmpty {
            put(time, in: CGRect(x: 120, y: 140, width: 1680, height: 800), largest: 520, front, context, model: zeros)
        } else {
            put(time, in: CGRect(x: 120, y: 130, width: 1680, height: 540), largest: 420, front, context, model: zeros)
            put(caption, in: CGRect(x: 120, y: 690, width: 1680, height: 280), largest: 130, color(card.front), context)
        }
    }

    /// Sets a text in the middle of a box, as large as it fits.
    private static func put(_ text: String, in box: CGRect, largest: CGFloat, _ color: NSColor, _ context: CGContext, model: String? = nil) {
        guard !text.isEmpty else { return }
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        func setter(_ text: String, _ size: CGFloat) -> CTFramesetter {
            CTFramesetterCreateWithAttributedString(NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold), .foregroundColor: color, .paragraphStyle: style,
            ]))
        }
        func size(_ text: String, _ points: CGFloat, _ width: CGFloat) -> CGSize {
            CTFramesetterSuggestFrameSizeWithConstraints(setter(text, points), CFRange(), nil, CGSize(width: width, height: .greatestFiniteMagnitude), nil)
        }
        let sample = model ?? text, words = sample.split(whereSeparator: \.isWhitespace).map(String.init)
        func fits(_ points: CGFloat) -> Bool {
            size(sample, points, box.width).height <= box.height && words.allSatisfy { size($0, points, .greatestFiniteMagnitude).width <= box.width }
        }
        var low: CGFloat = 8, high = largest
        if fits(high) { low = high } else { for _ in 0..<9 { let middle = (low + high) / 2; if fits(middle) { low = middle } else { high = middle } } }
        let height = min(size(text, low, box.width).height + 4, box.height)
        let place = CGRect(x: box.minX, y: box.midY - height / 2, width: box.width, height: height)
        CTFrameDraw(CTFramesetterCreateFrame(setter(text, low), CFRange(), CGPath(rect: place, transform: nil), nil), context)
    }
}
