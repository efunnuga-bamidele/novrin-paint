import AppKit
import NovrinKit
import NovrinUI
import PaintCore
import PDFKit
import UniformTypeIdentifiers

/// What the views ask of the window.
@MainActor final class Actions { var run: (Command) -> Void = { _ in }, export: (Export) -> Void = { _ in }, film: (Film) -> Void = { _ in } }

/// The one window of the app.
@MainActor final class PaintWindow: NSObject, NSWindowDelegate {
    let desk: Desk, canvas: CanvasView, window: NSWindow, thumbs = Thumbs()
    /// Asks for a place. Tests answer by themselves.
    var askPlace: (NSSavePanel) -> URL? = { $0.runModal() == .OK ? $0.url : nil }
    var askFile: (NSOpenPanel) -> [URL] = { $0.runModal() == .OK ? $0.urls : [] }
    static let type = UTType(filenameExtension: PaintingFile.ending) ?? .data

    init?(_ folder: AppFolder) {
        guard let d = MTLCreateSystemDefaultDevice(), let b = Brushwork(d) else { return nil }
        desk = Desk(folder, Screen(d))
        canvas = CanvasView(desk, b)
        let actions = Actions()
        window = AppWindow.make(title: "Novrin Paint", minimum: NSSize(width: 1000, height: 680), content: RootView(desk: desk, canvas: canvas, thumbs: thumbs, actions: actions))
        super.init()
        window.delegate = self
        window.tabbingMode = .disallowed
        desk.canvas = { [weak canvas] in canvas }
        desk.askPlace = { [weak self] n in self?.place(n, Self.type, "One file with all layers, to go on painting later.") }
        actions.run = { [weak self] c in self.map { c.run($0.desk, $0) } }
        actions.export = { [weak self] in self?.export($0) }
        actions.film = { [weak self] in self?.film($0) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { NSApp.terminate(nil); return false }
    /// A Mac that is switched to another app may be put to sleep next.
    func windowDidResignKey(_ notification: Notification) { canvas.letGo(); desk.keeper.saveSoon(); desk.drawer.save() }

    // MARK: Files

    private static func safe(_ s: String) -> String { let t = s.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespaces); return t.isEmpty || t.hasPrefix(".") ? "Painting" : t }
    private func place(_ name: String, _ type: UTType, _ words: String) -> URL? { let p = NSSavePanel(); p.allowedContentTypes = [type]; p.nameFieldStringValue = Self.safe(name); p.message = words; return askPlace(p) }
    func open() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [Self.type] + Desk.pictures
        p.message = "A painting, or a picture that becomes the first layer of a new one."
        if let u = askFile(p).first { open(u) }
    }
    func open(_ u: URL) { Task { if u.pathExtension.lowercased() == PaintingFile.ending { await desk.open(u) } else { await desk.new(from: u) } } }
    func addPicture() { let p = NSOpenPanel(); p.allowedContentTypes = Desk.pictures; p.allowsMultipleSelection = true; p.message = "Each picture becomes a layer. Its file is not changed."; askFile(p).prefix(20).forEach(desk.add) }

    private let writing = DispatchGroup(), queue = DispatchQueue(label: "org.novrin.paint.export", qos: .userInitiated), results = Results()
    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [(URL, Result<Void, any Error>)] = []
        func add(_ u: URL, _ r: Result<Void, any Error>) { lock.withLock { all.append((u, r)) } }
        func take() -> [(URL, Result<Void, any Error>)] { lock.withLock { defer { all = [] }; return all } }
    }
    func export(_ e: Export) {
        desk.leaveMoving()
        desk.run { [self] in
            desk.painter.settle()
            guard let lost = desk.mayLose("Export"), let u = place(desk.name, e.kind.type, "The painting itself stays as it is.") else { return }
            let p = desk.picture
            desk.say("Writing “\(u.lastPathComponent)”…", long: true)
            writing.enter()
            queue.async { [writing, results, weak self] in
                results.add(u, Result { try e.write(p, to: u, losing: lost) })
                writing.leave()
                Task { @MainActor in self?.report() }
            }
        }
    }
    func film(_ f: Film) {
        guard let u = place(desk.name + " film", .mpeg4Movie, "A short film of how it was painted.") else { return }
        desk.say("Writing “\(u.lastPathComponent)”…", long: true)
        writing.enter()
        Task { [writing, results, weak self] in
            let i = await Desk.apart { f.images() }
            do { try await Film.write(i, to: u); results.add(u, .success(())) } catch { results.add(u, .failure(error)) }
            writing.leave()
            self?.report()
        }
    }
    /// Says what became of the files, each one once. False when one was not written.
    @discardableResult private func report() -> Bool {
        var isRight = true
        for (u, r) in results.take() {
            switch r {
            case .success: desk.say("Saved as “\(u.lastPathComponent)”.")
            case .failure(let e): isRight = false; desk.say(""); desk.tell("“\(u.lastPathComponent)” could not be written.", (e as? Trouble)?.text ?? e.localizedDescription)
            }
        }
        return isRight
    }
    /// Files that are being written are waited for, then the user decides.
    func mayQuit() -> Bool {
        let end = Date().addingTimeInterval(4)
        while desk.isSaving || writing.wait(timeout: .now()) != .success, Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        if !desk.isSaving, writing.wait(timeout: .now()) == .success { return report() }
        let a = NSAlert()
        a.messageText = "A file is still being written."; a.informativeText = "Without waiting it will be missing or old. The painting itself is kept in the app."
        a.addButton(withTitle: "Wait"); a.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        return desk.ask(a) == .alertSecondButtonReturn
    }

    // MARK: Printing

    func printing(_ info: NSPrintInfo = .shared) -> NSPrintOperation? {
        desk.leaveMoving(); desk.painter.settle()
        var e = Export()
        e.kind = .pdf
        guard let d = try? e.data(desk.picture), let pages = PDFDocument(data: d) else { return nil }
        let info = info.copy() as! NSPrintInfo
        info.orientation = desk.picture.width > desk.picture.height ? .landscape : .portrait
        info.isHorizontallyCentered = true; info.isVerticallyCentered = true
        let op = pages.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true)
        op?.jobTitle = Self.safe(desk.name)
        return op
    }
    func printPainting() { guard let op = printing() else { return desk.tell("This cannot be printed.", "The page could not be made.") }; guard desk.mayLose("Print") != nil else { return }; op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil) }
}
