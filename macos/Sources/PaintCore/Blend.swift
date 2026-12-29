import Foundation

public enum Blend: String, Codable, CaseIterable, Sendable {
    case normal, multiply, darken, colourBurn, screen, lighten, colourDodge, add, overlay, softLight, hardLight, difference, exclusion, hue, saturation, colour, luminosity

    public var title: String {
        switch self {
        case .normal: "Normal"; case .multiply: "Multiply"; case .darken: "Darken"; case .colourBurn: "Colour burn"; case .screen: "Screen"; case .lighten: "Lighten"
        case .colourDodge: "Colour dodge"; case .add: "Add"; case .overlay: "Overlay"; case .softLight: "Soft light"; case .hardLight: "Hard light"
        case .difference: "Difference"; case .exclusion: "Exclusion"; case .hue: "Hue"; case .saturation: "Saturation"; case .colour: "Colour"; case .luminosity: "Luminosity"
        }
    }

    typealias F = SIMD4<Float>
    /// The rule for one dot: below and above without their cover, w unused.
    @inline(__always) func mix(_ b: F, _ s: F) -> F {
        let one = F(repeating: 1), two = F(repeating: 2), half = F(repeating: 0.5)
        switch self {
        case .normal: return s
        case .multiply: return b * s
        case .screen: return b + s - b * s
        case .darken: return pointwiseMin(b, s)
        case .lighten: return pointwiseMax(b, s)
        case .overlay: return (two * b * s).replacing(with: one - two * (one - b) * (one - s), where: b .> half)
        case .hardLight: return (two * b * s).replacing(with: one - two * (one - b) * (one - s), where: s .> half)
        case .difference: let d = b - s; return pointwiseMax(d, -d)
        case .exclusion: return b + s - two * b * s
        case .add: return pointwiseMin(b + s, one)
        case .colourDodge:
            var r = pointwiseMin(one, b / pointwiseMax(one - s, F(repeating: 1e-6)))
            r.replace(with: one, where: s .>= one)
            r.replace(with: 0, where: b .<= F(repeating: 0))
            return r
        case .colourBurn:
            var r = one - pointwiseMin(one, (one - b) / pointwiseMax(s, F(repeating: 1e-6)))
            r.replace(with: 0, where: s .<= F(repeating: 0))
            r.replace(with: one, where: b .>= one)
            return r
        case .softLight:
            let four = F(repeating: 4), low = ((F(repeating: 16) * b - F(repeating: 12)) * b + four) * b
            let d = b.squareRoot().replacing(with: low, where: b .<= F(repeating: 0.25))
            return (b - (one - two * s) * b * (one - b)).replacing(with: b + (two * s - one) * (d - b), where: s .> half)
        case .hue: return Self.light(Self.rich(s, Self.richness(b)), Self.lightness(b))
        case .saturation: return Self.light(Self.rich(b, Self.richness(s)), Self.lightness(b))
        case .colour: return Self.light(s, Self.lightness(b))
        case .luminosity: return Self.light(b, Self.lightness(s))
        }
    }
    @inline(__always) static func lightness(_ c: F) -> Float { 0.3 * c.x + 0.59 * c.y + 0.11 * c.z }
    @inline(__always) static func richness(_ c: F) -> Float { max(c.x, c.y, c.z) - min(c.x, c.y, c.z) }
    @inline(__always) static func light(_ c: F, _ l: Float) -> F {
        let d = l - lightness(c)
        var r = F(c.x + d, c.y + d, c.z + d, 0)
        let m = lightness(r), n = min(r.x, r.y, r.z), x = max(r.x, r.y, r.z), g = F(repeating: m)
        if n < 0 { r = g + (r - g) * (m / (m - n)) }
        if x > 1 { r = g + (r - g) * ((1 - m) / (x - m)) }
        return r
    }
    @inline(__always) static func rich(_ c: F, _ s: Float) -> F {
        let n = min(c.x, c.y, c.z), x = max(c.x, c.y, c.z)
        return x > n ? (c - F(repeating: n)) * (s / (x - n)) : F(repeating: 0)
    }
}

enum Lay {
    typealias F = SIMD4<Float>
    /// Lays `s` onto `d`. `keeps` leaves the cover of `d` as it is: for clipped layers.
    static func onto(_ d: UnsafeMutablePointer<Dot>, _ s: UnsafePointer<Dot>, _ blend: Blend, strength: Float, mask: UnsafePointer<Float16>?, keeps: Bool) {
        let n = Side.count
        if blend == .normal, !keeps {
            let one = Float16(1)
            if let mask {
                let k = Float16(strength)
                for i in 0..<n { let a = s[i] * (k * mask[i]); d[i] = a + d[i] * (one - a.w) }
            } else if strength >= 1 {
                for i in 0..<n { let a = s[i]; d[i] = a + d[i] * (one - a.w) }
            } else {
                let k = Float16(strength)
                for i in 0..<n { let a = s[i] * k; d[i] = a + d[i] * (one - a.w) }
            }
            return
        }
        // One loop for each rule, so that it is not chosen again for every dot
        @inline(__always) func run(_ rule: (F, F) -> F) {
            for i in 0..<n {
                var a = F(s[i]) * strength
                if let mask { a *= Float(mask[i]) }
                if a.w <= 0 { continue }
                let b = F(d[i])
                d[i] = Dot(over(b, a, keeps: keeps, rule))
            }
        }
        switch blend {
        case .normal: run { Blend.normal.mix($0, $1) }
        case .multiply: run { Blend.multiply.mix($0, $1) }
        case .screen: run { Blend.screen.mix($0, $1) }
        case .overlay: run { Blend.overlay.mix($0, $1) }
        case .add: run { Blend.add.mix($0, $1) }
        case .softLight: run { Blend.softLight.mix($0, $1) }
        default: run { blend.mix($0, $1) }
        }
    }
    /// The rule of the W3C: b below, s above, both multiplied with their cover.
    @inline(__always) static func over(_ b: F, _ s: F, keeps: Bool, _ rule: (F, F) -> F) -> F {
        let zero = F(repeating: 0), one = F(repeating: 1)
        let cb = b.w > 0 ? pointwiseMin(b / b.w, one) : zero, cs = pointwiseMin(s / s.w, one)
        let m = pointwiseMax(pointwiseMin(rule(cb, cs), one), zero)
        var r = keeps ? m * (s.w * b.w) + b * (1 - s.w) : s * (1 - b.w) + m * (s.w * b.w) + b * (1 - s.w)
        r.w = keeps ? b.w : s.w + b.w - s.w * b.w
        return pointwiseMin(r, one)
    }
}
