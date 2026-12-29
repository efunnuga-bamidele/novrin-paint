#if DEBUG
import AppKit
import NovrinKit
import PaintCore

/// `NOVRIN_SELFTEST=<empty folder>` drives the app with invented paintings through its own pen, mouse, keys, menus and buttons.
/// Nothing is shown and the user's files are not touched. Exit code 0 when everything was right. `NOVRIN_PART` 1 to 5 runs one part.
/// With `NOVRIN_MEASURE` it measures the speed instead.
@MainActor enum SelfTest {
    private static var bad = 0, checks = 0
    /// macOS slows down the clocks of apps that nobody sees.
    private static let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "Self-test")

    static func run(_ app: AppDelegate, _ folder: URL) {
        _ = awake
        let e = ProcessInfo.processInfo.environment
        if let k = e["NOVRIN_CRASH"] { Task { await crash(app, folder, k) }; return }
        Task { try? await Task.sleep(for: .seconds(170)); say("done in time", false); exit(1) }
        Task {
            if e["NOVRIN_MEASURE"] != nil { await measure(app, folder) } else { await all(app, folder) }
            print(bad == 0 ? "ok   all \(checks) checks" : "BAD  \(bad) of \(checks) wrong")
            exit(bad == 0 ? 0 : 1)
        }
    }
    private static func say(_ what: String, _ ok: Bool) { checks += 1; if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what); fflush(stdout) }
    private static func expect(_ what: String, within seconds: Double = 8, _ check: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !check(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        say(what, check())
    }
    private static func rest(_ s: Double = 0.04) async { try? await Task.sleep(for: .seconds(s)) }

    /// A second copy of the app: paints, and dies without any warning, also in the middle of a stroke.
    private static func crash(_ app: AppDelegate, _ folder: URL, _ kind: String) async {
        let w = await open(app, folder), h = Hands(w: w)
        await w.desk.new(1200, 900, space: .standard, paper: Paper(.smooth), dpi: 300)
        w.desk.take(PaintCore.Brush.box.first { $0.kind == .ink }!)
        w.desk.drawer.content.colour = .black
        await rest(0.3)
        await h.pen([V(100, 100), V(500, 100)])
        if kind == "stroke" {
            // One long stroke that never ends
            h.event(.leftMouseDown, V(100, 400), 0.8)
            let end = Date().addingTimeInterval(7.5)
            var i = 0.0
            while Date() < end { i += 1; h.event(.leftMouseDragged, V(100 + (i * 6).truncatingRemainder(dividingBy: 1000), 400 + 60 * sin(i / 9)), 0.8); await rest(0.02) }
        } else { await rest(3.5) }
        kill(getpid(), SIGKILL)
    }

    // MARK: Hands

    @MainActor private struct Hands {
        let w: PaintWindow
        var c: CanvasView { w.canvas }
        var d: Desk { w.desk }
        /// Where a dot of the canvas is on the screen now.
        func spot(_ p: V) -> NSPoint { w.window.convertPoint(toScreen: c.convert(c.camera.toView(p).cg, to: nil)) }
        /// As a tablet sends it. `p` in dots of the canvas; without pressure it is a mouse.
        func event(_ k: CGEventType, _ p: V, _ pressure: Double? = nil, tilt: V = V(0, 0), turn: Double = 0, _ flags: CGEventFlags = [], clicks: Int = 1, on place: NSPoint? = nil, clock: Bool = true) {
            let s = place ?? spot(p), high = NSScreen.screens.first?.frame.maxY ?? 0
            let e = CGEvent(mouseEventSource: nil, mouseType: k, mouseCursorPosition: CGPoint(x: s.x, y: high - s.y), mouseButton: .left)!
            e.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
            e.flags = flags
            e.timestamp = clock ? clock_gettime_nsec_np(CLOCK_UPTIME_RAW) : 0
            if let pressure {
                e.setIntegerValueField(.mouseEventSubtype, value: Int64(CGEventMouseSubtype.tabletPoint.rawValue))
                e.setDoubleValueField(.mouseEventPressure, value: pressure); e.setDoubleValueField(.tabletEventPointPressure, value: pressure)
                e.setDoubleValueField(.tabletEventTiltX, value: tilt.x); e.setDoubleValueField(.tabletEventTiltY, value: tilt.y); e.setDoubleValueField(.tabletEventRotation, value: turn)
            }
            let n = NSEvent(cgEvent: e)!
            // Never through the system: straight to the canvas
            switch k { case .mouseMoved: c.mouseMoved(with: n); case .leftMouseDown: c.mouseDown(with: n); case .leftMouseUp: c.mouseUp(with: n); default: c.mouseDragged(with: n) }
        }
        private func path(_ p: [V], _ n: Int) -> [V] { zip(p, p.dropFirst()).flatMap { a, b in (0..<n).map { a + (b - a) * (Double($0) / Double(n)) } } + [p.last!] }
        func pen(_ p: [V], _ press: (Double) -> Double = { _ in 0.8 }, tilt: V = V(0, 0), _ f: CGEventFlags = []) async {
            // The hand stays on its way over the screen, even when the window changes
            let l = path(p, 24), on = l.map(spot)
            event(.leftMouseDown, l[0], press(0), tilt: tilt, f, on: on[0])
            for (i, q) in l.enumerated().dropFirst() { event(.leftMouseDragged, q, press(Double(i) / Double(l.count - 1)), tilt: tilt, f, on: on[i]); if i % 6 == 0 { await rest(0.004) } }
            event(.leftMouseUp, l.last!, 0, f, on: on.last!)
            await done()
        }
        func mouse(_ p: [V], _ f: CGEventFlags = [], steps: Int = 12, up: Bool = true) async {
            let l = path(p, steps)
            event(.leftMouseDown, l[0], nil, f); for q in l.dropFirst() { event(.leftMouseDragged, q, nil, f); await rest(0.003) }
            if up { event(.leftMouseUp, l.last!, nil, f) }
            await done()
        }
        func click(_ p: V, _ f: CGEventFlags = []) async { event(.leftMouseDown, p, nil, f); event(.leftMouseUp, p, nil, f); await done() }
        func done() async { for _ in 0..<2 { repeat { await rest(0.01) } while !d.isIdle } }
        func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [], up: Bool = true) async {
            if flags.contains(.command) {
                let k = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
                k.flags = [.maskCommand, flags.contains(.shift) ? .maskShift : [], flags.contains(.option) ? .maskAlternate : []]
                let e = NSEvent(cgEvent: k)!
                if !w.window.performKeyEquivalent(with: e) { _ = NSApp.mainMenu?.performKeyEquivalent(with: e) }
                return await done()
            }
            func e(_ t: NSEvent.EventType) -> NSEvent { NSEvent.keyEvent(with: t, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)! }
            w.window.firstResponder?.keyDown(with: e(.keyDown))
            if up { w.window.firstResponder?.keyUp(with: e(.keyUp)) }
            await done()
        }
        func tool(_ t: Tool) async { await key(200, t.key) }
        func undo() async { await key(6, "z", .command) }
        func redo() async { await key(6, "z", [.command, .shift]) }
        func write(_ s: String) async { (w.window.firstResponder as? NSTextView)?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)); await rest() }
        /// A line of the menu bar, only when it can be chosen.
        func menu(_ title: String, _ app: AppDelegate) async {
            func find(_ m: NSMenu) -> NSMenuItem? { for i in m.items { if let s = i.submenu, let x = find(s) { return x }; if i.action == #selector(AppDelegate.command(_:)), app.validateMenuItem(i), i.title == title { return i } }; return nil }
            guard let i = NSApp.mainMenu.flatMap(find) else { return say("the menu has “\(title)” now", false) }
            app.command(i)
            await rest(0.08); await done()
        }
        func has(_ label: String) -> Bool { SelfTest.find(label, in: w.window.attachedSheet ?? w.window) != nil }
        func push(_ label: String, starts: Bool = false) async {
            var b: NSObject?
            let end = Date().addingTimeInterval(2.5)
            repeat { b = SelfTest.find(label, in: w.window.attachedSheet ?? w.window, starts); if b == nil { await rest() } } while b == nil && Date() < end
            guard let b else {
                print("     ", SelfTest.everything(w.window.attachedSheet ?? w.window).compactMap { $0.ask("accessibilityLabel") as? String }.filter { !$0.isEmpty }.suffix(60))
                return say("there is a button “\(label)”", false)
            }
            _ = b.perform(NSSelectorFromString("accessibilityPerformPress"))
            await rest(0.12); await done()
        }
        func colour(_ x: Double, _ y: Double, layer: Int? = nil) -> Tint { d.picture.colour(at: Int(x), Int(y), layer: layer) ?? Tint(0.5, 0.25, 0.75) }
        /// How many dots of a column are darker than the paper.
        func dark(_ x: Int, _ y: ClosedRange<Int>) -> Int { y.reduce(0) { $0 + (((d.picture.colour(at: x, $1).map { $0.r + $0.g + $0.b }) ?? 3) < 1.5 ? 1 : 0) } }
    }
    /// Everything that VoiceOver finds in the window. Its buttons are pressed like VoiceOver does it.
    private static func elements(_ root: Any, _ depth: Int = 0) -> [NSObject] {
        guard depth < 60, let o = root as? NSObject else { return [] }
        return [o] + ((o.ask("accessibilityChildren") as? [Any]) ?? []).flatMap { elements($0, depth + 1) }
    }
    private static func everything(_ w: NSWindow) -> [NSObject] { let all = (w.contentView?.subviews ?? []).flatMap { elements($0) }; return all.count > 5 && !w.isSheet ? all : w.contentView.map { elements($0) } ?? [] }
    private static func find(_ label: String, in w: NSWindow, _ starts: Bool = false) -> NSObject? { everything(w).first { guard let l = $0.ask("accessibilityLabel") as? String else { return false }; return starts ? l.hasPrefix(label) : l == label } }

    private static func open(_ app: AppDelegate, _ folder: URL) async -> PaintWindow {
        // SwiftUI makes its list of buttons only when something like VoiceOver asks
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
        let w = app.start(AppFolder(url: folder), shows: false)
        await prepare(w)
        return w
    }
    private static func prepare(_ w: PaintWindow) async {
        w.window.setFrameAutosaveName("")
        w.window.setContentSize(NSSize(width: 1300, height: 860))
        w.window.alphaValue = 0
        // The real mouse passes over it while somebody works on this Mac
        w.window.ignoresMouseEvents = true
        w.canvas.isShown = false
        w.canvas.pasteboard = NSPasteboard(name: .init("novrin-paint-test-\(getpid())"))
        w.window.orderFrontRegardless()
        w.window.makeKey()
        while !w.desk.isReady { await rest() }
        await rest(0.2)
    }
    private static func same(_ a: PaintCore.Picture, _ b: PaintCore.Picture) -> Bool {
        guard a.grid == b.grid, a.all.count == b.all.count else { return false }
        func dots(_ s: PaintCore.Sheet?) -> [Data?] { s?.tiles.map { t in t.map { t in var d = Data(); t.readValues { p in d = Data(bytes: p, count: Side.count * s!.channels * 2) }; return d } } ?? [] }
        return zip(a.all, b.all).allSatisfy { dots($0.sheet) == dots($1.sheet) && dots($0.mask) == dots($1.mask) && $0.name == $1.name && $0.opacity == $1.opacity && $0.blend == $1.blend }
    }

    // MARK: Everything

    private static func all(_ app: AppDelegate, _ folder: URL) async {
        let part = ProcessInfo.processInfo.environment["NOVRIN_PART"].flatMap(Int.init)
        func runs(_ n: Int) -> Bool { part == nil || part == n }
        func child(_ kind: String) -> (Process, URL) {
            let p = Process(), f = folder.appendingPathComponent("crash-\(kind)")
            p.executableURL = Bundle.main.executableURL
            p.environment = ProcessInfo.processInfo.environment.merging(["NOVRIN_SELFTEST": f.path, "NOVRIN_CRASH": kind]) { $1 }
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            return (p, f)
        }
        // The crashes run beside the other checks
        let crashes = runs(4) ? [child("rest"), child("stroke")] : []
        for c in crashes { try? c.0.run() }
        let place = folder.appendingPathComponent("data"), w = await open(app, place), d = w.desk, h = Hands(w: w), c = w.canvas
        var answers: [NSApplication.ModalResponse] = [], asked: [String] = [], files: [URL] = []
        d.ask = { a in asked.append(a.messageText); return answers.isEmpty ? .alertFirstButtonReturn : answers.removeFirst() }
        w.askPlace = { _ in files.isEmpty ? nil : files.removeFirst() }
        w.askFile = { _ in files.isEmpty ? [] : [files.removeFirst()] }
        d.keeper.pause = 0.4
        let ink = PaintCore.Brush.box.first { $0.kind == .ink }!, black = Tint.black
        func fresh(_ x: Int = 1200, _ y: Int = 900) async { await d.new(x, y, space: .standard, paper: Paper(.smooth), dpi: 300); d.take(ink); var b = d.brush; b.size = 40; b.steady = 0; d.brush = b; d.drawer.content.colour = black; await h.done(); await rest(0.1); c.focus() }
        func isBlack(_ x: Double, _ y: Double) -> Bool { let t = h.colour(x, y); return t.r + t.g + t.b < 0.2 }
        func isWhite(_ x: Double, _ y: Double) -> Bool { let t = h.colour(x, y); return t.r + t.g + t.b > 2.9 }

        if runs(1) { await painting() }
        if runs(2) { await layers() }
        if runs(3) { await files1() }
        if runs(4) { await safety() }
        if runs(5) { await narrow() }
        say("nothing is asked for that was not wanted", answers.isEmpty && files.isEmpty)
        c.pasteboard.releaseGlobally()

        func painting() async {
            await h.push("New"); say("the sheet for a new painting", h.has("Start Painting"))
            await h.push("Size A4 wide"); await h.push("Start Painting"); await rest(0.4); await h.done()
            say("a painting in A4", d.page == .paint && d.picture.width == 3508 && d.picture.height == 2480)
            await fresh()
            say("the whole painting is seen", c.camera.zoom < 1 && c.camera.middle == V(600, 450))
            // Pressure
            await h.pen([V(100, 200), V(1100, 200)]) { 0.05 + 0.95 * $0 }
            let thin = h.dark(160, 150...250), thick = h.dark(1040, 150...250)
            say("pressure makes the line wider (\(thin) to \(thick) dots)", thin > 1 && thick > thin * 2 && thick <= 42)
            say("one stroke is one step", d.editor.steps == 1 && d.editor.undoName == "Ink pen")
            let one = d.picture
            await h.mouse([V(100, 400), V(1100, 400)], steps: 40)
            say("the mouse paints too", h.dark(600, 350...450) > 8)
            let two = d.picture
            await h.undo(); say("undo takes the stroke away", same(d.picture, one) && isWhite(600, 400))
            await h.undo(); say("undo down to the white paper", d.picture.all.allSatisfy { $0.sheet.isEmpty })
            await h.redo(); await h.redo(); say("redo brings the same dots back", same(d.picture, two))
            // The other end of the pen
            c.isRubberEnd = true
            await h.pen([V(600, 100), V(600, 500)])
            c.isRubberEnd = false
            say("the other end of a pen rubs out", isWhite(600, 200) && isBlack(1040, 200) && d.tool == .brush && d.editor.undoName == "Rubber")
            await h.tool(.rubber); await h.pen([V(1040, 100), V(1040, 300)]); say("the rubber tool", isWhite(1040, 200) && d.tool == .rubber)
            await h.tool(.brush)
            // Quick keys
            await h.key(33, "["); say("a smaller brush", d.brush.size < 40); await h.key(30, "]"); await h.key(30, "]"); say("a larger brush", d.brush.size > 40)
            await h.key(23, "5"); say("half as strong", abs(d.brush.strength - 0.5) < 1e-9)
            await h.pen([V(200, 700), V(500, 700)]); let g = h.colour(350, 700); say("a grey line", abs(g.r - 0.5) < 0.04)
            await h.key(29, "0")
            await h.key(7, "x"); say("the two colours change over", d.drawer.content.colour == .white && d.drawer.content.other == black); await h.key(7, "x")
            d.drawer.content.colour = Tint(hex: 0xE0502A)
            await h.pen([V(700, 700), V(1000, 700)])
            d.drawer.content.colour = black
            await h.tool(.pick); await h.click(V(850, 700)); say("the eyedropper takes the colour", d.drawer.content.colour.hex == "E0502A")
            await h.tool(.brush); say("last colours are kept", d.drawer.content.last.first?.hex == "E0502A")
            await h.push("Paint box F29A1F"); say("a colour of the palette", d.drawer.content.colour.hex == "F29A1F")
            await h.push("Colour: Sliders"); await h.push("Colour: Mix")
            if let m = MixView.shared, m.window != nil {
                func e(_ k: NSEvent.EventType, _ x: Double) -> NSEvent { NSEvent.mouseEvent(with: k, location: m.convert(CGPoint(x: x, y: m.bounds.midY), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
                m.mouseDown(with: e(.leftMouseDown, 20)); for i in 2...18 { m.mouseDragged(with: e(.leftMouseDragged, Double(i) * 10)) }; m.mouseUp(with: e(.leftMouseUp, 185))
                d.drawer.content.colour = Tint(hex: 0x1E6FBF)
                m.mouseDown(with: e(.leftMouseDown, 185)); for i in 2...18 { m.mouseDragged(with: e(.leftMouseDragged, 200 - Double(i) * 10)) }; m.mouseUp(with: e(.leftMouseUp, 20))
                await h.push("Mixing area: Pick"); m.picks = true; m.mouseDown(with: e(.leftMouseDown, 100))
                let t = d.drawer.content.colour; say("the mixing area mixes (\(t.hex))", t.hex != "1E6FBF" && t.hex != "F29A1F" && t.hex != "F3EEE6")
            } else { say("the mixing area is there", false) }
            await h.push("Colour: Wheel")
            // Straight line with ⇧
            d.drawer.content.colour = black
            await h.pen([V(100, 560), V(120, 560)]); await h.click(V(700, 620), .maskShift); say("⇧ draws a straight line from the last end", isBlack(410, 590))
            // The view: what is painted lands under the hand
            c.turn(to: 0.6); c.mirror(); c.zoom(to: 1.7)
            var k = c.camera; k.middle = V(900, 800); c.look(k)
            await h.pen([V(860, 800), V(960, 800)]); say("painting in a turned, mirrored and zoomed view", isBlack(910, 800) && isWhite(910, 760))
            c.turn(to: 0); c.mirror(); c.fit()
            c.zoom(to: 2); let m0 = c.camera.middle
            await h.key(49, " ", up: false); say("the space bar lends the hand", d.hand == .hand); await h.mouse([V(600, 450), V(560, 450)]); let e = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!; c.keyUp(with: e)
            say("the hand moves the view, not the painting", c.camera.middle.x > m0.x + 5 && d.hand == .brush); c.fit()
            // The window gets a line of warning in the middle of a stroke
            await fresh()
            let spots = (0...20).map { h.spot(V(100 + Double($0) * 50, 450)) }
            h.event(.leftMouseDown, V(0, 0), 0.8, on: spots[0]); for s in spots[1..<10] { h.event(.leftMouseDragged, V(0, 0), 0.8, on: s) }
            let high = c.bounds.height; d.keeper.pretend("The disk is full."); await expect("the canvas is smaller now") { c.bounds.height < high }
            for s in spots[10...] { h.event(.leftMouseDragged, V(0, 0), 0.8, on: s) }; h.event(.leftMouseUp, V(0, 0), 0, on: spots[20]); await h.done()
            let line = [200, 400, 600, 800, 1000].allSatisfy { isBlack(Double($0), 450) } && isWhite(850, 400) && isWhite(850, 500)
            say("and the line under the hand is still straight", line); say("the whole painting is seen again", abs(c.camera.zoom - c.camera.fitting(1200, 900).zoom) < 1e-9)
            await h.pen([V(100, 700), V(300, 700)]); await expect("the line goes when the disk is well", within: 20) { d.keeper.problem == nil }
            // A driver that sends no times
            await fresh(); do {
                var part: PaintCore.Picture?; let kept = d.painter.onHalf, pause = d.painter.pause; d.painter.onHalf = { part = $0 }; d.painter.pause = .zero
                var b = d.brush; b.steady = 0.8; d.brush = b
                h.event(.leftMouseDown, V(100, 300), 0.8, clock: false); for x in 1...40 { h.event(.leftMouseDragged, V(100 + Double(x) * 20, 300), 0.8, clock: false); await rest(0.01) }
                say("a pen without a clock paints while it moves", part?.colour(at: 300, 300).map { $0.r < 0.3 } ?? false)
                h.event(.leftMouseUp, V(900, 300), 0, clock: false); await h.done(); d.painter.onHalf = kept; d.painter.pause = pause
            }
            // Guides
            await fresh()
            d.guide { $0.kind = .line; $0.points = [.init(0, 0.5), .init(1, 0.5)] }
            await h.pen([V(100, 300), V(400, 340), V(800, 270)]); say("a line guide holds the stroke", isBlack(400, 300) && isBlack(780, 300) && isWhite(400, 345))
            d.guide { $0 = PaintCore.Guide(); $0.mirror = .across }
            await h.pen([V(100, 600), V(300, 600)]); say("the mirror paints on both sides", isBlack(200, 600) && isBlack(1000, 600)); await h.undo(); say("one step for both sides", isWhite(200, 600) && isWhite(1000, 600))
            await h.tool(.guide); await h.mouse([V(600, 450), V(480, 450)]); say("the middle of the mirror can be pulled", abs(d.picture.guide.centre.x - 0.4) < 0.01)
            await h.push("Off"); say("guides off", d.picture.guide == PaintCore.Guide())
            // Hands that are faster than the computer
            await h.tool(.brush); d.take(PaintCore.Brush.box.first { $0.kind == .oil }!); var b = d.brush; b.size = 300; d.brush = b
            let before = d.editor.steps
            for i in 0..<6 { let y = 100 + Double(i) * 120; h.event(.leftMouseDown, V(100, y), 0.7); for x in 1...30 { h.event(.leftMouseDragged, V(100 + Double(x) * 33, y), 0.7) }; h.event(.leftMouseUp, V(1090, y), 0) }
            await h.done(); say("six quick strokes are six steps", d.editor.steps == before + 6)
            h.event(.leftMouseDown, V(100, 500), 0.7); for x in 1...30 { h.event(.leftMouseDragged, V(100 + Double(x) * 33, 500), 0.7) }
            await h.undo(); say("undo in the middle of a stroke", d.editor.steps == before + 6 && d.editor.redoName == "Oil"); h.event(.leftMouseUp, V(1090, 500), 0); await h.done(); say("the end of it paints nothing", d.editor.steps == before + 6)
            // An own brush
            await h.key(11, "b", [.command, .shift]); await rest(0.3); await h.push("Save as a New Brush"); await h.push("Done"); await rest(0.4)
            say("an own brush is made and in the hand", d.brush.name == "My oil" && Drawer.isOwn(d.brush.id) && d.brush.size == 300)
        }
        func layers() async {
            await fresh()
            await h.pen([V(100, 300), V(1100, 300)])
            await h.push("New layer (⇧⌘N)"); say("a new layer is on top and chosen", d.picture.layers.count == 2 && d.picture.active == d.picture.layers.last?.id)
            d.drawer.content.colour = Tint(hex: 0x2AA6C8)
            var b = d.brush; b.size = 120; d.brush = b
            await h.pen([V(600, 100), V(600, 700)])
            say("paint on the upper layer covers", h.colour(600, 300).b > 0.7)
            let up = d.picture.active
            await h.push("Layer down"); say("the layer below is under the other now", isBlack(600, 300)); await h.push("Layer up")
            let low = d.picture.layers[0].id
            await h.push("Show only where the layer below has paint"); say("clipped to the layer below", isWhite(600, 600) && h.colour(600, 300).b > 0.7)
            await h.push("Show only where the layer below has paint")
            await h.push("Lock the layer"); let s = d.editor.steps; await h.pen([V(200, 700), V(400, 700)]); say("a locked layer stays as it is, and the app says so", d.editor.steps == s && d.said.contains("locked")); await h.push("Lock the layer")
            await h.push("Paint only where there is paint"); d.drawer.content.colour = Tint(hex: 0xC4203A); await h.pen([V(300, 500), V(900, 500)]); say("only where paint is", h.colour(600, 500).r > 0.7 && isWhite(400, 500)); await h.push("Paint only where there is paint")
            // Mask
            await h.push("Add a mask"); say("a mask is painted on after it was made", d.picture.isOnMask); d.drawer.content.colour = black
            await h.pen([V(500, 600), V(700, 600)]); say("black on the mask hides", isWhite(600, 600)); await h.undo(); say("undo on a mask", !isWhite(600, 600)); await h.redo()
            await h.push("Mask of", starts: true)
            d.set { $0.choose(up) }; await h.done()
            await h.push("Put into a group (⌘G)"); say("a group", d.picture.layers.count == 2 && d.picture.layers.last?.isGroup == true)
            await h.menu("Hide Layer", app); say("a hidden group", isWhite(600, 500)); await h.menu("Show Layer", app)
            d.drop(low, on: d.picture.layers.last!.id, .inside); await h.done(); say("a layer is pulled into the group", d.picture.layers.count == 1 && d.picture.layers[0].children.count == 2)
            await h.undo()
            let seen = h.colour(600, 500)
            await h.menu("Make One Layer of All", app); say("one layer looks the same", d.picture.all.count == 1 && h.colour(600, 500).hex == seen.hex && isWhite(600, 600))
            // Choosing
            await h.tool(.box); await h.mouse([V(200, 200), V(500, 400)]); say("a box is chosen", d.picture.selection != nil)
            await h.key(51, "\u{7f}"); say("delete clears only the box", isWhite(300, 300) && isBlack(900, 300))
            await h.tool(.lasso); await h.mouse([V(800, 200), V(1000, 200), V(1000, 400), V(800, 400), V(800, 210)], .maskShift); await h.key(51, "\u{7f}"); say("the lasso with ⇧ adds", isWhite(900, 300))
            await h.undo(); await h.key(2, "d", .command); say("nothing is chosen", d.picture.selection == nil)
            await h.tool(.like); await h.click(V(900, 300)); await h.tool(.fill); d.drawer.content.colour = Tint(hex: 0x6BA32E); await h.menu("Fill with the Colour", app); let green = h.colour(900, 300); say("chosen by colour and filled", green.g > 0.5 && isWhite(900, 700)); await h.key(53, "\u{1b}"); say("esc chooses nothing", d.picture.selection == nil)
            await h.click(V(900, 700)); say("the bucket fills up to the paint", h.colour(1100, 800).hex == "6BA32E" && h.colour(600, 500).r > 0.6); await h.undo()
            await h.tool(.gradient); d.drawer.content.other = .white; await h.push("New layer (⇧⌘N)"); d.drawer.content.colour = black
            await h.mouse([V(0, 450), V(1200, 450)]); let mid = h.colour(600, 700).r; say("a gradient from black to white (\(mid))", h.colour(5, 700).r < 0.05 && h.colour(1195, 700).r > 0.95 && abs(mid - 0.5) < 0.05)
            await h.undo()
            // Moving
            await h.tool(.brush); b = d.brush; b.size = 60; d.brush = b; await h.pen([V(300, 800), V(500, 800)])
            await h.tool(.move); say("the piece has a frame", d.form != nil && d.lifted!.box.x0 < 300 && d.lifted!.box.x1 > 500)
            await h.mouse([V(400, 800), V(400, 700)]); await h.key(36, "\r"); say("moved by the mouse", isBlack(400, 700) && isWhite(400, 800) && d.tool == .brush)
            await h.tool(.move); let f = d.form!; await h.mouse([f.corners[2], f.corners[2] + V(200, 100)]); await h.key(36, "\r"); say("made larger at a corner", d.picture[d.picture.active]!.sheet.bounds.width > 330)
            let still = d.picture
            await h.tool(.move); await h.mouse([d.form!.middle, d.form!.middle + V(0, 150)]); await h.key(53, "\u{1b}"); say("esc leaves it where it was", same(d.picture, still) && d.lifted == nil)
            await h.tool(.move); await h.key(124, ""); await h.key(124, "", .shift); await h.tool(.brush); say("moved by arrow keys, eleven dots", d.picture[d.picture.active]!.sheet.bounds.x0 == still[still.active]!.sheet.bounds.x0 + 11)
            await h.tool(.move); await h.push("Move: Bend"); let n = d.form!.net![1]; await h.mouse([n, n + V(0, -120)]); await h.push("Done"); say("bent", d.picture[d.picture.active]!.sheet.bounds.y0 < still[still.active]!.sheet.bounds.y0 - 20)
            // Copy and paste
            await h.tool(.box); await h.mouse([V(100, 100), V(1100, 850)]); c.copy(nil); await rest(0.4); say("the piece is copied as a picture", c.pasteboard.data(forType: .png) != nil)
            let count = d.picture.all.count; c.paste(nil); await h.done(); await rest(0.2); say("pasted as a new layer, ready to be moved", d.picture.all.count == count + 1 && d.tool == .move && d.form != nil); await h.push("Cancel")
            // Canvas
            await h.tool(.crop); let z = d.crop!; await h.mouse([V(Double(z.x0), Double(z.y0)), V(200, 100)]); await h.key(36, "\r"); say("the canvas is cut", d.picture.width == 1000 && d.picture.height == 800)
            let q = d.picture; await h.menu("Turn Right", app); say("the canvas is turned", d.picture.width == 800 && d.picture.height == 1000); for _ in 0..<3 { await h.menu("Turn Right", app) }; say("four turns give the same dots", same(d.picture, q))
            d.scale(500, 400); await h.done(); say("the painting is scaled", d.picture.width == 500); await h.undo(); say("and back, with the same dots", same(d.picture, q))
        }
        func files1() async {
            await fresh()
            await h.pen([V(100, 300), V(1100, 300)]); await h.push("New layer (⇧⌘N)"); await h.pen([V(100, 500), V(1100, 700)])
            d.change("Look") { $0.change($0.active) { $0.opacity = 0.7; $0.blend = .multiply; $0.name = "Über “x” 🌲" } }; await h.done()
            let p = d.picture, u = folder.appendingPathComponent("One.npaint")
            files = [u]; await h.key(1, "s", .command); await expect("saved as a file") { d.origin?.isChanged == false && !d.isSaving }
            say("the name of the painting", d.name == "One")
            await h.pen([V(100, 800), V(300, 800)]); say("a stroke makes it changed", d.origin?.isChanged == true)
            let q = d.picture
            await h.key(1, "s", .command); await expect("saved again without asking") { d.origin?.isChanged == false && !d.isSaving }
            // Opened again
            await h.push("Paintings"); await expect("the first page") { d.page == .start }
            let before = d.lefts.count; say("a saved painting leaves nothing behind", !d.lefts.contains { $0.about.origin != nil } && d.drawer.content.recents.first?.path == u.path)
            await h.push("Open “One”"); await expect("opened from the list") { d.page == .paint && !d.isOpening }
            say("every dot, layer and name is the same", same(d.picture, q) && !same(d.picture, p)); say("undo is empty after opening", d.editor.steps == 0)
            // Changed by something else
            await h.pen([V(600, 100), V(600, 200)])
            var raw = try! Data(contentsOf: u); try! raw.write(to: u)
            asked = []; answers = [.alertThirdButtonReturn]
            await h.key(1, "s", .command); await expect("a change from outside is noticed") { asked.contains { $0.contains("changed by something else") } }
            await rest(0.2); say("and the file is not touched", try! Data(contentsOf: u) == raw && d.origin?.isChanged == true)
            // Leaving with changes: kept, and offered when the file is opened
            await h.push("Paintings"); await expect("changes that were not saved wait on the first page") { d.page == .start && d.lefts.count == before + 1 }
            let mine = q
            answers = [.alertSecondButtonReturn]; await d.open(u); say("the file can be opened as it was saved", same(d.picture, mine))
            await d.calm(); d.leave(); await rest(0.3); d.findLefts(); await rest(0.2)
            answers = [.alertFirstButtonReturn]; await d.open(u); say("or gone on with", d.picture.colour(at: 600, 150).map { $0.r < 0.4 } ?? false)
            // Damaged and newer
            let hurt = folder.appendingPathComponent("Hurt.npaint"), newer = folder.appendingPathComponent("Newer.npaint")
            // The first tile: its packed bytes come after the head of the file
            raw = try! Data(contentsOf: u); var x = raw; for i in 200..<260 { x[i] ^= 0x5a }; try! x.write(to: hurt)
            asked = []; answers = [.alertSecondButtonReturn]; await d.open(hurt); say("a damaged file is told and left alone", asked.first?.contains("damaged") == true && d.page == .start && (try! Data(contentsOf: hurt)) == x)
            asked = []; answers = [.alertFirstButtonReturn, .alertFirstButtonReturn]; await d.open(hurt); say("the rest of it opens as a new painting without a file", d.page == .paint && d.origin == nil && asked.count == 2 && h.colour(200, 800).r < 0.4)
            var y = raw; y[12] = 99; try! y.write(to: newer)
            asked = []; await d.open(newer); say("a newer file is not opened", asked.first?.contains("could not be opened") == true && (try! Data(contentsOf: newer)) == y)
            try! Data("no painting".utf8).write(to: folder.appendingPathComponent("No.npaint")); asked = []; await d.open(folder.appendingPathComponent("No.npaint")); say("something else is not opened", asked.last?.contains("could not be opened") == true && d.page == .start)
            // Export through the window
            await d.open(u); answers = []
            if d.page != .paint { await d.open(u) }
            for kind in Export.Kind.allCases {
                let f = folder.appendingPathComponent("Out.\(kind.ending)")
                files = [f]; await h.key(14, "e", [.command, .shift]); await rest(0.3); await h.push("Kind: \(kind.rawValue)"); await h.push("Export…")
                await expect("exported as \(kind.rawValue)") { FileManager.default.fileExists(atPath: f.path) && d.said.contains("Saved as") }
                if kind != .pdf { let i = NSImageRep(contentsOf: f); say("\(kind.rawValue) has the right size", i?.pixelsWide == 1200 && i?.pixelsHigh == 900) }
                await rest(0.3)
            }
            files = [folder.appendingPathComponent("nowhere/Out.png")]; asked = []; w.export(Export()); await expect("a file that cannot be written is told") { asked.first?.contains("could not be written") == true }
            say("printing makes one page", w.printing().map { $0.pageRange.length <= 1 } ?? false)
            // Pictures from elsewhere
            let n = d.picture.all.count; d.dropped([folder.appendingPathComponent("Out.png")]); await h.done(); await rest(0.3); say("a dropped picture is a layer", d.picture.all.count == n + 1 && d.picture[d.picture.active]?.name == "Out"); await h.key(36, "\r")
            asked = []; let bad = folder.appendingPathComponent("Bad.png"); try! Data(raw.prefix(5000)).write(to: bad); d.dropped([bad]); await h.done(); say("a broken picture changes nothing", d.picture.all.count == n + 1 && !d.said.isEmpty)
            await d.calm(); d.leave(); await d.new(from: folder.appendingPathComponent("Out.jpg")); await h.done(); say("a picture opens as a new painting", d.picture.width == 1200 && d.page == .paint && d.origin == nil)
            // Playback
            await fresh(); for i in 0..<4 { await h.pen([V(100, 100 + Double(i) * 150), V(1100, 100 + Double(i) * 150)]); await rest(0.1) }
            await expect("the steps are kept for playback") { d.film.frames.count == 4 }
            d.drawer.content.colour = Tint(hex: 0x2AA6C8); var wide = d.brush; wide.size = 200; d.brush = wide; await h.pen([V(100, 450), V(1100, 450)]) { _ in 1 }
            await expect("one more step") { d.film.frames.count == 5 }
            var got = [UInt8](repeating: 0, count: 4)
            if let i = d.film.images().last, let to = CGContext(data: &got, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) { to.draw(i, in: CGRect(x: -i.width / 2, y: -i.height / 2, width: i.width, height: i.height)) }
            say("the playback has the right colours (\(got))", abs(Int(got[0]) - 0x2A) < 8 && abs(Int(got[1]) - 0xA6) < 8 && abs(Int(got[2]) - 0xC8) < 8 && h.colour(600, 450).hex == "2AA6C8")
            let film = folder.appendingPathComponent("Film.mp4"); files = [film]; w.film(d.film); await expect("a film file", within: 20) { d.said.contains("Film.mp4”.") && FileManager.default.fileExists(atPath: film.path) }
        }
        func safety() async {
            await fresh(); await h.pen([V(100, 300), V(1100, 300)])
            await expect("the safety copy is written by itself") { !d.keeper.isDirty && d.copy!.count > 0 }
            let p = d.picture, name = d.copy!.folder.lastPathComponent
            say("quitting is possible without a file", w.mayQuit() && d.quit())
            // Another copy of the app may not take it
            say("another copy of the app keeps away", (try? WorkCopy.reopen(d.copy!.folder)) == nil)
            await d.calm(); d.leave(); await rest(0.3)
            try! Data(name.utf8).write(to: place.appendingPathComponent("open"))
            let again = PaintWindow(AppFolder(url: place))!; await prepareStart(again)
            say("the next start goes on with the same dots", again.desk.page == .paint && same(again.desk.picture, p))
            again.desk.leave(); again.window.close(); await rest(0.3)
            // The disk cannot be written
            await fresh(); await expect("the first copy") { !d.keeper.isDirty }
            let f = d.copy!.folder; chmod(f.path, 0o500); d.keeper.retry = 0.5
            await h.pen([V(100, 600), V(1100, 600)])
            await expect("a disk that cannot be written is told") { d.keeper.problem != nil }
            let asks = asked.count; answers = [.alertFirstButtonReturn]; say("quitting asks first", !d.quit() && asked.count == asks + 1)
            answers = []; say("the painting cannot be left", !d.leave() && d.page == .paint)
            await h.pen([V(100, 700), V(1100, 700)]); say("painting goes on in memory", isBlack(600, 700))
            chmod(f.path, 0o700); await expect("it is written as soon as the disk is well") { d.keeper.problem == nil && !d.keeper.isDirty }
            // Too little memory
            d.most = 1; d.copy!.store.refuses.withLock { $0 = true }; let steps = d.editor.steps
            await h.pen([V(100, 800), V(1100, 800)]); await rest(0.7); await h.pen([V(100, 850), V(1100, 850)])
            say("without room for more the app says so and adds nothing", d.editor.steps <= steps + 1 && d.said.contains("memory")); await expect("and warns above the canvas") { h.has("Forget Undo Steps") || d.keeper.problem != nil }
            d.most = 1 << 40; d.copy!.store.refuses.withLock { $0 = false }; await expect("written again") { !d.keeper.isDirty }
            // Crashes
            for (c, folder) in crashes {
                while c.isRunning { await rest() }
                let what = folder.lastPathComponent == "crash-rest" ? "after a stroke" : "in the middle of a stroke", r = PaintWindow(AppFolder(url: folder))!
                await prepareStart(r)
                let q = r.desk.picture, at = { (x: Int, y: ClosedRange<Int>) in y.contains { q.colour(at: x, $0).map { $0.r < 0.3 } ?? false } }
                say("after a crash \(what) the painting is there", c.terminationReason == .uncaughtSignal && r.desk.page == .paint && at(300, 90...110) && (what == "after a stroke" || at(400, 330...470)))
                r.desk.leave(); r.window.close(); await rest(0.1)
            }
        }
        /// Things that happen at the same time, and parts of the disk that cannot be read.
        func narrow() async {
            // A change that arrives while a piece is being lifted
            await fresh(); await h.pen([V(300, 300), V(600, 300)])
            func pull(_ y: Double) async { await h.mouse([d.form!.middle, d.form!.middle + V(0, y)]); await h.key(36, "\r") }
            d.tool = .move; d.change("Opacity") { $0.change($0.active) { $0.opacity = 0.5 } }; await h.done(); await rest(0.1); await h.done()
            say("the piece is there after the change", d.form != nil && d.picture.layers[0].opacity == 0.5)
            await pull(100); say("moving keeps a change that came while it was lifted", d.picture.layers[0].opacity == 0.5 && h.colour(450, 400).r < 0.6 && isWhite(450, 300))
            d.tool = .move; d.undo(); await h.done(); await rest(0.1); await h.done(); say("undo while a piece is lifted", h.colour(450, 300).r < 0.6)
            await pull(200); say("and it moves from there", h.colour(450, 500).r < 0.6 && isWhite(450, 300) && isWhite(450, 400))
            let pics = (1...3).map { folder.appendingPathComponent("Drop \($0).png") }
            for (n, u) in pics.enumerated() { var p = PaintCore.Picture.new(100, 100); try! p.fill(Tint(hue: Double(n) / 3, 1, 1), Store(folder: nil)); try! Export().write(p, to: u) }
            await fresh(); d.dropped(pics); await h.done(); await rest(0.1); await h.done(); say("three dropped pictures are three layers", d.picture.all.count == 4 && d.form != nil)
            await pull(150); say("and stay so when one is moved", d.picture.all.count == 4 && d.picture.layers.dropFirst().allSatisfy { !$0.sheet.isEmpty })
            // Two saves at once, and a change in between
            let u = folder.appendingPathComponent("Twice.npaint"); files = [u]; asked = []; _ = await d.save()
            await h.tool(.brush); await h.pen([V(100, 700), V(900, 700)])
            async let one = d.save(); async let two = d.save(); _ = await (one, two)
            say("saving twice at once is not taken for somebody else", asked.isEmpty && d.origin?.isChanged == false)
            await h.pen([V(100, 750), V(900, 750)])
            let task = Task { await d.save() }; while !d.isSaving { await Task.yield() }; d.guide { $0.mirror = .across }; _ = await task.value
            say("a guide that is moved while saving is not taken as saved", d.origin?.isChanged == true); d.guide { $0 = PaintCore.Guide() }
            // Kept changes are asked about, also when another file was open in between
            let v = folder.appendingPathComponent("Other.npaint"); try! FileManager.default.copyItem(at: u, to: v)
            await h.pen([V(100, 100), V(900, 100)]); await d.open(v); await rest(0.3); asked = []; answers = [.alertThirdButtonReturn]; await d.open(u)
            say("kept changes are asked about after another file", asked.count == 1 && d.origin?.path == v.path); answers = []
            // A part of the disk that cannot be read any more
            func junk(_ f: URL) { for n in try! FileManager.default.contentsOfDirectory(atPath: f.path) where n.hasPrefix("tiles-") { let x = Darwin.open(f.appendingPathComponent(n).path, O_WRONLY); let size = lseek(x, 0, SEEK_END); var b = [UInt8](repeating: 7, count: 64); for at in stride(from: 100, to: size, by: 300) { pwrite(x, &b, 64, at) }; close(x) } }
            let good = try! Data(contentsOf: v)
            await h.pen([V(100, 200), V(900, 200)]); await expect("the copy is written") { !d.keeper.isDirty }
            d.copy!.store.tick(); d.copy!.store.trim(to: 0); junk(d.copy!.folder); d.painter.show(d.picture, nil, choice: true); d.painter.queue.sync {}
            say("the loss is known", d.copy!.store.lost > 0)
            asked = []; answers = [.alertFirstButtonReturn]; files = []; _ = await d.save(); say("saving over the file is refused", asked.count == 1 && (try! Data(contentsOf: v)) == good)
            asked = []; answers = [.alertSecondButtonReturn]; _ = await d.save(); say("also after “Save the Rest…” was given up", asked.count == 1 && answers.isEmpty && (try! Data(contentsOf: v)) == good)
            let w2 = folder.appendingPathComponent("Rest.npaint"); answers = [.alertFirstButtonReturn]; files = [w2]; _ = await d.save(); say("the rest can be saved under another name", FileManager.default.fileExists(atPath: w2.path) && d.origin?.path == w2.path && (try! Data(contentsOf: v)) == good)
            asked = []; answers = []; await h.pen([V(100, 250), V(900, 250)]); _ = await d.save(); say("and saved again there without asking", asked.isEmpty && d.origin?.isChanged == false)
            // The same after a start
            await d.open(v); await h.pen([V(100, 200), V(900, 200)]); await expect("the copy of it is written") { !d.keeper.isDirty }
            let name = d.copy!.folder; await d.calm(); d.leave(); await rest(0.4); junk(name); d.findLefts(); await rest(0.3); asked = []
            await d.reopen(d.lefts.first { $0.folder.lastPathComponent == name.lastPathComponent }!)
            say("a painting with missing parts is a new one, without its file", asked.count == 1 && d.page == .paint && d.origin == nil)
            _ = await d.save(); say("so its file stays complete", (try! Data(contentsOf: v)) == good)
            // Quitting was refused, then the disk is well again
            await fresh(); await h.pen([V(100, 300), V(500, 300)]); d.keeper.retry = 0.5; chmod(d.copy!.folder.path, 0o500); answers = [.alertFirstButtonReturn]
            say("not quit", !d.quit()); chmod(d.copy!.folder.path, 0o700); await expect("the copy is written by itself after that") { d.keeper.problem == nil && !d.keeper.isDirty }
        }
        func prepareStart(_ x: PaintWindow) async { x.window.setFrameAutosaveName(""); x.window.alphaValue = 0; x.canvas.isShown = false; await x.desk.start(); await rest(0.1) }
    }

    // MARK: Speed

    /// 8,000 × 8,000 dots with 20 layers, painted on by a pen as fast as a real one sends.
    private static func measure(_ app: AppDelegate, _ folder: URL) async {
        let w = await open(app, folder.appendingPathComponent("data")), d = w.desk, h = Hands(w: w), c = w.canvas
        c.isShown = true
        func ms(_ t: Duration) -> String { String(format: "%.1f ms", Double(t.components.attoseconds) / 1e15 + Double(t.components.seconds) * 1000) }
        func memory() -> String { var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / 4); _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; return "\(i.phys_footprint >> 20) MB" }
        let clock = ContinuousClock()
        await d.new(8000, 8000, space: .standard, paper: Paper(.canvas, relief: 0.3), dpi: 300)
        d.work("Layers") { p, s in
            for i in 0..<20 {
                if i > 0 { try p.addLayer("Layer \(i)") }
                try p.gradient(V(Double(i) * 400, 0), V(8000, 8000), Tint(hue: Double(i) / 20, 0.7, 0.9), i % 3 == 0 ? nil : Tint(hue: Double(i) / 15, 0.4, 0.6), round: i % 2 == 0, s)
                p.change(p.active) { $0.opacity = 0.3 }
            }
        }
        await h.done(); print("     8,000 × 8,000 with \(d.picture.all.count) full layers, memory", memory())
        let kinds: [(PaintCore.Brush.Kind, Double)] = [(.oil, 500), (.water, 500), (.round, 1000), (.air, 1500), (.pencil, 40)]
        var peak = 0
        for (k, size) in kinds {
            var b = PaintCore.Brush.standard(k); b.size = size; b.id = d.drawer.keep(b, as: "x"); d.take(d.drawer[b.id])
            for zoomed in [false, true] {
                if zoomed { c.zoom(to: 0.5) } else { c.fit() }
                await rest(0.3); await h.done()
                let m = c.camera.middle, far = 300 / c.camera.zoom
                var gaps: [Duration] = [], last = clock.now, waits: [Duration] = [], n = 0
                h.event(.leftMouseDown, m - V(far, 0), 0.7)
                // 200 moments a second for two seconds
                let start = clock.now
                while n < 400 {
                    n += 1
                    let t = Double(n) / 400
                    h.event(.leftMouseDragged, m + V(far * (2 * t - 1), far * 0.6 * sin(t * 12)), 0.5 + 0.4 * sin(t * 9))
                    let now = clock.now; gaps.append(now - last); last = now
                    let next = start + .milliseconds(5 * n); if next > clock.now { try? await Task.sleep(until: next, clock: clock) }
                }
                h.event(.leftMouseUp, m + V(far, 0), 0)
                let end = clock.now; await h.done(); waits.append(clock.now - end)
                peak = max(peak, d.copy!.store.resident)
                gaps.sort()
                print("    ", k.rawValue, Int(size), zoomed ? "near:" : "whole:", "time between two moments (wanted 5), half", ms(gaps[200]) + ", 99 of 100", ms(gaps[396]) + ", worst", ms(gaps.last!) + "; ready", ms(waits[0]), "after the pen went up")
            }
        }
        print("     memory after painting", memory(), "tiles at most", peak >> 20, "MB")
        var t = clock.now; await h.undo(); print("     undo", ms(clock.now - t))
        t = clock.now; c.zoom(to: 0.3); await h.done(); d.painter.queue.sync {}; print("     another zoom", ms(clock.now - t))
        await expect("the safety copy is written", within: 30) { !d.keeper.isDirty }
        t = clock.now; let r = await d.save(to: folder.appendingPathComponent("Large.npaint"), replacing: true); print("     saving", ms(clock.now - t)); say("saved", { if case .saved = r { true } else { false } }())
        d.film.frames.isEmpty ? () : print("     playback", d.film.bytes >> 10, "KB")
        // At rest
        await expect("everything is on the disk", within: 30) { !d.keeper.isDirty }; await rest(1); var a = rusage(), b = rusage(); getrusage(RUSAGE_SELF, &a); await rest(8); getrusage(RUSAGE_SELF, &b)
        func s(_ x: rusage) -> Double { Double(x.ru_utime.tv_sec + x.ru_stime.tv_sec) + Double(x.ru_utime.tv_usec + x.ru_stime.tv_usec) / 1e6 }
        print("     at rest", String(format: "%.2f %% of one core", (s(b) - s(a)) / 8 * 100)); say("quiet at rest", s(b) - s(a) < 0.1)
    }
}
extension NSObject { func ask(_ s: String) -> Any? { responds(to: NSSelectorFromString(s)) ? value(forKey: s) : nil } }
#endif
