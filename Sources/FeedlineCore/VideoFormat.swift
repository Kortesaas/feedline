import CoreMedia

public struct VideoFormat: Hashable, Codable, Sendable {
    public var rateNumerator: Int
    public var rateDenominator: Int
    public var width: Int { 1920 }
    public var height: Int { 1080 }

    public init(_ numerator: Int, _ denominator: Int = 1) {
        rateNumerator = numerator
        rateDenominator = denominator
    }

    public static let p60 = VideoFormat(60)
    public static let p5994 = VideoFormat(60000, 1001)
    public static let p50 = VideoFormat(50)
    public static let p30 = VideoFormat(30)
    public static let p25 = VideoFormat(25)
    public static let all: [VideoFormat] = [.p60, .p5994, .p50, .p30, .p25]

    public var framesPerSecond: Double { Double(rateNumerator) / Double(rateDenominator) }
    public var frameDuration: UInt64 { UInt64(rateDenominator) * 1_000_000_000 / UInt64(rateNumerator) }

    public var name: String {
        rateDenominator == 1 ? "1080p\(rateNumerator)" : String(format: "1080p%.2f", framesPerSecond)
    }
}
