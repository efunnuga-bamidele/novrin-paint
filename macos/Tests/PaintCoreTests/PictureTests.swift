import CoreGraphics
import Foundation
@testable import PaintCore
import Testing

/// The whole look and every hidden number of a picture, to compare.
func everything(_ p: Picture) -> [String] {
    var h: [String] = ["\(p.width)×\(p.height) \(p.space) \(p.dpi) \(p.paper) \(p.guide) \(p.active) \(p.isOnMask)"]
    func sum(_ s: Sheet) -> String { "\(s.blank) " + s.tiles.enumerated().compactMap { i, t in t.map { t in "\(i):\(t.read { CRC.of(UnsafeRawBufferPointer(start: $0, count: t.bytes)) })" } }.joined(separator: ",") }
    for l in p.all { h.append("\(l.id) \(l.name) \(l.isGroup) \(l.children.map(\.id)) \(l.isMaskOn) \(l.opacity) \(l.blend) \(l.isVisible) \(l.isLocked) \(l.keepsClear) \(l.isClipped) \(l.isFolded) " + sum(l.sheet) + (l.mask.map { " M" + sum($0) } ?? "")) }
    if let s = p.selection { h.append("S" + sum(s)) }
    return h
}
/// A picture with a bit of everything.
func rich(_ s: Store, _ w: Int = 700, _ h: Int = 500, seed: Double = 0) throws -> Picture {
    var p = Picture.new(w, h, space: .wide, paper: Paper(.watercolour, colour: Tint(0.98, 0.96, 0.9), relief: 0.3)), k = 0.0
    p.dpi = 220; p.guide.mirror = .across; p.guide.centre = .init(0.4, 0.5)
    for b in [Brush.standard(.water), .standard(.oil), .standard(.pencil), .standard(.air)] {
        k += 1
        p.paint(b, Tint(hue: k * 0.21 + seed, 0.8, 0.8), s, hand(40) { V(Double(w) * (0.1 + 0.8 * $0), Double(h) * (0.2 * k + 0.1 * sin($0 * 7 + seed))) })
        try p.addLayer("Layer “\(Int(k))” ü 🎨")
    }
    p.choose(.ellipse(V(50, 50), V(400, 420)), .new, soft: 12, s)
    try p.addMask(p.layers[1].id)
    p.choose(p.layers[2].id); try p.group(p.active)
    p[p.active]!.opacity = 0.7; p[p.active]!.blend = .multiply
    p[p.layers[3].id]!.isClipped = true; p[p.layers[3].id]!.blend = .overlay
    p[p.layers[1].id]!.keepsClear = true
    try p.addMask(p.active)
    return p
}

@Suite struct Layers {
    let s = Store(folder: nil)
    @Test func mergingNeverHidesPaint() throws {
        var p = Picture.new(100, 100); p.choose(.box(V(0, 0), V(50, 100)), .new, s); try p.fill(.black, s); p.chooseNothing()
        try p.addLayer("Clipped"); let c = p.active; p.change(c) { $0.isClipped = true }
        try p.addLayer("Free"); try p.fill(Tint(1, 0, 0), s)
        #expect(throws: Trouble.self) { try p.merge(p.active, s) }; #expect(p.all.count == 3 && p.colour(at: 80, 50) == Tint(1, 0, 0))
    }
    @Test func treeWork() throws {
        var p = Picture.new(300, 200)
        try p.addLayer("A"); let a = p.active
        try p.addLayer("B"); let b = p.active
        #expect(p.layers.map(\.name) == ["Layer 1", "A", "B"])
        try p.shift(b, up: false); #expect(p.layers.map(\.name) == ["Layer 1", "B", "A"])
        try p.shift(b, up: true); #expect(p.layers.map(\.name) == ["Layer 1", "A", "B"])
        try p.shift(b, up: true); #expect(p.layers.map(\.name) == ["Layer 1", "A", "B"])
        try p.group(a); let g = p.active
        try p.move(b, to: g, at: 9); #expect(p[g]!.children.map(\.id) == [a, b])
        #expect(throws: Trouble.self) { try p.move(g, to: g, at: 0) }
        try p.group(b); let inner = p.active
        #expect(throws: Trouble.self) { try p.move(g, to: inner, at: 0) }
        try p.duplicate(g); #expect(Set(p.all.map(\.id)).count == p.all.count)
        p[g]!.isLocked = true
        #expect(p.isLocked(b))
        #expect(throws: Trouble.self) { try p.remove(b) }
        p[g]!.isLocked = false
        try p.ungroup(g); #expect(p[g] == nil && p[a] != nil && p[b] != nil)
        while p.all.count > 1 { try p.remove(p.all.last!.id); #expect(p[p.active] != nil) }
        #expect(throws: Trouble.self) { try p.remove(p.active) }
        #expect(throws: Trouble.self) { for _ in 0..<300 { try p.addLayer() } }
        #expect(p.all.count == Limits.layers)
        var deep = Picture.new(64, 64)
        #expect(throws: Trouble.self) { for _ in 0..<12 { try deep.group(deep.active) } }
        var large = Picture.new(8000, 8000)
        #expect(throws: Trouble.self) { for _ in 0..<60 { try large.addLayer() } }
        #expect(large.all.count == Limits.most(8000, 8000))
    }
    @Test func mergingLooksTheSame() throws {
        var p = Picture.new(300, 200)
        p.paint(.standard(.water), Tint(0.9, 0.3, 0.1), s, hand { V(20 + 260 * $0, 100) })
        try p.addLayer(); p.paint(.standard(.flat), Tint(0.1, 0.4, 0.9), s, hand { V(20 + 260 * $0, 40 + 100 * $0) })
        p[p.active]!.opacity = 0.6; p[p.active]!.blend = .multiply
        let was = p.image()!
        func same(_ q: Picture) -> Bool { let i = q.image()!; return stride(from: 0, to: 200, by: 3).allSatisfy { y in stride(from: 0, to: 300, by: 3).allSatisfy { x in let d = i.dot(x, y) - was.dot(x, y); return max(abs(d.x), abs(d.y), abs(d.z)) < 0.012 } } }
        var f = p; f.flatten(s); #expect(same(f) && f.layers.count == 1)
        var m = p; try m.merge(m.active, s); #expect(same(m) && m.layers.count == 1)
        try m.duplicate(m.active); try m.group(m.active); let g = m.active; let before = m.image()!.dot(150, 80)
        try m.merge(g, s); #expect(!m[g]!.isGroup && m.image()!.dot(150, 80) == before)
    }
    @Test func masksApplied() throws {
        var p = Picture.new(300, 200)
        try p.fill(Tint(1, 0, 0), s); p.choose(.ellipse(V(50, 50), V(250, 150)), .new, soft: 8, s); try p.addMask(p.active); p.chooseNothing()
        let was = p.image()!
        try p.removeMask(p.active, applying: true, s)
        #expect(p[p.active]!.mask == nil && p.image()!.dot(60, 100) == was.dot(60, 100) && p.image()!.dot(150, 100) == was.dot(150, 100) && p.image()!.dot(5, 5) == was.dot(5, 5))
    }
}

@Suite struct Choosing {
    let s = Store(folder: nil)
    @Test func boxLassoJoinAndTurn() {
        var p = Picture.new(300, 200)
        func at(_ x: Int, _ y: Int) -> Float16 { p.selection?[x, y].x ?? -1 }
        p.choose(.box(V(200, 150), V(100, 50)), .new, s)
        #expect(at(100, 50) == 1 && at(99, 50) == 0 && at(199, 149) == 1 && at(200, 149) == 0)
        p.choose(.box(V(190, 50), V(250, 150)), .add, s); #expect(at(240, 100) == 1 && at(110, 100) == 1)
        p.choose(.box(V(0, 0), V(150, 200)), .less, s); #expect(at(110, 100) == 0 && at(240, 100) == 1)
        p.turnAround(s); #expect(at(110, 100) == 1 && at(240, 100) == 0 && at(299, 199) == 1)
        p.turnAround(s); p.choose(.box(V(-9, -9), V(900, 900)), .less, s); #expect(p.selection == nil)
        // Taken away from everything
        p.choose(.box(V(0, 0), V(50, 50)), .less, s); #expect(at(10, 10) == 0 && at(60, 60) == 1)
        p.choose(.lasso([V(10, 10), V(100, 10), V(10, 100)]), .new, s); #expect(at(20, 20) == 1 && at(90, 90) == 0)
        p.choose(.lasso([V(500, 500), V(600, 500), V(500, 600)]), .new, s); #expect(p.selection == nil)
        p.chooseAll(s); p.turnAround(s); #expect(p.selection == nil)
        p.choose(.box(V(100, 50), V(200, 150)), .new, soft: 10, s); #expect(at(100, 100) > 0.3 && at(100, 100) < 0.7 && at(150, 100) == 1)
    }
    @Test func byColourAndFill() throws {
        var p = Picture.new(300, 200)
        // Two boxes that do not touch
        for x in [20.0, 200] { p.choose(.box(V(x, 50), V(x + 60, 110)), .new, s); try p.fill(Tint(1, 0, 0), s) }
        p.chooseNothing()
        p.choose(like: 30, 60, tolerance: 0.1, joined: true, all: true, .new, s); #expect(p.selection![30, 60].x == 1 && p.selection![210, 60].x == 0)
        p.choose(like: 30, 60, tolerance: 0.1, joined: false, all: true, .new, s); #expect(p.selection![210, 60].x == 1 && p.selection![150, 60].x == 0)
        p.choose(painted: p.active, s); #expect(p.selection![30, 60].x == 1 && p.selection![5, 5].x == 0)
        p.chooseNothing()
        try p.fill(at: 30, 60, Tint(0, 0, 1), tolerance: 0.1, all: true, s)
        #expect(p.layers[0].sheet[40, 70].z == 1 && p.layers[0].sheet[210, 60].z == 0)
        try p.fill(at: 5, 5, Tint(0, 1, 0), tolerance: 0.1, all: true, s); #expect(p.layers[0].sheet[150, 199].y == 1 && p.layers[0].sheet[40, 70].z == 1)
        try p.clear(s); #expect(p.layers[0].sheet.isEmpty)
        try p.gradient(V(0, 0), V(300, 0), Tint(1, 0, 0), nil, round: false, s)
        #expect(p.layers[0].sheet[2, 5].w > 0.99 && p.layers[0].sheet[297, 5].w < 0.01 && abs(p.layers[0].sheet[150, 5].w - 0.5) < 0.01)
        p[p.active]!.isLocked = true
        #expect(throws: Trouble.self) { try p.fill(Tint.white, s) }
    }
    @Test func movingIsExact() throws {
        var p = Picture.new(600, 500)
        p.paint(.standard(.oil), Tint(0.9, 0.3, 0.1), s, hand { V(200 + 150 * $0, 200 + 50 * $0) })
        let l = try p.lift(s), f = Form(l.box)
        #expect(everything(l.laid(f, s)) == everything(p))
        let q = l.laid(f.changed { $0 + V(37, -20) }, s)
        for y in stride(from: 100, to: 400, by: 7) { for x in stride(from: 100, to: 500, by: 7) { if p.layers[0].sheet[x, y] != q.layers[0].sheet[x + 37, y - 20] { Issue.record("moved wrong"); return } } }
        // Turned by a quarter: the same dots
        let m = f.middle.rounded(.toNearestOrAwayFromZero)
        let r = l.laid(f.changed { let d = $0 - m; return m + V(-d.y, d.x) }, s)
        var worst: Float16 = 0
        for y in stride(from: 150, to: 300, by: 5) { for x in stride(from: 180, to: 380, by: 5) {
            let d = V(Double(x) + 0.5, Double(y) + 0.5) - m, t = m + V(-d.y, d.x)
            let a = p.layers[0].sheet[x, y], b = r.layers[0].sheet[Int(t.x.rounded(.down)), Int(t.y.rounded(.down))]
            worst = max(worst, abs(a.w - b.w), abs(a.x - b.x))
        } }
        #expect(worst < 0.01, "\(worst)")
        // Bent but not changed
        let n = l.laid(f.bent(), s)
        for y in stride(from: 100, to: 400, by: 7) { for x in stride(from: 100, to: 500, by: 7) { let a = p.layers[0].sheet[x, y], b = n.layers[0].sheet[x, y]; if abs(a.w - b.w) > 0.01 { Issue.record("bent \(x) \(y) \(a) \(b)"); return } } }
        #expect(!Form(corners: [V(0, 0), V(1, 0), V(0, 0), V(0, 1)]).isPossible); #expect(!Form(corners: [V(0, .nan), V(1, 0), V(0, 0), V(0, 1)]).isPossible)
    }
    @Test func smallerKeepsEvenColour() throws {
        var p = Picture.new(800, 800)
        try p.fill(Tint(0.2, 0.4, 0.6), s)
        for (w, h) in [(100, 100), (333, 777), (1600, 900), (8, 8)] {
            let q = try p.scaled(w, h, s)
            for (x, y) in [(0, 0), (w - 1, h - 1), (w / 2, h / 3), (w - 1, 0)] { let d = q.layers[0].sheet[x, y]; #expect(abs(d.w - 1) < 0.003 && abs(d.x - 0.2) < 0.003 && abs(d.z - 0.6) < 0.003, "\(w) \(h) \(x) \(y) \(d.w) \(d.x) \(d.z)") }
        }
        // A piece that is only partly chosen
        p.choose(.box(V(100, 100), V(200, 200)), .new, s)
        let l = try p.lift(s); #expect(l.box == Box(100, 100, 200, 200))
        let q = l.laid(Form(Box(300, 300, 350, 350)), s)
        #expect(q.layers[0].sheet[150, 150].w == 0 && q.layers[0].sheet[325, 325].w > 0.99 && q.selection![325, 325].x > 0.99 && q.selection![150, 150].x == 0)
        // The seam between the piece and what is around it
        #expect(q.layers[0].sheet[300, 320].w > 0.99)
    }
}

@Suite struct Canvas {
    let s = Store(folder: nil)
    @Test func turnsComeBack() throws {
        let p = try rich(s, 333, 210)
        #expect(everything(try p.turned(.left, s).turned(.right, s)) == everything(p))
        #expect(everything(try p.turned(.across, s).turned(.across, s))[1...] == everything(p)[1...])
        #expect(everything(try p.turned(.over, s))[1...] == everything(try p.turned(.right, s).turned(.right, s))[1...])
        let r = try p.turned(.right, s)
        #expect(r.width == 210 && r.layers[0].sheet[209 - 100, 50] == p.layers[0].sheet[50, 100])
    }
    @Test func cutAndGrow() throws {
        let p = try rich(s, 500, 400), q = try p.cut(to: Box(-37, -20, 520, 460), s)
        #expect(q.width == 557 && q.layers[0].sheet[37 + 200, 20 + 100] == p.layers[0].sheet[200, 100])
        let r = try q.cut(to: Box(37, 20, 537, 420), s)
        #expect(everything(r)[1...] == everything(p)[1...])
        let t = try p.cut(to: Box(128, 128, 428, 328), s)
        #expect(t.layers[0].sheet[5, 6] == p.layers[0].sheet[133, 134])
        #expect(throws: Trouble.self) { try p.cut(to: Box(0, 0, 9000, 10), s) }
        #expect(throws: Trouble.self) { try p.cut(to: Box(0, 0, 2, 10), s) }
        // Growing must not go over the number of tiles
        var many = Picture.new(500, 500); for _ in 0..<100 { try many.addLayer() }
        #expect(throws: Trouble.self) { try many.cut(to: Box(0, 0, 8000, 8000), s) }
    }
}

@Suite struct Undoing {
    let s = Store(folder: nil)
    @Test func everyStepComesBackExactly() throws {
        var e = Editor(try rich(s)), looks = [everything(e.picture)]
        func go(_ n: String, _ f: (inout Picture) throws -> Void) rethrows { var p = e.picture; try f(&p); e.commit(n, p); looks.append(everything(p)) }
        for k in Brush.Kind.allCases { go("S") { p in p.choose(p.layers[0].id); p.paint(.standard(k), Tint(0.2, 0.5, 0.3), s, hand(30) { V(50 + 500 * $0, 250) }) } }
        try go("F") { try $0.fill(Tint(1, 0, 0), s) }
        try go("T") { $0 = try $0.turned(.left, s) }
        try go("C") { $0 = try $0.cut(to: Box(20, 20, 300, 400), s) }
        try go("M") { p in p.chooseNothing(); p = try p.lift(s).laid(Form(p.grid.box).changed { $0.turned(0.3) }, s) }
        go("X") { $0.flatten(s) }
        for i in stride(from: looks.count - 2, through: 0, by: -1) { step(e.undo()); #expect(everything(e.picture) == looks[i], "step \(i)") }
        step(!e.undo())
        for i in 1..<looks.count { step(e.redo()); #expect(everything(e.picture) == looks[i], "step \(i)") }
        step(!e.redo())
        e.undo(); e.commit("N", e.picture); #expect(e.redoName == nil)
    }
    @Test func limits() throws {
        var e = Editor(Picture.new(1024, 1024))
        e.limit = 5 * 64 * 128 * 1024
        for i in 0..<20 { var p = e.picture; try p.fill(Tint(Double(i) / 20, 0, 0), s); p.paint(.standard(.oil), .white, s, hand { V(1000 * $0, 1000 * $0) }); e.commit("F", p) }
        #expect(e.bytes <= e.limit && e.steps >= 1 && e.steps < 20)
        step(e.undo())
        var f = Editor(Picture.new(16, 16))
        for _ in 0..<700 { f.commit("x", f.picture) }
        #expect(f.steps == Limits.undoSteps)
        for i in 0..<10 { var p = f.picture; p[p.active]!.opacity = Double(i) / 10; f.commit("Opacity", p, key: "o") }
        step(f.undo()); #expect(f.steps == Limits.undoSteps - 1 && f.picture[f.picture.active]!.opacity == 1)
        f.forget(); step(!f.undo()); #expect(f.steps == 0)
    }
    @Test func differenceNamesAllThatChanged() throws {
        let p = try rich(s)
        var q = p; q.choose(q.layers[0].id); let ids = q.paint(.standard(.ink), .black, s, hand { V(100 + 100 * $0, 100) })
        #expect(q.difference(p) == ids); #expect(p.difference(p) == [])
        q[q.active]!.opacity = 0.4; #expect(q.difference(p) == nil)
        // Whatever is not named looks the same
        var r = p; r.choose(r.layers[0].id); r.paint(.standard(.ink), .black, s, hand { V(100 + 100 * $0, 100) })
        let d = Set(r.difference(p)!), a = Scratch.take(), b = Scratch.take()
        for i in 0..<p.grid.count where !d.contains(i) { p.finished(i, into: a); r.finished(i, into: b); #expect(memcmp(a, b, Side.count * 8) == 0) }
    }
}
private func step(_ ok: Bool, _ at: SourceLocation = #_sourceLocation) { #expect(ok, sourceLocation: at) }
