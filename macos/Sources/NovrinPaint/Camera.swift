import Foundation
import PaintCore

/// How the view looks at the canvas: moved, zoomed, turned and mirrored. The painting itself stays as it is.
struct Camera: Equatable, Sendable {
    /// The dot that is seen in the middle of the view.
    var middle = V(0, 0)
    /// Points on the screen for one dot.
    var zoom = 1.0
    var angle = 0.0, isMirrored = false
    /// The view, in points.
    var size = V(1, 1)
    static let least = 0.01, most = 64.0

    func way(toView d: V) -> V { (isMirrored ? V(-d.x, d.y) : d).turned(angle) }
    func way(toCanvas d: V) -> V { let v = d.turned(-angle); return isMirrored ? V(-v.x, v.y) : v }
    func toView(_ p: V) -> V { size / 2 + way(toView: (p - middle) * zoom) }
    func toCanvas(_ q: V) -> V { middle + way(toCanvas: q - size / 2) / zoom }

    /// Changes the look so that the dot under `q` stays where it is.
    private mutating func keep(_ q: V, _ change: (inout Camera) -> Void) { let p = toCanvas(q); change(&self); middle += p - toCanvas(q) }
    mutating func zoom(to z: Double, at q: V) { guard z.isFinite else { return }; keep(q) { $0.zoom = min(max(z, Self.least), Self.most) } }
    mutating func turn(to a: Double, at q: V) { guard a.isFinite else { return }; keep(q) { $0.angle = a.truncatingRemainder(dividingBy: 2 * .pi) } }
    /// Mirrored as in a looking glass: left and right on the screen change places.
    mutating func mirror() { isMirrored.toggle(); angle = -angle }
    mutating func move(by d: V) { middle -= way(toCanvas: d) / zoom }
    /// The canvas can never be lost out of the window.
    mutating func hold(_ w: Int, _ h: Int) { middle = V(min(max(middle.x, 0), Double(w)), min(max(middle.y, 0), Double(h))) }
    func fitting(_ w: Int, _ h: Int, margin: Double = 28) -> Camera {
        var c = self
        c.middle = V(Double(w), Double(h)) / 2
        let a = abs(cos(angle)), b = abs(sin(angle)), x = Double(w) * a + Double(h) * b, y = Double(w) * b + Double(h) * a
        c.zoom = min(max(min(max(size.x - margin * 2, 20) / x, max(size.y - margin * 2, 20) / y), Self.least), 8)
        return c
    }
    /// All dots that can be seen.
    var sees: Box { Box(around: [V(0, 0), V(size.x, 0), size, V(0, size.y)].map(toCanvas), by: 1) }
    /// Halved how often, so that there is at least one dot of the smaller picture for each dot of the screen.
    func level(_ backing: Double) -> Int { let s = zoom * backing; return s >= 1 ? 0 : min(7, Int(log2(1 / s) + 1e-9)) }
}
