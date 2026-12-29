import Foundation

/// One moment of the hand.
public struct Touch: Equatable, Sendable {
    public var p: V
    /// 0 to 1. Only looked at when it comes from a pen.
    public var pressure = 1.0
    /// How far a pen leans over: 0 upright, 1 flat, to the right and down.
    public var tilt = V(0, 0)
    /// Degrees a pen is turned around itself.
    public var turn = 0.0
    public var time = 0.0
    public var isPen = false
    /// Points on the screen for one dot, so that "fast" means the same at every zoom.
    public var zoom = 1.0
    public init(_ p: V, time: Double, pressure: Double = 1, tilt: V = V(0, 0), turn: Double = 0, isPen: Bool = false, zoom: Double = 1) {
        self.p = p; self.time = time; self.pressure = pressure; self.tilt = tilt; self.turn = turn; self.isPen = isPen; self.zoom = zoom
    }
}

/// One setting down of the brush.
struct Step: Equatable, Sendable {
    var p: V
    /// Half the width.
    var r: Double
    /// 0 to 1, from the pen or the speed.
    var press: Double
    var flow: Double
    /// Of the broad side of the tip.
    var angle: Double
    var way: V
    /// The distance from the start of the stroke.
    var along: Double
}

/// Makes steps of the moments of a hand. The steps depend only on the moments, never on how many come at once.
struct Hand {
    private struct Knot { var p: V, press: Double, tilt: V, turn: Double
        static func mix(_ a: Knot, _ b: Knot, _ t: Double) -> Knot { Knot(p: a.p + (b.p - a.p) * t, press: a.press + (b.press - a.press) * t, tilt: a.tilt + (b.tilt - a.tilt) * t, turn: a.turn + (b.turn - a.turn) * t) }
    }
    let brush: Brush
    private var rail: Guide.Rail
    private var last: Touch?, calm = V(0, 0), press = 0.0, travelled = 0.0, idle = 0.0
    private var before: Knot?, newest: Knot?
    /// Where the walk along the curve is.
    private var at: Knot?, left = 0.0, along = 0.0, way = V(1, 0), hasWay = false, angle: Double?, hasStep = false
    private(set) var steps: [Step] = []

    init(_ brush: Brush, _ guide: Guide, size: V, from p: V) { self.brush = brush; rail = Guide.Rail(guide, size, from: p) }

    mutating func take() -> [Step] { defer { steps = [] }; return steps }

    mutating func add(_ t: Touch) {
        guard t.p.x.isFinite, t.p.y.isFinite, abs(t.p.x) < 1e6, abs(t.p.y) < 1e6 else { return }
        var t = t
        // Drivers of tablets have sent worse
        t.pressure = t.pressure.within(0, 1, 1); t.turn = t.turn.within(-3600, 3600, 0); t.zoom = t.zoom.within(0.001, 1000, 1)
        t.tilt = V(t.tilt.x.within(-1, 1, 0), t.tilt.y.within(-1, 1, 0)); t.time = t.time.isFinite ? t.time : last?.time ?? 0
        guard let old = last else {
            last = t
            calm = t.p
            press = t.isPen ? t.pressure.within(0, 1, 1) : 0.45
            newest = Knot(p: t.p, press: press, tilt: t.tilt, turn: t.turn)
            return
        }
        guard let p = rail.place(t.p, 8 / max(t.zoom, 0.01)) else { return }
        t.p = p
        let dt = min(max(t.time - old.time, 0), 0.1), moved = (t.p - old.p).length
        travelled += moved
        if t.isPen { press = t.pressure.within(0, 1, 1) } else if dt > 0 {
            let v = moved * t.zoom / dt, x = min(max((v - 120) / 2600, 0), 1)
            // The first bit of a line grows, as when a hand comes down
            let start = min(1, 0.45 + 0.55 * travelled / max(brush.size * 1.2, 1))
            let goal = (1 - brush.speed * x * (2 - x)) * start
            press += (goal - press) * (1 - exp(-dt / 0.035))
        }
        last = t
        let slow = brush.steady * 0.25
        calm += (t.p - calm) * (slow > 0 ? 1 - exp(-dt / slow) : 1)
        rest(dt)
        knot(calm, t)
    }
    mutating func finish() {
        guard let t = last else { return }
        // The brush arrives where the hand is
        if (t.p - calm).length > 0.01 { knot(t.p, t) }
        if let a = newest {
            if at == nil { begin(a) } else { line(to: a) }
        }
        last = nil
    }

    private mutating func knot(_ p: V, _ t: Touch) {
        guard let a = newest, (p - a.p).length > 0.02 else { return }
        let k = Knot(p: p, press: press, tilt: t.tilt, turn: t.turn)
        defer { before = a; newest = k }
        let middle = Knot.mix(a, k, 0.5)
        guard before != nil, let start = at else {
            let d = k.p - a.p
            way = d / d.length; hasWay = true
            begin(a)
            return line(to: middle)
        }
        // A curve through the middles, pulled by the place between them
        let n = min(max(Int((middle.p - start.p).length / max(1, brush.size * 0.06)), 3), 48)
        for i in 1...n { let u = Double(i) / Double(n); line(to: Knot.mix(Knot.mix(start, a, u), Knot.mix(a, middle, u), u)) }
    }
    private mutating func begin(_ a: Knot) { guard at == nil else { return }; at = a; put(a) }

    /// An airbrush goes on spraying while the hand rests.
    private mutating func rest(_ dt: Double) {
        guard brush.kind == .air, let a = at ?? newest else { return }
        idle = (calm - a.p).length < gap(brush.size / 2) * 2 ? idle + dt : 0
        while idle > 1.0 / 60 { idle -= 1.0 / 60; begin(a); var k = a; k.press = press; put(k) }
    }
    private func gap(_ r: Double) -> Double {
        let thin = r * brush.roundness
        return switch brush.kind.way {
        case .distance: brush.roundness > 0.95 ? max(0.6, r * 0.25) : max(0.5, thin * 0.12)
        case .flow: brush.kind == .air ? max(0.7, r * 0.1) : max(0.45, thin * 0.16)
        case .bristles: max(0.8, min(r * 0.14, thin * 0.8))
        case .smudge: max(1, r * 0.1)
        }
    }
    private mutating func line(to b: Knot) {
        guard var a = at else { return }
        var d = b.p - a.p, l = d.length
        guard l > 1e-9 else { return }
        let goal = d / l
        way = goal; hasWay = true
        while l >= left, left > 0 {
            a = Knot.mix(a, b, left / l)
            along += left
            put(a)
            d = b.p - a.p; l = d.length
        }
        left -= l
        along += l
        at = b
    }
    private mutating func put(_ k: Knot) {
        let press = k.press.within(0, 1, 1), lean = min(k.tilt.length, 1)
        // Up to a normal way of holding a pen nothing changes; flatter, the side of the tip comes down
        let side = brush.tiltSize * max(0, min(1, (lean - 0.35) / 0.5))
        var r = brush.size / 2 * (1 - brush.pressureSize * (1 - press)) * (1 + side * 6)
        r = max(r, 0.3)
        let flow = (1 - brush.pressureFlow * (1 - press)) / (1 + side * 1.2)
        var a = brush.angle * .pi / 180 + k.turn * .pi / 180
        if brush.follows { a += atan2(way.y, way.x) + .pi / 2 }
        if side > 0, brush.roundness > 0.95 { a = atan2(k.tilt.y, k.tilt.x) }
        // The tip turns with a little delay, so corners do not tear
        if brush.follows, let old = angle {
            var d = (a - old).truncatingRemainder(dividingBy: .pi)
            if d > .pi / 2 { d -= .pi } else if d < -.pi / 2 { d += .pi }
            a = old + d * 0.35
        }
        angle = a
        steps.append(Step(p: k.p, r: r, press: press, flow: flow, angle: a, way: way, along: along))
        left = gap(r)
        hasStep = true
    }
}
