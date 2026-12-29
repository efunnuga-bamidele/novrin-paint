import AppKit
import NovrinKit
import NovrinUI
import PaintCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private(set) var main: PaintWindow?
    private var waiting: [URL] = []
    private var look: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = menu()
        // A pen sends many more places than the screen has pictures. All of them are wanted
        NSEvent.isMouseCoalescingEnabled = false
        NSEvent.addLocalMonitorForEvents(matching: .tabletProximity) { [weak self] e in MainActor.assumeIsolated { self?.main?.canvas.near(e) }; return e }
        #if DEBUG
        if Demo.runIfAsked(self) { return }
        #endif
        start(AppFolder(app: "Novrin Paint"))
    }
    @discardableResult func start(_ folder: AppFolder, shows: Bool = true) -> PaintWindow {
        guard let w = PaintWindow(folder) else {
            let a = NSAlert()
            a.messageText = "Novrin Paint cannot start."; a.informativeText = "The graphics of this Mac could not be prepared."
            a.runModal()
            exit(1)
        }
        main = w
        look = NSApp.observe(\.effectiveAppearance, options: [.initial, .new]) { [weak self] _, _ in Task { @MainActor in self?.followLook() } }
        followLook()
        if shows { w.window.makeKeyAndOrderFront(nil); NSApp.activate() }
        Task {
            await w.desk.start()
            w.canvas.focus()
            waiting.forEach(w.open)
            waiting = []
        }
        return w
    }
    /// The ground around the canvas is light or dark like the Mac; the window is always dark.
    func followLook() { main?.desk.isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }

    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        guard let w = main, w.desk.isReady else { waiting += files.prefix(1); return }
        files.prefix(1).forEach(w.open)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { main?.window.makeKeyAndOrderFront(nil); return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { guard let main else { return .terminateNow }; return main.mayQuit() && main.desk.quit() ? .terminateNow : .terminateCancel }

    // MARK: Menu

    private func menu() -> NSMenu {
        let m = MainMenu.make(app: "Novrin Paint", extra: Command.menus())
        // The family has Edit after our menus; here it comes behind File, as usual on the Mac
        if let edit = m.items.first(where: { $0.submenu?.title == "Edit" }) {
            m.removeItem(edit)
            m.insertItem(edit, at: 2)
            let e = edit.submenu!
            e.item(withTitle: "Undo")?.action = #selector(undoPainting(_:))
            e.item(withTitle: "Redo")?.action = #selector(redoPainting(_:))
            for g in Command.edit { e.addItem(.separator()); g.forEach { e.addItem($0.item()) } }
        }
        return m
    }
    /// The keyboard writes text now, or a sheet is in front: these keys are never meant for the painting.
    var isTyping: Bool {
        guard let w = main?.window else { return true }
        if let key = NSApp.keyWindow, key !== w { return true }
        return w.attachedSheet != nil || w.firstResponder is NSText
    }
    @objc func command(_ sender: NSMenuItem) { if let c = Command(rawValue: sender.tag), let w = main, w.window.attachedSheet == nil, c.isPossible(w.desk, typing: isTyping) { c.run(w.desk, w) } }
    @objc func undoPainting(_ sender: Any?) { if isTyping { NSApp.sendAction(Selector(("undo:")), to: nil, from: sender) } else { main?.desk.undo() } }
    @objc func redoPainting(_ sender: Any?) { if isTyping { NSApp.sendAction(Selector(("redo:")), to: nil, from: sender) } else { main?.desk.redo() } }
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        guard let w = main else { return false }
        let d = w.desk
        switch i.action {
        case #selector(command(_:)):
            guard let c = Command(rawValue: i.tag) else { return false }
            i.state = c.isOn(d) ? .on : .off
            if let t = c.title(d) { i.title = t }
            return w.window.attachedSheet == nil && c.isPossible(d, typing: isTyping)
        case #selector(undoPainting(_:)): i.title = isTyping ? "Undo" : "Undo" + (d.editor.undoName.map { " \($0)" } ?? ""); return isTyping || (d.page == .paint && (d.editor.undoName != nil || d.lifted != nil))
        case #selector(redoPainting(_:)): i.title = isTyping ? "Redo" : "Redo" + (d.editor.redoName.map { " \($0)" } ?? ""); return isTyping || (d.page == .paint && d.editor.redoName != nil)
        default: return true
        }
    }
}

IconExport.runIfAsked(emblem: .paint, palette: .plum)
// Each part of the working copy is an open file, and macOS gives an app only 256
var files = rlimit()
if getrlimit(RLIMIT_NOFILE, &files) == 0 { files.rlim_cur = min(files.rlim_max, 10_240); setrlimit(RLIMIT_NOFILE, &files) }
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.regular)
NSApp.run()
