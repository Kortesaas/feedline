import CoreGraphics
import Foundation

/// Where pictures sit in a multiview. All measures are pixels in a 1920 × 1080 picture.
public struct MultiviewLayout: Codable, Hashable, Identifiable, Sendable {
    public static let width = 1920, height = 1080

    public enum Content: Codable, Hashable, Sendable {
        case source(UUID)
        /// What a bridge shows, by the bridge's id.
        case program(String)
    }

    public struct Box: Codable, Hashable, Identifiable, Sendable {
        public static let smallest = 80
        public var id = UUID()
        public var x: Int, y: Int, width: Int, height: Int
        public var content: Content?
        /// Cuts the picture to fill the box instead of showing all of it.
        public var fills = false
        /// Mirrored left to right, and turned upside down.
        public var flipsX = false, flipsY = false

        public init(x: Int, y: Int, width: Int, height: Int, content: Content? = nil, fills: Bool = false) {
            self.x = x; self.y = y; self.width = width; self.height = height
            self.content = content
            self.fills = fills
        }

        /// Also reads layouts that were saved before a setting existed.
        public init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            id = try values.decode(UUID.self, forKey: .id)
            x = try values.decode(Int.self, forKey: .x)
            y = try values.decode(Int.self, forKey: .y)
            width = try values.decode(Int.self, forKey: .width)
            height = try values.decode(Int.self, forKey: .height)
            content = try? values.decode(Content.self, forKey: .content)
            fills = (try? values.decode(Bool.self, forKey: .fills)) ?? false
            flipsX = (try? values.decode(Bool.self, forKey: .flipsX)) ?? false
            flipsY = (try? values.decode(Bool.self, forKey: .flipsY)) ?? false
        }

        public var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

        /// The same box, moved and shrunk as needed to stay inside the picture.
        public var inside: Box {
            var box = self
            box.width = min(max(width, Self.smallest), MultiviewLayout.width)
            box.height = min(max(height, Self.smallest), MultiviewLayout.height)
            box.x = min(max(x, 0), MultiviewLayout.width - box.width)
            box.y = min(max(y, 0), MultiviewLayout.height - box.height)
            return box
        }
    }

    public var id = UUID()
    public var name: String
    /// From back to front.
    public var boxes: [Box]
    public var showsNames = true
    /// A red frame around everything that is on air.
    public var showsTally = true
    /// The id of the only bridge that counts for the red frames, or nil for all of them.
    public var tally: String?

    /// Empty boxes lie behind all others, so they never hide a picture.
    public var stack: [Box] { boxes.filter { $0.content == nil } + boxes.filter { $0.content != nil } }

    public init(name: String, boxes: [Box] = []) {
        self.name = name
        self.boxes = boxes
    }

    // MARK: Templates

    public enum Template: String, CaseIterable, Sendable {
        case four = "2 × 2", nine = "3 × 3", sixteen = "4 × 4", twoAndEight = "2 + 8", oneAndFive = "1 + 5", sideBySide = "Side by Side", inset = "Picture in Picture"

        public var boxes: [Box] {
            func grid(_ columns: Int, _ rows: Int, _ width: Int, _ height: Int, x: Int = 0, y: Int = 0) -> [Box] {
                (0..<columns * rows).map { Box(x: x + $0 % columns * width, y: y + $0 / columns * height, width: width, height: height) }
            }
            return switch self {
            case .four: grid(2, 2, 960, 540)
            case .nine: grid(3, 3, 640, 360)
            case .sixteen: grid(4, 4, 480, 270)
            case .twoAndEight: grid(2, 1, 960, 540) + grid(4, 2, 480, 270, y: 540)
            case .oneAndFive: grid(1, 1, 1280, 720) + grid(1, 2, 640, 360, x: 1280) + grid(3, 1, 640, 360, y: 720)
            case .sideBySide: grid(2, 1, 960, 540, y: 270)
            case .inset: [Box(x: 0, y: 0, width: 1920, height: 1080), Box(x: 1380, y: 750, width: 480, height: 270)]
            }
        }
    }

    /// Uses the boxes of a template and keeps the pictures in their order.
    public mutating func use(_ template: Template) {
        let old = boxes
        boxes = template.boxes.enumerated().map { index, box in
            var box = box
            if index < old.count {
                box.content = old[index].content
                (box.fills, box.flipsX, box.flipsY) = (old[index].fills, old[index].flipsX, old[index].flipsY)
            }
            return box
        }
    }

    // MARK: Snapping

    public enum Handle: CaseIterable, Sendable { case move, topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight }

    /// Moves or resizes a box, catching the edges and centre lines of the picture and of other boxes.
    /// Returns the new box and the lines it caught.
    public func adjusted(_ box: Box, _ handle: Handle, dx: Int, dy: Int, keepsShape: Bool, snaps: Bool = true, reach: Int = 14) -> (Box, vertical: Int?, horizontal: Int?) {
        let others = boxes.filter { $0.id != box.id }
        let columns = [0, Self.width / 2, Self.width] + others.flatMap { [$0.x, $0.x + $0.width] }
        let rows = [0, Self.height / 2, Self.height] + others.flatMap { [$0.y, $0.y + $0.height] }
        func nearest(_ value: Int, _ lines: [Int]) -> Int? {
            guard snaps, let line = lines.min(by: { abs($0 - value) < abs($1 - value) }), abs(line - value) <= reach else { return nil }
            return line
        }
        var next = box
        if handle == .move {
            next.x += dx
            next.y += dy
            func shift(_ edges: [Int], _ lines: [Int]) -> (Int, Int)? {
                edges.compactMap { edge in nearest(edge, lines).map { ($0 - edge, $0) } }.min { abs($0.0) < abs($1.0) }
            }
            let across = shift([next.x, next.x + next.width, next.x + next.width / 2], columns)
            let down = shift([next.y, next.y + next.height, next.y + next.height / 2], rows)
            next.x += across?.0 ?? 0
            next.y += down?.0 ?? 0
            return (next.inside, across?.1, down?.1)
        }

        var left = box.x, right = box.x + box.width, top = box.y, bottom = box.y + box.height
        let movesLeft = [.topLeft, .left, .bottomLeft].contains(handle), movesRight = [.topRight, .right, .bottomRight].contains(handle)
        let movesTop = [.topLeft, .top, .topRight].contains(handle), movesBottom = [.bottomLeft, .bottom, .bottomRight].contains(handle)
        var vertical: Int?, horizontal: Int?
        if movesLeft { vertical = nearest(left + dx, columns); left = min(max(vertical ?? left + dx, 0), right - Box.smallest) }
        if movesRight { vertical = nearest(right + dx, columns); right = max(min(vertical ?? right + dx, Self.width), left + Box.smallest) }
        if movesTop { horizontal = nearest(top + dy, rows); top = min(max(horizontal ?? top + dy, 0), bottom - Box.smallest) }
        if movesBottom { horizontal = nearest(bottom + dy, rows); bottom = max(min(horizontal ?? bottom + dy, Self.height), top + Box.smallest) }

        if keepsShape && (movesLeft || movesRight) && (movesTop || movesBottom) {
            // The corner follows the width; the height comes from the shape the box had.
            let shape = Double(box.height) / Double(max(box.width, 1))
            let room = movesTop ? bottom : Self.height - top
            var width = right - left, height = Int((Double(width) * shape).rounded())
            if height > room { height = room; width = Int((Double(height) / shape).rounded()) }
            if height < Box.smallest { height = Box.smallest; width = Int((Double(height) / shape).rounded()) }
            if movesLeft { left = right - width } else { right = left + width }
            if movesTop { top = bottom - height } else { bottom = top + height }
            horizontal = nil
            if vertical != (movesLeft ? left : right) { vertical = nil }
        }
        next.x = left; next.y = top; next.width = right - left; next.height = bottom - top
        return (next.inside, vertical, horizontal)
    }
}
