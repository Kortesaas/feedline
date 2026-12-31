import AppKit
import FeedlineCore
import SwiftUI
import Testing
@testable import Feedline

/// Drops on the keys of the Sources page, handed to the window the way macOS does it.
@MainActor @Suite(.serialized) struct DropTests {
    private final class Drag: NSObject, NSDraggingInfo {
        let draggingPasteboard = NSPasteboard(name: .init("feedline-test-\(UUID().uuidString)"))
        var draggingLocation = NSPoint.zero
        let draggingDestinationWindow: NSWindow?
        var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
        var draggedImageLocation: NSPoint { draggingLocation }
        var draggedImage: NSImage? { nil }
        var draggingSource: Any? { nil }
        let draggingSequenceNumber = Int.random(in: 1...1_000_000)
        var draggingFormation = NSDraggingFormation.default
        var animatesToDestination = false
        var numberOfValidItemsForDrop = 1
        var springLoadingHighlight: NSSpringLoadingHighlight { .none }
        init(_ window: NSWindow, _ item: NSPasteboardWriting) {
            draggingDestinationWindow = window
            super.init()
            draggingPasteboard.clearContents()
            draggingPasteboard.writeObjects([item])
        }
        func slideDraggedImage(to screenPoint: NSPoint) {}
        func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
        func resetSpringLoading() {}
    }

    private func target(in view: NSView, at point: NSPoint) -> NSView? {
        for sub in view.subviews.reversed() { if let found = target(in: sub, at: point) { return found } }
        return !view.registeredDraggedTypes.isEmpty && view.convert(view.bounds, to: nil).contains(point) ? view : nil
    }

    private func drop(_ item: NSPasteboardWriting, on key: Int, _ window: NSWindow) async -> Bool {
        let view = window.contentView!
        // The middle of a picture: four in a row, 18 points apart, below the title.
        let width = (view.bounds.width - 2 * 22 - 3 * 18) / 4, height = width * 9 / 16
        let point = NSPoint(x: 22 + CGFloat(key % 4) * (width + 18) + width / 2, y: view.bounds.height - (45 + CGFloat(key / 4) * (height + 39) + height / 2))
        let drag = Drag(window, item)
        drag.draggingLocation = point
        guard let target = target(in: view, at: point) else { Issue.record("Nothing takes a drop here"); return false }
        _ = target.draggingEntered(drag)
        try? await Task.sleep(for: .milliseconds(60))
        guard target.draggingUpdated(drag) != [], target.prepareForDragOperation(drag) else { target.draggingExited(drag); return false }
        let done = target.performDragOperation(drag)
        target.concludeDragOperation(drag)
        try? await Task.sleep(for: .milliseconds(300))
        return done
    }

    @Test func aDropLandsOnTheKeyUnderIt() async throws {
        UserDefaults.standard.removeObject(forKey: "remote")
        var state = SavedState()
        state.sources = [SourceKind.bars, .pattern(.grid), .pattern(.white)].enumerated().map { .init(id: UUID(), name: "S\($0 + 1)", kind: $1) }
        UserDefaults.standard.set(try JSONEncoder().encode(state), forKey: "state")
        let model = AppModel(), library = Library()
        model.start(discovers: false)
        model.allowsDuplicates = false
        defer { model.shutDown() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SlotGrid(library: library).environment(model).frame(width: 800, height: 700))
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        defer { window.close() }

        func new(_ kind: SourceKind, _ name: String) -> NSString { LibraryItem(kind: kind, name: name).token as NSString }
        func panel() -> [Int: String] { Dictionary(uniqueKeysWithValues: model.sources.map { ($0.key, $0.name) }) }

        // A free key far from the others keeps it, and a used one is replaced.
        _ = await drop(new(.pattern(.red), "Red"), on: 10, window)
        #expect(panel() == [0: "S1", 1: "S2", 2: "S3", 10: "Red"])
        _ = await drop(new(.pattern(.blue), "Blue"), on: 1, window)
        #expect(panel() == [0: "S1", 1: "Blue", 2: "S3", 10: "Red"])
        // A source that has a key already is moved, not doubled.
        _ = await drop(new(.pattern(.red), "Red"), on: 5, window)
        #expect(panel() == [0: "S1", 1: "Blue", 2: "S3", 10: "Red"])
        _ = await drop(model.sources[0].id.uuidString as NSString, on: 15, window)
        #expect(panel() == [1: "Blue", 2: "S3", 10: "Red", 15: "S1"])
        // Dropped on another one, the two swap places.
        _ = await drop(model.sources[0].id.uuidString as NSString, on: 15, window)
        #expect(panel() == [1: "S1", 2: "S3", 10: "Red", 15: "Blue"])
    }
}
