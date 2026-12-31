// Draws Resources/Feedline.icns: a monitor above a row of switcher keys, one of them lit.
import AppKit

func draw(_ size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)

    func box(_ rect: CGRect, _ radius: CGFloat, _ top: NSColor, _ bottom: NSColor) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        NSGradient(starting: bottom, ending: top)!.draw(in: path, angle: 90)
    }
    func gray(_ white: CGFloat) -> NSColor { NSColor(white: white, alpha: 1) }

    box(CGRect(x: 100, y: 100, width: 824, height: 824), 185, gray(0.27), gray(0.13))
    box(CGRect(x: 212, y: 440, width: 600, height: 338), 22, gray(0.04), gray(0.04))
    box(CGRect(x: 230, y: 458, width: 564, height: 302), 10, NSColor(red: 0.36, green: 0.55, blue: 0.72, alpha: 1), NSColor(red: 0.11, green: 0.18, blue: 0.27, alpha: 1))
    for index in 0..<3 {
        let rect = CGRect(x: 212 + index * 208, y: 246, width: 184, height: 138)
        box(rect.insetBy(dx: -8, dy: -8), 32, gray(0.05), gray(0.05))
        if index == 1 {
            context.setShadow(offset: .zero, blur: 60, color: NSColor(red: 1, green: 0.2, blue: 0.1, alpha: 0.9).cgColor)
            box(rect, 26, NSColor(red: 1, green: 0.30, blue: 0.22, alpha: 1), NSColor(red: 0.84, green: 0.13, blue: 0.09, alpha: 1))
            context.setShadow(offset: .zero, blur: 0, color: nil)
        } else {
            box(rect, 26, gray(0.42), gray(0.31))
        }
    }
    return rep.representation(using: .png, properties: [:])!
}

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Feedline.iconset")
try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try! draw(points).write(to: folder.appendingPathComponent("icon_\(points)x\(points).png"))
    try! draw(points * 2).write(to: folder.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", folder.path, "-o", CommandLine.arguments[1]]
try! task.run()
task.waitUntilExit()
