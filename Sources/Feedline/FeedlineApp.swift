import SwiftUI

@main
struct FeedlineApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Feedline", id: "main") {
            MainView()
                .environment(model)
                .frame(minWidth: 1220, minHeight: 720)
                .preferredColorScheme(.dark)
                .onAppear { delegate.model = model; model.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Switcher") {
                Button("Fade to Black") { model.toggleBlack() }.keyboardShortcut("b", modifiers: [])
                Button(model.selected?.isOn == true ? "Stop Streaming" : "On Air") { model.toggleOnAir() }
                    .keyboardShortcut("r").disabled(model.selected == nil)
                Divider()
                ForEach(Array(model.sources.prefix(9).enumerated()), id: \.element.id) { index, source in
                    Button(source.name) { model.show(source) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        // An empty toolbar makes the title bar as tall as ours, which centres the window buttons in it.
        for window in NSApp.windows where window.canBecomeMain {
            window.toolbar = NSToolbar()
            window.toolbarStyle = .unified
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.bridges.contains(where: \.isOn) else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Feedline is on air"
        alert.informativeText = "Quitting stops the picture on every bridge."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) { model?.shutDown() }
}
