#if DEBUG
import AppKit
import NovrinKit
import PaintCore

/// An invented painting for pictures, trials and tests, in a folder of its own.
@MainActor enum Demo {
    /// Strokes as a hand with a pen would make them.
    struct Hand {
        var p: PaintCore.Picture
        let store: Store
        private var seed: UInt64 = 7
        init(_ p: PaintCore.Picture, _ s: Store) { self.p = p; store = s }
        mutating func any(_ a: Double, _ b: Double) -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return a + (b - a) * Double(seed >> 40) / Double(1 << 24) }
        mutating func stroke(_ k: PaintCore.Brush.Kind, _ size: Double, _ c: UInt32, _ n: Int = 40, press: (Double) -> Double = { 0.35 + 0.65 * sin($0 * .pi) }, _ change: (inout PaintCore.Brush) -> Void = { _ in }, _ f: (Double) -> V) {
            var b = PaintCore.Brush.standard(k)
            b.size = size; b.steady = 0; change(&b)
            guard let s = PaintCore.Stroke(p, b, Tint(hex: c), store, erases: false, at: f(0)) else { return }
            s.add((0...n).map { let t = Double($0) / Double(n); return Touch(f(t), time: Double($0) / 90, pressure: press(t), tilt: V(0.2, 0.1), isPen: true) })
            s.finish()
            p.set(target: s.laid(isFinal: true))
        }
        mutating func layer(_ n: String) { try? p.addLayer(n) }
    }
    nonisolated static func lake(_ store: Store, _ w: Int = 2000, _ h: Int = 1400) -> PaintCore.Picture {
        var start = PaintCore.Picture.new(w, h, paper: Paper(.canvas, colour: Tint(hex: 0xF6EEDF), relief: 0.35))
        start.change(start.active) { $0.name = "Sky" }
        var a = Hand(start, store)
        let W = Double(w), H = Double(h), u = W / 2000
        let sky: [UInt32] = [0x2F4C86, 0x4F6BA6, 0x8A83B8, 0xCB8FA9, 0xEFA58B, 0xF8C68C, 0xFCE0A6]
        for i in 0..<6 { try? a.p.choose(.box(V(0, H * 0.56 * Double(i) / 6), V(W, H * 0.56 * Double(i + 1) / 6 + 2)), .new, store); try? a.p.gradient(V(0, H * 0.56 * Double(i) / 6), V(0, H * 0.56 * Double(i + 1) / 6), Tint(hex: sky[i]), Tint(hex: sky[i + 1]), round: false, store) }
        a.p.chooseNothing()
        for (i, c) in sky.enumerated() { for k in 0..<4 {
            let y = H * 0.56 * (Double(i) + Double(k) / 4) / 7, r = i % 2 == 0, s = a.any(-20, 20)
            a.stroke(.flat, 130 * u, c, 60, press: { _ in 0.9 }, { $0.lasts = 0; $0.takes = 0.35; $0.follows = false }) { let t = r ? $0 : 1 - $0; return V(-80 + (W + 160) * t, y + s + 14 * sin(t * 7 + s)) }
        } }
        for i in 0..<13 {
            let x = a.any(0.05, 0.95) * W, y = (0.07 + 0.026 * Double(i)) * H, l = a.any(140, 430) * u, c: UInt32 = i < 6 ? 0xF4D9DE : 0xFFF0CF, z = a.any(30, 70) * u
            a.stroke(.oil, z, c, 50, { $0.takes = 0.5; $0.lasts = 16; $0.strength = 0.85 }) { V(x + l * $0, y + 16 * u * sin($0 * 8 + x)) }
        }
        a.stroke(.oil, 95 * u, 0xFFF6D8, 40, press: { _ in 1 }, { $0.lasts = 0 }) { let r = 32 * u * $0; return V(W * 0.63 + r * cos($0 * 25), H * 0.44 + r * sin($0 * 25)) }
        a.layer("Hills")
        for (j, (c, base, high)) in [(UInt32(0x7F7BA8), 0.5, 0.17), (0x4F5C86, 0.53, 0.12), (0x2F4663, 0.56, 0.07)].enumerated() {
            let top = { (x: Double) -> Double in H * (base - high * (0.55 + 0.3 * sin(x * (5 + 2 * Double(j)) + Double(j) * 2) + 0.15 * sin(x * 17 + Double(j)))) }
            for i in 0..<Int(52 + 8 * j) { let x = Double(i) / Double(51 + 8 * j); let dx = a.any(-20, 40) * u; a.stroke(.round, 64 * u, c, 20, press: { 0.9 - 0.3 * $0 }, { $0.lasts = 0; $0.takes = 0.15 }) { t in V(x * W + dx * t, top(x) + (H * (base + 0.04) - top(x)) * t) } }
            for i in 0..<16 { let x = a.any(0, 1), l = a.any(30, 90) * u; a.stroke(.round, 13 * u, [0xE7A99A, 0x9A86AD, 0x5E7C8F][j], 16) { V(x * W + l * $0, top(x + l * $0 / W) + 16 * u + 70 * u * $0) }; _ = i }
        }
        a.layer("Water")
        for i in 0..<26 { let y = H * (0.575 + 0.44 * Double(i) / 26), c: UInt32 = [0xF1B98F, 0xD99A9C, 0xA98BB0, 0x7480AC, 0x4F6796, 0x37507F, 0x2B406B][min(6, i / 4)], r = i % 2 == 0
            a.stroke(.flat, (50 + Double(i) * 2) * u, c, 60, press: { _ in 0.85 }, { $0.lasts = 0; $0.takes = 0.4; $0.angle = 0 }) { let t = r ? $0 : 1 - $0; return V(-60 + (W + 120) * t, y + 7 * u * sin(t * 22 + Double(i))) } }
        for i in 0..<40 { let y = H * (0.59 + 0.38 * pow(Double(i) / 40, 1.3)), s = (20 + 150 * Double(i) / 40) * u, x = W * 0.63 + a.any(-1, 1) * s, l = a.any(30, 130) * u; a.stroke(.oil, (9 + Double(i) * 0.5) * u, i % 3 == 0 ? 0xFFF3CF : 0xF9C98F, 14, { $0.lasts = 12 }) { V(x + l * ($0 - 0.5), y + 3 * u * sin($0 * 6)) } }
        a.layer("Trees")
        for i in 0..<13 {
            let x = i < 8 ? W * (0.02 + 0.043 * Double(i)) : W * (0.84 + 0.045 * Double(i - 8)), high = H * a.any(0.26, 0.46) * (i < 8 ? 1 - 0.07 * Double(i) : 0.55 + 0.09 * Double(i - 8)), foot = H * (0.70 + 0.012 * Double(i % 4)), dark: UInt32 = i % 2 == 0 ? 0x16302F : 0x1F3F3A
            a.stroke(.ink, 12 * u, 0x241C22, 20) { V(x, foot - high * $0) }
            for k in 0..<Int(high / (17 * u)) { let t = Double(k) / (high / (17 * u)), wide = (14 + 74 * t) * u, y = foot - high * (1 - t) ; for side in [-1.0, 1] { let d = a.any(0.75, 1.15); a.stroke(.round, (13 + 12 * t) * u, a.any(0, 1) < 0.2 ? 0x3F6B52 : dark, 10, press: { 1 - 0.7 * $0 }, { $0.lasts = 0 }) { V(x + side * wide * d * $0, y + 20 * u * $0 * $0) } } }
        }
        a.layer("Shore")
        for i in 0..<90 { let left = i % 3 != 0, x = left ? a.any(-0.02, 0.42) : a.any(0.76, 1.02), y = 0.715 + a.any(0, 0.05) + (left ? (0.42 - x) * 0.34 : (x - 0.76) * 0.45) * a.any(0, 1), l = a.any(60, 170) * u; a.stroke(.oil, a.any(26, 54) * u, [0x22372F, 0x314C36, 0x4C6238, 0x2A2C33][i % 4], 16, { $0.lasts = 14 }) { V(x * W + l * ($0 - 0.5), y * H + 8 * u * sin($0 * 5)) } }
        for i in 0..<210 { let left = i % 3 != 0, x = (left ? a.any(-0.01, 0.40) : a.any(0.78, 1.01)) * W, y = H * (0.80 + a.any(-0.04, 0.17)), l = a.any(40, 110) * u, d = a.any(-30, 30) * u; a.stroke(.ink, a.any(3, 7) * u, [0x7E9A4B, 0xB7BF73, 0xE0B565, 0x47703E, 0xD98A5A][i % 5], 10, press: { 1 - $0 }) { V(x + d * $0 * $0, y - l * $0) } }
        a.layer("Light")
        a.p.change(a.p.active) { $0.blend = .softLight; $0.opacity = 0.8 }
        a.stroke(.air, 700 * u, 0xFFC27A, 30, press: { _ in 0.7 }) { V(W * 0.63 + 60 * u * cos($0 * 6), H * 0.44 + 40 * u * sin($0 * 6)) }
        try? a.p.addMask(a.p.active)
        a.layer("Notes")
        a.p.change(a.p.active) { $0.isVisible = false }
        return a.p
    }

    static func runIfAsked(_ app: AppDelegate) -> Bool {
        let e = ProcessInfo.processInfo.environment
        if let f = e["NOVRIN_SELFTEST"] { SelfTest.run(app, URL(fileURLWithPath: f, isDirectory: true)); return true }
        guard e["NOVRIN_DEMO"] != nil || e["NOVRIN_DATA"] != nil || e["NOVRIN_SNAPSHOT"] != nil else { return false }
        let folder = e["NOVRIN_DATA"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory.appendingPathComponent("novrin-paint-demo-\(getpid())")
        let w = app.start(AppFolder(url: folder), shows: e["NOVRIN_SNAPSHOT"] == nil)
        if e["NOVRIN_DEMO"] == nil, e["NOVRIN_SNAPSHOT"] == nil { return true }
        Task {
            while !w.desk.isReady { try? await Task.sleep(for: .milliseconds(20)) }
            if let path = e["NOVRIN_SNAPSHOT"] {
                await snapshot(app, w, path, e)
                if e["NOVRIN_DATA"] == nil { try? FileManager.default.removeItem(at: folder) }
                exit(0)
            }
            await show(w.desk)
        }
        return true
    }
    /// A quick file of the painting, so that several pictures do not paint it again.
    static func show(_ d: Desk) async {
        // Painted once, then read again as an untitled copy
        let kept = ProcessInfo.processInfo.environment["NOVRIN_KEPT"].map { URL(fileURLWithPath: $0) }
        if let kept, FileManager.default.fileExists(atPath: kept.path) { await d.open(kept, rescue: true); return await rest(d) }
        await d.new(2000, 1400, space: .standard, paper: Paper(), dpi: 300)
        d.work("Demo") { p, s in p = lake(s) }
        await rest(d)
        if let kept { _ = try? PaintingFile.save(Work(d.picture, film: d.film), to: kept, expected: nil) }
    }
    static func rest(_ d: Desk) async { repeat { try? await Task.sleep(for: .milliseconds(30)) } while !d.isIdle; try? await Task.sleep(for: .milliseconds(150)) }
    /// `NOVRIN_SCENE` names what is shown; `NOVRIN_SIZE`: `1400x900` or `smallest`; `NOVRIN_LOOK`: `light` or `dark`.
    /// Several scenes, divided by commas, are written as `<path>-<scene>.png`.
    private static func snapshot(_ app: AppDelegate, _ w: PaintWindow, _ path: String, _ e: [String: String]) async {
        let win = w.window, d = w.desk, c = w.canvas, scenes = (e["NOVRIN_SCENE"] ?? "full").split(separator: ",").map(String.init)
        NSApp.appearance = NSAppearance(named: e["NOVRIN_LOOK"] == "dark" ? .darkAqua : .aqua)
        app.followLook()
        win.setFrameAutosaveName("")
        let size = e["NOVRIN_SIZE"] == "smallest" ? [win.contentMinSize.width, win.contentMinSize.height] : (e["NOVRIN_SIZE"] ?? "1440x900").split(separator: "x").compactMap { Double($0) }
        win.setContentSize(NSSize(width: size[0], height: size[1]))
        win.alphaValue = 0; win.ignoresMouseEvents = true; c.isShown = false
        win.orderFrontRegardless()
        for t in [0x1F3A8A, 0xF8C68C, 0xCB8FA9, 0x16302F, 0xD98A5A, 0x7E9A4B] { d.drawer.used(Tint(hex: UInt32(t))) }
        d.drawer.content.colour = Tint(hex: 0xD98A5A)
        try? await Task.sleep(for: .seconds(0.3))
        for (n, s) in scenes.enumerated() {
            if s == "start" { d.toStart(); try? await Task.sleep(for: .seconds(0.8)) }
            else if s != "start0", s != "new" || d.page == .paint, d.page != .paint { await show(d) }
            d.showsNew = false; d.showsExport = false; d.showsFilm = false; d.showsSize = false; d.showsPaper = false; d.showsBrush = false
            await set(s, w)
            try? await Task.sleep(for: .seconds(n == 0 ? 1.6 : 0.9))
            c.overlay.needsDisplay = true
            let out = scenes.count == 1 ? path : path + "-" + s + ".png"
            write(win.attachedSheet ?? win, to: out)
            // Back to the plain painting
            if d.page == .paint { d.tool = .brush; d.set { $0.guide = PaintCore.Guide() }; d.chooseNothing(); await rest(d); c.turn(to: 0); if c.camera.isMirrored { c.mirror() }; c.fit() }
        }
    }
    private static func set(_ s: String, _ w: PaintWindow) async {
        let d = w.desk, c = w.canvas
        func layer(_ n: String) { if let l = d.picture.all.first(where: { $0.name == n }) { d.set { $0.choose(l.id) } } }
        switch s {
        case "mix":
            guard let m = MixView.shared else { break }
            for (n, t) in [0xF7D417, 0x1E6FBF, 0xC4203A, 0xFFFFFF].enumerated() {
                func e(_ k: NSEvent.EventType, _ i: Int) -> NSEvent { let x = 14 + Double(i) * (m.bounds.width - 28) / 40, y = m.bounds.height * (0.2 + 0.2 * Double(n)) + 14 * sin(Double(i) / 4 + Double(n)); return NSEvent.mouseEvent(with: k, location: m.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: Double(i) / 60, windowNumber: w.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
                d.drawer.content.colour = Tint(hex: UInt32(t))
                m.mouseDown(with: e(.leftMouseDown, 0)); for i in 1...40 { m.mouseDragged(with: e(.leftMouseDragged, i)) }; m.mouseUp(with: e(.leftMouseUp, 40))
            }
        case "near": c.look({ var k = c.camera; k.middle = V(520, 900); k.zoom = 1.4; return k }())
        case "dots": c.look({ var k = c.camera; k.middle = V(1260, 620); k.zoom = 18; return k }())
        case "turned": c.turn(to: 0.3); c.mirror()
        case "choice": d.tool = .lasso; d.choose(.ellipse(V(900, 300), V(1650, 900)), .new)
        case "move": layer("Trees"); d.choose(.box(V(0, 300), V(700, 1060)), .new); await rest(d); d.tool = .move; await rest(d); if let f = d.form { d.pull(f.changed { $0 + V(560, 60) }.changed { V(960, 700) + ($0 - V(960, 700)).turned(-0.12) }) }
        case "bend": layer("Trees"); d.tool = .move; await rest(d); d.bend(true); if var f = d.form { f.net![1].y -= 160; f.net![4].y -= 60; d.pull(f) }
        case "crop": d.tool = .crop; d.crop = Box(300, 200, 1700, 1200)
        case "perspective": d.tool = .guide; d.guide { $0.kind = .perspective; $0.points = PaintCore.Guide.standard(.perspective) }
        case "mirror": d.tool = .guide; d.guide { $0.mirror = .turned; $0.times = 8 }
        case "gradient": d.tool = .gradient
        case "fill": d.tool = .fill
        case "like": d.tool = .like
        case "new": d.showsNew = true
        case "export": d.showsExport = true
        case "film": for i in 0..<14 { d.change("x", key: nil) { p in p.change(p.active) { $0.opacity = 0.5 + 0.03 * Double(i) } }; await rest(d) }; d.showsFilm = true
        case "size": d.showsSize = true
        case "paper": d.showsPaper = true
        case "brush": d.take(PaintCore.Brush.box[6]); d.showsBrush = true
        case "problem": d.keeper.pretend("The disk is full.")
        case "busy": d.say("“Trees” is locked.", long: true)
        default: break
        }
        await rest(d)
    }
    static func write(_ window: NSWindow, to path: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
