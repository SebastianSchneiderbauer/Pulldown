import AppKit
import PulldownCore
import SwiftUI

@main
struct PulldownApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // The main window is an AppKit window owned by the delegate, so it opens reliably when
        // Pulldown is launched to open a file. SwiftUI provides Settings and the menus.
        Settings { Root(app: delegate.app, content: SettingsView()) }
            .windowResizability(.contentSize)
            .commands { AppCommands(app: delegate.app) }
    }
}

/// Resolves the theme and hands it down.
struct Root<Content: View>: View {
    let app: AppModel
    let content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let theme = Theme(file: app.themeFile, dark: scheme == .dark)
        content
            .environment(app)
            .environment(\.theme, theme)
            .tint(theme.colors.accent)
            .animation(Motion.crossfade, value: scheme)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    lazy var app = AppModel()
    private var window: NSWindow?
    private var about: NSWindow?
    private var pending: [URL] = []
    private var launched = false
    private var monitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Output.cleanUpAfterCrash()
        launched = true
        app.showAbout = { [weak self] in self?.showAbout() }
        showMainWindow()
        let args = CommandLine.arguments.dropFirst().filter { $0.hasPrefix("/") && FileManager.default.fileExists(atPath: $0) }
        pending += args.map { URL(fileURLWithPath: $0) }
        if !pending.isEmpty { app.open(pending); pending = [] }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { _ in Motion.refresh() }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .leftMouseDown { MainActor.assumeIsolated { self.clicked(event) }; return event }
            return MainActor.assumeIsolated { self.handle(event) } ? nil : event
        }
    }

    /// Finder's "Open With", and files dropped on the Dock icon.
    func application(_ application: NSApplication, open urls: [URL]) {
        if launched { app.open(urls) } else { pending += urls }
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { app.queue.active.isEmpty }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showMainWindow(); return true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        app.chat.stop()
        guard !app.queue.active.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Stop the running job and quit?"
        alert.informativeText = "The unfinished file is removed. Your originals stay as they are."
        alert.addButton(withTitle: "Stop and quit")
        alert.addButton(withTitle: "Keep running")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task { await app.queue.shutDown(); sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func showMainWindow() {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.identifier = NSUserInterfaceItemIdentifier("main")
        w.title = "Pulldown"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.collectionBehavior.insert(.fullScreenPrimary)
        let host = NSHostingView(rootView: Root(app: app, content: MainView()))
        host.sizingOptions = []
        let container = NSView(frame: w.contentView?.bounds ?? .zero)
        host.frame = container.bounds
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        w.contentView = container
        w.minSize = NSSize(width: 980, height: 600)
        if !w.setFrameUsingName("PulldownMain") { w.center() }
        w.setFrameAutosaveName("PulldownMain")
        window = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func showAbout() {
        if about == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 520), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.title = "About Pulldown"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: Root(app: app, content: AboutView()))
            w.center()
            about = w
        }
        about?.makeKeyAndOrderFront(nil)
    }

    /// A click outside the model picker closes it, and still does what it was meant for.
    private func clicked(_ event: NSEvent) {
        let chat = app.chat
        guard chat.pickerOpen, event.window === window, let height = window?.contentView?.bounds.height else { return }
        let point = CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
        if !chat.pickerFrame.contains(point), !chat.pickerChipFrame.contains(point) { animate(.base) { chat.pickerOpen = false } }
    }

    /// Keys menus can't express. Returns true if the key was used.
    private func handle(_ event: NSEvent) -> Bool {
        guard event.window === window else { return false }
        if app.menu.handle(event) { return true }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chat = app.chat
        if chat.pickerOpen, chat.pickerKey(event.keyCode, mods) { return true }
        if event.keyCode == 53 { // Esc: the innermost thing first
            if app.savingPreset != nil { animate(.base) { app.savingPreset = nil } }
            else if app.showsAllPresets { animate(.base) { app.showsAllPresets = false } }
            else if chat.isWorking, app.chatOpen { chat.stop() }
            else if app.chatOpen { app.toggleChat() }
            else { return false }
            return true
        }
        guard !(window?.firstResponder is NSText), mods.subtracting(.shift).isEmpty, let file = app.current else { return false }
        if file.media.image != nil {
            switch event.keyCode {
            case 123, 124:
                guard let i = app.files.firstIndex(where: { $0.id == file.id }) else { return false }
                let next = i + (event.keyCode == 124 ? 1 : -1)
                if app.files.indices.contains(next) { app.select(app.files[next]) }
            case 36, 76: app.run()
            default: return false
            }
            return true
        }
        switch event.keyCode {
        case 49: app.player.toggle()
        case 123, 124:
            let step = mods.contains(.shift) ? 1 : 1 / (file.media.video?.fps ?? 10)
            app.player.pause()
            app.player.seek((app.player.time + (event.keyCode == 124 ? step : -step)).clamped(0, file.media.duration))
        case 34: animate(.base) { app.setTrim(start: app.player.time) } // I
        case 31: animate(.base) { app.setTrim(end: app.player.time) } // O
        case 36, 76: app.run()
        default: return false
        }
        return true
    }
}

struct AppCommands: Commands {
    let app: AppModel

    var body: some Commands {
        CommandGroup(replacing: .appInfo) { Button("About Pulldown") { app.showAbout?() } }
        CommandGroup(replacing: .newItem) {
            Button("Open…") { app.openPanel() }.keyboardShortcut("o")
            Button("Add files…") { app.openPanel(adding: true) }.keyboardShortcut("o", modifiers: [.command, .shift]).disabled(app.files.isEmpty)
            Divider()
            Button("Close file") { if let f = app.current { app.close(f) } }.keyboardShortcut("w", modifiers: [.command, .shift]).disabled(app.current == nil)
        }
        CommandMenu("Edit plan") {
            Button("Run") { app.run() }.keyboardShortcut(.return, modifiers: .command).disabled(app.current == nil)
            Button("Stop all jobs") { app.queue.cancelAll() }.keyboardShortcut(".").disabled(app.queue.active.isEmpty)
            Divider()
            let kind = app.current?.media.kind ?? .video
            Menu("Convert to") {
                ForEach(Presets.formats(kind), id: \.self) { c in Button(c.title) { app.choose(c, for: kind) }.disabled(app.problem(c, kind) != nil) }
            }
            .disabled(app.current == nil)
            ForEach(Array(PresetKind.fitting(kind).enumerated()), id: \.element) { i, preset in
                Button(preset.title) { app.choose(.builtIn(preset)) }
                    .keyboardShortcut(i < 9 ? KeyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command) : nil)
                    .disabled(app.current == nil)
            }
            if !app.savedPresets.isEmpty {
                Divider()
                ForEach(app.savedPresets) { p in Button(p.name) { app.choose(.saved(p.id)) }.disabled(app.current == nil) }
            }
            Divider()
            Button("Start the trim here") { animate(.base) { app.setTrim(start: app.player.time) } }.disabled(app.current == nil || app.current?.media.image != nil)
            Button("End the trim here") { animate(.base) { app.setTrim(end: app.player.time) } }.disabled(app.current == nil || app.current?.media.image != nil)
            Button("Keep everything") { app.resetTrim() }.disabled(app.current?.isTrimmed != true)
            Button("Find scenes") { if let t = app.tools { app.current?.findScenes(t) } }.disabled(app.current?.media.video == nil || app.current?.scenes != nil)
            Button("Save as preset…") { if let f = app.current { app.offerSaving(app.plan(f), name: app.title) } }.disabled(app.current == nil)
        }
        CommandGroup(before: .toolbar) {
            Button(app.chatOpen ? "Hide chat" : "Show chat") { app.toggleChat() }.keyboardShortcut("k")
            Button("Model and effort…") { app.chat.togglePicker() }.keyboardShortcut("m", modifiers: [.command, .shift])
            Button("New conversation") { app.chat.newConversation() }.disabled(app.chat.messages.isEmpty)
            Button(app.queueOpen ? "Hide queue" : "Show queue") { app.toggleQueue() }.keyboardShortcut("j")
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Pulldown on GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/SebastianSchneiderbauer/Pulldown")!) }
        }
    }
}
