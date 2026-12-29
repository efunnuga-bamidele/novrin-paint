import CoreGraphics
import Foundation
import os

public struct Layer: Identifiable, Sendable {
    public let id: Int
    public var name: String
    public var isGroup = false
    /// From the bottom up. Only in groups.
    public var children: [Layer] = []
    public internal(set) var sheet: Sheet
    public internal(set) var mask: Sheet?
    public var isMaskOn = true
    public var opacity = 1.0, blend = Blend.normal
    public var isVisible = true
    /// Nothing can be painted on it or moved.
    public var isLocked = false
    /// Only what is painted already takes colour.
    public var keepsClear = false
    /// Shown only where the layer below has something.
    public var isClipped = false
    /// Folded together in the list.
    public var isFolded = false

    init(_ id: Int, _ name: String, _ grid: Grid) { self.id = id; self.name = name; sheet = Sheet(grid) }
    /// How many layers there are in it, with itself.
    var count: Int { 1 + children.reduce(0) { $0 + $1.count } }
    var deep: Int { isGroup ? 1 + (children.map(\.deep).max() ?? 0) : 0 }
}

/// Everything of a painting at one moment. A value: copies are cheap and never change each other.
public struct Picture: Sendable {
    public enum Space: String, Codable, Sendable, CaseIterable {
        case standard, wide
        public var cg: CGColorSpace { CGColorSpace(name: self == .wide ? CGColorSpace.displayP3 : CGColorSpace.sRGB)! }
        public var title: String { self == .wide ? "Wide (Display P3)" : "Standard (sRGB)" }
    }
    public let grid: Grid
    public var space = Space.standard
    public var paper = Paper()
    /// Dots for an inch, for paper and PDF.
    public var dpi = 300.0
    /// From the bottom up.
    public internal(set) var layers: [Layer] = []
    /// nil: everything may be painted.
    public internal(set) var selection: Sheet?
    /// The layer that is painted on.
    public internal(set) var active = 0
    /// Strokes go to the mask of the layer.
    public internal(set) var isOnMask = false
    public var guide = Guide()
    var nextID = 1

    public init(_ width: Int, _ height: Int) { grid = Grid(width, height) }
    /// A new painting with one empty layer.
    public static func new(_ width: Int, _ height: Int, space: Space = .standard, paper: Paper = Paper()) -> Picture {
        var p = Picture(width, height)
        p.space = space; p.paper = paper
        p.active = p.newLayer("Layer 1").id
        return p
    }
    @discardableResult private mutating func newLayer(_ name: String) -> Layer { let l = Layer(nextID, name, grid); nextID += 1; layers.append(l); return l }

    public var width: Int { grid.width }
    public var height: Int { grid.height }

    // MARK: The tree

    /// Groups first, then what is in them; from the bottom up.
    public var all: [Layer] { func flat(_ l: [Layer]) -> [Layer] { l.flatMap { [$0] + flat($0.children) } }; return flat(layers) }
    /// Tiles that all layers would need if they were full.
    var most: Int { all.reduce(0) { $0 + ($1.isGroup ? 0 : 4) + ($1.mask != nil ? 1 : 0) } * grid.count / 4 }

    public subscript(id: Int) -> Layer? {
        get { func find(_ l: [Layer]) -> Layer? { for x in l { if x.id == id { return x }; if let y = find(x.children) { return y } }; return nil }; return find(layers) }
        set { guard let new = newValue else { return }; _ = change(id) { $0 = new } }
    }
    /// Changes one layer in its place.
    @discardableResult public mutating func change(_ id: Int, _ body: (inout Layer) -> Void) -> Bool {
        func go(_ l: inout [Layer]) -> Bool {
            for i in l.indices { if l[i].id == id { body(&l[i]); return true }; if l[i].isGroup, go(&l[i].children) { return true } }
            return false
        }
        return go(&layers)
    }
    /// The group a layer is in, 0 for none, and its place there.
    public func place(of id: Int) -> (group: Int, index: Int)? {
        func go(_ l: [Layer], _ g: Int) -> (Int, Int)? { for (i, x) in l.enumerated() { if x.id == id { return (g, i) }; if let r = go(x.children, x.id) { return r } }; return nil }
        return go(layers, 0)
    }
    /// All groups around a layer, the nearest first.
    public func groups(around id: Int) -> [Int] { var out: [Int] = [], at = id; while let p = place(of: at), p.group != 0 { out.append(p.group); at = p.group }; return out }
    @discardableResult mutating func take(_ id: Int) -> Layer? {
        func go(_ l: inout [Layer]) -> Layer? {
            if let i = l.firstIndex(where: { $0.id == id }) { return l.remove(at: i) }
            for i in l.indices where l[i].isGroup { if let x = go(&l[i].children) { return x } }
            return nil
        }
        return go(&layers)
    }
    mutating func put(_ l: Layer, in group: Int, at i: Int) {
        if group == 0 || !change(group, { $0.children.insert(l, at: min(max(0, i), $0.children.count)) }) { layers.insert(l, at: min(max(0, i), layers.count)) }
    }
    /// True when the layer and all groups around it can be seen.
    public func isSeen(_ id: Int) -> Bool { ([id] + groups(around: id)).allSatisfy { self[$0]?.isVisible ?? false } }
    /// Locked by itself or by a group around it.
    public func isLocked(_ id: Int) -> Bool { ([id] + groups(around: id)).contains { self[$0]?.isLocked ?? false } }

    /// The sheet that strokes go to.
    public var target: Sheet? { get { isOnMask ? self[active]?.mask : self[active].flatMap { $0.isGroup ? nil : $0.sheet } } }
    public mutating func set(target s: Sheet) { let m = isOnMask; change(active) { if m { $0.mask = s } else { $0.sheet = s } } }

    // MARK: Looking

    /// The tiles that look different in the other picture. nil when everything may.
    public func difference(_ o: Picture) -> [Int]? {
        guard grid == o.grid, paper == o.paper, space == o.space else { return nil }
        var touched = Set<Int>()
        func same(_ a: Layer, _ b: Layer) -> Bool { a.id == b.id && a.isGroup == b.isGroup && a.opacity == b.opacity && a.blend == b.blend && a.isVisible == b.isVisible && a.isClipped == b.isClipped && a.isMaskOn == b.isMaskOn && (a.mask == nil) == (b.mask == nil) }
        func go(_ a: [Layer], _ b: [Layer]) -> Bool {
            guard a.count == b.count else { return false }
            for (x, y) in zip(a, b) {
                guard same(x, y), go(x.children, y.children) else { return false }
                touched.formUnion(x.sheet.difference(y.sheet))
                if let m = x.mask, let n = y.mask { touched.formUnion(m.difference(n)) }
            }
            return true
        }
        return go(layers, o.layers) ? touched.sorted() : nil
    }

    /// All layers blended for one tile, without the paper.
    func blended(_ i: Int, into out: UnsafeMutablePointer<Dot>, only: ((Layer) -> Bool)? = nil) {
        out.update(repeating: Dot(repeating: 0), count: Side.count)
        blend(layers, i, out, only)
    }
    /// One layer with its mask, without its strength and blend mode. False when there is nothing.
    private func own(_ l: Layer, _ i: Int, _ out: UnsafeMutablePointer<Dot>, _ only: ((Layer) -> Bool)?) -> Bool {
        if l.isGroup {
            guard !l.children.isEmpty else { return false }
            out.update(repeating: Dot(repeating: 0), count: Side.count)
            blend(l.children, i, out, only)
        } else {
            guard let t = l.sheet.tiles[i] else { return false }
            t.readDots { out.update(from: $0, count: Side.count) }
        }
        if let m = l.mask, l.isMaskOn, let t = m.tiles[i] { t.readValues { v in for k in 0..<Side.count { out[k] *= v[k] } } }
        return true
    }
    private func blend(_ list: [Layer], _ i: Int, _ out: UnsafeMutablePointer<Dot>, _ only: ((Layer) -> Bool)?) {
        var k = 0
        while k < list.count {
            let l = list[k]
            // The clipped layers above belong to it
            var end = k + 1
            while end < list.count, list[end].isClipped { end += 1 }
            defer { k = end }
            guard l.isVisible, only?(l) ?? true else { continue }
            let clipped = list[k + 1..<end].filter { $0.isVisible && $0.opacity > 0 && (only?($0) ?? true) }
            guard l.opacity > 0 else { continue }
            if clipped.isEmpty, !l.isGroup {
                // The usual case, without a copy
                guard let t = l.sheet.tiles[i] else { continue }
                let m = l.isMaskOn ? l.mask?.tiles[i] : nil
                t.readDots { s in
                    if let m { m.readValues { Lay.onto(out, s, l.blend, strength: Float(l.opacity), mask: $0, keeps: false) } } else { Lay.onto(out, s, l.blend, strength: Float(l.opacity), mask: nil, keeps: false) }
                }
                continue
            }
            let base = Scratch.take()
            defer { Scratch.give(base) }
            guard own(l, i, base, only) else { continue }
            if !clipped.isEmpty {
                let top = Scratch.take()
                defer { Scratch.give(top) }
                for c in clipped where own(c, i, top, only) { Lay.onto(base, top, c.blend, strength: Float(c.opacity), mask: nil, keeps: true) }
            }
            Lay.onto(out, base, l.blend, strength: Float(l.opacity), mask: nil, keeps: false)
        }
    }
    /// What is seen: the layers on the paper. Clear paper stays clear.
    public func finished(_ i: Int, into out: UnsafeMutablePointer<Dot>, only: ((Layer) -> Bool)? = nil, paper isPaper: Bool = true) {
        blended(i, into: out, only: only)
        guard isPaper else { return }
        let b = grid.box(i)
        if let c = paper.colour {
            let under = c.dot(), one = Float16(1)
            for k in 0..<Side.count { let a = out[k]; out[k] = a + under * (one - a.w) }
        }
        if paper.relief > 0 {
            let f = Paper.field(paper.kind), s = Float(1 / paper.scale), g = Float(paper.relief)
            for y in 0..<b.height { for x in 0..<b.width {
                let k = y * Side.n + x, v = Paper.shade(f, Float(b.x0 + x) * s, Float(b.y0 + y) * s, g), d = SIMD4<Float>(out[k])
                var r = pointwiseMin(d * v, SIMD4<Float>(repeating: d.w)); r.w = d.w
                out[k] = Dot(r)
            } }
        }
    }
    /// The colour that is seen at a dot. `layer` asks only one layer.
    public func colour(at x: Int, _ y: Int, layer: Int? = nil) -> Tint? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let d: Dot
        if let layer { guard let l = self[layer], !l.isGroup else { return nil }; d = l.sheet[x, y] } else {
            let s = Scratch.take(); defer { Scratch.give(s) }
            var plain = self
            plain.paper.relief = 0
            plain.finished(y / Side.n * grid.cols + x / Side.n, into: s)
            d = s[y % Side.n * Side.n + x % Side.n]
        }
        guard d.w > 0.004 else { return nil }
        let f = SIMD4<Float>(d) / Float(d.w)
        return Tint(SIMD3(f.x, f.y, f.z))
    }
}

/// Rooms of one tile for in-between results, used again and again.
public enum Scratch {
    private struct Pool: @unchecked Sendable { var free: [UnsafeMutablePointer<Dot>] = [] }
    private static let pool = OSAllocatedUnfairLock(initialState: Pool())
    public static func take() -> UnsafeMutablePointer<Dot> {
        nonisolated(unsafe) let p = pool.withLockUnchecked { $0.free.popLast() }
        if let p { return p }
        let m = UnsafeMutableRawPointer.allocate(byteCount: Side.count * 8, alignment: 64).bindMemory(to: Dot.self, capacity: Side.count)
        m.initialize(repeating: Dot(repeating: 0), count: Side.count)
        return m
    }
    public static func give(_ p: UnsafeMutablePointer<Dot>) { pool.withLockUnchecked { if $0.free.count < 64 { $0.free.append(p) } else { UnsafeMutableRawPointer(p).deallocate() } } }
}
