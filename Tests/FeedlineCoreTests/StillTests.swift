import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Testing
@testable import FeedlineCore

@Suite struct StillTests {
    private func luma(_ frame: SourceFrame, _ x: Int, _ y: Int) throws -> Int {
        let picture = try #require(try Compositor().compose(to: frame))
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        let row = CVPixelBufferGetBytesPerRowOfPlane(picture, 0)
        return Int(CVPixelBufferGetBaseAddressOfPlane(picture, 0)!.assumingMemoryBound(to: UInt8.self)[y * row + x])
    }

    /// White on the left half, black on the right half.
    private func file(_ width: Int, _ height: Int, orientation: Int = 1, name: String = "half.png", type: String = "public.png") throws -> URL {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.setFillColor(.black)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        let output = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(output))
        return url
    }

    @Test func patternsAreExact() throws {
        for pattern in Pattern.allCases {
            let frame = try #require(StillSource.load(.pattern(pattern)))
            #expect(frame.color.width == 1920 && frame.color.height == 1080)
        }
        #expect(try luma(#require(StillSource.load(.pattern(.white))), 960, 540) == 235)
        #expect(try luma(#require(StillSource.load(.pattern(.black))), 960, 540) == 16)
        // Lines of one pixel must stay sharp.
        let focus = try #require(StillSource.load(.pattern(.focus)))
        #expect(try luma(focus, 60, 420) == 16 && luma(focus, 61, 420) == 235)
    }

    @Test func picturesAreCopiedAndRead() throws {
        let store = Pictures(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        #expect(store.list().isEmpty)
        let one = try file(400, 200), two = try file(200, 200)
        #expect(try store.add(one) == "half.png")
        #expect(try store.add(one) == "half.png")
        #expect(try store.add(two) == "half 2.png")
        #expect(store.list() == ["half 2.png", "half.png"] || store.list() == ["half.png", "half 2.png"])
        try FileManager.default.removeItem(at: one)
        #expect(store.image("half.png")?.width == 400)
        #expect(store.image("gone.png") == nil)

        let text = one.deletingLastPathComponent().appending(path: "text.png")
        try Data("not a picture".utf8).write(to: text)
        #expect(throws: Pictures.Failure.self) { try store.add(text) }
    }

    @Test func turnedPhotosStandUpright() throws {
        let store = Pictures(folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let name = try store.add(file(400, 200, orientation: 6, name: "turned.jpg", type: "public.jpeg"))
        let image = try #require(store.image(name))
        #expect(image.width == 200 && image.height == 400)
    }

    @Test func comesAndGoes() async throws {
        let source = VideoSource.make(.pattern(.grid))
        #expect(!source.hasPicture)
        source.refresh()
        for _ in 0..<100 where !source.hasPicture { try await Task.sleep(for: .milliseconds(20)) }
        #expect(source.hasPicture)
        source.stop()
        #expect(!source.hasPicture)
        source.refresh()
        source.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(!source.hasPicture)
    }

    @Test func kindsCanBeSaved() throws {
        for kind in [SourceKind.pattern(.focus), .picture(file: "Logo ü.png"), .bars] {
            #expect(try JSONDecoder().decode(SourceKind.self, from: JSONEncoder().encode(kind)) == kind)
        }
    }
}
