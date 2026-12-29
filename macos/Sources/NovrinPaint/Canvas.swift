import AppKit
import PaintCore
import QuartzCore

/// The painting as it is seen, and the hand that paints on it.
final class CanvasView: NSView {
    let desk: Desk, overlay: Overlay
    private let brushwork: Brushwork
    private(set) var camera = Camera()
    /// False in windows that nobody sees: nothing is sent to the screen.
    var isShown = true
    /// The other end of a pen.
    var isRubberEnd = false
    private var ground = SIMD3<Float>(0.5, 0.5, 0.5)
    /// Where the last stroke ended, for straight lines with ⇧.
    private var last: V?
    private var touch: Touch?, still: Timer?, came = 0.0, isPen = false
    private var wantsFit = true
    var pasteboard = NSPasteboard.general

    /// What the hand is doing, when it is not painting.
    enum Drag { case pan(V), zoom(V, Double), pick, area(V, V, PaintCore.Picture.Join), lasso([V], PaintCore.Picture.Join), gradient(V, V), form(Part, V, Form), crop(Int, V, Box), guide(Int) }
    enum Part: Equatable { case inside, corner(Int), edge(Int), turn, net(Int) }
    private(set) var drag: Drag? { didSet { overlay.needsDisplay = true } }

    init(_ d: Desk, _ b: Brushwork) {
        desk = d; brushwork = b; overlay = Overlay()
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        overlay.frame = bounds; overlay.autoresizingMask = [.width, .height]; overlay.canvas = self
        addSubview(overlay)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true); setAccessibilityRole(.image)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    override var isOpaque: Bool { true }
    override func accessibilityLabel() -> String? { let p = desk.picture; return "Painting, \(p.width) by \(p.height) dots" + (p[p.active].map { ", on the layer “\($0.name)”" } ?? "") }
    func focus() { window?.makeFirstResponder(self) }

    // MARK: Showing

    override func makeBackingLayer() -> CALayer {
        let l = CAMetalLayer()
        l.device = MTLCreateSystemDefaultDevice(); l.pixelFormat = Brushwork.format; l.framebufferOnly = true; l.isOpaque = true
        l.colorspace = desk.picture.space.cg
        return l
    }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        guard isShown, let l = layer as? CAMetalLayer, bounds.width >= 1, bounds.height >= 1 else { return }
        let f = desk.painter.screen.frame, size = CGSize(width: (bounds.width * backing).rounded(), height: (bounds.height * backing).rounded())
        if l.drawableSize != size { l.drawableSize = size; l.contentsScale = backing }
        if l.colorspace != f.space.cg { l.colorspace = f.space.cg }
        if !brushwork.draw(l, f, camera, backing, ground) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.needsDisplay = true } }
    }
    var backing: Double { Double(window?.backingScaleFactor ?? 2) }
    func refresh() { if desk.page == .paint { needsDisplay = true }; if !isShown { overlay.needsDisplay = true } }
    /// For pictures of windows that nobody sees.
    func image() -> CGImage? { brushwork.image(desk.painter.screen.frame, camera, backing, ground) }

    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        guard s.width >= 1, s.height >= 1 else { return }
        camera.size = V(s.width, s.height)
        if wantsFit, held == nil { fit() } else { look(camera) }
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); look(camera) }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); followLook(desk.isDark) }
    func followLook(_ isDark: Bool) { ground = isDark ? SIMD3(repeating: 0.17) : SIMD3(repeating: 0.62); needsDisplay = true; overlay.needsDisplay = true }

    func look(_ c: Camera) {
        var c = c
        c.size = V(bounds.width, bounds.height)
        c.hold(desk.picture.width, desk.picture.height)
        camera = c
        if desk.zoom != c.zoom { desk.zoom = c.zoom }
        if desk.turn != c.angle { desk.turn = c.angle }
        if desk.isMirrored != c.isMirrored { desk.isMirrored = c.isMirrored }
        if desk.page == .paint { desk.painter.look(c, backing) }
        needsDisplay = true; overlay.needsDisplay = true
        placeRing()
    }
    func fit() { look(camera.fitting(desk.picture.width, desk.picture.height)); wantsFit = true }
    private var centre: V { camera.size / 2 }
    func zoom(by f: Double) { zoom(to: camera.zoom * f) }
    func zoom(to z: Double, at q: V? = nil) { var c = camera; c.zoom(to: z, at: q ?? centre); wantsFit = false; look(c) }
    func turn(to a: Double) { var c = camera; c.turn(to: a, at: centre); wantsFit = false; look(c) }
    func mirror() { var c = camera; c.mirror(); look(c) }
    func opened() { camera = Camera(); camera.size = V(bounds.width, bounds.height); wantsFit = true; last = nil; drag = nil; fit(); toolChanged() }
    func sizeChanged() { last = nil; fit() }
    func toolChanged() { drag = nil; window?.invalidateCursorRects(for: self); placeRing(); overlay.needsDisplay = true }

    // MARK: The ring around the brush

    private var mouse: V?
    func placeRing() {
        guard let m = mouse, desk.page == .paint, desk.hand.paints, drag == nil else { return overlay.ring(nil, 0, 1, 0) }
        let b = isRubberEnd ? desk.rubberBrush : desk.brush
        overlay.ring(m, b.size * camera.zoom, b.roundness, camera.angle + (camera.isMirrored ? -1 : 1) * b.angle * .pi / 180)
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    private static let blank = NSCursor(image: NSImage(size: NSSize(width: 1, height: 1)), hotSpot: .zero)
    override func resetCursorRects() {
        let c: NSCursor = switch desk.hand {
        case .brush, .rubber: desk.brush.size * camera.zoom > 7 ? Self.blank : .crosshair
        case .hand: .openHand
        case .move, .guide: .arrow
        default: .crosshair
        }
        addCursorRect(bounds, cursor: c)
    }
    /// An event that belongs to no window tells its place on the screen.
    private func at(_ e: NSEvent) -> V { let p = convert(e.window == nil ? window?.convertPoint(fromScreen: e.locationInWindow) ?? .zero : e.locationInWindow, from: nil); return V(p.x, p.y) }
    override func mouseMoved(with e: NSEvent) { mouse = at(e); placeRing() }
    override func mouseExited(with e: NSEvent) { if touch == nil { mouse = nil; placeRing() } }

    // MARK: Pen and mouse

    /// How the canvas lay under the hand when the stroke began, and where this view was in the window.
    /// The window may get another line, or another size, in the middle of a stroke: the line under the hand must not jump.
    private var held: (camera: Camera, corner: CGPoint)?
    private func touch(_ e: NSEvent) -> Touch {
        var q = at(e)
        let camera = held?.camera ?? camera
        if let held { let c = convert(CGPoint.zero, to: nil); q = q + V(c.x - held.corner.x, held.corner.y - c.y) }
        var t = Touch(camera.toCanvas(q), time: Self.time(e), zoom: camera.zoom)
        if e.subtype == .tabletPoint {
            t.isPen = true
            t.pressure = pow(min(max(Double(e.pressure), 0), 1), desk.drawer.content.pen)
            // The pen leans in the view; the canvas may be turned. AppKit counts up as positive
            t.tilt = camera.way(toCanvas: V(Double(e.tilt.x), -Double(e.tilt.y)))
            t.turn = Double(e.rotation) * (camera.isMirrored ? -1 : 1) - camera.angle * 180 / .pi
        }
        return t
    }
    private func join(_ e: NSEvent) -> PaintCore.Picture.Join { e.modifierFlags.contains(.shift) ? .add : e.modifierFlags.contains(.option) ? .less : desk.join }

    override func mouseDown(with e: NSEvent) {
        focus()
        guard desk.page == .paint else { return }
        let q = at(e), p = camera.toCanvas(q)
        mouse = q
        switch desk.hand {
        case .brush, .rubber:
            held = (camera, convert(.zero, to: nil))
            var t = touch(e)
            if e.modifierFlags.contains(.shift), let from = last {
                // A straight line from where the last stroke ended
                var a = t
                a.p = from; a.time = t.time - 0.3
                if !t.isPen { a.pressure = 1 }
                desk.down(a, erases: isRubberEnd)
                for i in 1..<8 { var m = t; m.p = from + (t.p - from) * (Double(i) / 8); m.time = a.time + 0.3 * Double(i) / 8; desk.painter.move(m) }
                t.time += 0.001
                desk.painter.move(t)
            } else { desk.down(t, erases: isRubberEnd) }
            touch = t; came = Self.time(e)
            startStill()
        case .hand: drag = .pan(q); NSCursor.closedHand.push()
        case .pick: drag = .pick; desk.pick(p, other: e.modifierFlags.contains(.shift))
        case .fill: desk.fill(p)
        case .gradient: drag = .gradient(p, p)
        case .box, .ellipse: drag = .area(p, p, join(e))
        case .lasso: drag = .lasso([p], join(e))
        case .like: desk.choose(like: p, join(e))
        case .move: if let f = desk.form { drag = .form(part(q, f, free: e.modifierFlags.contains(.command)), p, f) }
        case .crop: if let c = desk.crop { drag = .crop(cropPart(q, c), p, c) }
        case .guide: if let n = guidePart(q) { drag = .guide(n) }
        }
        placeRing()
    }
    /// A hand that rests with the pen down: the paint goes on, and the line catches up.
    private func startStill() {
        still?.invalidate()
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        still = t
    }
    private func tick() {
        guard var t = touch else { still?.invalidate(); still = nil; return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - came > 0.014 else { return }
        t.time = max(t.time, now)
        touch = t
        desk.painter.move(t)
    }
    override func mouseDragged(with e: NSEvent) {
        let q = at(e), p = camera.toCanvas(q)
        mouse = q
        if touch != nil {
            let t = touch(e)
            touch = t; came = ProcessInfo.processInfo.systemUptime
            desk.painter.move(t)
            return placeRing()
        }
        let isShift = e.modifierFlags.contains(.shift)
        switch drag {
        case .pan(let from): var c = camera; c.move(by: q - from); drag = .pan(q); wantsFit = false; look(c)
        case .zoom(let from, let z): zoom(to: z * exp((q.x - from.x) / 160), at: from)
        case .pick: desk.pick(p, other: isShift)
        case .area(let a, _, let j): drag = .area(a, isShift && j == desk.join ? Self.square(a, p) : p, j)
        case .lasso(var l, let j): if (p - l.last!).length * camera.zoom > 1.5, l.count < 20_000 { l.append(p); drag = .lasso(l, j) }
        case .gradient(let a, _): drag = .gradient(a, isShift ? Self.straight(a, p) : p)
        case .form(let part, let from, let f): desk.pull(Self.changed(f, part, from, p, keeps: desk.keepsShape != isShift, isShift: isShift))
        case .crop(let part, let from, let b): desk.crop = Self.cropped(b, part, p - from, desk.picture.grid.box); overlay.needsDisplay = true
        case .guide(let n): desk.moveGuide(n, to: p)
        case nil: break
        }
    }
    override func mouseUp(with e: NSEvent) {
        if touch != nil {
            let t = touch(e)
            still?.invalidate(); still = nil; touch = nil
            last = t.p
            // A pen that leaves reports no pressure any more; the stroke ends where it was
            desk.painter.up(t.isPen ? nil : t)
            release()
            return placeRing()
        }
        let d = drag
        drag = nil
        switch d {
        case .pan: NSCursor.pop()
        case .area(let a, let b, let j):
            if (b - a).length * camera.zoom < 3 { if j == .new { desk.chooseNothing() } } else { desk.choose(desk.tool == .ellipse ? .ellipse(a, b) : .box(a, b), j) }
        case .lasso(let l, let j): if l.count < 4 { if j == .new { desk.chooseNothing() } } else { desk.choose(.lasso(l), j) }
        case .gradient(let a, let b): if (b - a).length * camera.zoom >= 3 { desk.gradient(a, b) }
        default: break
        }
        placeRing()
        overlay.needsDisplay = true
    }
    override func otherMouseDown(with e: NSEvent) { if desk.page == .paint, touch == nil { drag = .pan(at(e)); NSCursor.closedHand.push() } }
    override func otherMouseDragged(with e: NSEvent) { if case .pan = drag { mouseDragged(with: e) } }
    override func otherMouseUp(with e: NSEvent) { if case .pan = drag { mouseUp(with: e) } }
    override func tabletProximity(with e: NSEvent) { near(e) }
    func near(_ e: NSEvent) { isRubberEnd = e.isEnteringProximity && e.pointingDeviceType == .eraser; placeRing() }
    override func menu(for e: NSEvent) -> NSMenu? { desk.page == .paint && touch == nil ? Command.context() : nil }
    /// The app is left in the middle of a stroke.
    private func release() { guard let h = held else { return }; held = nil; if wantsFit, h.camera.size != camera.size { fit() } }
    func letGo() { still?.invalidate(); still = nil; touch = nil; desk.painter.up(nil); release(); if case .pan = drag { NSCursor.pop() }; drag = nil; desk.borrowed = nil; toolChanged() }
    override func resignFirstResponder() -> Bool { if desk.borrowed != nil { desk.borrowed = nil; toolChanged() }; return true }

    private static func square(_ a: V, _ b: V) -> V { let d = b - a, s = max(abs(d.x), abs(d.y)); return a + V(d.x < 0 ? -s : s, d.y < 0 ? -s : s) }
    private static func straight(_ a: V, _ b: V) -> V { let d = b - a, w = (atan2(d.y, d.x) / (.pi / 12)).rounded() * (.pi / 12); return a + V(cos(w), sin(w)) * d.length }

    // MARK: Two fingers

    override func scrollWheel(with e: NSEvent) {
        guard desk.page == .paint, touch == nil else { return }
        let q = at(e)
        if e.modifierFlags.contains(.command) || !e.hasPreciseScrollingDeltas { return zoom(to: camera.zoom * exp(Double(e.scrollingDeltaY) * (e.hasPreciseScrollingDeltas ? 0.01 : 0.12)), at: q) }
        var c = camera
        c.move(by: V(Double(e.scrollingDeltaX), Double(e.scrollingDeltaY)))
        wantsFit = false
        look(c)
        mouse = q; placeRing()
    }
    override func magnify(with e: NSEvent) { if desk.page == .paint, touch == nil { zoom(to: camera.zoom * (1 + Double(e.magnification)), at: at(e)) } }
    private var turned = 0.0
    override func rotate(with e: NSEvent) {
        guard desk.page == .paint, touch == nil else { return }
        if e.phase == .began { turned = camera.angle }
        turned -= Double(e.rotation) * .pi / 180
        // Upright and level catch the hand
        let quarter = (turned / (.pi / 2)).rounded() * (.pi / 2)
        var c = camera
        c.turn(to: abs(turned - quarter) < 0.05 ? quarter : turned, at: at(e))
        wantsFit = false
        look(c)
    }
    override func smartMagnify(with e: NSEvent) { if desk.page == .paint { if wantsFit { zoom(to: 1, at: at(e)) } else { fit() } } }

    // MARK: Keys

    override func keyDown(with e: NSEvent) {
        guard desk.page == .paint, let k = e.charactersIgnoringModifiers?.lowercased() else { return super.keyDown(with: e) }
        let isShift = e.modifierFlags.contains(.shift)
        guard e.modifierFlags.intersection([.command, .control]).isEmpty else { return super.keyDown(with: e) }
        switch (k, e.keyCode) {
        case (" ", _): if !e.isARepeat, touch == nil, drag == nil { desk.borrowed = .hand; toolChanged() }
        case (_, 53): escape()
        case (_, 36), (_, 76): if desk.tool == .move { desk.endMoving() } else if desk.tool == .crop { desk.endCrop() }
        case (_, 51), (_, 117): desk.clear()
        case (_, 123): nudge(V(-1, 0), isShift)
        case (_, 124): nudge(V(1, 0), isShift)
        case (_, 125): nudge(V(0, 1), isShift)
        case (_, 126): nudge(V(0, -1), isShift)
        case ("[", _), ("{", _): desk.size(by: 1 / (isShift ? 1.05 : 1.2))
        case ("]", _), ("}", _): desk.size(by: isShift ? 1.05 : 1.2)
        case ("x", _): desk.swapColours()
        default:
            if e.isARepeat { return }
            if let n = Int(k), k.count == 1 { desk.strength(n == 0 ? 1 : Double(n) / 10) }
            else if touch == nil, let t = Tool.allCases.first(where: { $0.key == k }) { desk.tool = t }
            else { super.keyDown(with: e) }
        }
    }
    override func keyUp(with e: NSEvent) { if e.charactersIgnoringModifiers == " ", desk.borrowed == .hand { if case .pan = drag { NSCursor.pop(); drag = nil }; desk.borrowed = nil; toolChanged() } }
    override func flagsChanged(with e: NSEvent) {
        super.flagsChanged(with: e)
        guard desk.page == .paint, touch == nil, drag == nil else { return }
        let picks = e.modifierFlags.contains(.option) && (desk.tool.paints || desk.tool == .fill || desk.tool == .gradient) && desk.borrowed != .hand
        if picks != (desk.borrowed == .pick) { desk.borrowed = picks ? .pick : nil; toolChanged() }
    }
    func escape() { if desk.tool == .move { desk.cancelMoving() } else if desk.tool == .crop { desk.crop = nil; desk.tool = .brush } else if desk.picture.selection != nil { desk.chooseNothing() } }
    private func nudge(_ d: V, _ far: Bool) { if desk.tool == .move, let f = desk.form { let d = camera.way(toCanvas: d), s = V(d.x.rounded(), d.y.rounded()) * (far ? 10 : 1); desk.pull(f.changed { $0 + s }) } }

    @objc func copy(_ s: Any?) { desk.copyOut(cuts: false, to: pasteboard) }
    @objc func cut(_ s: Any?) { desk.copyOut(cuts: true, to: pasteboard) }
    @objc func paste(_ s: Any?) { desk.paste(from: pasteboard) }
    @objc override func selectAll(_ s: Any?) { desk.work("Choose All", choice: true) { $0.chooseAll($1) } }

    // MARK: Files that are dropped

    private func files(_ i: any NSDraggingInfo) -> [URL] { (i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? [] }
    override func draggingEntered(_ i: any NSDraggingInfo) -> NSDragOperation { files(i).isEmpty ? [] : .copy }
    override func performDragOperation(_ i: any NSDraggingInfo) -> Bool { let f = files(i); if f.isEmpty { return false }; desk.dropped(f); return true }

    /// Some drivers send events without a time, or with one from elsewhere. The steadying would then never move on, and the line would only come when the pen is lifted.
    static func time(_ e: NSEvent) -> Double { let now = ProcessInfo.processInfo.systemUptime; return abs(now - e.timestamp) < 5 ? e.timestamp : now }

    // MARK: Handles

    /// Two fingers wide, whatever the zoom.
    private static let reach = 11.0
    func turnHandle(_ f: Form) -> V { let a = camera.toView(f.at(0.5, 0)), m = camera.toView(f.middle), d = a - m; return a + (d.length < 1 ? V(0, -1) : d / d.length) * 26 }
    private func part(_ q: V, _ f: Form, free: Bool) -> Part {
        let fromMiddle = (camera.toView(f.middle) - q).length
        // A small or thin piece can still be moved at its middle
        func near(_ p: V) -> Bool { let l = (camera.toView(p) - q).length; return l <= Self.reach && l < fromMiddle }
        if let n = f.net { if let i = n.indices.min(by: { (camera.toView(n[$0]) - q).length < (camera.toView(n[$1]) - q).length }), (camera.toView(n[i]) - q).length <= Self.reach { return .net(i) }; return .inside }
        if let i = (0..<4).first(where: { near(f.corners[$0]) }) { return free ? .net(-1 - i) : .corner(i) }
        if (turnHandle(f) - q).length <= Self.reach { return .turn }
        if let i = (0..<4).first(where: { near((f.corners[$0] + f.corners[($0 + 1) % 4]) / 2) }) { return .edge(i) }
        return .inside
    }
    static func changed(_ f: Form, _ part: Part, _ from: V, _ p: V, keeps: Bool, isShift: Bool) -> Form {
        let d = p - from
        switch part {
        case .inside: let s = isShift ? (abs(d.x) > abs(d.y) ? V(d.x, 0) : V(0, d.y)) : d; return f.changed { $0 + V(s.x.rounded(), s.y.rounded()) }
        case .turn:
            let m = f.middle, a = from - m, b = p - m
            var w = atan2(b.y, b.x) - atan2(a.y, a.x)
            if isShift { w = (w / (.pi / 12)).rounded() * (.pi / 12) }
            return f.changed { m + ($0 - m).turned(w) }
        case .net(let i) where i < 0: var g = f; g.corners[-1 - i] += d; return g
        case .net(let i): var g = f; g.net?[i] += d; return g
        case .corner(let i):
            let o = f.corners[(i + 2) % 4], x = f.corners[(i + 1) % 4] - o, y = f.corners[(i + 3) % 4] - o, c = f.corners[i] + d - o, w = x.x * y.y - x.y * y.x
            guard abs(w) > 1e-9 else { return f }
            // How far along both sides
            var a = (c.x * y.y - c.y * y.x) / w, b = (x.x * c.y - x.y * c.x) / w
            if keeps { let diagonal = f.corners[i] - o; let s = c.dot(diagonal) / max(diagonal.dot(diagonal), 1e-9); a = s; b = s }
            return f.changed { v in let r = v - o, u = (r.x * y.y - r.y * y.x) / w, t = (x.x * r.y - x.y * r.x) / w; return o + x * (u * a) + y * (t * b) }
        case .edge(let i):
            let a = f.corners[i], n = f.corners[(i + 3) % 4], out = a - n, l = max(out.dot(out), 1e-9), s = 1 + d.dot(out) / l, j = [i, (i + 1) % 4]
            var g = f
            for k in j { let base = f.corners[k == i ? (i + 3) % 4 : (i + 2) % 4]; g.corners[k] = base + (f.corners[k] - base) * s }
            return g
        }
    }
    /// 0…3 corners, 4…7 edges, 8 the whole.
    private func cropPart(_ q: V, _ b: Box) -> Int {
        let c = Form(b).corners
        for i in 0..<4 where (camera.toView(c[i]) - q).length <= Self.reach + 3 { return i }
        for i in 0..<4 { let a = camera.toView(c[i]), d = camera.toView(c[(i + 1) % 4]) - a, t = min(max((q - a).dot(d) / max(d.dot(d), 1e-9), 0), 1); if (a + d * t - q).length <= Self.reach { return 4 + i } }
        return 8
    }
    private static func cropped(_ b: Box, _ part: Int, _ d: V, _ all: Box) -> Box {
        let x = Int(d.x.rounded()), y = Int(d.y.rounded()), n = Limits.smallest
        var r = b
        if part == 8 { let dx = min(max(x, all.x0 - b.x0), all.x1 - b.x1), dy = min(max(y, all.y0 - b.y0), all.y1 - b.y1); return Box(b.x0 + dx, b.y0 + dy, b.x1 + dx, b.y1 + dy) }
        if [0, 3, 7].contains(part) { r.x0 = min(max(b.x0 + x, all.x0), b.x1 - n) }
        if [1, 2, 5].contains(part) { r.x1 = max(min(b.x1 + x, all.x1), b.x0 + n) }
        if [0, 1, 4].contains(part) { r.y0 = min(max(b.y0 + y, all.y0), b.y1 - n) }
        if [2, 3, 6].contains(part) { r.y1 = max(min(b.y1 + y, all.y1), b.y0 + n) }
        return r
    }
    /// 0…: points of the guide, -1: the middle of the mirrors.
    private func guidePart(_ q: V) -> Int? {
        let g = desk.picture.guide, s = V(Double(desk.picture.width), Double(desk.picture.height))
        for (i, p) in g.points.enumerated() where (camera.toView(V(p.x, p.y) * s) - q).length <= Self.reach + 3 { return i }
        return g.mirror != .none && (camera.toView(V(g.centre.x, g.centre.y) * s) - q).length <= Self.reach + 3 ? -1 : nil
    }
}

/// Lines and handles above the painting. Clicks go through it.
final class Overlay: NSView {
    weak var canvas: CanvasView?
    private let outer = CAShapeLayer(), inner = CAShapeLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for (l, c, w) in [(outer, NSColor.black.withAlphaComponent(0.55), 2.4), (inner, NSColor.white, 1.1)] { l.fillColor = nil; l.strokeColor = c.cgColor; l.lineWidth = w; l.zPosition = 10; l.actions = ["position": NSNull(), "path": NSNull(), "hidden": NSNull(), "contents": NSNull()]; layer?.addSublayer(l) }
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    private(set) var ringAt: V?
    func ring(_ p: V?, _ size: Double, _ round: Double, _ angle: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        ringAt = p
        guard let p, size > 7 else { outer.isHidden = true; inner.isHidden = true; return }
        var t = CGAffineTransform(translationX: p.x, y: p.y).rotated(by: angle)
        let h = max(size * min(max(round, 0.05), 1), 3), path = CGPath(ellipseIn: CGRect(x: -size / 2, y: -h / 2, width: size, height: h), transform: &t)
        for l in [outer, inner] { l.isHidden = false; l.path = path }
    }

    override func draw(_ dirty: NSRect) {
        guard let v = canvas, let c = NSGraphicsContext.current?.cgContext else { return }
        // Only for pictures of a window that nobody sees
        if !v.isShown, let i = v.image() { c.saveGState(); c.translateBy(x: 0, y: bounds.height); c.scaleBy(x: 1, y: -1); c.draw(i, in: bounds); c.restoreGState() }
        let d = v.desk, cam = v.camera, size = V(Double(d.picture.width), Double(d.picture.height))
        guard d.page == .paint else { return }
        func line(_ p: [V], closed: Bool = false, dash: [CGFloat] = [], _ colour: NSColor = .white, inCanvas: Bool = true, dark: Double = 0.45) {
            guard p.count > 1 else { return }
            let path = CGMutablePath()
            path.addLines(between: p.map { (inCanvas ? cam.toView($0) : $0).cg })
            if closed { path.closeSubpath() }
            c.setLineDash(phase: 0, lengths: [])
            c.setStrokeColor(NSColor.black.withAlphaComponent(dark).cgColor); c.setLineWidth(2.6); c.addPath(path); c.strokePath()
            c.setLineDash(phase: 0, lengths: dash)
            c.setStrokeColor(colour.cgColor); c.setLineWidth(1.2); c.addPath(path); c.strokePath()
            c.setLineDash(phase: 0, lengths: [])
        }
        func handle(_ q: V, round: Bool = false, _ colour: NSColor = .white) {
            let r = CGRect(x: q.x - 5, y: q.y - 5, width: 10, height: 10), p = round ? CGPath(ellipseIn: r, transform: nil) : CGPath(roundedRect: r, cornerWidth: 2, cornerHeight: 2, transform: nil)
            c.setShadow(offset: .zero, blur: 3, color: NSColor.black.withAlphaComponent(0.5).cgColor)
            c.setFillColor(colour.cgColor); c.addPath(p); c.fillPath()
            c.setShadow(offset: .zero, blur: 0, color: nil)
            c.setStrokeColor(NSColor(red: 0.43, green: 0.27, blue: 0.52, alpha: 1).cgColor); c.setLineWidth(1.5); c.addPath(p); c.strokePath()
        }
        // Guides
        let g = d.picture.guide, blue = NSColor(red: 0.45, green: 0.85, blue: 1, alpha: 0.95), pink = NSColor(red: 1, green: 0.6, blue: 0.9, alpha: 0.95), shows = d.tool == .guide, far = (size.x + size.y) * 2
        let points = g.points.map { V($0.x, $0.y) * size }
        switch g.kind {
        case .line where points.count > 1: let a = points[0], w = points[1] - a, u = w / max(w.length, 1e-9); line([a - u * far, a + u * far], blue, dark: 0.3)
        case .circle where !points.isEmpty:
            for r in [0.12, 0.24, 0.36] { line((0...72).map { let a = Double($0) * .pi / 36; return points[0] + V(cos(a), sin(a)) * (r * min(size.x, size.y)) }, blue, dark: 0.3) }
        case .perspective: for p in points { for k in 0..<12 { let a = Double(k) * .pi / 12; line([p - V(cos(a), sin(a)) * far, p + V(cos(a), sin(a)) * far], blue.withAlphaComponent(0.7), dark: 0.16) } }
        default: break
        }
        let m = V(g.centre.x, g.centre.y) * size
        switch g.mirror {
        case .none: break
        case .across: line([V(m.x, 0), V(m.x, size.y)], pink, dark: 0.3)
        case .down: line([V(0, m.y), V(size.x, m.y)], pink, dark: 0.3)
        case .both: line([V(m.x, 0), V(m.x, size.y)], pink, dark: 0.3); line([V(0, m.y), V(size.x, m.y)], pink, dark: 0.3)
        case .turned: for k in 0..<g.times { let a = 2 * .pi * Double(k) / Double(g.times) - .pi / 2; line([m, m + V(cos(a), sin(a)) * far / 4], pink, dark: 0.3) }
        }
        if shows { points.forEach { handle(cam.toView($0), round: true) }; if g.mirror != .none { handle(cam.toView(m), round: true, NSColor(red: 1, green: 0.8, blue: 0.95, alpha: 1)) } }
        // What the hand draws now
        switch v.drag {
        case .area(let a, let b, _):
            if d.tool == .ellipse { let o = (a + b) / 2, r = (b - a) / 2; line((0..<72).map { let w = Double($0) * .pi / 36; return o + V(cos(w) * r.x, sin(w) * r.y) }, closed: true, dash: [5, 4]) }
            else { line([a, V(b.x, a.y), b, V(a.x, b.y)], closed: true, dash: [5, 4]) }
        case .lasso(let l, _): line(l, closed: true, dash: [5, 4])
        case .gradient(let a, let b): line([a, b]); handle(cam.toView(a), round: true, d.nsColour(d.drawer.content.colour)); handle(cam.toView(b), round: true, d.gradientToClear ? .white : d.nsColour(d.drawer.content.other))
        case .pick:
            if let q = v.pointer { let r = CGRect(x: q.x - 30, y: q.y - 30, width: 60, height: 60); c.setLineWidth(12); c.setStrokeColor(NSColor.white.cgColor); c.strokeEllipse(in: r); c.setLineWidth(9); c.setStrokeColor(d.nsColour(d.drawer.content.colour).cgColor); c.strokeEllipse(in: r) }
        default: break
        }
        if d.tool == .move, let f = d.form {
            if let n = f.net {
                for k in 0..<3 { line((0...16).map { f.at(Double($0) / 16, Double(k) / 2) }); line((0...16).map { f.at(Double(k) / 2, Double($0) / 16) }) }
                n.forEach { handle(cam.toView($0), round: true) }
            } else {
                line(f.corners, closed: true)
                let t = v.turnHandle(f)
                line([cam.toView(f.at(0.5, 0)), t], inCanvas: false)
                handle(t, round: true)
                for i in 0..<4 { handle(cam.toView(f.corners[i])); handle(cam.toView((f.corners[i] + f.corners[(i + 1) % 4]) / 2)) }
            }
        }
        if d.tool == .crop, let b = d.crop {
            let q = Form(b).corners.map { cam.toView($0).cg }, all = CGMutablePath()
            all.addRect(bounds); all.addLines(between: q); all.closeSubpath()
            c.setFillColor(NSColor.black.withAlphaComponent(0.5).cgColor); c.addPath(all); c.fillPath(using: .evenOdd)
            line(Form(b).corners, closed: true)
            for x in [1.0 / 3, 2.0 / 3] { let f = Form(b); line([f.at(x, 0), f.at(x, 1)], .white.withAlphaComponent(0.4)); line([f.at(0, x), f.at(1, x)], .white.withAlphaComponent(0.4)) }
            Form(b).corners.forEach { handle(cam.toView($0)) }
        }
        // The ring is a layer of its own and not in such pictures
        if !v.isShown, let path = inner.path, !inner.isHidden { for (l, w) in [(NSColor.black.withAlphaComponent(0.55), 2.4), (.white, 1.1)] { c.setStrokeColor(l.cgColor); c.setLineWidth(w); c.addPath(path); c.strokePath() } }
    }
}
extension CanvasView { var pointer: V? { window.map { let p = convert($0.mouseLocationOutsideOfEventStream, from: nil); return V(p.x, p.y) } } }
