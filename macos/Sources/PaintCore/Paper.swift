import Foundation

/// Numbers that look like chance but are always the same.
struct Dice: Sendable {
    private var s: UInt64
    init(_ seed: UInt64) { s = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func roll() -> UInt64 {
        s = s &+ 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// 0 up to 1.
    mutating func next() -> Float { Float(roll() >> 40) / Float(1 << 24) }
}

/// What the picture is painted on. The height guides the brushes; it can be shown as a light relief.
public struct Paper: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case smooth, drawing, watercolour, canvas, laid
        public var title: String { switch self { case .smooth: "Smooth"; case .drawing: "Drawing paper"; case .watercolour: "Watercolour paper"; case .canvas: "Canvas"; case .laid: "Laid paper" } }
    }
    public var kind = Kind.drawing
    /// 1 is the size it was made for.
    public var scale = 1.0
    /// nil is clear.
    public var colour: Tint? = .white
    /// How much of the relief is seen, 0 to 1.
    public var relief = 0.0
    public init() {}
    public init(_ kind: Kind, colour: Tint? = .white, relief: Double = 0, scale: Double = 1) { self.kind = kind; self.colour = colour; self.relief = relief; self.scale = scale }
    var checked: Paper { var p = self; p.scale = p.scale.within(0.25, 4, 1); p.relief = p.relief.within(0, 1, 0); return p }

    static let side = 512
    /// Heights from 0 to 1, spread evenly, repeating without a seam.
    final class Field: @unchecked Sendable {
        let v: UnsafeMutablePointer<Float>
        init(_ a: [Float]) { v = .allocate(capacity: a.count); v.initialize(from: a, count: a.count) }
        @inline(__always) func at(_ x: Float, _ y: Float) -> Float {
            let m = Paper.side - 1, fx = x.rounded(.down), fy = y.rounded(.down), tx = x - fx, ty = y - fy
            let x0 = Int(fx) & m, y0 = Int(fy) & m, x1 = (x0 + 1) & m, y1 = (y0 + 1) & m, s = Paper.side
            let a = v[y0 * s + x0], b = v[y0 * s + x1], c = v[y1 * s + x0], d = v[y1 * s + x1]
            return (a + (b - a) * tx) * (1 - ty) + (c + (d - c) * tx) * ty
        }
    }
    private static let fields: [Kind: Field] = Dictionary(uniqueKeysWithValues: Kind.allCases.map { ($0, make($0)) })
    static func field(_ k: Kind) -> Field { fields[k]! }
    /// Slow clouds, for uneven edges and blots.
    static let clouds = Field(even(noise([(8, 1), (16, 0.6), (32, 0.4), (64, 0.25), (128, 0.12)], 77)))

    /// Smooth noise from grids that repeat, added up.
    private static func noise(_ parts: [(cells: Int, weight: Float)], _ seed: UInt64, stretch: (Int, Int) = (1, 1)) -> [Float] {
        let n = side
        var out = [Float](repeating: 0, count: n * n)
        for (k, part) in parts.enumerated() {
            let cx = part.cells / stretch.0, cy = part.cells / stretch.1
            var dice = Dice(seed &+ UInt64(k) &* 1013)
            let g = (0..<cx * cy).map { _ in dice.next() * 2 - 1 }
            func curve(_ a: Float, _ b: Float, _ c: Float, _ d: Float, _ t: Float) -> Float { b + 0.5 * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a))) }
            for y in 0..<n {
                let fy = Float(y) * Float(cy) / Float(n), y1 = Int(fy), ty = fy - Float(y1)
                for x in 0..<n {
                    let fx = Float(x) * Float(cx) / Float(n), x1 = Int(fx), tx = fx - Float(x1)
                    func row(_ j: Int) -> Float { let r = ((y1 + j + cy) % cy) * cx; return curve(g[r + (x1 - 1 + cx) % cx], g[r + x1], g[r + (x1 + 1) % cx], g[r + (x1 + 2) % cx], tx) }
                    out[y * n + x] += part.weight * curve(row(-1), row(0), row(1), row(2), ty)
                }
            }
        }
        return out
    }
    /// The same order, but every height as often as any other.
    private static func even(_ v: [Float]) -> [Float] {
        var out = v
        for (rank, i) in v.indices.sorted(by: { (v[$0], $0) < (v[$1], $1) }).enumerated() { out[i] = Float(rank) / Float(v.count - 1) }
        return out
    }
    private static func make(_ k: Kind) -> Field {
        let n = side
        switch k {
        case .smooth: return Field(even(noise([(512, 1), (256, 0.6)], 3)))
        case .drawing: return Field(even(noise([(64, 0.25), (128, 0.6), (256, 0.9), (512, 0.75)], 5)))
        case .watercolour: return Field(even(noise([(32, 0.5), (64, 1), (128, 0.55), (256, 0.4), (512, 0.35)], 9)))
        case .laid:
            var v = noise([(128, 0.4), (256, 0.6), (512, 0.5)], 13)
            for y in 0..<n { for x in 0..<n { v[y * n + x] += 0.8 * cos(Float(y) * 2 * .pi / 8) + (x % 128 < 3 ? 0.7 : 0) } }
            return Field(even(v))
        case .canvas:
            // Threads over and under each other, eight dots wide
            let uneven = noise([(16, 0.5), (64, 0.5), (256, 0.5), (512, 0.5)], 21)
            var v = [Float](repeating: 0, count: n * n)
            let w = 8
            for y in 0..<n { for x in 0..<n {
                let a = (Float(x % w) + 0.5) / Float(w) * 2 - 1, b = (Float(y % w) + 0.5) / Float(w) * 2 - 1
                let isUp = (x / w + y / w) % 2 == 0
                let across = isUp ? a : b, along = isUp ? b : a
                v[y * n + x] = (1 - across * across).squareRoot() * 0.9 + 0.5 * (1 - along * along) + 0.35 * uneven[y * n + x]
            } }
            return Field(even(v))
        }
    }
    /// How light the relief makes a dot: around 1.
    static func shade(_ f: Field, _ x: Float, _ y: Float, _ strength: Float) -> Float { 1 + strength * 0.35 * max(-0.6, min(0.35, f.at(x, y) - f.at(x + 1.2, y + 1.2))) }
}

extension Double {
    /// Brought into the range; `other` when it is no number.
    func within(_ a: Double, _ b: Double, _ other: Double) -> Double { isFinite ? Swift.min(Swift.max(self, a), b) : other }
}
