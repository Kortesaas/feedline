import CoreVideo
import Foundation
import Metal
import Testing
@testable import FeedlineCore

@Suite struct MultiviewTests {
    private final class Plain: VideoSource {
        let texture: MTLTexture
        var shownAt: UInt64 = 1
        init(_ blue: UInt8, _ green: UInt8, _ red: UInt8, width: Int = 64, height: Int = 36) {
            texture = GPU.device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false))!
            var pixels: [UInt8] = []
            for _ in 0..<width * height { pixels += [blue, green, red, 255] }
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4)
            super.init(kind: .bars)
        }
        override func frame(at time: UInt64) -> SourceFrame? { SourceFrame(color: texture, time: shownAt) }
    }

    /// Brightness of the finished picture at a point.
    private func luma(_ picture: CVPixelBuffer, _ x: Int, _ y: Int) -> Int {
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        return Int(CVPixelBufferGetBaseAddressOfPlane(picture, 0)!.assumingMemoryBound(to: UInt8.self)[y * CVPixelBufferGetBytesPerRowOfPlane(picture, 0) + x])
    }

    @Test func picturesLandInTheirBoxes() throws {
        let white = Plain(255, 255, 255), green = Plain(0, 255, 0), square = Plain(255, 255, 255, width: 50, height: 50)
        let view = MultiviewSource(id: UUID())
        view.update([.init(rect: CGRect(x: 0, y: 0, width: 960, height: 540), source: white),
                     .init(rect: CGRect(x: 960, y: 0, width: 960, height: 540), source: green),
                     .init(rect: CGRect(x: 0, y: 540, width: 960, height: 540), source: square),
                     .init(rect: CGRect(x: 960, y: 540, width: 960, height: 540), fills: true, source: square)])
        let picture = try #require(try Compositor().compose(to: view.frame(at: 5)))
        #expect(luma(picture, 480, 270) > 230)
        #expect((165...180).contains(luma(picture, 1440, 270)))
        // A square picture leaves black at the sides, unless it fills its box.
        #expect(luma(picture, 60, 810) < 20 && luma(picture, 480, 810) > 230)
        #expect(luma(picture, 1020, 810) > 230)
    }

    @Test func laterBoxesCoverEarlierOnes() throws {
        let white = Plain(255, 255, 255), black = Plain(0, 0, 0)
        let view = MultiviewSource(id: UUID())
        view.update([.init(rect: CGRect(x: 0, y: 0, width: 1920, height: 1080), label: "Back", isOnAir: true, source: white),
                     .init(rect: CGRect(x: 1440, y: 810, width: 480, height: 270), source: black)])
        let picture = try #require(try Compositor().compose(to: view.frame(at: 5)))
        #expect(luma(picture, 100, 100) > 230)
        #expect(luma(picture, 1680, 945) < 20)
        // The red frame shows at the free edge, but not on top of the small picture.
        #expect((50...100).contains(luma(picture, 3, 500)))
        #expect(luma(picture, 1700, 1072) < 20)
    }

    @Test func flipsBothWays() throws {
        // White in the top left quarter only.
        let source = Plain(0, 0, 0)
        let white = [UInt8](repeating: 255, count: 32 * 18 * 4)
        source.texture.replace(region: MTLRegionMake2D(0, 0, 32, 18), mipmapLevel: 0, withBytes: white, bytesPerRow: 32 * 4)
        for (x, y) in [(false, false), (true, false), (false, true), (true, true)] {
            let view = MultiviewSource(id: UUID())
            var tile = MultiviewSource.Tile(rect: CGRect(x: 0, y: 0, width: 1920, height: 1080), source: source)
            tile.flipsX = x
            tile.flipsY = y
            view.update([tile])
            let picture = try #require(try Compositor().compose(to: view.frame(at: 5)))
            for (right, low) in [(false, false), (true, false), (false, true), (true, true)] {
                #expect((luma(picture, right ? 1440 : 480, low ? 810 : 270) > 230) == (right == x && low == y))
            }
        }
    }

    @Test func drawsOnlyWhenSomethingChanged() throws {
        let source = Plain(255, 255, 255)
        let view = MultiviewSource(id: UUID())
        let tile = MultiviewSource.Tile(rect: CGRect(x: 0, y: 0, width: 960, height: 540), label: "One", source: source)
        view.update([tile])
        let first = try #require(view.frame(at: 1000))
        view.update([tile])
        #expect(view.frame(at: 2000)?.time == first.time)
        source.shownAt = 5000
        let second = try #require(view.frame(at: 6000))
        #expect(second.time > first.time)
        var red = tile
        red.isOnAir = true
        view.update([red])
        #expect(try #require(view.frame(at: 7000)).time > second.time)
    }

    @Test func followsItsLargestPicture() {
        let large = VideoSource(kind: .bars), small = VideoSource(kind: .bars)
        let view = MultiviewSource(id: UUID())
        var arrivals = 0
        view.addListener(self as AnyObject) { _ in arrivals += 1 }
        view.update([.init(rect: CGRect(x: 0, y: 0, width: 100, height: 100), source: small), .init(rect: CGRect(x: 0, y: 0, width: 900, height: 900), source: large)])
        let frame = Plain(0, 0, 0).frame(at: 0)
        large.publish(frame)
        small.publish(frame)
        #expect(arrivals == 1)
        view.stop()
        large.publish(frame)
        #expect(arrivals == 1)
    }

    @Test(arguments: MultiviewLayout.Template.allCases) func templatesStayInside(template: MultiviewLayout.Template) {
        for box in template.boxes { #expect(box == box.inside) }
        var layout = MultiviewLayout(name: "Test", boxes: MultiviewLayout.Template.four.boxes)
        layout.boxes[0].content = .program("a")
        layout.use(template)
        #expect(layout.boxes.first?.content == .program("a"))
        #expect(layout.boxes.count == template.boxes.count)
    }

    @Test func boxesSnapAndStayInside() {
        var layout = MultiviewLayout(name: "Test", boxes: [.init(x: 0, y: 0, width: 640, height: 360), .init(x: 700, y: 400, width: 480, height: 270)])
        let box = layout.boxes[1]
        let (moved, column, row) = layout.adjusted(box, .move, dx: -52, dy: -35, keepsShape: true)
        #expect(moved.x == 640 && moved.y == 360 && column == 640 && row == 360)
        #expect(layout.adjusted(box, .move, dx: 5000, dy: 5000, keepsShape: true).0 == { var b = box; b.x = 1440; b.y = 810; return b }())
        for handle in MultiviewLayout.Handle.allCases {
            for (dx, dy) in [(5000, 5000), (-5000, -5000), (37, -11), (-90, 200)] {
                for keepsShape in [true, false] {
                    let next = layout.adjusted(box, handle, dx: dx, dy: dy, keepsShape: keepsShape).0
                    #expect(next == next.inside)
                    if keepsShape && [.topLeft, .topRight, .bottomLeft, .bottomRight].contains(handle) {
                        #expect(abs(Double(next.width) / Double(next.height) - 480.0 / 270) < 0.03)
                    }
                }
            }
        }
        layout.boxes[1].x = -300
        #expect(layout.boxes[1].inside.x == 0)
    }
}

@Suite struct SavedStateTests {
    /// What version 0.1.0 wrote.
    private let old = """
    {"transition":"mix","hosts":["10.0.0.5"],"duration":1.5,"selected":"bonjour:Stage","sources":[
     {"name":"Bars","id":"FC3695DF-2A15-4D5A-A743-E409744E79D6","kind":{"bars":{}}},
     {"name":"Arena","id":"311F07A7-2137-43B0-9A66-BBD10B5633E0","kind":{"syphon":{"app":"Arena","name":"Composition"}}}],
     "bridges":{"bonjour:Stage":{"settings":{"megabits":20,"format":{"rateDenominator":1,"rateNumerator":50}},"source":"311F07A7-2137-43B0-9A66-BBD10B5633E0"}}}
    """

    @Test func readsVersion010() throws {
        let state = try JSONDecoder().decode(SavedState.self, from: Data(old.utf8))
        #expect(state.sources.map(\.name) == ["Bars", "Arena"])
        #expect(state.bridges["bonjour:Stage"]?.settings.megabits == 20)
        #expect(state.bridges["bonjour:Stage"]?.source == state.sources[1].id)
        #expect(state.hosts == ["10.0.0.5"] && state.mixes && state.duration == 1.5 && state.layouts.isEmpty)
    }

    @Test func oneBadEntryDoesNotTakeTheRest() throws {
        let broken = old.replacingOccurrences(of: #"{"bars":{}}"#, with: #"{"hologram":{}}"#)
        let state = try JSONDecoder().decode(SavedState.self, from: Data(broken.utf8))
        #expect(state.sources.map(\.name) == ["Arena"])
        #expect(state.bridges.count == 1)
    }

    @Test func readsLayoutsWithoutFlip() throws {
        let text = #"{"layouts":[{"id":"FC3695DF-2A15-4D5A-A743-E409744E79D6","name":"A","showsNames":true,"showsTally":false,"boxes":[{"id":"311F07A7-2137-43B0-9A66-BBD10B5633E0","x":0,"y":0,"width":960,"height":540,"fills":true}]}]}"#
        let state = try JSONDecoder().decode(SavedState.self, from: Data(text.utf8))
        #expect(state.layouts.first?.boxes.first?.fills == true && state.layouts.first?.boxes.first?.flipsX == false)
    }

    @Test func survivesARoundTrip() throws {
        var state = SavedState()
        state.layouts = [MultiviewLayout(name: "Show", boxes: MultiviewLayout.Template.inset.boxes)]
        state.layouts[0].boxes[0].content = .source(UUID())
        state.sources = [.init(id: UUID(), name: "Show", kind: .multiview(id: state.layouts[0].id))]
        state.onAir = ["a"]
        let copy = try JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(state))
        #expect(copy.layouts == state.layouts && copy.onAir == ["a"] && copy.sources[0].kind == state.sources[0].kind)
    }
}
