import AppKit
import NovrinKit
import Observation
import PaintCore

enum Tool: String, CaseIterable {
    case brush, rubber, pick, fill, gradient, box, ellipse, lasso, like, move, crop, guide, hand
    var title: String { switch self { case .brush: "Brush"; case .rubber: "Rubber"; case .pick: "Eyedropper"; case .fill: "Fill"; case .gradient: "Gradient"; case .box: "Choose a box"; case .ellipse: "Choose an ellipse"; case .lasso: "Lasso"; case .like: "Choose by colour"; case .move: "Move, scale, turn, bend"; case .crop: "Cut the canvas"; case .guide: "Guides and mirrors"; case .hand: "Hand" } }
    var key: String { switch self { case .brush: "b"; case .rubber: "e"; case .pick: "i"; case .fill: "g"; case .gradient: "d"; case .box: "m"; case .ellipse: "o"; case .lasso: "l"; case .like: "w"; case .move: "v"; case .crop: "c"; case .guide: "u"; case .hand: "h" } }
    var symbol: String { switch self { case .brush: "paintbrush.pointed.fill"; case .rubber: "eraser.fill"; case .pick: "eyedropper.halffull"; case .fill: "drop.fill"; case .gradient: "square.lefthalf.filled"; case .box: "rectangle.dashed"; case .ellipse: "circle.dashed"; case .lasso: "lasso"; case .like: "wand.and.stars"; case .move: "arrow.up.and.down.and.arrow.left.and.right"; case .crop: "crop"; case .guide: "ruler"; case .hand: "hand.raised.fill" } }
    var paints: Bool { self == .brush || self == .rubber }
    var chooses: Bool { [.box, .ellipse, .lasso, .like].contains(self) }
}

/// The open painting and everything that is done with it.
@MainActor @Observable final class Desk {
    enum Page { case start, paint }
    private(set) var page = Page.start
    private(set) var editor = Editor(Picture.new(64, 64))
    private(set) var film = Film()
    /// The file of the user it belongs to.
    private(set) var origin: Origin?
    /// Before it has a file.
    private(set) var copy: WorkCopy?
    var picture: Picture { editor.picture }

    var tool = Tool.brush { didSet { if tool != oldValue { toolChanged(oldValue) } } }
    /// While a key is held, another tool takes its place.
    var borrowed: Tool?
    var hand: Tool { borrowed ?? tool }

    // Settings of the tools
    var join = Picture.Join.new
    var soft = 0.0
    var tolerance = 0.12
    var isJoined = true
    var looksAtAll = true
    var gradientIsRound = false
    var gradientToClear = false
    /// The piece that is being moved.
    private(set) var lifted: Lifted?
    @ObservationIgnored private var liftedFrom = 0
    var form: Form?
    var keepsShape = true
    var crop: Box?

    // What the window shows
    private(set) var said = ""
    private(set) var busy: String?
    private(set) var isReady = false
    var zoom = 1.0
    var turn = 0.0
    var isMirrored = false
    var showsNew = false
    var showsExport = false
    var showsFilm = false
    var showsSize = false
    var showsPaper = false
    var showsBrush = false
    var progress: Double?
    /// The Mac shows itself dark.
    var isDark = false { didSet { if isDark != oldValue { canvas()?.followLook(isDark) } } }
    /// The Mac has too little memory for more.
    private(set) var isShort = false

    let drawer: Drawer, keeper = Keeper()
    let painter: Painter, folder: AppFolder
    @ObservationIgnored var canvas: () -> CanvasView? = { nil }
    @ObservationIgnored var ask: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
    @ObservationIgnored private var saying: Task<Void, Never>?
    /// Heavy work: one after the other, never on the main thread.
    @ObservationIgnored private let jobs = DispatchQueue(label: "org.novrin.paint.jobs", qos: .userInitiated)
    @ObservationIgnored private let frames = DispatchQueue(label: "org.novrin.paint.film", qos: .utility)
    @ObservationIgnored private var isWorking = false
    @ObservationIgnored private var waiting: [() -> Void] = []
    var works: URL { folder.file("Work") }

    init(_ f: AppFolder, _ s: Screen) {
        folder = f; drawer = Drawer(f); painter = Painter(s)
        painter.picture = { [weak self] in self?.editor.picture }
        painter.store = { [weak self] in self?.copy?.store }
        painter.mayStart = { [weak self] in self.map { !$0.isWorking && $0.lifted == nil } ?? false }
        painter.onStroke = { [weak self] in self?.painted($0, $1) }
        painter.onHalf = { [weak self] p in guard let self else { return }; self.keeper.changed(Work(p, film: self.film, origin: self.origin.map { var o = $0; o.isChanged = true; return o })) }
        painter.onRefused = { [weak self] in self?.refused() }
        painter.onShown = { [weak self] in self?.canvas()?.refresh() }
        drawer.onTrouble = { [weak self] in self?.say($0, long: true) }
        keeper.onWritten = { [weak self] in self?.measure() }
    }

    // MARK: Words

    func say(_ t: String, long: Bool = false) {
        said = t
        saying?.cancel()
        guard !t.isEmpty else { return }
        saying = Task { [weak self] in try? await Task.sleep(for: .seconds(long ? 20 : 4)); if !Task.isCancelled { self?.said = "" } }
    }
    func tell(_ title: String, _ text: String) { let a = NSAlert(); a.messageText = title; a.informativeText = text; _ = ask(a) }
    private func refused() {
        let p = picture
        guard let l = p[p.active] else { return say("Choose a layer first.") }
        if p.isLocked(l.id) { return say("“\(l.name)” is locked.") }
        if l.isGroup, !p.isOnMask { return say("“\(l.name)” is a group. Choose a layer in it.") }
        if p.isOnMask { return say("Smudging does not work on a mask.") }
        say("Nothing can be painted here.")
    }
    var name: String { origin.map { URL(fileURLWithPath: $0.path).deletingPathExtension().lastPathComponent } ?? "Untitled painting" }
    var file: URL? { origin.map { URL(fileURLWithPath: $0.path) } }
    /// Something is not in a file of the user yet.
    var isUnsaved: Bool { page == .paint && (origin?.isChanged ?? true) }

    // MARK: Changing

    /// Runs now, or after the heavy work that is going on.
    func run(_ f: @escaping () -> Void) { if isWorking { waiting.append(f) } else { f() } }
    var isIdle: Bool { !isWorking && waiting.isEmpty && !painter.isPainting }
    private func ended(lifts: Bool = true) {
        isWorking = false; busy = nil; progress = nil
        var again = lifts
        while !isWorking, !waiting.isEmpty {
            // Asked for while a piece was being lifted: the piece belongs to the picture before that
            if lifted != nil { lifted = nil; form = nil; wantsLaying = false; again = true; painter.show(editor.picture, nil, choice: true); canvas()?.overlay.needsDisplay = true }
            waiting.removeFirst()()
        }
        painter.pump()
        if again { liftAgain() }
    }
    /// Waits until nothing is being worked out or saved any more.
    func calm() async { leaveMoving(); while isWorking || !waiting.isEmpty || isSaving { try? await Task.sleep(for: .milliseconds(10)) } }

    /// Work on the picture away from the main thread. Everything else waits for it.
    func work(_ name: String, _ label: String? = nil, choice: Bool = false, _ body: @escaping @Sendable (inout Picture, Store) throws -> Void) {
        leaveMoving()
        run { [self] in
            guard let store = copy?.store, page == .paint else { return }
            painter.settle()
            guard !isFull() else { return }
            isWorking = true
            let p = editor.picture
            if let label { let mine = Task { [weak self] in try? await Task.sleep(for: .milliseconds(350)); if !Task.isCancelled { self?.busy = label } }; saying0 = mine }
            jobs.async { [weak self] in
                let r = Result { () throws -> Picture in var q = p; try body(&q, store); return q }
                Task { @MainActor in
                    guard let self else { return }
                    self.saying0?.cancel()
                    switch r {
                    case .success(let q): self.commit(name, q)
                    case .failure(let e): self.say((e as? Trouble)?.text ?? e.localizedDescription)
                    }
                    self.ended()
                }
            }
        }
    }
    @ObservationIgnored private var saying0: Task<Void, Never>?
    /// Small changes that take no time, such as the strength of a layer. Same `key`: one step of undo.
    func change(_ name: String, key: String? = nil, _ body: @escaping (inout Picture) throws -> Void) {
        leaveMoving()
        run { [self] in
            guard page == .paint else { return }
            painter.settle()
            var p = editor.picture
            do { try body(&p) } catch { return say((error as? Trouble)?.text ?? error.localizedDescription) }
            commit(name, p, key: key)
            liftAgain()
        }
    }
    /// What undo does not bring back: which layer is chosen, where the guides are.
    func set(counts: Bool = false, _ body: @escaping (inout Picture) -> Void) {
        leaveMoving()
        run { [self] in
            guard page == .paint else { return }
            painter.settle()
            let old = editor.picture
            editor.set(body)
            show(old)
            touched(counts: counts)
            liftAgain()
        }
    }
    func close() { editor.close() }
    private func commit(_ name: String, _ p: Picture, key: String? = nil) {
        let old = editor.picture
        editor.commit(name, p, key: key)
        show(old)
        touched()
        frame()
    }
    private func painted(_ p: Picture, _ kind: Brush.Kind) {
        // The tiles are shown already
        editor.commit(kind.title, p)
        if kind != .rubber, kind != .smudge { drawer.used(drawer.content.colour) }
        touched()
        frame()
    }
    private func show(_ old: Picture) {
        let new = editor.picture
        let choice: Bool = switch (old.selection, new.selection) { case (nil, nil): false; case (let a?, let b?): !a.isSame(b); default: true }
        painter.show(new, new.difference(old), choice: choice)
        if old.grid != new.grid { canvas()?.sizeChanged() }
        canvas()?.overlay.needsDisplay = true
    }
    /// Goes up with everything that belongs into the file.
    @ObservationIgnored private var changes = 0
    /// After every change.
    private func touched(counts: Bool = true) {
        if counts { changes += 1 }
        if counts, origin != nil, origin?.isChanged == false { origin!.isChanged = true }
        keeper.changed(Work(editor.picture, film: film, origin: origin))
        copy?.store.tick()
        keeper.relieve()
        measure()
    }
    func undo() { step { $0.undo() } }
    func redo() { step { $0.redo() } }
    private func step(_ f: @escaping (inout Editor) -> Bool) {
        if lifted != nil { return cancelMoving() }
        run { [self] in
            guard page == .paint else { return }
            painter.settle()
            let old = editor.picture
            if f(&editor) { show(old); touched() }
            liftAgain()
        }
    }

    // MARK: Memory

    private static let memory = Int(clamping: ProcessInfo.processInfo.physicalMemory)
    @ObservationIgnored var most = Desk.memory
    private func measure() {
        guard let s = copy?.store else { return }
        // What is over the budget should have gone to the disk. When that fails for long, it stays here
        let short = s.unwritten > most / 2 || s.resident > most / 10 * 6
        if short != isShort { isShort = short }
    }
    /// True, with a word to the user, when nothing more may be added.
    private func isFull() -> Bool {
        guard let s = copy?.store, s.unwritten > most / 10 * 7 else { return false }
        say("There is not enough memory for more until the disk can be written again. Free some room on the disk, or save the painting somewhere else.", long: true)
        return true
    }
    func forgetUndo() { run { [self] in painter.settle(); editor.forget(); touched(); say("The steps before are forgotten.") } }

    // MARK: Painting

    var brush: Brush { get { drawer[tool == .rubber ? drawer.content.rubber : drawer.content.brush] } set { drawer[newValue.id] = newValue } }
    func take(_ b: Brush) { if b.kind == .rubber { drawer.content.rubber = b.id; tool = .rubber } else { drawer.content.brush = b.id; tool = .brush } }
    func down(_ t: Touch, erases: Bool) {
        guard page == .paint, !isFull() else { return }
        painter.down(t, erases ? (brush.kind == .rubber ? brush : drawer[drawer.content.rubber]) : brush, drawer.content.colour, erases: false)
    }
    func pick(_ p: V, other: Bool = false) {
        painter.settle()
        guard let c = picture.colour(at: Int(p.x.rounded(.down)), Int(p.y.rounded(.down))) else { return }
        if other { drawer.content.other = c } else { drawer.content.colour = c }
    }
    func swapColours() { let c = drawer.content.colour; drawer.content.colour = drawer.content.other; drawer.content.other = c }

    // MARK: Moving a piece

    private func toolChanged(_ old: Tool) {
        if old == .move, tool != .move { leaveMoving() }
        if old == .crop, tool != .crop { crop = nil }
        if tool == .move { lift() }
        if tool == .crop { crop = picture.grid.box }
        canvas()?.toolChanged()
    }
    /// Takes what is chosen, or the layer, off the canvas to move it.
    func lift() {
        run { [self] in
            guard let store = copy?.store, lifted == nil, page == .paint else { return }
            painter.settle()
            guard !isFull() else { return }
            isWorking = true
            let p = editor.picture, version = editor.version
            jobs.async { [weak self] in
                let r = Result { try p.lift(store) }
                Task { @MainActor in
                    guard let self else { return }
                    switch r {
                    case .success(let l): if self.tool == .move { self.lifted = l; self.liftedFrom = version; self.form = Form(l.box); self.canvas()?.overlay.needsDisplay = true }
                    case .failure(let e): self.say((e as? Trouble)?.text ?? e.localizedDescription)
                    }
                    self.ended(lifts: false)
                }
            }
        }
    }
    /// The tool is still there after something else was done: it takes the piece again.
    private func liftAgain() { if tool == .move { Task { if tool == .move, lifted == nil, !isWorking, waiting.isEmpty { lift() } } } }
    @ObservationIgnored private var isLaying = false
    @ObservationIgnored private var wantsLaying = false
    /// The picture with the piece where it is pulled to. Only the newest place is worked out.
    func pull(_ f: Form) {
        guard let l = lifted, let store = copy?.store, f.isPossible else { return }
        form = f
        canvas()?.overlay.needsDisplay = true
        if isLaying { wantsLaying = true; return }
        isLaying = true
        jobs.async { [weak self] in
            let p = l.laid(f, store)
            Task { @MainActor in
                guard let self else { return }
                self.isLaying = false
                guard self.lifted != nil, self.lifted!.box == l.box else { return }
                self.painter.show(p, nil, choice: l.picture.selection != nil)
                if self.wantsLaying, let f = self.form { self.wantsLaying = false; self.pull(f) }
            }
        }
    }
    func leaveMoving() {
        guard let l = lifted, let f = form else { return }
        let from = liftedFrom
        lifted = nil; form = nil; wantsLaying = false
        canvas()?.overlay.needsDisplay = true
        if f == Form(l.box) { painter.show(editor.picture, nil, choice: true); return liftAgain() }
        // The shown picture is another one than the painting: everything is drawn again
        run { [self] in
            guard let store = copy?.store else { return }
            isWorking = true
            jobs.async { [weak self] in
                let p = l.laid(f, store)
                Task { @MainActor in
                    guard let self else { return }
                    // Never over something newer
                    if self.editor.version == from { self.commit("Move", p) }
                    self.painter.show(self.editor.picture, nil, choice: true)
                    self.ended()
                }
            }
        }
    }
    func cancelMoving() { guard lifted != nil else { return }; lifted = nil; form = nil; wantsLaying = false; jobs.async { [weak self] in Task { @MainActor in guard let self else { return }; self.painter.show(self.editor.picture, nil, choice: true); self.canvas()?.overlay.needsDisplay = true } }; tool = .brush }
    /// Ready: the piece stays where it is, and can be painted on.
    func endMoving() { tool = .brush }
    func bend(_ on: Bool) { guard var f = form else { return }; if on { f = f.bent() } else { f.net = nil }; pull(f) }

    func endCrop() { guard let c = crop else { return }; crop = nil; tool = .brush; if c != picture.grid.box { work("Cut the Canvas", "Cutting…") { p, s in p = try p.cut(to: c, s) } } }

    // MARK: Playback

    @ObservationIgnored private var isFraming = false
    private func frame() {
        guard film.isDue() else { return }
        let p = editor.picture, mine = copy
        let keep: @Sendable (Data?) -> Void = { [weak self] d in Task { @MainActor in if let self, let d, self.copy === mine, mine != nil { self.film.add(d) } } }
        if p.paper.colour != nil {
            // What the screen shows is blended already; blending a large painting once more after every stroke would take longer than the stroke
            painter.queue.async { [frames, screen = painter.screen] in if let i = screen.small() { frames.async { keep(Film.frame(i)) } } }
        } else {
            // Only one at a time; steps that come meanwhile are left out
            guard !isFraming else { return }
            isFraming = true
            frames.async { [weak self] in keep(Film.frame(p)); Task { @MainActor in self?.isFraming = false } }
        }
    }

    // MARK: Paintings

    /// Shows a painting. What was open before is closed already.
    private func place(_ c: WorkCopy, _ w: Work, isNew: Bool) {
        painter.settle()
        copy = c
        editor = Editor(w.picture)
        editor.limit = min(Limits.undoBytes, max(1 << 28, (c.free ?? Int.max) / 4))
        film = w.film; origin = w.origin
        keeper.open(c)
        page = .paint
        lifted = nil; form = nil; crop = nil
        if tool == .move || tool == .crop { tool = .brush }
        painter.show(w.picture, nil, choice: true)
        canvas()?.opened()
        measure()
        remember()
        if isNew { keeper.changed(Work(w.picture, film: film, origin: origin)) }
    }
    func new(_ w: Int, _ h: Int, space: Picture.Space, paper: Paper, dpi: Double) async {
        await calm()
        guard Limits.fits(w, h), !isOpening, leave() else { return }
        do {
            let c = try WorkCopy.new(in: works)
            var p = Picture.new(w, h, space: space, paper: paper)
            p.dpi = dpi
            place(c, Work(p), isNew: true)
        } catch { tell("A new painting could not be made.", (error as? Trouble)?.text ?? error.localizedDescription) }
    }
    /// The painting that was open when the app was quit, or when it stopped by itself.
    func start() async {
        let root = works, all = await Self.apart { WorkCopy.left(in: root) }
        lefts = all.compactMap(Left.init)
        let asked = try? String(contentsOf: folder.file("open"), encoding: .utf8)
        // If opening it should ever stop the app, the next start shows the first page
        remember()
        if let l = lefts.first(where: { $0.id == asked }) { await reopen(l) }
        isReady = true
        if let n = drawer.notice { drawer.notice = nil; tell("Something is wrong with your brushes.", n) }
    }
    /// Work that waits for a disk, away from the main thread and from Swift's few threads.
    nonisolated static func apart<T: Sendable>(_ f: @escaping @Sendable () -> T) async -> T { await withCheckedContinuation { c in DispatchQueue(label: "org.novrin.paint.apart", qos: .userInitiated).async { c.resume(returning: f()) } } }

    /// A working copy that nobody has open.
    struct Left: Identifiable { let folder: URL, about: WorkCopy.About; var id: String { folder.lastPathComponent }
        init?(_ f: URL) { guard let a = WorkCopy.about(f) else { return nil }; folder = f; about = a }
        var name: String { about.origin.map { URL(fileURLWithPath: $0.path).deletingPathExtension().lastPathComponent } ?? "Untitled painting" }
        var look: URL { folder.appendingPathComponent("look.jpg") }
    }
    private(set) var lefts: [Left] = []
    func findLefts() { let root = works; Task { let all = await Self.apart { WorkCopy.left(in: root) }; lefts = all.compactMap(Left.init) } }
    func reopen(_ l: Left) async {
        await calm()
        guard !isOpening, leave() else { return }
        isOpening = true; defer { isOpening = false }
        let r = await Self.apart { Result { try WorkCopy.reopen(l.folder) } }
        switch r {
        case .success(let r):
            // An incomplete painting never goes back over its complete file
            var w = r.work
            if r.missing > 0 { w.origin = nil }
            place(r.copy, w, isNew: r.missing > 0)
            lefts.removeAll { $0.id == l.id }
            if r.missing > 0 { tell("Some small parts of this painting are missing.", "\(r.missing) pieces of 128 × 128 dots could not be read and are empty now. Everything else is here." + (r.work.origin == nil ? "" : " It is a new painting now; the file it came from was not changed.")) }
        case .failure(let e): tell("“\(l.name)” could not be opened.", ((e as? Trouble)?.text ?? e.localizedDescription) + "\n\nNothing was deleted.")
        }
    }
    func delete(_ l: Left) {
        let a = NSAlert()
        a.messageText = "Delete “\(l.name)”?"; a.informativeText = l.about.origin == nil ? "It was never saved as a file. This cannot be undone." : "Only the changes since it was last saved are deleted. The file stays."
        a.addButton(withTitle: "Delete").hasDestructiveAction = true; a.addButton(withTitle: "Cancel")
        guard ask(a) == .alertFirstButtonReturn else { return }
        guard WorkCopy.delete(left: l.folder) else { return tell("“\(l.name)” was not deleted.", "It is open in another copy of the app.") }
        lefts.removeAll { $0.id == l.id }
    }
    private(set) var isOpening = false
    /// Which working copy opens by itself at the next start.
    private func remember() { try? folder.write(Data((copy?.folder.lastPathComponent ?? "").utf8), to: "open") }

    func open(_ u: URL, rescue: Bool = false) async {
        guard !isOpening else { return }
        if page == .paint, let o = origin, URL(fileURLWithPath: o.path).resolvingSymlinksInPath() == u.resolvingSymlinksInPath() { return }
        if !rescue { let root = works; lefts = await Self.apart { WorkCopy.left(in: root) }.compactMap(Left.init) }
        if !rescue, let l = lefts.first(where: { $0.about.origin?.path == u.path && $0.about.origin?.isChanged == true }) {
            let a = NSAlert()
            a.messageText = "“\(l.name)” has changes that are not in the file yet."; a.informativeText = "The app kept them. Go on with them, or open the file as it was last saved? Nothing is deleted."
            a.addButton(withTitle: "Go On with the Changes"); a.addButton(withTitle: "Open the File"); a.addButton(withTitle: "Cancel")
            switch ask(a) { case .alertFirstButtonReturn: return await reopen(l); case .alertSecondButtonReturn: break; default: return }
        }
        await calm()
        guard !isOpening, leave() else { return }
        isOpening = true; defer { isOpening = false; progress = nil }
        let root = works
        progress = 0
        let count: @Sendable (Double) -> Void = { [weak self] p in Task { @MainActor in self?.progress = p } }
        let r = await Self.apart { () -> Result<(WorkCopy, Work, Int, Stamp?), any Error> in
            Result {
                let c = try WorkCopy.new(in: root)
                do {
                    let stamp = Stamp(u), r = try PaintingFile.open(u, c.store, rescue: rescue, progress: count)
                    return (c, r.work, r.missing, stamp)
                } catch { c.discard(); throw error }
            }
        }
        switch r {
        case .success(let (c, w, missing, stamp)):
            var w = w
            // What could only be read in part never goes back over the damaged file by itself
            w.origin = rescue ? nil : Origin(path: u.path, stamp: stamp, isChanged: false)
            place(c, w, isNew: true)
            if !rescue { drawer.opened(u, w.picture.width, w.picture.height) }
            if missing > 0 { tell("Most of this painting could be read.", "\(missing) pieces of 128 × 128 dots are empty. It is a new painting now; the damaged file was not changed.") }
        case .failure(let e):
            let t = e as? Trouble
            if t?.kind == .damaged, !rescue {
                let a = NSAlert()
                a.messageText = "“\(u.lastPathComponent)” is damaged."; a.informativeText = "\(t!.text) The app can try to read the rest of it as a new painting. The file itself is not changed."
                a.addButton(withTitle: "Read What Is Left"); a.addButton(withTitle: "Cancel")
                if ask(a) == .alertFirstButtonReturn { isOpening = false; await open(u, rescue: true) }
            } else { tell("“\(u.lastPathComponent)” could not be opened.", t?.text ?? e.localizedDescription) }
        }
    }

    // MARK: Saving

    enum Saved { case saved, stopped, failed }
    @ObservationIgnored private var saves = 0
    /// Saves into a file. The painting can be worked on meanwhile.
    func save(to u: URL, replacing: Bool, losing: Int? = nil) async -> Saved {
        guard page == .paint, let mine = copy else { return .failed }
        leaveMoving()
        // One save after the other: the second must know the file that the first one made
        while isWorking || isSaving { try? await Task.sleep(for: .milliseconds(10)) }
        // The name was chosen for this painting, not for the one that came meanwhile
        guard page == .paint, copy === mine else { tell("“\(u.lastPathComponent)” was not saved.", "Another painting was opened before it could begin. The one before is kept in the app, on the first page."); return .failed }
        painter.settle()
        let isOwn = origin?.path == u.path, expected = isOwn ? origin?.stamp : nil
        let w = Work(editor.picture, film: film), version = changes
        // What is clear in this file already, or what the user has just agreed to
        let known = losing ?? (isOwn ? origin?.lost : nil) ?? 0
        saves += 1
        progress = 0; busy = "Saving…"
        let count: @Sendable (Double) -> Void = { [weak self] p in Task { @MainActor in if self?.busy != nil { self?.progress = p } } }
        let r = await Self.apart { Result { try PaintingFile.save(w, to: u, expected: expected, replacing: replacing, losing: known, progress: count) } }
        saves -= 1
        progress = nil; busy = nil
        guard copy === mine else { return .failed }
        switch r {
        case .success(let stamp):
            origin = Origin(path: u.path, stamp: stamp, isChanged: changes != version)
            if known > 0 { origin?.lost = known }
            keeper.changed(Work(editor.picture, film: film, origin: origin))
            drawer.opened(u, w.picture.width, w.picture.height)
            say("Saved.")
            return .saved
        case .failure(let e):
            let t = e as? Trouble, a = NSAlert()
            a.messageText = t?.kind == .changedOutside ? "“\(u.lastPathComponent)” was changed by something else." : "“\(u.lastPathComponent)” could not be saved."
            a.informativeText = (t?.text ?? e.localizedDescription) + (t?.kind == .changedOutside ? " Saving here would remove those changes." : "\n\nThe painting is still safe in the app, and the file was not touched.")
            if t?.kind == .changedOutside {
                a.addButton(withTitle: "Save as Another File…"); a.addButton(withTitle: "Replace It").hasDestructiveAction = true; a.addButton(withTitle: "Cancel")
                switch ask(a) { case .alertFirstButtonReturn: return await saveAs(); case .alertSecondButtonReturn: return await save(to: u, replacing: true); default: return .stopped }
            }
            if t?.kind == .damaged, mine.store.lost > known {
                // All of it is read once, so that the question names everything that is missing
                saves += 1; busy = "Reading the painting…"
                let lost = await Self.apart { PaintingFile.lost(w.picture) }
                saves -= 1; busy = nil
                guard copy === mine else { return .failed }
                a.informativeText = "\(lost) part\(lost == 1 ? "" : "s") of 128 × 128 dots of the painting could not be read back from the disk. The app can save the rest; the missing parts will be clear. Choose a new name, so that an older file stays complete."
                a.addButton(withTitle: "Save the Rest…"); a.addButton(withTitle: "Cancel")
                guard ask(a) == .alertFirstButtonReturn, let to = askPlace(name) else { return .stopped }
                // Only for this one file, and only for what is known now
                return await save(to: to, replacing: true, losing: lost)
            }
            a.addButton(withTitle: "Save as Another File…"); a.addButton(withTitle: "Cancel")
            return ask(a) == .alertFirstButtonReturn ? await saveAs() : .failed
        }
    }
    @ObservationIgnored var askPlace: (String) -> URL? = { _ in nil }
    func save() async -> Saved { if let f = file { return await save(to: f, replacing: false) }; return await saveAs() }
    func saveAs() async -> Saved { guard let u = askPlace(name) else { return .stopped }; return await save(to: u, replacing: true) }
    var isSaving: Bool { saves > 0 }
    /// How many lost parts the user knows of and goes on without; nil when they do not want to.
    func mayLose(_ what: String) -> Int? {
        guard let n = copy?.store.lost, n > origin?.lost ?? 0 else { return copy?.store.lost ?? 0 }
        let a = NSAlert()
        a.messageText = "Parts of this painting are missing."; a.informativeText = "\(n) part\(n == 1 ? "" : "s") of 128 × 128 dots could not be read back from the disk and are clear now."
        a.addButton(withTitle: what + " Without Them"); a.addButton(withTitle: "Cancel")
        return ask(a) == .alertFirstButtonReturn ? n : nil
    }

    /// Before another painting comes. What is not in a file is kept in the app; nothing gets lost without a word.
    /// False when something is still going on.
    @discardableResult func leave() -> Bool {
        guard page == .paint else { return true }
        leaveMoving()
        if isWorking || isSaving { say("Wait a moment, something is still being worked out."); return false }
        painter.settle()
        let isKept = isUnsaved && !(origin == nil && editor.steps == 0 && editor.redoName == nil && film.frames.isEmpty && picture.all.allSatisfy { $0.sheet.isEmpty })
        if isKept {
            guard keeper.finish(Work(editor.picture, film: film, origin: origin)) else { tell("The painting cannot be closed now.", "\(keeper.problem ?? "") Its latest changes are only in memory. Save it as a file first, or free some room on the disk."); return false }
            look()
            keeper.wait(); keeper.open(nil)
        } else { keeper.discard() }
        copy = nil
        page = .start
        editor = Editor(Picture.new(64, 64)); film = Film(); origin = nil
        painter.close()
        remember()
        canvas()?.overlay.needsDisplay = true
        return true
    }
    func toStart() {
        Task {
            await calm()
            let mine = copy?.folder.lastPathComponent, isKept = isUnsaved
            guard leave() else { return }
            // Its lock goes when the last work on it has ended
            for _ in 0..<20 { try? await Task.sleep(for: .milliseconds(50)); let root = works; let all = await Self.apart { WorkCopy.left(in: root) }; lefts = all.compactMap(Left.init); if !isKept || lefts.contains(where: { $0.id == mine }) { break } }
        }
    }
    /// A small picture for the first page.
    private func look() { if let f = copy?.folder, let d = painter.queue.sync(execute: { painter.screen.small() }).map(Film.frame) ?? Film.frame(picture) { try? d.write(to: f.appendingPathComponent("look.jpg")) } }
    /// Quitting: the painting comes back at the next start.
    func quit() -> Bool {
        drawer.save()
        guard page == .paint else { return true }
        leaveMoving()
        let end = Date().addingTimeInterval(20)
        while isWorking, Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
        painter.settle()
        if origin?.isChanged == false { keeper.finish(Work(editor.picture, film: film, origin: origin)); remember(); return true }
        remember()
        if keeper.finish(Work(editor.picture, film: film, origin: origin)) { look(); return true }
        let a = NSAlert()
        a.messageText = "The latest changes are not on the disk."; a.informativeText = "\(keeper.problem ?? "") If you quit now, they are lost."
        a.addButton(withTitle: "Don’t Quit"); a.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
        return ask(a) == .alertSecondButtonReturn
    }
}
