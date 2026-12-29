import Foundation

/// Helps the hand: straight lines, circles, vanishing points, and several brushes at once.
public struct Guide: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case none, line, circle, perspective }
    public enum Mirror: String, Codable, CaseIterable, Sendable { case none, across, down, both, turned }
    public var kind = Kind.none
    /// Places in parts of the canvas, so they stay right when it is cut.
    public var points: [Place] = []
    public var mirror = Mirror.none
    public var centre = Place(0.5, 0.5)
    /// How often it is turned, and whether each part is mirrored too.
    public var times = 6, isMirrored = false
    public init() {}

    public struct Place: Codable, Equatable, Sendable {
        public var x, y: Double
        public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
        var checked: Place { Place(x.within(-20, 20, 0.5), y.within(-20, 20, 0.5)) }
    }
    var checked: Guide {
        var g = self
        g.points = points.prefix(3).map(\.checked); g.centre = centre.checked; g.times = min(max(times, 2), 16)
        let need = Self.standard(kind).count
        if kind == .perspective ? g.points.isEmpty : g.points.count < need { g.points = Self.standard(kind) }
        return g
    }
    public static func standard(_ k: Kind) -> [Place] {
        switch k { case .none: []; case .line: [Place(0.2, 0.65), Place(0.8, 0.35)]; case .circle: [Place(0.5, 0.5)]; case .perspective: [Place(0.1, 0.4), Place(0.9, 0.4)] }
    }

    /// Holds one stroke on its line.
    struct Rail: Sendable {
        enum Way: Sendable { case free, line(V, V), circle(V, Double), wait(V, [V]) }
        var way: Way
        init(_ g: Guide, _ size: V, from p: V) {
            let at = g.points.map { V($0.x, $0.y) * size }
            switch g.kind {
            case .none: way = .free
            case .line where at.count > 1 && (at[1] - at[0]).length > 1e-6: way = .line(p, (at[1] - at[0]) / (at[1] - at[0]).length)
            case .circle where !at.isEmpty: way = .circle(at[0], (p - at[0]).length)
            case .perspective where !at.isEmpty: way = .wait(p, at)
            default: way = .free
            }
        }
        /// nil: not known yet which way the stroke wants to go.
        mutating func place(_ p: V, _ near: Double) -> V? {
            switch way {
            case .free: return p
            case .line(let a, let d): return a + d * (p - a).dot(d)
            case .circle(let c, let r): let v = p - c, l = v.length; return l < 1e-9 ? c + V(r, 0) : c + v * (r / l)
            case .wait(let a, let to):
                let v = p - a
                guard v.length >= near else { return nil }
                // Towards the points, or upright when there are one or two, or level with one
                var ways = to.map { $0 - a }.filter { $0.length > 1 }
                if to.count < 3 { ways.append(V(0, 1)) }
                if to.count < 2 { ways.append(V(1, 0)) }
                let best = ways.map { $0 / $0.length }.max { abs($0.dot(v)) < abs($1.dot(v)) } ?? V(1, 0)
                way = .line(a, best)
                return place(p, near)
            }
        }
    }

    /// How each copy of a stroke lies: turned by an angle around the middle, and mirrored before.
    public struct Copy: Equatable, Sendable {
        public let turn: Double, isMirrored: Bool, centre: V
        public func of(_ p: V) -> V { var v = p - centre; if isMirrored { v.x = -v.x }; return centre + (turn == 0 ? v : v.turned(turn)) }
        func of(way d: V) -> V { let v = isMirrored ? V(-d.x, d.y) : d; return turn == 0 ? v : v.turned(turn) }
        func of(angle a: Double) -> Double { (isMirrored ? .pi - a : a) + turn }
    }
    public func copies(_ size: V) -> [Copy] {
        let c = V(centre.x, centre.y) * size
        func one(_ t: Double, _ m: Bool) -> Copy { Copy(turn: t, isMirrored: m, centre: c) }
        switch mirror {
        case .none: return [one(0, false)]
        case .across: return [one(0, false), one(0, true)]
        case .down: return [one(0, false), one(.pi, true)]
        case .both: return [one(0, false), one(0, true), one(.pi, true), one(.pi, false)]
        case .turned: return (0..<times).flatMap { i in let t = Double(i) / Double(times) * 2 * .pi; return isMirrored ? [one(t, false), one(t, true)] : [one(t, false)] }
        }
    }
}
