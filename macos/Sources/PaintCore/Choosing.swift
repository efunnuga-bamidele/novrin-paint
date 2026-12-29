import Accelerate
import CoreGraphics
import Foundation

/// A part of the canvas with one byte for each dot.
struct Plane {
    let box: Box
    var v: [UInt8]
    init(_ b: Box) { box = b; v = Array(repeating: 0, count: b.width * b.height) }

    /// Softer edges, over about `r` dots to both sides.
    mutating func soften(_ r: Double) {
        guard r >= 0.5, !box.isEmpty else { return }
        let w = box.width, h = box.height, k = UInt32(max(3, Int(r) * 2 + 1))
        var out = [UInt8](repeating: 0, count: v.count)
        v.withUnsafeMutableBytes { a in out.withUnsafeMutableBytes { b in
            var s = vImage_Buffer(data: a.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w), d = vImage_Buffer(data: b.baseAddress!, height: UInt(h), width: UInt(w), rowBytes: w)
            vImageTentConvolve_Planar8(&s, &d, nil, 0, 0, k, k, 0, vImage_Flags(kvImageBackgroundColorFill))
        } }
        v = out
    }
    func sheet(_ g: Grid, _ store: Store) -> Sheet {
        var s = Sheet(g, channels: 1)
        let me = self, w = box.width
        s.change(g.tiles(in: box), store) { _, b, p in
            let c = b.cut(me.box)
            for y in c.y0..<c.y1 { for x in c.x0..<c.x1 { p[(y - b.y0) * Side.n + x - b.x0] = Float16(Float(me.v[(y - me.box.y0) * w + x - me.box.x0]) / 255) } }
        }
        return s
    }
}

public extension Picture {
    enum Join: String, CaseIterable, Sendable { case new, add, less }
    enum Area: Sendable { case box(V, V), ellipse(V, V), lasso([V]) }

    /// Chooses a part of the canvas.
    mutating func choose(_ a: Area, _ how: Join, soft: Double = 0, _ store: Store) {
        let path = CGMutablePath(), points: [V]
        switch a {
        case .box(let p, let q):
            // Boxes end at whole dots
            let x = [p.x, q.x].map { $0.rounded() }.sorted(), y = [p.y, q.y].map { $0.rounded() }.sorted()
            points = [V(x[0], y[0]), V(x[1], y[1])]; path.addRect(CGRect(x: x[0], y: y[0], width: x[1] - x[0], height: y[1] - y[0]))
        case .ellipse(let p, let q): points = [p, q]; path.addEllipse(in: CGRect(x: min(p.x, q.x), y: min(p.y, q.y), width: abs(p.x - q.x), height: abs(p.y - q.y)))
        case .lasso(let p): points = p; guard p.count > 2 else { return }; path.addLines(between: p.map(\.cg)); path.closeSubpath()
        }
        let r = soft.within(0, 200, 0)
        var plane = Plane(Box(around: points, by: 1 + r * 2).cut(grid.box))
        if !plane.box.isEmpty {
            let b = plane.box
            plane.v.withUnsafeMutableBytes { m in
                guard let c = CGContext(data: m.baseAddress, width: b.width, height: b.height, bitsPerComponent: 8, bytesPerRow: b.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
                c.translateBy(x: CGFloat(-b.x0), y: CGFloat(b.height + b.y0)); c.scaleBy(x: 1, y: -1)
                c.setFillColor(gray: 1, alpha: 1); c.addPath(path); c.fillPath()
            }
            plane.soften(r)
        }
        join(plane.sheet(grid, store), how, store)
    }
    /// Chooses what has about the same colour as a dot.
    mutating func choose(like x: Int, _ y: Int, tolerance: Double, joined: Bool, all: Bool, _ how: Join, soft: Double = 0, _ store: Store) {
        guard var p = similar(x, y, tolerance, joined, all) else { return }
        p.soften(soft.within(0, 200, 0))
        join(p.sheet(grid, store), how, store)
    }
    internal mutating func join(_ s: Sheet, _ how: Join, _ store: Store) {
        var out = s
        if how != .new, let old = selection {
            out = old
            out.change(s.tiles.indices.filter { s.tiles[$0] != nil && (how == .add || old.tiles[$0] != nil) }, store) { i, _, p in
                s.tiles[i]!.readValues { v in for k in 0..<Side.count { p[k] = how == .add ? max(p[k], v[k]) : p[k] * (1 - v[k]) } }
            }
        } else if how == .less {
            // Nothing chosen means all; a part taken away from it leaves the rest
            out = Sheet(grid, channels: 1); out.fill(Dot(repeating: 1), store)
            out.change(s.tiles.indices.filter { s.tiles[$0] != nil }, store) { i, _, p in s.tiles[i]!.readValues { v in for k in 0..<Side.count { p[k] = 1 - v[k] } } }
        }
        selection = out.isEmpty ? nil : out
    }
    mutating func chooseAll(_ store: Store) { var s = Sheet(grid, channels: 1); s.fill(Dot(repeating: 1), store); selection = s }
    mutating func chooseNothing() { selection = nil }
    mutating func turnAround(_ store: Store) {
        guard let s = selection else { return }
        var out = Sheet(grid, channels: 1)
        out.change(Array(out.tiles.indices), store) { i, _, p in
            guard let t = s.tiles[i] else { p.update(repeating: 1, count: Side.count); return }
            t.readValues { v in for k in 0..<Side.count { p[k] = 1 - v[k] } }
        }
        selection = out.isEmpty ? nil : out
    }
    /// What is painted on a layer becomes the choice.
    mutating func choose(painted id: Int, _ store: Store) {
        guard let l = self[id], !l.isGroup else { return }
        var out = Sheet(grid, channels: 1)
        out.change(l.sheet.tiles.indices.filter { l.sheet.tiles[$0] != nil }, store) { i, _, p in l.sheet.tiles[i]!.readDots { d in for k in 0..<Side.count { p[k] = d[k].w } } }
        selection = out.isEmpty ? nil : out
    }

    /// Dots with about the same colour as the one at x, y: 255, others 0.
    internal func similar(_ x: Int, _ y: Int, _ tolerance: Double, _ joined: Bool, _ all: Bool) -> Plane? {
        guard grid.box.width > x, grid.box.height > y, x >= 0, y >= 0 else { return nil }
        var flat = self
        flat.paper.relief = 0
        guard let i = all ? flat.image() : flat.image(only: active), let data = i.dataProvider?.data, let raw = CFDataGetBytePtr(data) else { return nil }
        let w = width, h = height, most = Int32((tolerance.within(0, 1, 0) * 255).rounded())
        var plane = Plane(grid.box)
        let from = UnsafeRawPointer(raw)
        let seed = SIMD4<Int32>(truncatingIfNeeded: from.loadUnaligned(fromByteOffset: (y * w + x) * 4, as: SIMD4<UInt8>.self))
        @inline(__always) func fits(_ k: Int) -> Bool {
            let d = SIMD4<Int32>(truncatingIfNeeded: from.loadUnaligned(fromByteOffset: k * 4, as: SIMD4<UInt8>.self)) &- seed
            return max(abs(d.x), abs(d.y), abs(d.z), abs(d.w)) <= most
        }
        plane.v.withUnsafeMutableBufferPointer { out in
            if !joined {
                let o = Free(out.baseAddress!)
                nonisolated(unsafe) let from = from
                parallel(h) { r in for k in r * w..<(r + 1) * w {
                    let d = SIMD4<Int32>(truncatingIfNeeded: from.loadUnaligned(fromByteOffset: k * 4, as: SIMD4<UInt8>.self)) &- seed
                    if max(abs(d.x), abs(d.y), abs(d.z), abs(d.w)) <= most { o.p[k] = 255 }
                } }
                return
            }
            // Whole rows at a time
            var open = [(x, y)]
            while let (sx, sy) = open.popLast() {
                let row = sy * w
                if out[row + sx] != 0 { continue }
                var a = sx, b = sx
                while a > 0, out[row + a - 1] == 0, fits(row + a - 1) { a -= 1 }
                while b + 1 < w, out[row + b + 1] == 0, fits(row + b + 1) { b += 1 }
                for k in a...b { out[row + k] = 255 }
                for ny in [sy - 1, sy + 1] where ny >= 0 && ny < h {
                    var inside = false
                    for k in a...b { let q = ny * w + k, f = out[q] == 0 && fits(q); if f, !inside { open.append((k, ny)) }; inside = f }
                }
            }
        }
        return plane
    }

    // MARK: Filling

    private func paintable() throws(Trouble) -> (Sheet, Layer) {
        guard let l = self[active] else { throw Trouble(.refused, "Choose a layer first.") }
        if isLocked(active) { throw Trouble(.refused, "This layer is locked.") }
        guard let s = target else { throw Trouble(.refused, "A group cannot be painted on. Choose a layer in it.") }
        return (s, l)
    }
    /// Lays colour onto the active layer or mask. `f` gives colour and cover for a dot.
    private mutating func pour(_ ids: [Int], _ store: Store, _ f: @escaping (Int, Int) -> SIMD4<Float>) throws(Trouble) {
        let (s, l) = try paintable()
        var out = s
        let sel = selection, keeps = l.keepsClear && !isOnMask, isMask = s.channels == 1
        let which = sel == nil ? ids : ids.filter { sel!.tiles[$0] != nil }
        nonisolated(unsafe) let f = f
        out.change(which, store) { i, b, p in
            func go(_ m: UnsafePointer<Float16>?) {
                for y in b.y0..<b.y1 { for x in b.x0..<b.x1 {
                    let k = (y - b.y0) * Side.n + x - b.x0
                    var c = f(x, y)
                    if let m { c.w *= Float(m[k]) }
                    if c.w <= 0 { continue }
                    if isMask { let v = c.x * 0.3 + c.y * 0.59 + c.z * 0.11; p[k] = Float16(Float(p[k]) + (v - Float(p[k])) * c.w); continue }
                    let d = UnsafeMutableRawPointer(p).assumingMemoryBound(to: Dot.self), on = SIMD4<Float>(d[k])
                    var s = c * c.w; s.w = c.w
                    var r = keeps ? s * on.w + on * (1 - c.w) : s + on * (1 - c.w)
                    if keeps { r.w = on.w }
                    d[k] = Dot(pointwiseMin(r, SIMD4(repeating: 1)))
                } }
            }
            if let t = sel?.tiles[i] { t.readValues { go($0) } } else { go(nil) }
        }
        set(target: out)
    }
    /// Fills the joined area of about the same colour.
    mutating func fill(at x: Int, _ y: Int, _ c: Tint, tolerance: Double, all: Bool, _ store: Store) throws(Trouble) {
        _ = try paintable()
        guard let p = similar(x, y, tolerance, true, all || isOnMask) else { return }
        // One dot more, so that no light rim stays beside a line
        let w = width, h = height, o = p.v
        try pour(Array(0..<grid.count), store) { x, y in
            let k = y * w + x
            var hit = o[k] != 0
            if !hit {
                for ny in max(0, y - 1)...min(h - 1, y + 1) where !hit { for nx in max(0, x - 1)...min(w - 1, x + 1) where o[ny * w + nx] != 0 { hit = true; break } }
            }
            return SIMD4(c.f.x, c.f.y, c.f.z, hit ? 1 : 0)
        }
    }
    /// Fills all that is chosen.
    mutating func fill(_ c: Tint, _ store: Store) throws(Trouble) {
        let (s, l) = try paintable()
        if selection == nil, !l.keepsClear || isOnMask, s.channels == 4 { var o = s; o.fill(c.dot(), store); set(target: o); return }
        try pour(Array(0..<grid.count), store) { _, _ in SIMD4(c.f.x, c.f.y, c.f.z, 1) }
    }
    /// From one colour to another, or to clear.
    mutating func gradient(_ a: V, _ b: V, _ from: Tint, _ to: Tint?, round: Bool, _ store: Store) throws(Trouble) {
        let d = b - a, l = d.dot(d)
        guard l > 1e-6 else { return }
        let c0 = from.f, c1 = to?.f ?? from.f, end: Float = to == nil ? 0 : 1, far = l.squareRoot()
        try pour(Array(0..<grid.count), store) { x, y in
            let p = V(Double(x) + 0.5, Double(y) + 0.5) - a
            let t = Float(min(max(round ? p.length / far : p.dot(d) / l, 0), 1)), s = t * t * (3 - 2 * t), c = c0 + (c1 - c0) * s
            return SIMD4(c.x, c.y, c.z, 1 + (end - 1) * s)
        }
    }
    /// Takes away what is chosen, or everything.
    mutating func clear(_ store: Store) throws(Trouble) {
        let (s, l) = try paintable()
        if l.keepsClear, !isOnMask { throw Trouble(.refused, "The clear parts of this layer are locked, so nothing can be taken away.") }
        guard let sel = selection else { set(target: s.with(blank: s.blank)); return }
        var out = s
        out.change(s.tiles.indices.filter { sel.tiles[$0] != nil && s.tiles[$0] != nil }, store) { i, _, p in
            let c = s.channels
            sel.tiles[i]!.readValues { v in for k in 0..<Side.count { for j in 0..<c { p[k * c + j] = c == 1 ? p[k] + (1 - p[k]) * v[k] : p[k * c + j] * (1 - v[k]) } } }
        }
        set(target: out)
    }
}
