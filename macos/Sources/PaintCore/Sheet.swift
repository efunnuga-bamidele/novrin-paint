import CoreGraphics
import Foundation

/// How a canvas is cut into tiles.
public struct Grid: Equatable, Sendable {
    public let width, height, cols, rows: Int
    public init(_ width: Int, _ height: Int) {
        self.width = width; self.height = height
        cols = (width + Side.n - 1) / Side.n; rows = (height + Side.n - 1) / Side.n
    }
    public var count: Int { cols * rows }
    public var box: Box { Box(0, 0, width, height) }
    /// The part of tile `i` that lies on the canvas.
    public func box(_ i: Int) -> Box { let x = i % cols * Side.n, y = i / cols * Side.n; return Box(x, y, min(x + Side.n, width), min(y + Side.n, height)) }
    /// The numbers of the tiles that a box touches.
    public func tiles(in b: Box) -> [Int] {
        let c = b.cut(box)
        guard !c.isEmpty else { return [] }
        let xs = c.x0 / Side.n...(c.x1 - 1) / Side.n
        return (c.y0 / Side.n...(c.y1 - 1) / Side.n).flatMap { y in xs.map { y * cols + $0 } }
    }
}

/// Whole dots, the end not included.
public struct Box: Equatable, Hashable, Sendable {
    public var x0, y0, x1, y1: Int
    public init(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) { self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1 }
    public static let none = Box(0, 0, 0, 0)
    public var isEmpty: Bool { x1 <= x0 || y1 <= y0 }
    public var width: Int { max(0, x1 - x0) }
    public var height: Int { max(0, y1 - y0) }
    public func contains(_ x: Int, _ y: Int) -> Bool { x >= x0 && x < x1 && y >= y0 && y < y1 }
    public func cut(_ o: Box) -> Box { Box(max(x0, o.x0), max(y0, o.y0), min(x1, o.x1), min(y1, o.y1)) }
    public func with(_ o: Box) -> Box { isEmpty ? o : o.isEmpty ? self : Box(min(x0, o.x0), min(y0, o.y0), max(x1, o.x1), max(y1, o.y1)) }
    public func grown(_ n: Int) -> Box { Box(x0 - n, y0 - n, x1 + n, y1 + n) }
    public var rect: CGRect { CGRect(x: x0, y: y0, width: width, height: height) }
    /// All dots that the places touch.
    public init(around p: [V], by r: Double = 0) {
        func whole(_ x: Double) -> Int { Int(x.within(-1e6, 1e6, 0)) }
        guard let f = p.first else { self = .none; return }
        var a = f, b = f
        for q in p { a = pointwiseMin(a, q); b = pointwiseMax(b, q) }
        self.init(whole((a.x - r).rounded(.down)), whole((a.y - r).rounded(.down)), whole((b.x + r).rounded(.up)), whole((b.y + r).rounded(.up)))
    }
}

public typealias V = SIMD2<Double>
public extension SIMD2<Double> {
    init(_ p: CGPoint) { self.init(Double(p.x), Double(p.y)) }
    var cg: CGPoint { CGPoint(x: x, y: y) }
    var length: Double { (x * x + y * y).squareRoot() }
    /// Turned by an angle, clockwise on the canvas, where y goes down.
    func turned(_ a: Double) -> V { let c = cos(a), s = sin(a); return V(x * c - y * s, x * s + y * c) }
    func dot(_ o: V) -> Double { x * o.x + y * o.y }
}

/// The tiles of one layer, one mask or one selection. nil is a tile where everything is `blank`.
public struct Sheet: Sendable {
    public let grid: Grid
    public let channels: Int
    /// What a missing tile stands for: 0, or 1 in masks that show everything.
    public let blank: Float16
    public internal(set) var tiles: [Tile?]

    public init(_ grid: Grid, channels: Int = 4, blank: Float16 = 0) {
        self.grid = grid; self.channels = channels; self.blank = blank
        tiles = Array(repeating: nil, count: grid.count)
    }
    public var isEmpty: Bool { tiles.allSatisfy { $0 == nil } }
    public func isSame(_ o: Sheet) -> Bool { grid == o.grid && zip(tiles, o.tiles).allSatisfy { $0 === $1 } }
    /// The numbers of the tiles that are not the same.
    public func difference(_ o: Sheet) -> [Int] { grid == o.grid && channels == o.channels ? tiles.indices.filter { tiles[$0] !== o.tiles[$0] } : Array(tiles.indices) }

    /// Reads one number of one dot. For single questions only.
    public subscript(x: Int, y: Int) -> Dot {
        guard x >= 0, y >= 0, x < grid.width, y < grid.height else { return Dot(repeating: 0) }
        guard let t = tiles[y / Side.n * grid.cols + x / Side.n] else { return Dot(repeating: blank) }
        let i = (y % Side.n) * Side.n + x % Side.n
        return channels == 4 ? t.readDots { $0[i] } : t.readValues { Dot(repeating: $0[i]) }
    }
    /// The smallest box around everything that is not blank.
    public var bounds: Box {
        var parts = [Box](repeating: .none, count: tiles.count)
        parts.withUnsafeMutableBufferPointer { b in
            let out = Free(b.baseAddress!)
            parallel(tiles.count) { i in
                guard let t = tiles[i] else { return }
                let c = channels, full = grid.box(i)
                var x0 = Side.n, y0 = Side.n, x1 = 0, y1 = 0
                t.readValues { p in
                    for y in 0..<full.height { for x in 0..<full.width where p[(y * Side.n + x) * c + c - 1] != blank { x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, y); y1 = max(y1, y + 1) } }
                }
                if x1 > x0 { out.p[i] = Box(full.x0 + x0, full.y0 + y0, full.x0 + x1, full.y0 + y1) }
            }
        }
        return parts.reduce(.none) { $0.with($1) }
    }

    /// New tiles for the ones named, each made by `body`, which gets the old content already copied in. Runs on all cores.
    /// What lies outside the canvas becomes blank, and tiles that are all blank become nil.
    mutating func change(_ which: [Int], _ store: Store, _ body: (_ tile: Int, _ box: Box, _ p: UnsafeMutablePointer<Float16>) -> Void) {
        guard !which.isEmpty else { return }
        var new = [Tile?](repeating: nil, count: which.count)
        let old = self
        new.withUnsafeMutableBufferPointer { b in
            let out = Free(b.baseAddress!)
            parallel(which.count) { k in
                let i = which[k], t = old.copy(i, store)
                body(i, old.grid.box(i), t.values)
                out.p[k] = old.closed(t, i)
            }
        }
        for (k, i) in which.enumerated() { tiles[i] = new[k] }
    }
    /// A tile that can be written, with the old content.
    func copy(_ i: Int, _ store: Store) -> Tile {
        let t = Tile(store, channels: channels, clear: tiles[i] == nil && blank == 0)
        if let o = tiles[i] { o.read { _ = memcpy(t.values, $0, t.bytes) } } else if blank != 0 { t.values.update(repeating: blank, count: Side.count * channels) }
        return t
    }
    /// Clears what lies outside the canvas, and publishes, or gives nil for a blank one.
    func closed(_ t: Tile, _ i: Int) -> Tile? {
        clip(t, i)
        return t.isAll(blank) ? nil : t.publish()
    }
    func clip(_ t: Tile, _ i: Int) {
        let b = grid.box(i), p = t.values, c = channels, n = Side.n
        if b.width < n { for y in 0..<n { (p + (y * n + b.width) * c).update(repeating: blank, count: (n - b.width) * c) } }
        if b.height < n { (p + b.height * n * c).update(repeating: blank, count: (n - b.height) * n * c) }
    }
    /// One value everywhere. Whole tiles are shared.
    mutating func fill(_ v: Dot, _ store: Store) {
        func make(_ i: Int) -> Tile {
            let t = Tile(store, channels: channels, clear: false)
            if channels == 4 { t.dots.update(repeating: v, count: Side.count) } else { t.values.update(repeating: v.w, count: Side.count) }
            clip(t, i)
            return t.publish()
        }
        if v == Dot(repeating: blank) { tiles = Array(repeating: nil, count: grid.count); return }
        var shared: Tile?
        for i in tiles.indices {
            let b = grid.box(i)
            if b.width == Side.n, b.height == Side.n { if shared == nil { shared = make(i) }; tiles[i] = shared } else { tiles[i] = make(i) }
        }
    }
    /// Copies a box into plain rows. Outside the canvas it is blank.
    func copy(_ b: Box, into out: UnsafeMutablePointer<Float16>) {
        let c = channels, n = Side.n, w = b.width
        out.update(repeating: blank, count: w * b.height * c)
        let ids = grid.tiles(in: b), o = Free(out)
        parallel(ids.count) { k in
            let i = ids[k]
            guard let t = tiles[i] else { return }
            let part = grid.box(i).cut(b), full = grid.box(i)
            t.readValues { p in
                for y in part.y0..<part.y1 { (o.p + ((y - b.y0) * w + part.x0 - b.x0) * c).update(from: p + ((y - full.y0) * n + part.x0 - full.x0) * c, count: part.width * c) }
            }
        }
    }
    /// The same dots on another canvas, moved by whole dots.
    public func moved(_ dx: Int, _ dy: Int, to g: Grid, _ store: Store) -> Sheet {
        var s = Sheet(g, channels: channels, blank: blank)
        if g == grid, dx == 0, dy == 0 { return self }
        // Whole tiles are only handed over
        if dx % Side.n == 0, dy % Side.n == 0 {
            var cut: [Int] = []
            for i in s.tiles.indices {
                let c = i % g.cols - dx / Side.n, r = i / g.cols - dy / Side.n
                guard c >= 0, r >= 0, c < grid.cols, r < grid.rows, let t = tiles[r * grid.cols + c] else { continue }
                s.tiles[i] = t
                if g.box(i).width < Side.n || g.box(i).height < Side.n { cut.append(i) }
            }
            s.change(cut, store) { _, _, _ in }
            return s
        }
        let from = self
        let c = channels, n = Side.n
        let touched = s.tiles.indices.filter { i in let b = g.box(i); return !from.grid.tiles(in: Box(b.x0 - dx, b.y0 - dy, b.x1 - dx, b.y1 - dy)).allSatisfy { from.tiles[$0] == nil } }
        s.change(touched, store) { _, b, p in
            for j in from.grid.tiles(in: Box(b.x0 - dx, b.y0 - dy, b.x1 - dx, b.y1 - dy)) {
                guard let t = from.tiles[j] else { continue }
                let f = from.grid.box(j), part = Box(f.x0 + dx, f.y0 + dy, f.x1 + dx, f.y1 + dy).cut(b)
                t.readValues { q in for y in part.y0..<part.y1 { (p + ((y - b.y0) * n + part.x0 - b.x0) * c).update(from: q + ((y - dy - f.y0) * n + part.x0 - dx - f.x0) * c, count: part.width * c) } }
            }
        }
        return s
    }
}
