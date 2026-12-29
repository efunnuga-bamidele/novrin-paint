import Foundation

/// Where the corners, or the nine handles, of a piece go.
public struct Form: Equatable, Sendable {
    /// Upper left, upper right, lower right, lower left.
    public var corners: [V]
    /// Three rows of three, when it is bent.
    public var net: [V]?
    public init(corners: [V], net: [V]? = nil) { self.corners = corners; self.net = net }
    public init(_ b: Box) { let r = b; self.init(corners: [V(Double(r.x0), Double(r.y0)), V(Double(r.x1), Double(r.y0)), V(Double(r.x1), Double(r.y1)), V(Double(r.x0), Double(r.y1))]) }
    public var middle: V { corners.reduce(V(0, 0), +) / 4 }
    public func changed(_ f: (V) -> V) -> Form { Form(corners: corners.map(f), net: net.map { $0.map(f) }) }
    /// The nine handles that change nothing yet.
    public func bent() -> Form { var f = self; f.net = [0, 0.5, 1].flatMap { v in [0, 0.5, 1].map { at($0, v) } }; return f }
    var isPlain: Bool { net == nil && (corners[0] + corners[2] - corners[1] - corners[3]).length < 1e-6 }
    /// How far it was only moved, by whole dots.
    func shift(from b: Box) -> (Int, Int)? {
        guard net == nil else { return nil }
        let d = corners[0] - V(Double(b.x0), Double(b.y0)), r = V(d.x.rounded(), d.y.rounded())
        guard (d - r).length < 1e-6, zip(corners, Form(b).corners).allSatisfy({ ($0 - $1 - r).length < 1e-6 }) else { return nil }
        return (Int(r.x), Int(r.y))
    }
    /// Corners pulled apart so far that the piece turns inside out or lies in a line cannot be drawn.
    public var isPossible: Bool {
        guard (corners + (net ?? [])).allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) < 100_000 && abs($0.y) < 100_000 }) else { return false }
        if net != nil { return true }
        let s = (0..<4).map { i -> Double in let a = corners[(i + 1) % 4] - corners[i], b = corners[(i + 2) % 4] - corners[(i + 1) % 4]; return a.x * b.y - a.y * b.x }
        return s.allSatisfy { $0 > 0.01 } || s.allSatisfy { $0 < -0.01 }
    }
    /// From 0…1 in the piece to the canvas.
    public func at(_ u: Double, _ v: Double) -> V {
        if let n = net {
            func l(_ t: Double) -> [Double] { [(1 - t) * (1 - 2 * t), 4 * t * (1 - t), t * (2 * t - 1)] }
            let a = l(u), b = l(v)
            var p = V(0, 0)
            for j in 0..<3 { for i in 0..<3 { p += n[j * 3 + i] * (a[i] * b[j]) } }
            return p
        }
        let p = corners
        if isPlain { return p[0] + (p[1] - p[0]) * u + (p[3] - p[0]) * v }
        // As when a flat sheet is seen from the side
        let d1 = p[1] - p[2], d2 = p[3] - p[2], s = p[0] - p[1] + p[2] - p[3], e = d1.x * d2.y - d2.x * d1.y
        let g = (s.x * d2.y - d2.x * s.y) / e, h = (d1.x * s.y - s.x * d1.y) / e
        let w = g * u + h * v + 1
        return (V(p[1].x - p[0].x + g * p[1].x, p[1].y - p[0].y + g * p[1].y) * u + V(p[3].x - p[0].x + h * p[3].x, p[3].y - p[0].y + h * p[3].y) * v + p[0]) / w
    }
}

/// Something lifted off its layers, to be moved.
public struct Lifted: Sendable {
    struct Part: Sendable { let layer: Int, isMask: Bool, piece: Sheet, rest: Sheet }
    let parts: [Part]
    let chosen: Sheet?
    /// Around everything that is moved.
    public let box: Box
    public let picture: Picture
    /// The picture without the piece.
    public let without: Picture
}

public extension Picture {
    /// Lifts what is chosen on the active layer, or the whole layer or group.
    func lift(_ store: Store) throws(Trouble) -> Lifted {
        guard let l = self[active] else { throw Trouble(.refused, "Choose a layer first.") }
        func flat(_ x: Layer) -> [Layer] { [x] + x.children.flatMap(flat) }
        let some = isOnMask ? [l] : flat(l)
        for x in some where isLocked(x.id) { throw Trouble(.refused, some.count > 1 ? "A layer in this group is locked." : "This layer is locked.") }
        var parts: [Lifted.Part] = [], box = Box.none
        func add(_ id: Int, _ s: Sheet, _ isMask: Bool) {
            guard let sel = selection else {
                if s.isEmpty { return }
                parts.append(.init(layer: id, isMask: isMask, piece: s, rest: Sheet(grid, channels: s.channels, blank: s.blank)))
                box = box.with(s.bounds)
                return
            }
            var piece = Sheet(grid, channels: s.channels, blank: s.blank), rest = s
            let c = s.channels, ids = s.tiles.indices.filter { s.tiles[$0] != nil && sel.tiles[$0] != nil }
            guard !ids.isEmpty else { return }
            // In masks the hidden part is what moves
            piece.change(ids, store) { i, _, p in s.tiles[i]!.readValues { q in sel.tiles[i]!.readValues { m in for k in 0..<Side.count { for j in 0..<c { p[k * c + j] = c == 1 ? 1 - (1 - q[k]) * m[k] : q[k * c + j] * m[k] } } } } }
            rest.change(ids, store) { i, _, p in sel.tiles[i]!.readValues { m in for k in 0..<Side.count { for j in 0..<c { p[k * c + j] = c == 1 ? 1 - (1 - p[k]) * (1 - m[k]) : p[k * c + j] * (1 - m[k]) } } } }
            if piece.isEmpty { return }
            parts.append(.init(layer: id, isMask: isMask, piece: piece, rest: rest))
            box = box.with(piece.bounds)
        }
        for x in some {
            if !isOnMask, !x.isGroup { add(x.id, x.sheet, false) }
            if let m = x.mask, isOnMask || selection == nil { add(x.id, m, true) }
        }
        guard !box.isEmpty else { throw Trouble(.refused, selection == nil ? "There is nothing on this layer to move." : "In the chosen part of this layer there is nothing to move.") }
        var w = self
        for p in parts { w.change(p.layer) { if p.isMask { $0.mask = p.rest } else { $0.sheet = p.rest } } }
        return Lifted(parts: parts, chosen: selection, box: box, picture: self, without: w)
    }
}
public extension Lifted {
    /// The picture with the piece in its new place.
    func laid(_ f: Form, _ store: Store) -> Picture {
        if f == Form(box) { return picture }
        var p = without
        for part in parts {
            let new = Warp.lay(part.piece, box, f, onto: part.rest, store)
            p.change(part.layer) { if part.isMask { $0.mask = new } else { $0.sheet = new } }
        }
        if let c = chosen { let n = Warp.lay(c, box, f, onto: c.with(blank: 0), store); p.selection = n.isEmpty ? nil : n }
        return p
    }
    /// Only the piece, as a picture of its own, for the quick view while it is pulled.
    var piece: Picture {
        var p = without
        for l in p.all where !l.isGroup { p.change(l.id) { $0.sheet = l.sheet.with(blank: 0) } }
        for part in parts where !part.isMask { p.change(part.layer) { $0.sheet = part.piece } }
        return p
    }
}

enum Warp {
    private struct Corner { var p: SIMD2<Float>, s: SIMD2<Float> }
    private struct Three { let a: SIMD2<Float>, s: SIMD2<Float>, dx: SIMD2<Float>, dy: SIMD2<Float>, e: (SIMD3<Float>, SIMD3<Float>, SIMD3<Float>), box: Box }

    /// Draws the part `b` of a sheet in its new form onto another sheet. `isWhole` fills to the very edge, for new sizes of the canvas.
    static func lay(_ s: Sheet, _ b: Box, _ f: Form, onto rest: Sheet, _ store: Store, isWhole: Bool = false) -> Sheet {
        if let (dx, dy) = f.shift(from: b), s.grid == rest.grid { return join(s.moved(dx, dy, to: rest.grid, store), rest, store) }
        guard f.isPossible else { return rest }
        // Much smaller: from a copy that was halved, so that no dots are left out
        let w = Double(b.width), h = Double(b.height), n = f.isPlain ? 1 : 40
        func size(_ a: V, _ c: V, _ over: Double) -> Double { (a - c).length / over }
        let across = max(size(f.at(0, 0.5), f.at(1, 0.5), w), size(f.at(0, 0), f.at(1, 0), w), size(f.at(0, 1), f.at(1, 1), w)), down = max(size(f.at(0.5, 0), f.at(0.5, 1), h), size(f.at(0, 0), f.at(0, 1), h), size(f.at(1, 0), f.at(1, 1), h))
        var level = 0
        while max(across, down) * Double(1 << (level + 1)) <= 1.02, level < 8 { level += 1 }
        let c = s.channels, half = 1 << level
        // Two clear dots around it, so that edges come out soft
        let pad = 2, sw = (b.width + half - 1) / half + pad * 2, sh = (b.height + half - 1) / half + pad * 2
        let src = UnsafeMutablePointer<Float16>.allocate(capacity: sw * sh * c)
        defer { src.deallocate() }
        src.update(repeating: s.blank, count: sw * sh * c)
        read(s, b, level, src, sw, sh, pad, isWhole)
        if isWhole { edges(src, sw, sh, c, pad) }
        var threes: [Three] = []
        // A little more than the piece itself: its soft edge lies half a dot outside
        let ex = isWhole ? 0 : 1.5 * Double(half) / w, ey = isWhole ? 0 : 1.5 * Double(half) / h
        // The bent sheet is cut into small flat pieces
        func corner(_ i: Int, _ j: Int) -> Corner {
            let u = -ex + (1 + 2 * ex) * Double(i) / Double(n), v = -ey + (1 + 2 * ey) * Double(j) / Double(n), p = f.at(u, v)
            return Corner(p: SIMD2(Float(p.x), Float(p.y)), s: SIMD2(Float(u * w / Double(half)) + Float(pad), Float(v * h / Double(half)) + Float(pad)))
        }
        let g = rest.grid
        for j in 0..<n { for i in 0..<n {
            let q = [corner(i, j), corner(i + 1, j), corner(i + 1, j + 1), corner(i, j + 1)]
            for t in [[q[0], q[1], q[2]], [q[0], q[2], q[3]]] { if let t = three(t, g, reach: 0.02) { threes.append(t) } }
        } }
        var ids = Set<Int>()
        for t in threes { ids.formUnion(g.tiles(in: t.box)) }
        let list = threes, from = Free(src)
        var piece = Sheet(g, channels: c, blank: s.blank)
        piece.change(ids.sorted(), store) { _, tb, p in
            for t in list {
                let a = t.box.cut(tb)
                if a.isEmpty { continue }
                for y in a.y0..<a.y1 { for x in a.x0..<a.x1 {
                    let q = SIMD3<Float>(Float(x) + 0.5, Float(y) + 0.5, 1)
                    if (t.e.0 * q).sum() < 0 || (t.e.1 * q).sum() < 0 || (t.e.2 * q).sum() < 0 { continue }
                    let s = t.s + t.dx * (q.x - t.a.x) + t.dy * (q.y - t.a.y)
                    if s.x < 0 || s.y < 0 || s.x > Float(sw) || s.y > Float(sh) { continue }
                    let k = (y - tb.y0) * Side.n + x - tb.x0
                    if c == 4 { UnsafeMutableRawPointer(p).assumingMemoryBound(to: Dot.self)[k] = Dot(dot(UnsafeMutableRawPointer(from.p).assumingMemoryBound(to: Dot.self), sw, sh, s.x - 0.5, s.y - 0.5)) } else { p[k] = Float16(value(from.p, sw, sh, s.x - 0.5, s.y - 0.5)) }
                } }
            }
        }
        return join(piece, rest, store)
    }
    /// A triangle: how the source runs over it, and its three sides.
    private static func three(_ t: [Corner], _ g: Grid, reach: Float) -> Three? {
        let a = t[0], u = t[1].p - a.p, v = t[2].p - a.p, d = u.x * v.y - u.y * v.x
        guard abs(d) > 1e-6 else { return nil }
        let su = t[1].s - a.s, sv = t[2].s - a.s
        let dx = (su * v.y - sv * u.y) / d, dy = (sv * u.x - su * v.x) / d
        func side(_ p: SIMD2<Float>, _ q: SIMD2<Float>) -> SIMD3<Float> {
            var n = SIMD2<Float>(-(q.y - p.y), q.x - p.x)
            if d < 0 { n = -n }
            n /= max((n * n).sum().squareRoot(), 1e-9)
            return SIMD3(n.x, n.y, reach - (n * p).sum())
        }
        let box = Box(around: t.map { V(Double($0.p.x), Double($0.p.y)) }, by: Double(reach) * 3 + 1).cut(g.box)
        guard !box.isEmpty else { return nil }
        return Three(a: a.p, s: a.s, dx: dx, dy: dy, e: (side(t[0].p, t[1].p), side(t[1].p, t[2].p), side(t[2].p, t[0].p)), box: box)
    }
    /// The curve of Catmull and Rom: keeps edges crisp.
    @inline(__always) private static func weights(_ t: Float) -> SIMD4<Float> {
        SIMD4(((-0.5 * t + 1) * t - 0.5) * t, (1.5 * t - 2.5) * t * t + 1, ((-1.5 * t + 2) * t + 0.5) * t, (0.5 * t - 0.5) * t * t)
    }
    @inline(__always) private static func dot(_ p: UnsafePointer<Dot>, _ w: Int, _ h: Int, _ x: Float, _ y: Float) -> SIMD4<Float> {
        let fx = x.rounded(.down), fy = y.rounded(.down), a = weights(x - fx), b = weights(y - fy), ix = Int(fx), iy = Int(fy)
        var r = SIMD4<Float>(repeating: 0)
        for j in 0..<4 {
            let yy = min(max(iy + j - 1, 0), h - 1) * w
            var q = SIMD4<Float>(repeating: 0)
            for i in 0..<4 { q += SIMD4<Float>(p[yy + min(max(ix + i - 1, 0), w - 1)]) * a[i] }
            r += q * b[j]
        }
        // The curve can swing over the ends; colour is never more than its cover
        r.w = min(max(r.w, 0), 1)
        return pointwiseMin(pointwiseMax(r, SIMD4(repeating: 0)), SIMD4(repeating: r.w))
    }
    @inline(__always) private static func value(_ p: UnsafePointer<Float16>, _ w: Int, _ h: Int, _ x: Float, _ y: Float) -> Float {
        let fx = x.rounded(.down), fy = y.rounded(.down), tx = x - fx, ty = y - fy, ix = Int(fx), iy = Int(fy)
        func at(_ i: Int, _ j: Int) -> Float { Float(p[min(max(iy + j, 0), h - 1) * w + min(max(ix + i, 0), w - 1)]) }
        let v = (at(0, 0) * (1 - tx) + at(1, 0) * tx) * (1 - ty) + (at(0, 1) * (1 - tx) + at(1, 1) * tx) * ty
        return min(max(v, 0), 1)
    }
    /// The part, halved `level` times, with an empty border.
    private static func read(_ s: Sheet, _ b: Box, _ level: Int, _ out: UnsafeMutablePointer<Float16>, _ sw: Int, _ sh: Int, _ pad: Int, _ isWhole: Bool) {
        let c = s.channels, k = 1 << level, o = Free(out), w = b.width, strips = (b.height + k * 16 - 1) / (k * 16)
        parallel(strips) { n in
            let y0 = b.y0 + n * k * 16, part = Box(b.x0, y0, b.x1, min(y0 + k * 16, b.y1)), room = UnsafeMutablePointer<Float16>.allocate(capacity: part.width * part.height * c)
            defer { room.deallocate() }
            s.copy(part, into: room)
            for y in 0..<(part.height + k - 1) / k {
                let row = o.p + ((n * 16 + y + pad) * sw + pad) * c
                if k == 1 { row.update(from: room + y * w * c, count: w * c); continue }
                for x in 0..<(w + k - 1) / k { for j in 0..<c {
                    var sum: Float = 0
                    for yy in y * k..<min((y + 1) * k, part.height) { for xx in x * k..<min((x + 1) * k, w) { sum += Float(room[(yy * w + xx) * c + j]) } }
                    let missing = Float(k * k - (min((y + 1) * k, part.height) - y * k) * (min((x + 1) * k, w) - x * k))
                    // At the edge of a whole canvas a cell counts only what there is
                    row[x * c + j] = Float16(isWhole ? sum / (Float(k * k) - missing) : (sum + missing * Float(s.blank)) / Float(k * k))
                } }
            }
        }
    }
    /// The outermost dots go on into the border: a whole picture has no soft edge.
    private static func edges(_ p: UnsafeMutablePointer<Float16>, _ w: Int, _ h: Int, _ c: Int, _ pad: Int) {
        for y in pad..<h - pad { for i in 0..<pad { for j in 0..<c { p[(y * w + i) * c + j] = p[(y * w + pad) * c + j]; p[(y * w + w - 1 - i) * c + j] = p[(y * w + w - 1 - pad) * c + j] } } }
        for i in 0..<pad { (p + i * w * c).update(from: p + pad * w * c, count: w * c); (p + (h - 1 - i) * w * c).update(from: p + (h - 1 - pad) * w * c, count: w * c) }
    }
    /// The piece on what was left.
    private static func join(_ piece: Sheet, _ rest: Sheet, _ store: Store) -> Sheet {
        var out = rest
        // Where nothing was, the tiles of the piece are taken as they are
        for i in out.tiles.indices where out.tiles[i] == nil { out.tiles[i] = piece.tiles[i] }
        out.change(rest.tiles.indices.filter { rest.tiles[$0] != nil && piece.tiles[$0] != nil }, store) { i, _, p in
            piece.tiles[i]!.readValues { q in
                if piece.channels == 1 { for k in 0..<Side.count { p[k] = piece.blank == 0 ? max(p[k], q[k]) : p[k] * q[k] }; return }
                let d = UnsafeMutableRawPointer(p).assumingMemoryBound(to: Dot.self), s = UnsafeRawPointer(q).assumingMemoryBound(to: Dot.self)
                for k in 0..<Side.count { let a = s[k]; d[k] = a + d[k] * (1 - a.w) }
            }
        }
        return out
    }
}
