import AppKit
import NovrinKit
import Metal
import CoreGraphics
import Foundation
import PaintCore
import Testing
@testable import NovrinPaint

private func near(_ a: V, _ b: V, _ e: Double = 1e-6) -> Bool { (a - b).length < e }

@Suite struct Cameras {
    static let all: [Camera] = [0.05, 1, 7.3].flatMap { z in [0, 0.7, -2.4].flatMap { a in [false, true].map { m in Camera(middle: V(310, 95), zoom: z, angle: a, isMirrored: m, size: V(800, 620)) } } }
    @Test(arguments: all) func thereAndBack(_ c: Camera) {
        for p in [V(0, 0), V(310, 95), V(-40, 900)] { #expect(near(c.toCanvas(c.toView(p)), p)) }
        #expect(near(c.toView(c.middle), V(400, 310)))
        #expect(c.sees.contains(310, 95))
    }
    @Test(arguments: all) func theDotUnderTheHandStays(_ c: Camera) {
        let q = V(123, 456), p = c.toCanvas(q)
        var a = c; a.zoom(to: c.zoom * 1.9, at: q); #expect(near(a.toCanvas(q), p))
        var b = c; b.turn(to: 1.1, at: q); #expect(near(b.toCanvas(q), p))
        var d = c; d.move(by: V(30, -20)); #expect(near(d.toCanvas(q + V(30, -20)), p))
        // A looking glass: what was left is right, at the same height
        var e = c; e.mirror(); let v = c.toView(p); #expect(near(e.toView(p), V(800 - v.x, v.y)))
    }
    @Test func limits() {
        var c = Camera(size: V(800, 600)); c.zoom(to: 1e9, at: V(1, 1)); #expect(c.zoom == Camera.most); c.zoom(to: 0, at: V(1, 1)); #expect(c.zoom == Camera.least)
        c.zoom(to: .nan, at: V(0, 0)); c.turn(to: .infinity, at: V(0, 0)); #expect(c.zoom.isFinite && c.angle.isFinite)
        c.middle = V(-9e9, 9e9); c.hold(500, 400); #expect(c.middle == V(0, 400))
        for a in [0, 0.5, 1.6] { c.angle = a; let f = c.fitting(8000, 3000); for p in [V(0, 0), V(8000, 0), V(8000, 3000), V(0, 3000)] { let q = f.toView(p); #expect(q.x > 0 && q.x < 800 && q.y > 0 && q.y < 600) } }
        c.zoom = 1; #expect(c.level(2) == 0); c.zoom = 0.25; #expect(c.level(2) == 1); c.zoom = 0.01; #expect(c.level(1) == 6)
    }
}
@Suite @MainActor struct Pulling {
    let f = Form(Box(100, 200, 300, 500))
    @Test func inside() {
        let g = CanvasView.changed(f, .inside, V(0, 0), V(10.4, -3.6), keeps: true, isShift: false)
        #expect(g.corners == f.corners.map { $0 + V(10, -4) })
        #expect(CanvasView.changed(f, .inside, V(0, 0), V(10, 3), keeps: true, isShift: true).corners == f.corners.map { $0 + V(10, 0) })
    }
    @Test func corner() {
        let g = CanvasView.changed(f, .corner(2), V(300, 500), V(500, 800), keeps: false, isShift: false)
        #expect(near(g.corners[0], V(100, 200)) && near(g.corners[2], V(500, 800)) && near(g.corners[1], V(500, 200)))
        let k = CanvasView.changed(f, .corner(2), V(300, 500), V(500, 500), keeps: true, isShift: false), w = (k.corners[1] - k.corners[0]).length, h = (k.corners[3] - k.corners[0]).length
        #expect(abs(w / h - 200 / 300) < 1e-9 && near(k.corners[0], V(100, 200)))
    }
    @Test func edgeAndTurn() {
        let g = CanvasView.changed(f, .edge(1), V(300, 350), V(400, 350), keeps: true, isShift: false)
        #expect(near(g.corners[1], V(400, 200)) && near(g.corners[2], V(400, 500)) && near(g.corners[0], V(100, 200)) && near(g.corners[3], V(100, 500)))
        let t = CanvasView.changed(f, .turn, V(200, 100), V(450, 350), keeps: true, isShift: true)
        #expect(near(t.middle, f.middle) && near(t.corners[0], V(350, 250)))
    }
}
@Suite @MainActor struct Shelves {
    @Test func aDrawerFromElsewhereIsReadAsFarAsPossible() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("paint-drawer-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: u) }
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        try Data(#"{"colour":7,"last":"x","pen":1.5,"brush":"nothing"}"#.utf8).write(to: u.appendingPathComponent("drawer.json"))
        let d = Drawer(.init(url: u))
        #expect(d.content.pen == 1.5); #expect(PaintCore.Brush.box.contains { $0.id == d[d.content.brush].id })
        try Data("junk".utf8).write(to: u.appendingPathComponent("drawer.json"))
        #expect(Drawer(.init(url: u)).content.pen == 1)
    }
    @Test func brushesThatAreNotUnderstoodAreKeptAside() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("paint-drawer-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: u) }
        let d = Drawer(.init(url: u)); #expect(d.notice == nil); let id = d.keep(d.content.brushes[0], as: "Mine"); d.save()
        #expect(Drawer(.init(url: u)).notice == nil)
        let file = u.appendingPathComponent("drawer.json"); var all = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any], b = all["brushes"] as! [[String: Any]]
        b[b.count - 1]["kind"] = "from tomorrow"; all["brushes"] = b; let old = try JSONSerialization.data(withJSONObject: all); try old.write(to: file)
        let e = Drawer(.init(url: u)); #expect(e.notice != nil && !e.content.brushes.contains { $0.id == id }); e.save()
        let kept = try FileManager.default.contentsOfDirectory(atPath: u.path).filter { $0.hasPrefix("drawer.json.kept-") }
        #expect(kept.count == 1); #expect(try Data(contentsOf: u.appendingPathComponent(kept[0])) == old)
        // No more than the next start reads
        for _ in 0..<600 { e.keep(e.content.brushes[0], as: "x") }; #expect(e.content.brushes.count == 500)
    }
    @Test func aNameIsOnlyForThePaintingItWasChosenFor() async throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("paint-next-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: f) }
        for n in 0..<8 {
            let d = Desk(AppFolder(url: f.appendingPathComponent("app\(n)")), Screen(MTLCreateSystemDefaultDevice()!)); d.ask = { _ in .alertThirdButtonReturn }
            let u = f.appendingPathComponent("f\(n).npaint")
            await d.new(300, 300, space: .standard, paper: Paper(), dpi: 72)
            d.work("Slow") { p, s in Thread.sleep(forTimeInterval: 0.2); try p.fill(.black, s) }
            let save = Task { await d.save(to: u, replacing: true) }
            try await Task.sleep(for: .milliseconds(3))
            await d.new(64, 64, space: .standard, paper: Paper(), dpi: 72)
            let r = await save.value, w = try? PaintingFile.open(u, Store(folder: nil)).work.picture.width
            #expect(r == .saved ? w == 300 : w == nil)
        }
    }
}
