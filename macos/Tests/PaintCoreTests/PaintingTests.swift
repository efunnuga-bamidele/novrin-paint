import CoreGraphics
import Foundation
@testable import PaintCore
import Testing

private let red = Tint(1, 0, 0), blue = Tint(0, 0, 1), green = Tint(0, 1, 0), grey = Tint(0.5, 0.5, 0.5)
private func near(_ a: Dot, _ b: [Double], _ e: Double = 0.004) -> Bool { (0..<4).allSatisfy { abs(Double(a[$0]) - b[$0]) <= e } }

@Suite struct Strokes {
    let s = Store(folder: nil)
    func curve(_ pen: Bool = true) -> [Touch] { hand(90, pen: pen, tilt: V(0.3, 0.2)) { V(60 + 380 * $0, 200 + 120 * sin($0 * 8)) } }

    @Test(arguments: Brush.box) func sameHandSamePicture(_ b: Brush) {
        var base = Picture.new(500, 400)
        base.paint(.standard(.oil), Tint(hex: 0xE0A020), s, hand(30) { V(100 + 250 * $0, 180) })
        for pen in [true, false] {
            var a = base, c = base, d = base
            let ids = a.paint(b, blue, s, curve(pen))
            c.paint(b, blue, s, by: 1, curve(pen)); d.paint(b, blue, s, by: 7, curve(pen))
            #expect(!ids.isEmpty)
            #expect(content(a.layers[0].sheet) != content(base.layers[0].sheet), "\(b.name) paints nothing")
            #expect(content(a.layers[0].sheet) == content(c.layers[0].sheet), "\(b.name)")
            #expect(content(a.layers[0].sheet) == content(d.layers[0].sheet), "\(b.name)")
            // Only the tiles it names are new
            #expect(Set(a.layers[0].sheet.difference(base.layers[0].sheet)).isSubset(of: ids))
            for case let t? in a.layers[0].sheet.tiles { #expect(t.read { Packed.isSound($0, channels: 4) }) }
        }
    }
    @Test(arguments: Brush.Kind.allCases) func colourIsNeverMoreThanCover(_ k: Brush.Kind) {
        var p = Picture.new(500, 400)
        p.paint(.standard(.marker), Tint(hex: 0xF0F010), s, curve())
        p.paint(.standard(k), Tint(hex: 0x3080FF), s, curve(false))
        for t in p.layers[0].sheet.tiles.compactMap({ $0 }) { t.readDots { d in for i in 0..<Side.count where max(d[i].x, d[i].y, d[i].z) > d[i].w + 0.002 { Issue.record("\(k) at \(i): \(d[i])"); return } } }
    }
    @Test func aDotAndAnEmptyHand() {
        for b in Brush.box {
            var p = Picture.new(300, 300), at = Touch(V(150, 150), time: 0, pressure: 1, isPen: true)
            p.paint(.standard(.ink), red, s, hand(10) { V(100 + 100 * $0, 150) })
            let was = p
            p.paint(b, blue, s, [at])
            if b.kind != .smudge { #expect(!p.layers[0].sheet.isSame(was.layers[0].sheet), "\(b.name) leaves no dot") }
            // Nonsense from a driver does no harm
            at.p = V(.nan, 3)
            p.paint(b, blue, s, [Touch(V(20, 20), time: 0), at, Touch(V(1e300, 2), time: 1), Touch(V(30, 30), time: -5, pressure: .nan, tilt: V(.nan, 0), turn: .infinity, isPen: true)])
        }
    }
    @Test func outsideIsNothing() {
        var p = Picture.new(300, 300)
        for b in Brush.box { #expect(p.paint(b, blue, s, hand(20) { V(-900 + 100 * $0, -900) }).isEmpty) }
        #expect(p.layers[0].sheet.isEmpty)
    }
    @Test func pressureAndTiltAreFelt() {
        func width(_ press: Double, _ tilt: V, _ b: Brush) -> Int { var p = Picture.new(400, 400); p.paint(b, blue, s, hand(30, tilt: tilt, press: { _ in press }) { V(50 + 300 * $0, 200) }); return p.layers[0].sheet.bounds.height }
        #expect(width(1, V(0, 0), .standard(.ink)) > width(0.2, V(0, 0), .standard(.ink)) + 5)
        #expect(width(0.6, V(0, 0.9), .standard(.pencil)) > width(0.6, V(0, 0), .standard(.pencil)) + 5)
    }
    @Test func paintRunsOutAndOilMixes() {
        var p = Picture.new(2600, 300), b = Brush.standard(.round)
        b.lasts = 10; b.grain = 0; b.pressureSize = 0; b.pressureFlow = 0
        p.paint(b, blue, s, hand(300, press: { _ in 1 }) { V(50 + 2500 * $0, 150) })
        func full(_ x: Int) -> Double { (130..<170).reduce(0) { $0 + Double(p.layers[0].sheet[x, $1].w) } / 40 }
        #expect(full(150) > 0.8); #expect(full(2400) < 0.2)
        var q = Picture.new(600, 300)
        try? q.fill(Tint(hex: 0xF7D417), s)
        q.paint(.standard(.oil), Tint(hex: 0x1746C9), s, hand(60, press: { _ in 1 }) { V(60 + 480 * $0, 150) })
        let c = q.layers[0].sheet[480, 150]
        #expect(c.y > c.x && c.y > 0.25, "blue in yellow should turn green: \(c)")
    }
    @Test func speedOnlyWithoutPen() {
        func width(_ seconds: Double) -> Int { var p = Picture.new(1000, 200); p.paint(.standard(.ink), blue, s, hand(60, seconds: seconds, pen: false) { V(50 + 900 * $0, 100) }); return (0..<200).filter { p.layers[0].sheet[600, $0].w > 0.5 }.count }
        #expect(width(0.25) < width(3))
    }
    @Test func steadyHandIsCalmer() {
        func rough(_ v: Double) -> Double {
            var b = Brush.standard(.ink); b.steady = v; b.pressureSize = 0; b.size = 6
            var p = Picture.new(1000, 200); p.paint(b, blue, s, hand(200, seconds: 2) { V(50 + 900 * $0, 100 + 14 * sin($0 * 200)) })
            // Not the end, where the brush goes to the hand
            return Double(p.layers[0].sheet.bounds.height(of: p.layers[0].sheet, 200..<600))
        }
        #expect(rough(0.9) < rough(0) * 0.6)
    }
    @Test func mirrorsAreExact() {
        for m in [Guide.Mirror.across, .down, .both] {
            var p = Picture.new(512, 512), b = Brush.standard(.ink)
            b.steady = 0; p.guide.mirror = m
            p.paint(b, blue, s, hand(40) { V(60 + 130 * $0, 100 + 90 * $0) })
            let l = p.layers[0].sheet
            var worst: Float16 = 0
            for y in stride(from: 0, to: 512, by: 3) { for x in stride(from: 0, to: 512, by: 3) {
                let o = m == .down ? l[x, 511 - y] : l[511 - x, y]
                worst = max(worst, abs(l[x, y].w - o.w))
            } }
            #expect(worst < 0.02, "\(m)"); #expect(!l.isEmpty)
        }
        var p = Picture.new(600, 600)
        p.guide.mirror = .turned; p.guide.times = 6
        p.paint(.standard(.ink), blue, s, hand(20) { V(300, 80 + 60 * $0) })
        let b = p.layers[0].sheet.bounds
        #expect(b.width > 380 && b.height > 420)
    }
    @Test func guidesHoldTheLine() {
        var b = Brush.standard(.ink); b.size = 6; b.steady = 0; b.pressureSize = 0
        func box(_ k: Guide.Kind, _ pts: [Guide.Place], _ f: (Double) -> V) -> (Box, Sheet) { var p = Picture.new(600, 600); p.guide.kind = k; p.guide.points = pts; p.paint(b, blue, s, hand(80, f)); return (p.layers[0].sheet.bounds, p.layers[0].sheet) }
        #expect(box(.line, [.init(0, 0.5), .init(1, 0.5)]) { V(50 + 500 * $0, 200 + 40 * sin($0 * 20)) }.0.height <= 9)
        let c = box(.circle, [.init(0.5, 0.5)]) { V(300, 300) + V(200 + 30 * sin($0 * 30), 0).turned($0 * 6.4) }
        for a in stride(from: 0.0, to: 6.2, by: 0.3) { let q = V(300, 300) + V(200, 0).turned(a); #expect(c.1[Int(q.x), Int(q.y)].w > 0.5) }
        // Goes to the vanishing point
        #expect(box(.perspective, [.init(0.5, 0)]) { V(300 + 10 * sin($0 * 9), 500 - 400 * $0) }.0.width <= 9)
    }
    @Test func airbrushGoesOnWhileItRests() {
        func dark(_ n: Int) -> Float16 { var p = Picture.new(300, 300); p.paint(.standard(.air), blue, s, (0..<n).map { Touch(V(150, 150), time: Double($0) / 60, pressure: 0.6, isPen: true) }); return p.layers[0].sheet[150, 150].w }
        #expect(dark(60) > dark(6) + 0.2)
    }
    @Test func chosenPartsLocksAndMasks() throws {
        var p = Picture.new(500, 400)
        p.choose(.box(V(100, 100), V(300, 300)), .new, s)
        for k in Brush.Kind.allCases where k != .rubber && k != .smudge { p.paint(.standard(k), blue, s, hand(40, press: { _ in 1 }) { V(20 + 460 * $0, 200) }) }
        let b = p.layers[0].sheet.bounds
        #expect(b.x0 >= 100 && b.x1 <= 300 && !b.isEmpty)
        // Clear parts locked: the cover stays as it was
        p.chooseNothing()
        p[p.active]!.keepsClear = true
        let was = p.layers[0].sheet
        for k in Brush.Kind.allCases { p.paint(.standard(k), red, s, hand(40, press: { _ in 1 }) { V(20 + 460 * $0, 210) }) }
        for y in stride(from: 0, to: 400, by: 5) { for x in stride(from: 0, to: 500, by: 5) { let a = was[x, y].w, c = p.layers[0].sheet[x, y].w; if abs(a - c) > 0.003 { Issue.record("\(x) \(y) \(a) \(c)"); return } } }
        // On a mask: black hides, the rubber shows again
        var q = Picture.new(300, 300)
        try q.fill(red, s); try q.addMask(q.active)
        var pen = Brush.standard(.ink); pen.size = 60
        q.paint(pen, .black, s, hand(20, press: { _ in 1 }) { V(50 + 200 * $0, 150) })
        #expect(near(q.image()!.dot(150, 150), [1, 1, 1, 1])); #expect(near(q.image()!.dot(150, 20), [1, 0, 0, 1]))
        var r = Brush.standard(.rubber); r.size = 80
        q.paint(r, .black, s, hand(20, press: { _ in 1 }) { V(50 + 200 * $0, 150) })
        #expect(near(q.image()!.dot(150, 150), [1, 0, 0, 1]))
        #expect(Stroke(q, .standard(.smudge), .black, s, at: V(0, 0)) == nil)
    }
    @Test func whileItIsPaintedNothingOldChanges() {
        var p = Picture.new(500, 400)
        p.paint(.standard(.marker), red, s, curve())
        let was = content(p.layers[0].sheet), k = Stroke(p, .standard(.smudge), blue, s, at: V(60, 200))!
        for t in curve() { _ = k.add([t]) }
        let half = k.laid(isFinal: false), before = content(half)
        _ = k.add(hand(20) { V(440, 200 - 100 * $0) }); _ = k.finish()
        let end = k.laid(isFinal: true)
        #expect(content(p.layers[0].sheet) == was); #expect(content(half) == before); #expect(content(end) != before)
    }
    @Test func strangeBrushesAreTamed() throws {
        var b = Brush(.ink); b.size = .infinity; b.flow = -4; b.lasts = .nan; b.roundness = 0; b.steady = 9
        let c = b.checked
        #expect(c.size == 20 && c.flow == 0 && c.lasts == 0 && c.roundness == 0.04 && c.steady == 1)
        let d = try JSONDecoder().decode(Brush.self, from: Data(#"{"kind":"oil","size":99999,"name":"A\nB"}"#.utf8))
        #expect(d.size == 2000 && d.takes == Brush.standard(.oil).takes && d.name == "AB")
        #expect(throws: (any Error).self) { try JSONDecoder().decode(Brush.self, from: Data(#"{"kind":"laser"}"#.utf8)) }
    }
}

@Suite struct Blending {
    let s = Store(folder: nil)
    /// The rules as the W3C writes them, one channel at a time.
    func rule(_ m: Blend, _ b: Double, _ s: Double) -> Double? {
        switch m {
        case .normal: return s
        case .multiply: return b * s
        case .screen: return b + s - b * s
        case .darken: return min(b, s)
        case .lighten: return max(b, s)
        case .hardLight: return s <= 0.5 ? b * 2 * s : b + (2 * s - 1) - b * (2 * s - 1)
        case .overlay: return b <= 0.5 ? s * 2 * b : s + (2 * b - 1) - s * (2 * b - 1)
        case .difference: return abs(b - s)
        case .exclusion: return b + s - 2 * b * s
        case .add: return min(1, b + s)
        case .colourDodge: return b == 0 ? 0 : s >= 1 ? 1 : min(1, b / (1 - s))
        case .colourBurn: return b >= 1 ? 1 : s <= 0 ? 0 : 1 - min(1, (1 - b) / s)
        case .softLight:
            if s <= 0.5 { return b - (1 - 2 * s) * b * (1 - b) }
            let d = b <= 0.25 ? ((16 * b - 12) * b + 4) * b : b.squareRoot()
            return b + (2 * s - 1) * (d - b)
        default: return nil
        }
    }
    func two(_ m: Blend, _ b: Tint, _ ba: Double, _ t: Tint, _ ta: Double) throws -> Dot {
        var p = Picture.new(16, 16, paper: Paper(.smooth, colour: nil))
        func full(_ c: Tint, _ a: Double) -> Sheet { var x = Sheet(p.grid); x.fill(c.dot(Float(a)), s); return x }
        p.set(target: full(b, ba))
        try p.addLayer(); p.set(target: full(t, ta)); p[p.active]!.blend = m
        let d = Scratch.take(); defer { Scratch.give(d) }
        p.finished(0, into: d)
        return d[5]
    }
    @Test(arguments: Blend.allCases) func knownValues(_ m: Blend) throws {
        let some = [Tint(0, 0.25, 0.5), Tint(1, 0.75, 0.1), Tint(0.2, 0.6, 0.9), Tint(0.5, 0.5, 0.5)]
        for b in some { for t in some { for (ba, ta) in [(1.0, 1.0), (1, 0.5), (0.6, 0.7), (0, 1)] {
            let got = try two(m, b, ba, t, ta), a = ta + ba - ta * ba
            #expect(abs(Double(got.w) - a) < 0.003)
            for (k, (x, y)) in [(b.r, t.r), (b.g, t.g), (b.b, t.b)].enumerated() {
                guard let r = rule(m, x, y) else { continue }
                let want = (1 - ta) * ba * x + (1 - ba) * ta * y + ba * ta * r
                #expect(abs(Double(got[k]) - want) < 0.006, "\(m) \(x) \(y) \(ba) \(ta): \(got[k]) for \(want)")
            }
        } } }
    }
    @Test func theFourOfColour() throws {
        // Lightness of the result is that of the one it should come from
        func l(_ t: Tint) -> Double { 0.3 * t.r + 0.59 * t.g + 0.11 * t.b }
        func l(_ d: Dot) -> Double { 0.3 * Double(d.x) + 0.59 * Double(d.y) + 0.11 * Double(d.z) }
        let b = Tint(0.3, 0.6, 0.5), t = Tint(0.8, 0.3, 0.2)
        for m in [Blend.hue, .saturation, .colour] { #expect(abs(l(try two(m, b, 1, t, 1)) - l(b)) < 0.004) }
        #expect(abs(l(try two(.luminosity, b, 1, t, 1)) - l(t)) < 0.004)
        #expect(near(try two(.saturation, b, 1, grey, 1), [l(b), l(b), l(b), 1]))
    }
    @Test func groupsClippingMasksStrength() throws {
        var p = Picture.new(256, 256, paper: Paper(.smooth, colour: .white))
        p.choose(.box(V(0, 0), V(128, 256)), .new, s); try p.fill(red, s); p.chooseNothing()
        try p.addLayer(); try p.fill(blue, s); p[p.active]!.isClipped = true
        let clipped = p.active
        #expect(near(p.image()!.dot(10, 10), [0, 0, 1, 1])); #expect(near(p.image()!.dot(200, 10), [1, 1, 1, 1]))
        p[clipped]!.opacity = 0.5
        #expect(near(p.image()!.dot(10, 10), [0.5, 0, 0.5, 1]))
        // Hidden below, hidden above
        p[p.layers[0].id]!.isVisible = false
        #expect(near(p.image()!.dot(10, 10), [1, 1, 1, 1]))
        p[p.layers[0].id]!.isVisible = true
        // Two half layers in a group of half strength are not the same as without the group
        var q = Picture.new(64, 64, paper: Paper(.smooth, colour: .white))
        try q.fill(.black, s); try q.addLayer(); try q.fill(green, s)
        try q.group(q.active)
        let g = q.active
        try q.move(q.layers[0].id, to: g, at: 0)
        q[g]!.opacity = 0.5
        #expect(near(q.image()!.dot(5, 5), [0.5, 1, 0.5, 1]))
        q.choose(.box(V(0, 0), V(32, 64)), .new, s); try q.addMask(g); q.chooseNothing()
        #expect(near(q.image()!.dot(5, 5), [0.5, 1, 0.5, 1])); #expect(near(q.image()!.dot(50, 5), [1, 1, 1, 1]))
        q[g]!.isMaskOn = false
        #expect(near(q.image()!.dot(50, 5), [0.5, 1, 0.5, 1]))
    }
    @Test func paperAndColours() {
        #expect(Tint("#f80")!.hex == "FF8800"); #expect(Tint("12345") == nil)
        for h in stride(from: 0.0, to: 1, by: 0.07) { let t = Tint(hue: h, 0.7, 0.8), b = t.hsb; #expect(abs(b.h - h) < 1e-6 && abs(b.s - 0.7) < 1e-6 && abs(b.b - 0.8) < 1e-6) }
        let a = Tint(0.2, 0.6, 0.8)
        #expect(a.mixed(with: red, 0).hex == a.hex); #expect(a.mixed(with: red, 1).hex == red.hex)
        for t in stride(from: 0.0, through: 1, by: 0.1) { let m = Tint.white.mixed(with: .white, t); #expect(m.hex == "FFFFFF") }
        let g = Tint(hex: 0x1746C9).mixed(with: Tint(hex: 0xF7D417), 0.5); #expect(g.g > g.r && g.g > g.b)
        let p = Picture.new(300, 300, paper: Paper(.canvas, colour: Tint(0.8, 0.6, 0.4), relief: 1)), i = p.image()!
        #expect(i.dot(3, 3) != i.dot(4, 3) || i.dot(3, 3) != i.dot(9, 7)); #expect(p.colour(at: 5, 5)?.hex == Tint(0.8, 0.6, 0.4).hex)
    }
}
private extension Box { func height(of s: Sheet, _ x: Range<Int>) -> Int { (y0..<y1).filter { y in x.contains { s[$0, y].w > 0.5 } }.count } }
extension CGImage {
    /// One dot, 0 to 1.
    func dot(_ x: Int, _ y: Int) -> Dot {
        let d = dataProvider!.data!, p = CFDataGetBytePtr(d)! + y * bytesPerRow + x * bitsPerPixel / 8
        if bitsPerComponent == 16 { return UnsafeRawPointer(p).withMemoryRebound(to: UInt16.self, capacity: 4) { q in Dot((0..<4).map { Float16(Float(q[$0]) / 65535) }) } }
        return Dot((0..<4).map { $0 == 3 && (alphaInfo == .noneSkipLast || alphaInfo == .none) ? 1 : Float16(Float(p[$0]) / 255) })
    }
    /// Drawn again as plain 8 bit, whatever it was.
    var plain: CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height)); return c.makeImage()!
    }
}
