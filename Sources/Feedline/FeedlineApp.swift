import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let feedlineShow = UTType(exportedAs: "io.github.kortesaas.feedline.show")
}

@main
struct FeedlineApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.openWindow) private var openWindow
    private var model: AppModel { delegate.model }

    init() {
        // Feedline remembers everything itself. After it was cut off, macOS could bring it back without its main window.
        UserDefaults.standard.set(true, forKey: "ApplePersistenceIgnoreState")
    }

    var body: some Scene {
        let _ = delegate.openMain = { openWindow(id: "main") }
        Window("Feedline", id: "main") {
            MainView()
                .environment(model)
                .frame(minWidth: 1220, minHeight: 720)
                .preferredColorScheme(.dark)
                .onOpenURL { if $0.isFileURL { model.openShow($0) } }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Show…") { model.chooseShow() }.keyboardShortcut("o")
                Button("Save Show As…") { model.saveShow() }.keyboardShortcut("s", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .toolbar) {}
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { undo(back: true) }.keyboardShortcut("z")
                Button("Redo") { undo(back: false) }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandMenu("Switcher") {
                Button("Fade to Black") { model.toggleBlack(model.selection) }.keyboardShortcut("b", modifiers: []).disabled(!model.keysSwitch)
                Button(model.selected?.isOn == true ? "Stop Streaming" : "On Air") { model.toggleOnAir(model.selection) }
                    .keyboardShortcut("r").disabled(model.selected == nil)
                Divider()
                ForEach(model.sources.filter { $0.key < 9 }) { source in
                    Button(source.name) { model.show(source, on: model.selection) }
                        .keyboardShortcut(KeyEquivalent(Character("\(source.key + 1)")), modifiers: [])
                        .disabled(!model.keysSwitch || model.selected?.multiviewID != nil)
                }
            }
        }
        Settings { SettingsView().environment(model) }
    }
}

private extension FeedlineApp {
    /// Text being typed comes first, then the multiview.
    func undo(back: Bool) {
        if let text = NSApp.keyWindow?.firstResponder as? NSText, let manager = text.undoManager {
            if back ? manager.canUndo : manager.canRedo { back ? manager.undo() : manager.redo() }
        } else if model.page == .multiview {
            back ? model.editor.undo() : model.editor.redo()
            model.updateActivity()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor let model = AppModel()
    var openMain: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The bridges come first. They never wait for a window.
        model.start()
        // The menu takes 1 to 9 and B before a text field sees them. Typing must never switch a picture.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let field = event.window?.firstResponder as? NSText, event.modifierFlags.isDisjoint(with: [.command, .control]),
                  let key = event.charactersIgnoringModifiers?.lowercased(), key.count == 1, "123456789b".contains(key) else { return event }
            field.keyDown(with: event)
            return nil
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        // An empty toolbar makes the title bar as tall as ours, which centres the window buttons in it.
        for window in NSApp.windows where window.canBecomeMain {
            let toolbar = NSToolbar()
            toolbar.allowsUserCustomization = false
            if #available(macOS 15, *) { toolbar.allowsDisplayModeCustomization = false }
            window.toolbar = toolbar
            window.toolbarStyle = .unified
        }
        DispatchQueue.main.async { [self] in
            if !NSApp.windows.contains(where: { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }) { openMain?() }
        }
    }

    /// While on air, closing the window leaves the bridges alone. A click in the Dock opens it again.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !model.bridges.contains(where: \.isOn) }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.editor.hasChanges, let draft = model.editor.draft {
            let alert = NSAlert()
            alert.messageText = "Save the changes to “\(draft.name)”?"
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Don't Save")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn: model.saveLayout(draft); model.editor.open(draft)
            case .alertSecondButtonReturn: break
            default: return .terminateCancel
            }
        }
        guard model.bridges.contains(where: \.isOn) else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Feedline is on air"
        alert.informativeText = "Quitting stops the picture on every bridge."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) { model.shutDown() }
}
