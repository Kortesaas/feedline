import CoreGraphics
import CSystem
import Foundation

/// A display without hardware. Programs can go full screen on it like on any second monitor.
public final class ExtraDisplay {
    public static let vendor: UInt32 = 0xFEED
    public static let name = "Feedline"
    private let display: CGVirtualDisplay
    public var id: CGDirectDisplayID { display.displayID }

    public init?() {
        guard NSClassFromString("CGVirtualDisplay") != nil else { return nil }
        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.queue = .main
        descriptor.name = Self.name
        descriptor.maxPixelsWide = 1920
        descriptor.maxPixelsHigh = 1080
        descriptor.sizeInMillimeters = CGSize(width: 531, height: 299)
        descriptor.vendorID = Self.vendor
        descriptor.productID = 1
        descriptor.serialNum = 1
        guard let display = CGVirtualDisplay(descriptor: descriptor) else { return nil }
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = 0
        settings.modes = [60.0, 50.0].map { CGVirtualDisplayMode(width: 1920, height: 1080, refreshRate: $0) }
        guard display.apply(settings) else { return nil }
        self.display = display
    }
}
