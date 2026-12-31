import Foundation

/// A text, a clock or a countdown that is used as a source.
public struct TextCard: Codable, Identifiable, Equatable, Sendable {
    public enum Style: String, Codable, CaseIterable, Sendable { case text, clock, countdown, timer }
    public struct Shade: Codable, Equatable, Sendable {
        public var red: Double, green: Double, blue: Double
        public init(_ red: Double, _ green: Double, _ blue: Double) { self.red = red; self.green = green; self.blue = blue }
    }

    public var id = UUID()
    public var name = "Text"
    public var style = Style.text
    /// The whole text, or the line above the time.
    public var text = ""
    /// Where a countdown ends, in seconds after midnight.
    public var target = 19 * 3600
    /// How long a timer runs, in seconds.
    public var length = 300
    public var started: Date?
    public var front = Shade(1, 1, 1), back = Shade(0, 0, 0)

    public init() {}

    public init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        name = (try? box.decode(String.self, forKey: .name)) ?? name
        style = (try? box.decode(Style.self, forKey: .style)) ?? style
        text = (try? box.decode(String.self, forKey: .text)) ?? text
        target = min(max((try? box.decode(Int.self, forKey: .target)) ?? target, 0), 86_399)
        length = min(max((try? box.decode(Int.self, forKey: .length)) ?? length, 1), 86_399)
        started = try? box.decode(Date.self, forKey: .started)
        front = (try? box.decode(Shade.self, forKey: .front)) ?? front
        back = (try? box.decode(Shade.self, forKey: .back)) ?? back
    }

    /// Seconds left, rounded up as on a stage clock, so zero shows exactly at the end.
    public func left(at now: Date, calendar: Calendar = .current) -> Int? {
        switch style {
        case .text, .clock: return nil
        case .timer:
            guard let started else { return length }
            return min(length, max(0, Int((Double(length) - now.timeIntervalSince(started)).rounded(.up))))
        case .countdown:
            let day = calendar.startOfDay(for: now)
            guard var end = calendar.date(bySettingHour: target / 3600, minute: target / 60 % 60, second: target % 60, of: day) else { return 0 }
            // Zero stays for half a day, then the next day counts.
            if now.timeIntervalSince(end) > 43_200 { end = calendar.date(byAdding: .day, value: 1, to: end) ?? end }
            return max(0, Int(end.timeIntervalSince(now).rounded(.up)))
        }
    }

    /// The large line, or nil for a plain text.
    public func time(at now: Date, calendar: Calendar = .current) -> String? {
        if style == .clock {
            let parts = calendar.dateComponents([.hour, .minute, .second], from: now)
            return String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        }
        guard let left = left(at: now, calendar: calendar) else { return nil }
        return left >= 3600 ? String(format: "%d:%02d:%02d", left / 3600, left / 60 % 60, left % 60) : String(format: "%d:%02d", left / 60, left % 60)
    }
}
