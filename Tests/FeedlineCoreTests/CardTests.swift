import Foundation
import Metal
import Testing
@testable import FeedlineCore

@Suite struct CardTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ text: String) -> Date {
        let format = ISO8601DateFormatter()
        return format.date(from: text)!
    }

    @Test func countsDownToATimeOfDay() {
        var card = TextCard()
        card.style = .countdown
        card.target = 19 * 3600
        #expect(card.time(at: date("2027-01-10T18:58:30+01:00"), calendar: calendar) == "1:30")
        #expect(card.time(at: date("2027-01-10T17:00:00+01:00"), calendar: calendar) == "2:00:00")
        #expect(card.time(at: date("2027-01-10T19:00:00+01:00"), calendar: calendar) == "0:00")
        #expect(card.time(at: date("2027-01-10T23:00:00+01:00"), calendar: calendar) == "0:00")
        card.target = 30 * 60
        #expect(card.time(at: date("2027-01-10T23:30:00+01:00"), calendar: calendar) == "1:00:00")
        // The clocks go forward in this night.
        card.target = 6 * 3600
        #expect(card.time(at: date("2027-03-28T00:00:00+01:00"), calendar: calendar) == "5:00:00")
    }

    @Test func timerRunsAndEnds() {
        var card = TextCard()
        card.style = .timer
        card.length = 90
        let now = date("2027-01-10T18:00:00+01:00")
        #expect(card.time(at: now) == "1:30")
        card.started = now
        #expect(card.time(at: now) == "1:30" && card.time(at: now + 0.5) == "1:30" && card.time(at: now + 1) == "1:29")
        #expect(card.time(at: now + 90) == "0:00" && card.time(at: now + 9999) == "0:00")
        // Even if the Mac's clock is set back meanwhile.
        #expect(card.time(at: now - 60) == "1:30")
    }

    @Test func drawsOnlyWhenSomethingChanges() throws {
        let source = TextSource(id: UUID())
        #expect(source.frame(at: 1) == nil && !source.hasPicture)
        var card = TextCard()
        card.text = "Doors open at 19:00"
        source.update(card)
        let one = try #require(source.frame(at: 10)), two = try #require(source.frame(at: 20))
        #expect(one.time == two.time)
        card.text = "Welcome"
        source.update(card)
        #expect(try #require(source.frame(at: 5)).time > one.time)
        for text in ["", String(repeating: "word ", count: 400), String(repeating: "x", count: 500), "🎉\n\n\nأهلا"] {
            card.text = text
            source.update(card)
            #expect(source.frame(at: 30) != nil)
        }
    }

    @Test func fallsBackWithoutAPicture() throws {
        final class Shaky: VideoSource { var isThere = false; let still = StillSource.load(.pattern(.white))!
            override func frame(at time: UInt64) -> SourceFrame? { isThere ? still : nil } }
        final class Fixed: VideoSource { let still: SourceFrame
            init(_ pattern: FeedlineCore.Pattern) { still = StillSource.load(.pattern(pattern))!; super.init(kind: .bars) }
            override func frame(at time: UInt64) -> SourceFrame? { still } }
        let output = try BridgeOutput(settings: .init()), shaky = Shaky(kind: .bars)
        func level() throws -> UInt8 {
            Thread.sleep(forTimeInterval: 0.1)
            let frame = try #require(output.program)
            var value: UInt8 = 0
            frame.color.getBytes(&value, bytesPerRow: 1920, from: MTLRegionMake2D(960, 540, 1, 1), mipmapLevel: 0)
            return value
        }
        output.show(shaky)
        output.run()
        #expect(try level() == 16)
        output.fallBack(to: Fixed(.grey))
        #expect(try (120...132).contains(level()))
        shaky.isThere = true
        #expect(try level() == 235)
        shaky.isThere = false
        #expect(try (120...132).contains(level()))
        // Without a source nothing takes its place.
        output.show(nil)
        #expect(try level() == 16)
        output.pause()
    }

    @Test func showsTravelWithTheirPictures() throws {
        let place = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let mine = Pictures(folder: place.appending(path: "a")), other = Pictures(folder: place.appending(path: "b"))
        try FileManager.default.createDirectory(at: mine.folder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: other.folder, withIntermediateDirectories: true)
        let picture = RemotePicturesHelper.jpeg(.grid), different = RemotePicturesHelper.jpeg(.focus)
        try picture.write(to: mine.folder.appending(path: "Logo.jpg"))
        try different.write(to: other.folder.appending(path: "Logo.jpg"))
        var state = SavedState()
        var card = TextCard()
        card.text = "Hello"
        state.texts = [card]
        state.sources = [.init(id: UUID(), name: "Logo", kind: .picture(file: "Logo.jpg")), .init(id: UUID(), name: "Text", kind: .text(id: card.id))]
        state.onAir = ["x"]
        state.adapter = "en5"
        let url = place.appending(path: "My.feedline")
        try ShowFile(state, pictures: mine).write(to: url)
        let opened = try ShowFile(contentsOf: url).unpack(into: other)
        // The other Mac has another picture by that name, which stays as it is.
        #expect(opened.sources[0].kind == .picture(file: "Logo 2.jpg") && opened.sources[1].kind == state.sources[1].kind)
        #expect(try Data(contentsOf: other.folder.appending(path: "Logo.jpg")) == different && Data(contentsOf: other.folder.appending(path: "Logo 2.jpg")) == picture)
        #expect(opened.onAir.isEmpty && opened.adapter == nil && opened.texts == [card])
        try Data("nonsense".utf8).write(to: url)
        #expect(throws: ShowFile.Failure.self) { try ShowFile(contentsOf: url) }
    }

    @Test func namesInAShowStayInTheLibrary() throws {
        let place = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), store = Pictures(folder: place.appending(path: "a"))
        let data = RemotePicturesHelper.jpeg(.grid).base64EncodedString()
        let text = #"{"feedline":1,"state":{"sources":[{"id":"\#(UUID().uuidString)","name":"x","kind":{"picture":{"file":"../../evil.jpg"}}}]},"pictures":{"../../evil.jpg":"\#(data)"}}"#
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let url = place.appending(path: "evil.feedline")
        try Data(text.utf8).write(to: url)
        let state = try ShowFile(contentsOf: url).unpack(into: store)
        #expect(state.sources[0].kind == .picture(file: "evil.jpg") && store.list() == ["evil.jpg"])
    }
}

enum RemotePicturesHelper {
    static func jpeg(_ pattern: FeedlineCore.Pattern) -> Data {
        RemotePictures.jpeg(try! Compositor(width: 960, height: 540).compose(to: StillSource.load(.pattern(pattern))!)!)!
    }
}
