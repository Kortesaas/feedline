import BridgeSimulator
import FeedlineCore
import Foundation
import SwiftUI
import Testing
@testable import Feedline

/// The app's own logic with two simulated bridges. Its settings land in the domain of the test program.
@MainActor @Suite(.serialized) struct AppModelTests {
    private func wait(_ seconds: Double = 6, _ done: () -> Bool) async -> Bool {
        let end = Date() + seconds
        while !done() {
            if Date() > end { return false }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return true
    }

    private func model(_ kinds: [SourceKind] = [.bars, .pattern(.grid), .pattern(.white)], ports: [UInt16] = []) -> AppModel {
        UserDefaults.standard.removeObject(forKey: "remote")
        var state = SavedState()
        state.sources = kinds.enumerated().map { .init(id: UUID(), name: "S\($0 + 1)", kind: $1) }
        state.hosts = ports.map { "127.0.0.1:\($0)" }
        UserDefaults.standard.set(try! JSONEncoder().encode(state), forKey: "state")
        let model = AppModel()
        model.start(discovers: false)
        return model
    }

    @Test func aNewSourceTakesOverTheKey() async throws {
        let bridge = SimulatedBridge(name: "One", controlPort: 22201, streamPort: 22201)
        try bridge.plugIn()
        let model = model(ports: [22201])
        defer { model.shutDown(); bridge.unplug() }
        #expect(await wait { model.bridges.first?.status != nil })
        let item = try #require(model.bridges.first), old = model.sources[1]
        model.show(old, on: [item])
        model.setFallback(old, for: item)
        model.setOnAir([item], true)
        #expect(await wait { item.isOnAir })
        model.put(name: "Red", kind: .pattern(.red), at: 1)
        // The same key, id and place, so bridges and multiviews find it again.
        #expect(model.sources.map(\.name) == ["S1", "Red", "S3"] && model.sources[1].id == old.id && item.sourceID == old.id && item.fallbackID == old.id)
        #expect(await wait { item.output.program?.time != nil && model.sources[1].hasPicture })
        #expect(item.isOnAir && bridge.report.faults == 0)
        // A free key far away keeps what is put there, and the next one still fills the gap.
        model.put(name: "Blue", kind: .pattern(.blue), at: 11)
        #expect(model.source(at: 11)?.name == "Blue" && model.source(at: 3) == nil)
        model.add(name: "Grey", kind: .pattern(.grey))
        #expect(model.source(at: 3)?.name == "Grey")
    }

    @Test func libraryItemsSurviveTheDrag() {
        for kind in [SourceKind.bars, .pattern(.grid), .picture(file: "Ä ü.png"), .multiview(id: UUID()), .text(id: UUID())] {
            let item = LibraryItem(kind: kind, name: "Name \u{1F3A5}")
            #expect(LibraryItem(token: item.token) == item)
        }
        #expect(LibraryItem(token: UUID().uuidString) == nil && LibraryItem(token: "library:x") == nil)
    }

    @Test func textsAndTimers() throws {
        let model = model()
        defer { model.shutDown() }
        var card = TextCard()
        card.style = .timer
        card.text = "Break\nsecond line"
        model.saveText(card)
        let item = try #require(model.sources.last)
        #expect(item.name == "Break" && item.source.hasPicture)
        model.runTimer(item, true)
        #expect(model.text(of: item.kind)?.started != nil)
        model.runTimer(item, false)
        #expect(model.text(of: item.kind)?.started == nil)
        model.runTimer(model.sources[0], true)
        // Saved and there again.
        let again = AppModel()
        _ = model.snapshot()
        again.start(discovers: false)
        #expect(again.sources.map(\.name) == model.sources.map(\.name) && again.texts == model.texts)
        again.shutDown()
    }

    @Test func anotherShowReplacesEverything() async throws {
        let bridge = SimulatedBridge(name: "Two", controlPort: 22202, streamPort: 22202)
        try bridge.plugIn()
        let model = model(ports: [22202])
        defer { model.shutDown(); bridge.unplug() }
        #expect(await wait { model.bridges.first?.status != nil })
        model.show(model.sources[2], on: model.bridges)
        let show = model.snapshot()
        model.setOnAir(model.bridges, true)
        #expect(await wait { model.bridges[0].isOnAir })
        for item in model.sources { model.remove(item) }
        model.replace(with: show)
        #expect(model.sources.map(\.name) == ["S1", "S2", "S3"] && !model.bridges.contains(where: \.isOn))
        #expect(await wait { model.bridges.first?.status != nil })
        #expect(model.bridges.count == 1 && model.bridges[0].sourceID == model.sources[2].id)
        // And it can go on air again.
        model.setOnAir(model.bridges, true)
        #expect(await wait { model.bridges[0].isOnAir && bridge.report.isReceiving })
    }

    @Test func theRemoteSwitches() async throws {
        let one = SimulatedBridge(name: "One", controlPort: 22203, streamPort: 22203), two = SimulatedBridge(name: "Two", controlPort: 22204, streamPort: 22204)
        try one.plugIn(); try two.plugIn()
        let model = model(ports: [22203, 22204])
        defer { model.shutDown(); one.unplug(); two.unplug() }
        #expect(await wait { model.bridges.allSatisfy { $0.status != nil } })
        func ask(_ path: String) -> Bool { RemoteCommand(path: path).map(model.perform) ?? false }
        #expect(ask("bridges/2/source/3") && model.bridges[0].sourceID == model.sources[0].id && model.bridges[1].sourceID == model.sources[2].id)
        #expect(ask("bridges/all/source/2") && model.bridges.allSatisfy { $0.sourceID == model.sources[1].id })
        #expect(ask("bridges/1/quality/20") && model.bridges[0].settings.megabits == 20 && !ask("bridges/1/quality/999"))
        #expect(ask("bridges/1/format/1080p50") && model.bridges[0].settings.format == .p50 && !ask("bridges/1/format/4K"))
        #expect(ask("bridges/1/fallback/1") && model.bridges[0].fallbackID == model.sources[0].id && ask("bridges/1/fallback/none") && model.bridges[0].fallbackID == nil)
        #expect(ask("bridges/2/name/Hall") && !ask("bridges/3/source/1") && !ask("bridges/1/source/9"))
        #expect(await wait { model.bridges[1].name == "Hall" })
        #expect(ask("bridges/all/onair/on"))
        #expect(await wait { model.bridges.allSatisfy(\.isOnAir) })
        #expect(ask("bridges/1/onair/off") && !model.bridges[0].isOn && model.bridges[1].isOnAir)
    }

    @Test func theDragShowsAPicture() async throws {
        let model = model([.bars, .pattern(.red), .syphon(app: "Nothing", name: "Gone")])
        defer { model.shutDown() }
        #expect(await wait { model.sources[1].source.hasPicture })
        func image(_ index: Int) throws -> CGImage { try #require(ImageRenderer(content: DragStill(item: model.sources[index])).cgImage) }
        func color(_ image: CGImage) -> [UInt8] {
            var pixel = [UInt8](repeating: 0, count: 4)
            let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
            return pixel
        }
        let red = color(try image(1)), gone = color(try image(2))
        #expect(red[0] > 180 && red[1] < 60 && red[2] < 60 && gone[0] < 10)
    }

    @Test func aSourceIsMovedExactlyThere() {
        let model = model([.bars, .pattern(.grid), .pattern(.white), .pattern(.red)])
        defer { model.shutDown() }
        func panel() -> String { (0..<8).map { model.source(at: $0)?.name.suffix(1).description ?? "-" }.joined() }
        let ids = model.sources.map(\.id)
        // Two sources swap places, and nothing else moves.
        model.move(ids[0], to: 2)
        #expect(panel() == "3214----")
        model.move(ids[3], to: 0)
        #expect(panel() == "4213----")
        // A free key is simply taken.
        model.move(ids[1], to: 6)
        #expect(panel() == "4-13--2-")
        model.move(ids[1], to: 0)
        #expect(panel() == "2-13--4-")
        model.shift(model.sources[1], by: 1)
        #expect(panel() == "2-31--4-")
        let again = AppModel()
        _ = model.snapshot()
        again.start(discovers: false)
        #expect(again.sources.map(\.key) == [0, 2, 3, 6])
        again.shutDown()
    }

    @Test func oneSourceOnSeveralKeysOnlyIfAllowed() {
        let model = model([.bars])
        defer { model.allowsDuplicates = false; model.shutDown() }
        model.allowsDuplicates = false
        model.add(name: "Bars", kind: .bars)
        model.put(name: "Bars", kind: .bars, at: 5)
        #expect(model.sources.count == 1 && model.isTaken(.bars))
        model.allowsDuplicates = true
        model.put(name: "Bars", kind: .bars, at: 5)
        model.add(name: "Bars", kind: .bars)
        #expect(model.sources.map(\.name) == ["S1", "Bars 2", "Bars"] && !model.isTaken(.bars))
        // Received only once, and until the last one is gone.
        #expect(model.sources.allSatisfy { $0.source === model.sources[0].source })
        model.remove(model.sources[0])
        #expect(model.sources.count == 2)
    }

    @Test func aBridgeAlwaysShowsAMultiview() async throws {
        let simulated = [22205, 22206].map { SimulatedBridge(name: "B\($0)", controlPort: UInt16($0), streamPort: UInt16($0)) }
        for bridge in simulated { try bridge.plugIn() }
        let model = model(ports: [22205, 22206])
        defer { model.shutDown(); for bridge in simulated { bridge.unplug() } }
        #expect(await wait { model.bridges.count == 2 && model.bridges.allSatisfy { $0.status != nil } })
        let first = model.bridges[0], second = model.bridges[1], ids = model.sources.map(\.id)
        var layout = MultiviewLayout(name: "Overview", boxes: MultiviewLayout.Template.four.boxes)
        for (index, id) in ids.enumerated() { layout.boxes[index].content = .source(id) }
        model.saveLayout(layout)
        func red() -> [Bool] { model.tiles(model.layouts[0]).filter { $0.source != nil }.map(\.isOnAir) }

        // It needs no key, and no way of switching sources takes it away.
        model.setMultiview(layout, on: [second])
        #expect(model.sources.count == 3 && model.shown(on: second)?.name == "Overview")
        model.show(model.sources[1], on: model.bridges)
        #expect(first.switchedID == ids[1] && second.multiviewID == layout.id && second.sourceID == ids[0])
        model.isRemote = true
        #expect(!model.perform(.show(source: .number(3), bridge: .number(2))) && model.perform(.show(source: .number(2), bridge: .all)))
        model.isRemote = false

        // Only the source of the other bridge is red, not the one the multiview bridge had before.
        model.setOnAir(model.bridges, true)
        #expect(await wait { model.bridges.allSatisfy(\.isOnAir) })
        #expect(red() == [false, true, false] && model.isOnAir(layout))

        // With sources on both, all bridges count, or only the chosen one.
        model.setMultiview(nil, on: [second])
        #expect(second.switchedID == ids[0] && red() == [true, true, false] && !model.isOnAir(layout))
        layout.tally = first.id
        model.saveLayout(layout)
        #expect(red() == [false, true, false])
        layout.tally = second.id
        model.saveLayout(layout)
        #expect(red() == [true, false, false])

        // On a key and fixed to a bridge at once it is the same picture, and the bridge keeps it without the key.
        model.setMultiview(layout, on: [second])
        model.add(name: "Overview", kind: .multiview(id: layout.id))
        let key = try #require(model.item(for: layout))
        #expect(key.source === model.shown(on: second)?.source)
        model.show(key, on: [first])
        #expect(model.isOnAir(layout) && red() == [false, false, false])
        model.remove(key)
        #expect(model.shown(on: second)?.source.hasPicture == true)

        // Remembered, and gone with the layout.
        let saved = model.snapshot()
        #expect(saved.bridges[second.id]?.multiview == layout.id && saved.layouts[0].tally == second.id)
        model.deleteLayout(layout)
        #expect(second.multiviewID == nil && second.switchedID == ids[0] && model.multiviews.isEmpty)
    }
}
