import AppKit
import PaintCore
import UniformTypeIdentifiers

/// The tools and what the menus do with a painting.
extension Desk {
    var rubberBrush: PaintCore.Brush { drawer[drawer.content.rubber] }
    /// The numbers of a colour mean what they mean in this painting.
    func nsColour(_ c: Tint) -> NSColor { picture.space == .wide ? NSColor(displayP3Red: c.r, green: c.g, blue: c.b, alpha: 1) : NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }

    func size(by f: Double) { var b = brush; b.size = min(max(b.size * f, 1), 2000); if abs(b.size - brush.size) < 0.5, f > 1 { b.size = brush.size + 1 }; brush = b; canvas()?.placeRing() }
    func strength(_ s: Double) { var b = brush; b.strength = s; brush = b }

    // MARK: Choosing and filling

    func choose(_ a: Picture.Area, _ how: Picture.Join) { let s = soft; work("Choose", "Choosing…", choice: true) { $0.choose(a, how, soft: s, $1) } }
    func choose(like p: V, _ how: Picture.Join) {
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down)), s = soft, t = tolerance, j = isJoined, all = looksAtAll
        guard picture.grid.box.contains(x, y) else { if how == .new { chooseNothing() }; return }
        work("Choose by Colour", "Choosing…", choice: true) { $0.choose(like: x, y, tolerance: t, joined: j, all: all, how, soft: s, $1) }
    }
    func chooseNothing() { if picture.selection != nil { change("Choose Nothing") { $0.chooseNothing() } } }
    func fill(_ p: V) {
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down)), c = drawer.content.colour, t = tolerance, all = looksAtAll
        guard picture.grid.box.contains(x, y) else { return }
        drawer.used(c)
        work("Fill", "Filling…") { try $0.fill(at: x, y, c, tolerance: t, all: all, $1) }
    }
    func fillAll() { let c = drawer.content.colour; drawer.used(c); work("Fill", "Filling…") { try $0.fill(c, $1) } }
    func gradient(_ a: V, _ b: V) {
        let from = drawer.content.colour, to = gradientToClear ? nil : drawer.content.other, r = gradientIsRound
        drawer.used(from)
        work("Gradient", "Filling…") { try $0.gradient(a, b, from, to, round: r, $1) }
    }
    func clear() { work("Clear") { try $0.clear($1) } }

    // MARK: Guides

    func guide(_ body: @escaping (inout PaintCore.Guide) -> Void) { set(counts: true) { body(&$0.guide) }; canvas()?.overlay.needsDisplay = true }
    func moveGuide(_ n: Int, to p: V) {
        let q = PaintCore.Guide.Place(min(max(p.x / Double(picture.width), -4), 5), min(max(p.y / Double(picture.height), -4), 5))
        guide { if n < 0 { $0.centre = q } else if $0.points.indices.contains(n) { $0.points[n] = q } }
    }

    // MARK: Canvas

    func turn(_ t: Picture.Turn) { let n: String = switch t { case .left, .right, .over: "Turn the Canvas"; default: "Mirror the Canvas" }; work(n, "Turning…", choice: true) { $0 = try $0.turned(t, $1) } }
    func scale(_ w: Int, _ h: Int) { if Limits.fits(w, h), w != picture.width || h != picture.height { work("Size", "Scaling…", choice: true) { $0 = try $0.scaled(w, h, $1) } } }

    // MARK: Pictures from elsewhere

    static let pictures: [UTType] = [.png, .jpeg, .tiff, .heic, .gif, .bmp, .webP]
    func add(_ u: URL) {
        let size = CGSize(width: Limits.side, height: Limits.side), name = u.deletingPathExtension().lastPathComponent
        leaveMoving()
        tool = .brush
        work("Add a Picture", "Reading the picture…") { try $0.add(Import.image(u, largest: size), name: name, $1) }
        run { [weak self] in self?.tool = .move }
    }
    func dropped(_ f: [URL]) {
        if let p = f.first(where: { $0.pathExtension.lowercased() == PaintingFile.ending }) { Task { await open(p) } } else if page == .paint { f.prefix(20).forEach(add) } else if let u = f.first { Task { await new(from: u) } }
    }
    /// A new painting as large as a picture.
    func new(from u: URL) async {
        let size = CGSize(width: Limits.side, height: Limits.side)
        switch await Self.apart({ Result { try Import.image(u, largest: size) } }) {
        case .success(let i):
            let w = max(i.width, Limits.smallest), h = max(i.height, Limits.smallest)
            await new(w, h, space: i.colorSpace?.name == CGColorSpace.displayP3 ? .wide : .standard, paper: Paper(.smooth), dpi: 300)
            let name = u.deletingPathExtension().lastPathComponent
            if page == .paint { work("Add a Picture") { try $0.add(i, name: name, $1) } }
        case .failure(let e): tell("“\(u.lastPathComponent)” could not be opened.", (e as? Trouble)?.text ?? e.localizedDescription)
        }
    }
    func copyOut(cuts: Bool, to board: NSPasteboard) {
        guard page == .paint, let store = copy?.store else { return }
        leaveMoving(); painter.settle()
        run { [self] in
            let p = picture, mine = copy, version = editor.version
            Task {
                let r = await Self.apart { () -> Data? in
                    guard let l = try? p.lift(store) else { return nil }
                    let b = l.box.cut(p.grid.box)
                    guard !b.isEmpty, let i = l.piece.image(b, paper: false) else { return nil }
                    let out = NSMutableData()
                    guard let d = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
                    CGImageDestinationAddImage(d, i, nil)
                    return CGImageDestinationFinalize(d) ? out as Data : nil
                }
                guard let r else { return say("There is nothing to copy here.") }
                board.clearContents()
                board.setData(r, forType: .png)
                // What was painted meanwhile is not on the clipboard: then nothing is cut
                if cuts, copy === mine, editor.version == version { work("Cut") { try $0.clear($1) } }
            }
        }
    }
    func paste(from board: NSPasteboard) {
        guard page == .paint else { return }
        if let f = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !f.isEmpty { return dropped(f) }
        guard let d = board.data(forType: .png) ?? board.data(forType: .tiff) else { return say("There is no picture to paste.") }
        let size = CGSize(width: Limits.side, height: Limits.side)
        leaveMoving(); tool = .brush
        work("Paste", "Pasting…") { try $0.add(Import.image(d, name: "The picture", largest: size), name: "Pasted", $1) }
        run { [weak self] in self?.tool = .move }
    }
}
