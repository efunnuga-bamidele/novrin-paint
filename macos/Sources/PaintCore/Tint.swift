import Foundation

/// A colour as the painting keeps it: 0 to 1 on the eye's scale, in the colours of its painting.
public struct Tint: Codable, Hashable, Sendable {
    public var r, g, b: Double
    public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r.within(0, 1, 0); self.g = g.within(0, 1, 0); self.b = b.within(0, 1, 0) }
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(Double.self, forKey: .r), try c.decode(Double.self, forKey: .g), try c.decode(Double.self, forKey: .b))
    }
    public static let white = Tint(1, 1, 1), black = Tint(0, 0, 0)
    public init(hex: UInt32) { self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255) }
    /// `FF8800`, `#ff8800` or `#f80`.
    public init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, s.allSatisfy(\.isHexDigit), let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }
    public var hex: String { String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded())) }

    /// Hue 0 to 1, saturation, brightness.
    public init(hue: Double, _ s: Double, _ v: Double) {
        let h = (hue - hue.rounded(.down)) * 6
        func f(_ n: Double) -> Double { let k = (n + h).truncatingRemainder(dividingBy: 6); return v - v * s * max(0, min(k, 4 - k, 1)) }
        self.init(f(5), f(3), f(1))
    }
    public var hsb: (h: Double, s: Double, b: Double) {
        let x = max(r, g, b), n = min(r, g, b), d = x - n
        guard d > 0 else { return (0, 0, x) }
        let h = x == r ? (g - b) / d : x == g ? 2 + (b - r) / d : 4 + (r - g) / d
        return ((h < 0 ? h + 6 : h) / 6, d / x, x)
    }
    var f: SIMD3<Float> { SIMD3(Float(r), Float(g), Float(b)) }
    init(_ f: SIMD3<Float>) { self.init(Double(f.x), Double(f.y), Double(f.z)) }
    func dot(_ a: Float = 1) -> Dot { let c = f * a; return Dot(Float16(c.x), Float16(c.y), Float16(c.z), Float16(a)) }
    /// The other colours of this one on paint: blue and yellow give green.
    public func mixed(with o: Tint, _ amount: Double) -> Tint { Tint(Pigment.mix(f, o.f, Float(amount.within(0, 1, 0)))) }
}

/// Mixing like paint. A colour is spread over eight bands of light; the bands are mixed by their weighted geometric mean, because
/// two paints each swallow their part of the light.
enum Pigment {
    typealias Bands = SIMD8<Float>
    // How much red, green and blue light each band has, from violet to deep red. In each band they add up to one, so white stays white.
    // The soft borders are what makes blue and yellow green: both throw back some of the light in the middle.
    private static let blue = Bands(1.0, 0.985, 0.90, 0.42, 0.09, 0.02, 0.01, 0.005)
    private static let green = Bands(0.0, 0.01, 0.09, 0.56, 0.86, 0.42, 0.04, 0.005)
    private static let red = Bands(repeating: 1) - blue - green
    /// Turns bands back into red, green and blue so that a colour that was only spread comes back as it was.
    private static let back: (r: Bands, g: Bands, b: Bands) = {
        // The smallest numbers that do it: B (Bᵀ B)⁻¹
        let c = [red, green, blue]
        func dot(_ a: Bands, _ b: Bands) -> Double { (0..<8).reduce(0) { $0 + Double(a[$1]) * Double(b[$1]) } }
        let m = c.map { a in c.map { dot(a, $0) } }
        let d = m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0]) + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
        func inverse(_ i: Int, _ j: Int) -> Double {
            let a = (j + 1) % 3, b = (j + 2) % 3, p = (i + 1) % 3, q = (i + 2) % 3
            return (m[a][p] * m[b][q] - m[a][q] * m[b][p]) / d
        }
        let r = (0..<3).map { i in (0..<3).reduce(Bands(repeating: 0)) { $0 + c[$1] * Float(inverse(i, $1)) } }
        return (r[0], r[1], r[2])
    }()
    @inline(__always) private static func linear(_ x: Float) -> Float { x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4) }
    @inline(__always) private static func curved(_ x: Float) -> Float { x <= 0.0031308 ? x * 12.92 : 1.055 * powf(x, 1 / 2.4) - 0.055 }
    private static func bands(_ c: SIMD3<Float>) -> Bands {
        let r = red * linear(c.x), g = green * linear(c.y), b = blue * linear(c.z)
        return pointwiseMax(r + g + b, Bands(repeating: 0.004))
    }
    static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> {
        if t <= 0 || a == b { return a }
        if t >= 1 { return b }
        let x = bands(a), y = bands(b)
        var m = Bands()
        for i in 0..<8 { m[i] = expf(logf(x[i]) * (1 - t) + logf(y[i]) * t) }
        // What the bands cannot say about the two colours is mixed plainly, so that both ends are exact
        func rest(_ c: SIMD3<Float>, _ s: Bands) -> SIMD3<Float> { SIMD3(linear(c.x), linear(c.y), linear(c.z)) - out(s) }
        let r = out(m) + rest(a, x) * (1 - t) + rest(b, y) * t
        return SIMD3(curved(min(max(r.x, 0), 1)), curved(min(max(r.y, 0), 1)), curved(min(max(r.z, 0), 1)))
    }
    private static func out(_ s: Bands) -> SIMD3<Float> { SIMD3((s * back.r).sum(), (s * back.g).sum(), (s * back.b).sum()) }
}
