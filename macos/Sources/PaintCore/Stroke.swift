import Foundation

/// One stroke while it is painted: from the hand to new tiles of a layer. Used by one thread at a time; it spreads its work itself.
public final class Stroke {
    typealias F = SIMD4<Float>
    let brush: Brush, colour: SIMD3<Float>, sheet: Sheet, selection: Sheet?, keepsClear: Bool, paper: Paper, store: Store, erases: Bool
    private let grid: Grid, copies: [Guide.Copy]
    private var hand: Hand, isStarted = false
    private var lastSteps: [Step?], tufts: [Tuft?], patches: [Patch?], dice: Dice

    /// What the stroke has left on a tile so far, before it is laid onto the layer.
    final class Wet {
        /// Cover, or for the way of distance how many dots inside the stroke.
        let a: UnsafeMutablePointer<Float16>
        /// Only for bristles: their colours.
        let c: UnsafeMutablePointer<Dot>?
        /// The height of the paper here.
        let h: UnsafeMutablePointer<Float16>?
        init(_ start: Float16, colours: Bool, height: Bool) {
            a = .allocate(capacity: Side.count); a.initialize(repeating: start, count: Side.count)
            c = colours ? .allocate(capacity: Side.count) : nil; c?.initialize(repeating: Dot(repeating: 0), count: Side.count)
            h = height ? .allocate(capacity: Side.count) : nil
        }
        deinit { a.deallocate(); c?.deallocate(); h?.deallocate() }
    }
    private var wet: [Wet?]
    /// The new tiles. They still change, so only this thread may look at them.
    private var results: [Tile?]
    private var dirty = Set<Int>()
    public private(set) var touched = Set<Int>()

    /// nil when the picture has nothing to paint on.
    public init?(_ picture: Picture, _ brush: Brush, _ colour: Tint, _ store: Store, erases: Bool = false, at p: V) {
        guard let s = picture.target, let l = picture[picture.active] else { return nil }
        let b = brush.checked, size = V(Double(picture.width), Double(picture.height))
        if b.kind == .smudge, s.channels == 1 { return nil }
        self.brush = b; self.colour = colour.f; sheet = s; selection = picture.selection; paper = picture.paper.checked; self.store = store
        keepsClear = l.keepsClear && !picture.isOnMask
        self.erases = erases || b.kind == .rubber
        grid = s.grid
        copies = picture.guide.copies(size)
        hand = Hand(b, picture.guide, size: size, from: p)
        lastSteps = Array(repeating: nil, count: copies.count)
        tufts = Array(repeating: nil, count: copies.count)
        patches = Array(repeating: nil, count: copies.count)
        dice = Dice(p.x.bitPattern &* 31 &+ p.y.bitPattern)
        wet = Array(repeating: nil, count: grid.count)
        results = Array(repeating: nil, count: grid.count)
    }

    /// Paints what new moments of the hand add. Returns the tiles that look different now.
    @discardableResult public func add(_ t: [Touch]) -> [Int] { t.forEach { hand.add($0) }; return paint(hand.take()) }
    /// The end of the stroke: the last bit is painted, and the tiles are ready.
    @discardableResult public func finish() -> [Int] {
        hand.finish()
        let d = paint(hand.take())
        return d
    }
    /// The sheet with the stroke on it. `isFinal` hands over the tiles themselves; before that they are copied, because they still change.
    public func laid(isFinal: Bool) -> Sheet {
        var s = sheet
        let ids = touched.sorted()
        var new = [Tile?](repeating: nil, count: ids.count)
        new.withUnsafeMutableBufferPointer { b in
            let out = Free(b.baseAddress!), all = Free(UnsafeMutablePointer(mutating: results.withUnsafeBufferPointer { $0.baseAddress! }))
            parallel(ids.count) { k in
                guard let t = all.p[ids[k]] else { return }
                if isFinal { out.p[k] = sheet.closed(t, ids[k]); return }
                let c = Tile(store, channels: t.channels, clear: false)
                memcpy(c.values, t.values, t.bytes)
                out.p[k] = sheet.closed(c, ids[k])
            }
        }
        for (k, i) in ids.enumerated() { s.tiles[i] = new[k] }
        return s
    }
    /// For looking only: the tiles as they are just now.
    public func show(in s: inout Sheet, _ ids: [Int]) { for i in ids { if let t = results[i] { s.tiles[i] = t } } }

    // MARK: From steps to dots

    private func paint(_ steps: [Step]) -> [Int] {
        guard !steps.isEmpty else { return [] }
        dirty.removeAll(keepingCapacity: true)
        switch brush.kind.way {
        case .distance: distance(steps)
        case .flow: flow(steps)
        case .bristles: bristles(steps)
        case .smudge: smudge(steps)
        }
        let ids = dirty.sorted()
        touched.formUnion(ids)
        if brush.kind.way != .smudge {
            for i in ids where results[i] == nil { results[i] = Tile(store, channels: sheet.channels, clear: false) }
            let r = results, w = wet
            nonisolated(unsafe) let me = self, wets = w
            parallel(ids.count) { k in me.lay(ids[k], wets[ids[k]]!, onto: r[ids[k]]!) }
        }
        return ids
    }
    private func placed(_ s: Step, _ c: Int) -> Step {
        let k = copies[c]
        var t = s
        t.p = k.of(s.p); t.way = k.of(way: s.way); t.angle = k.of(angle: s.angle)
        return t
    }
    private func wets(_ i: Int) -> Wet {
        if let w = wet[i] { return w }
        let way = brush.kind.way, w = Wet(way == .distance ? -1000 : 0, colours: way == .bristles, height: brush.grain > 0)
        if let h = w.h {
            let f = Paper.field(paper.kind), s = Float(1 / paper.scale), b = grid.box(i), n = Side.n
            for y in 0..<n { for x in 0..<n { h[y * n + x] = Float16(f.at(Float(b.x0 + x) * s, Float(b.y0 + y) * s)) } }
        }
        wet[i] = w
        return w
    }
    /// Runs `body` for each touched tile, on all cores when it is worth it.
    private func each(_ ids: [Int], work: Int, _ body: (Int, Wet) -> Void) {
        let w = ids.map { wets($0) }
        dirty.formUnion(ids)
        if work < 30_000 || ids.count < 2 { for (k, i) in ids.enumerated() { body(i, w[k]) }; return }
        nonisolated(unsafe) let all = w
        parallel(ids.count) { body(ids[$0], all[$0]) }
    }

    // MARK: Distance

    private struct Sweep { var a: SIMD2<Float>, b: SIMD2<Float>, r0: Float, r1: Float, thin: Float, angle: Float, box: Box }
    private func distance(_ steps: [Step]) {
        var all: [Sweep] = [], ids = Set<Int>(), work = 0
        let isRound = brush.roundness > 0.95
        // Watercolour runs over the edge of the brush in some places
        let room = brush.kind == .water ? 20.0 : 2
        for s in steps { for c in copies.indices {
            let t = placed(s, c), old = lastSteps[c] ?? t
            lastSteps[c] = t
            let from = isRound ? old : t, box = Box(around: [from.p, t.p], by: max(from.r, t.r) * (isRound ? 1 : 1.1) + room).cut(grid.box)
            if box.isEmpty { continue }
            all.append(Sweep(a: SIMD2(from.p), b: SIMD2(t.p), r0: Float(from.r), r1: Float(t.r), thin: Float(max(t.r * brush.roundness, 0.4)), angle: Float(t.angle), box: box))
            ids.formUnion(grid.tiles(in: box)); work += box.width * box.height
        } }
        let list = all
        each(ids.sorted(), work: work) { [grid] i, w in
            let full = grid.box(i), whole = Box(full.x0, full.y0, full.x0 + Side.n, full.y0 + Side.n)
            for s in list { let b = s.box.cut(whole); if !b.isEmpty { isRound ? Self.capsule(s, b, whole, w.a) : Self.slab(s, b, whole, w.a) } }
        }
    }
    private typealias F8 = SIMD8<Float>
    private static let count8 = F8(0, 1, 2, 3, 4, 5, 6, 7)
    @inline(__always) private static func load(_ p: UnsafeMutablePointer<Float16>) -> F8 { F8(UnsafeRawPointer(p).loadUnaligned(as: SIMD8<Float16>.self)) }
    @inline(__always) private static func save(_ p: UnsafeMutablePointer<Float16>, _ v: F8) { UnsafeMutableRawPointer(p).storeBytes(of: SIMD8<Float16>(v), as: SIMD8<Float16>.self) }

    /// The deepest place in a line with round ends and two widths.
    private static func capsule(_ s: Sweep, _ b: Box, _ tile: Box, _ out: UnsafeMutablePointer<Float16>) {
        let d = s.b - s.a, l = max((d * d).sum(), 1e-6), n = Side.n, zero = F8(repeating: 0), one = F8(repeating: 1)
        let x0 = (b.x0 - tile.x0) & ~7, x1 = b.x1 - tile.x0
        for y in b.y0..<b.y1 {
            let py = Float(y) + 0.5 - s.a.y, row = out + (y - tile.y0) * n
            for x in stride(from: x0, to: x1, by: 8) {
                let px = count8 + F8(repeating: Float(tile.x0 + x) + 0.5 - s.a.x)
                let t = pointwiseMin(pointwiseMax((px * d.x + F8(repeating: py * d.y)) / l, zero), one)
                let ex = px - t * d.x, ey = F8(repeating: py) - t * d.y
                let v = F8(repeating: s.r0) + t * (s.r1 - s.r0) - (ex * ex + ey * ey).squareRoot()
                save(row + x, pointwiseMax(load(row + x), v))
            }
        }
    }
    /// The deepest place in a broad tip with slightly rounded corners.
    private static func slab(_ s: Sweep, _ b: Box, _ tile: Box, _ out: UnsafeMutablePointer<Float16>) {
        let c = cos(s.angle), q = sin(s.angle), n = Side.n, k = min(s.r1, s.thin) * 0.4, zero = F8(repeating: 0)
        let hx = F8(repeating: s.r1 - k), hy = F8(repeating: s.thin - k)
        let x0 = (b.x0 - tile.x0) & ~7, x1 = b.x1 - tile.x0
        for y in b.y0..<b.y1 {
            let py = Float(y) + 0.5 - s.b.y, row = out + (y - tile.y0) * n
            for x in stride(from: x0, to: x1, by: 8) {
                let px = count8 + F8(repeating: Float(tile.x0 + x) + 0.5 - s.b.x)
                let u = px * c + F8(repeating: py * q), v = F8(repeating: py * c) - px * q
                let ax = pointwiseMax(u, -u) - hx, ay = pointwiseMax(v, -v) - hy
                let ox = pointwiseMax(ax, zero), oy = pointwiseMax(ay, zero)
                let far = (ox * ox + oy * oy).squareRoot() + pointwiseMin(pointwiseMax(ax, ay), zero)
                save(row + x, pointwiseMax(load(row + x), F8(repeating: k) - far))
            }
        }
    }

    // MARK: Flow

    private struct Dab { var p: SIMD2<Float>, r: Float, thin: Float, angle: Float, flow: Float, press: Float, ox: Int, oy: Int, box: Box }
    private func flow(_ steps: [Step]) {
        var all: [Dab] = [], ids = Set<Int>(), work = 0
        let isAir = brush.kind == .air, isSpray = isAir && brush.grain > 0
        for s in steps {
            // Chance is the same for all copies, so they stay mirror images
            let a = Double(dice.next()) * 2 * .pi, far = Double(dice.next()).squareRoot() * brush.scatter * (isAir ? 0.35 : 1) * s.r, off = V(cos(a), sin(a)) * far
            let ox = Int(dice.next() * 512), oy = Int(dice.next() * 512)
            var t0 = s
            t0.p += off
            for c in copies.indices {
                let t = placed(t0, c)
                // Below one dot wide the line gets lighter, not thinner
                let r = max(t.r, 0.75), faint = min(1, t.r / 0.75)
                let box = Box(around: [t.p], by: r + 1).cut(grid.box)
                if box.isEmpty { continue }
                let round = isAir ? 1 : brush.roundness
                all.append(Dab(p: SIMD2(t.p), r: Float(r), thin: Float(max(r * round, 0.75)), angle: Float(t.angle), flow: Float(brush.flow * t.flow * faint * faint), press: Float(t.press), ox: ox, oy: oy, box: box))
                ids.formUnion(grid.tiles(in: box)); work += box.width * box.height
            }
        }
        let list = all, hard = Float(brush.hardness), grain = Float(brush.grain)
        // Pencil and chalk fill the paper up to a point; air and rubber go on to the end
        let hasCap = brush.kind == .pencil || brush.kind == .chalk, noise = Paper.field(.smooth).v
        each(ids.sorted(), work: work) { [grid] i, w in
            let full = grid.box(i), tile = Box(full.x0, full.y0, full.x0 + Side.n, full.y0 + Side.n), n = Side.n
            let zero = F8(repeating: 0), one = F8(repeating: 1), two = F8(repeating: 2), three = F8(repeating: 3)
            for s in list {
                let b = s.box.cut(tile)
                if b.isEmpty { continue }
                let c = cos(s.angle), q = sin(s.angle), soft = max(1 - hard, 1.4 / s.thin)
                // The share of the paper that is caught at this pressure
                let share = 0.22 + 0.72 * s.press, low = 1 - share - 0.28, wide: Float = 0.62
                for y in b.y0..<b.y1 {
                    let py = Float(y) + 0.5 - s.p.y, row = w.a + (y - tile.y0) * n
                    for x in stride(from: (b.x0 - tile.x0) & ~7, to: b.x1 - tile.x0, by: 8) {
                        let px = Self.count8 + F8(repeating: Float(tile.x0 + x) + 0.5 - s.p.x)
                        let u = (px * c + F8(repeating: py * q)) / s.r, v = (F8(repeating: py * c) - px * q) / s.thin
                        let d2 = u * u + v * v
                        var tip: F8
                        if hard <= 0, soft <= 1 { let e = pointwiseMax(one - d2, zero); tip = e * e } else {
                            let t = pointwiseMin(pointwiseMax((one - d2.squareRoot()) / min(soft, 1), zero), one)
                            tip = t * t * (three - two * t)
                        }
                        let old = Self.load(row + x)
                        if isSpray {
                            var h = F8()
                            for k in 0..<8 { h[k] = noise[((y &+ s.oy) & 511) << 9 | ((tile.x0 &+ x &+ k &+ s.ox) & 511)] }
                            // Few fine drops, more in the middle
                            let drop = pointwiseMin(pointwiseMax((h - F8(repeating: 0.93)) * 16, zero), one)
                            tip *= one - grain + drop * grain
                        }
                        if hasCap {
                            var most = tip
                            if let height = w.h {
                                let t = pointwiseMin(pointwiseMax((Self.load(height + (y - tile.y0) * n + x) - F8(repeating: low)) / wide, zero), one)
                                most *= one - grain + grain * t * t * (three - two * t)
                            }
                            most *= 0.35 + 0.65 * s.flow
                            Self.save(row + x, old + pointwiseMax(most - old, zero) * (0.25 + 0.6 * s.flow))
                        } else { Self.save(row + x, old + (one - old) * tip * s.flow) }
                    }
                }
            }
        }
    }

    // MARK: Bristles

    /// The bristles of one brush during a stroke.
    private struct Tuft {
        /// Where each one stands in the brush, −1 to 1, and how thick it is in parts of the brush.
        var at: [V] = [], thick: [Double] = [], paint: [Double] = [], full: [Double] = [], colour: [SIMD3<Float>] = [], light: [Float] = [], lift: [Double] = [], last: [V?] = [], wave: [Double] = []
        init(_ b: Brush, _ colour: SIMD3<Float>, _ dice: inout Dice) {
            let isThin = b.roundness < 0.5
            let n = isThin ? Int(28 + 60 * b.bristles) : Int(50 + 150 * b.bristles)
            for i in 0..<n {
                let j1 = Double(dice.next()) - 0.5, j2 = Double(dice.next()) - 0.5
                if isThin {
                    // In a row, a few deep
                    at.append(V(-1 + 2 * (Double(i) + 0.5 + j1 * 1.2) / Double(n), j2 * 1.6))
                    thick.append((1.7 + 2.2 * Double(dice.next())) / Double(n) * (0.35 + 0.95 * b.bristles))
                } else {
                    // Like the seeds of a sunflower: even, but never in rows
                    let r = ((Double(i) + 0.5) / Double(n)).squareRoot(), a = Double(i) * 2.399963
                    at.append(V(r * cos(a) + j1 * 0.12, r * sin(a) + j2 * 0.12) * 0.94)
                    thick.append((0.85 + 0.6 * Double(dice.next())) / Double(n).squareRoot() * (0.5 + 0.75 * b.bristles))
                }
                let much = 0.55 + 0.9 * Double(dice.next())
                full.append(much); paint.append(1)
                self.colour.append(colour)
                light.append((dice.next() - 0.5) * 2)
                lift.append(Double(dice.next()))
                last.append(nil)
                wave.append(Double(dice.next()) * 6.28)
            }
            // The outer ones come last, so that a middle one does not always lie on top
            let order = (0..<n).map { ($0, dice.next()) }.sorted { $0.1 < $1.1 }.map(\.0)
            at = order.map { at[$0] }; thick = order.map { thick[$0] }; full = order.map { full[$0] }; light = order.map { light[$0] }; lift = order.map { lift[$0] }; wave = order.map { wave[$0] }
        }
    }
    private struct Hair { var a: SIMD2<Float>, b: SIMD2<Float>, r: Float, cover: Float, low: Float, colour: F, box: Box }

    private func bristles(_ steps: [Step]) {
        let isWet = brush.takes > 0, light = V(-0.6, -0.8)
        if tufts[0] == nil { let seed = dice; for c in copies.indices { var d = seed; tufts[c] = Tuft(brush, colour, &d) }; _ = dice.roll() }
        for s in steps { for c in copies.indices {
            let t = placed(s, c)
            var tuft = tufts[c]!, all: [Hair] = [], ids = Set<Int>(), work = 0
            let u = V(cos(t.angle), sin(t.angle)), v = V(-u.y, u.x) * (copies[c].isMirrored ? -1 : 1), thin = brush.roundness
            let moved = lastSteps[c].map { (t.p - $0.p).length } ?? 0
            for i in tuft.at.indices {
                let wave = 0.03 * sin(t.along / max(t.r, 1) * 1.3 + tuft.wave[i])
                let p = t.p + u * ((tuft.at[i].x + wave) * t.r) + v * (tuft.at[i].y * t.r * max(thin, 0.06))
                defer { tuft.last[i] = p }
                // Light pressure: only the longest bristles reach the paper
                let touch = min(1, max(0, (t.press * 1.25 + 0.12 - tuft.lift[i] * brush.pressureFlow) * 4))
                if brush.lasts > 0, moved > 0 { tuft.paint[i] = max(0, tuft.paint[i] - moved / (brush.lasts * brush.size * tuft.full[i]) * (0.4 + 0.6 * touch)) }
                guard touch > 0 else { continue }
                let paint = tuft.paint[i]
                if isWet, let on = seen(at: p) {
                    let k = Float(1 - exp(-moved / max(t.r, 1) * brush.takes * 1.6)) * on.w
                    if k > 0.002 { tuft.colour[i] = Pigment.mix(tuft.colour[i], SIMD3(on.x, on.y, on.z), k) }
                    // New paint comes down from the brush, as long as there is some
                    let back = Float(1 - exp(-moved / max(t.r, 1) * (1 - brush.takes * 0.85) * 0.5 * paint))
                    if back > 0.002 { tuft.colour[i] = Pigment.mix(tuft.colour[i], colour, back) }
                }
                let r = max(tuft.thick[i] * t.r * (0.75 + 0.25 * t.press), 0.55)
                let from = tuft.last[i] ?? p, box = Box(around: [from, p], by: r + 1.5).cut(grid.box)
                if box.isEmpty { continue }
                // Much paint covers all; when it runs out, only the heights of the paper take it
                let share = isWet ? 0.35 + 0.65 * min(1, paint * 2.5) : min(1, paint * 2.2) * (0.35 + 0.65 * brush.flow)
                let low = Float(1 - share * (1 + 0.35))
                let shade = 1 + tuft.light[i] * Float(0.05 + 0.1 * brush.relief)
                let col = tuft.colour[i] * shade
                let cover = Float(touch * (isWet ? 0.96 : 0.9 + 0.1 * brush.flow) * min(1, r / 0.55))
                // Paint that is gone gives nothing at all
                if paint <= 0, !isWet, brush.lasts > 0 { continue }
                all.append(Hair(a: SIMD2(from), b: SIMD2(p), r: Float(r), cover: cover, low: low, colour: F(col.x, col.y, col.z, 0), box: box))
                ids.formUnion(grid.tiles(in: box)); work += box.width * box.height
            }
            tufts[c] = tuft
            lastSteps[c] = t
            if all.isEmpty { continue }
            let list = all, relief = Float(brush.relief * 0.32), grain = Float(brush.grain), lx = Float(light.x), ly = Float(light.y)
            each(ids.sorted(), work: work * 3) { [grid] i, w in
                let full = grid.box(i), tile = Box(full.x0, full.y0, full.x0 + Side.n, full.y0 + Side.n)
                for h in list { let b = h.box.cut(tile); if !b.isEmpty { Self.hair(h, b, tile, w, grain, relief, lx, ly) } }
            }
        } }
    }
    private static func hair(_ s: Hair, _ b: Box, _ tile: Box, _ w: Wet, _ grain: Float, _ relief: Float, _ lx: Float, _ ly: Float) {
        let d = s.b - s.a, l = max((d * d).sum(), 1e-6), n = Side.n, soft = max(1, s.r * 0.45), c = w.c!
        // Light falls across the line; along it there is nothing to see. In between the ridge is flat
        let g = 1 / l.squareRoot(), nx = -d.y * g, ny = d.x * g, lit = l > 1e-5 ? nx * lx + ny * ly : 0, sx = nx * lit, sy = ny * lit
        for y in b.y0..<b.y1 {
            let py = Float(y) + 0.5 - s.a.y, at = (y - tile.y0) * n
            // Only the part of the row that the line can touch
            for x in b.x0..<b.x1 {
                let px = Float(x) + 0.5 - s.a.x
                let t = min(max((px * d.x + py * d.y) / l, 0), 1)
                let ex = px - t * d.x, ey = py - t * d.y, e2 = ex * ex + ey * ey
                if e2 >= (s.r + 0.5) * (s.r + 0.5) { continue }
                let e = e2.squareRoot()
                let k = at + x - tile.x0
                var a = min((s.r + 0.5 - e) / soft, 1) * s.cover
                if let h = w.h {
                    let g = min(max((Float(h[k]) - s.low) / 0.35, 0), 1)
                    a *= 1 - grain + grain * g * g * (3 - 2 * g)
                    // Nearly dry paint tears even on smooth paper
                    if s.low > 0.35 { a *= min(1, g * 1.5 + 0.1) }
                }
                if a <= 0.004 { continue }
                let old = Float(w.a[k]), new = max(old, a), ridge = 1 + relief * (ex * sx + ey * sy) / s.r
                let col = pointwiseMin(s.colour * ridge, F(repeating: 1))
                let was = F(c[k])
                c[k] = Dot(old <= 0 ? col : was + (col - was) * min(1, a / new))
                w.a[k] = Float16(new)
            }
        }
    }
    /// The colour and cover at a place, with the stroke so far. nil outside.
    private func seen(at p: V) -> F? {
        let x = Int(p.x.rounded(.down)), y = Int(p.y.rounded(.down))
        guard x >= 0, y >= 0, x < grid.width, y < grid.height, sheet.channels == 4 else { return nil }
        let i = y / Side.n * grid.cols + x / Side.n, k = y % Side.n * Side.n + x % Side.n
        var b = F(repeating: 0)
        if let t = sheet.tiles[i] { b = t.readDots { F($0[k]) } }
        if let w = wet[i] { let a = Float(w.a[k]) * Float(brush.strength); if a > 0 { var c = F(w.c![k]) * a; c.w = a; b = c + b * (1 - a) } }
        guard b.w > 0.01 else { return F(repeating: 0) }
        let a = b.w
        b /= a; b.w = a
        return b
    }

    // MARK: Smudge

    /// What the smudging brush carries.
    private struct Patch { var n: Int, dots: [F] }
    private func smudge(_ steps: [Step]) {
        for s in steps { for c in copies.indices {
            let t = placed(s, c), r = min(brush.size, 4096 / Double(copies.count).squareRoot()) / 2, n = Int(r.rounded(.up)) * 2 + 1
            let x0 = Int(t.p.x.rounded(.down)) - n / 2, y0 = Int(t.p.y.rounded(.down)) - n / 2, box = Box(x0, y0, x0 + n, y0 + n)
            let ids = grid.tiles(in: box)
            for i in ids where results[i] == nil { results[i] = sheet.copy(i, store) }
            if patches[c] == nil { patches[c] = Patch(n: n, dots: Array(repeating: F(repeating: -1), count: n * n)) }
            dirty.formUnion(ids)
            let tiles = results, g = grid, own = min(t.r, r), power = Float(brush.strength * t.flow), hard = Float(brush.hardness), keeps = keepsClear, sel = selection
            patches[c]!.dots.withUnsafeMutableBufferPointer { b in
                let carried = Free(b.baseAddress!)
                func rows(_ i: Int) {
                    let full = g.box(i), part = full.cut(box), p = tiles[i]!.dots
                    func go(_ m: UnsafePointer<Float16>?) {
                        for y in part.y0..<part.y1 { for x in part.x0..<part.x1 {
                            let dx = Float(Double(x) + 0.5 - t.p.x), dy = Float(Double(y) + 0.5 - t.p.y), d = (dx * dx + dy * dy).squareRoot() / Float(own)
                            if d >= 1 { continue }
                            let k = (y - full.y0) * Side.n + x - full.x0, j = (y - y0) * n + x - x0
                            let e = min(1, (1 - d) / max(1 - hard, 0.05)), tip = e * e * (3 - 2 * e)
                            let on = F(p[k]), old = carried.p[j]
                            if old.w < 0 { carried.p[j] = on; continue }
                            var a = tip * power * 0.95
                            // What is taken along changes slowly into what lies here
                            carried.p[j] = old + (on - old) * (1 - power * 0.9) * tip
                            if let m { a *= Float(m[k]) }
                            var new = on + (old - on) * a
                            if keeps { new = new.w > 0.001 ? new * (on.w / new.w) : on; new.w = on.w }
                            p[k] = Dot(pointwiseMin(new, F(repeating: 1)))
                        } }
                    }
                    if let sel { if let m = sel.tiles[i] { m.readValues { go($0) } } } else { go(nil) }
                }
                if n * n < 20_000 { ids.forEach(rows) } else { parallel(ids.count) { rows(ids[$0]) } }
            }
        } }
    }

    // MARK: Onto the layer

    private func lay(_ i: Int, _ w: Wet, onto t: Tile) {
        let n = Side.count, b = grid.box(i)
        if let o = sheet.tiles[i] { o.read { _ = memcpy(t.values, $0, t.bytes) } } else { t.values.update(repeating: sheet.blank, count: n * sheet.channels) }
        if selection != nil, selection!.tiles[i] == nil { return }
        withUnsafeTemporaryAllocation(of: Float.self, capacity: n) { room in
            let a = room.baseAddress!
            cover(w, b, a)
            if let s = selection?.tiles[i] { s.readValues { m in for k in 0..<n { a[k] *= Float(m[k]) } } }
            let strength = Float(brush.strength)
            if sheet.channels == 1 {
                let v = t.values, plain = colour.x * 0.3 + colour.y * 0.59 + colour.z * 0.11
                for y in 0..<b.height { for x in 0..<b.width {
                    let k = y * Side.n + x, c = a[k] * strength
                    if c <= 0 { continue }
                    var to = plain
                    if erases { to = 1 } else if let h = w.c { let d = h[k]; to = Float(d.x) * 0.3 + Float(d.y) * 0.59 + Float(d.z) * 0.11 }
                    v[k] = Float16(min(max(Float(v[k]) + (to - Float(v[k])) * min(c, 1), 0), 1))
                } }
                return
            }
            let d = t.dots, isGlaze = brush.kind == .water || brush.kind == .marker, plain = F(colour.x, colour.y, colour.z, 1)
            for y in 0..<b.height { for x in 0..<b.width {
                let k = y * Side.n + x, c = min(a[k] * strength, 1)
                if c <= 0 { continue }
                let on = F(d[k])
                if erases { d[k] = Dot(keepsClear ? on : on * (1 - c)); continue }
                var s = plain
                if let h = w.c { s = F(h[k]); s.w = 1 }
                s *= c
                var r: F
                if isGlaze { r = Lay.over(on, s, keeps: keepsClear) { $0 * $1 } } else if keepsClear { r = s * on.w + on * (1 - c); r.w = on.w } else { r = s + on * (1 - c) }
                r = pointwiseMin(r, F(repeating: 1))
                d[k] = Dot(r)
            } }
        }
    }
    /// How much the stroke covers each dot of a tile.
    private func cover(_ w: Wet, _ b: Box, _ out: UnsafeMutablePointer<Float>) {
        let n = Side.n
        guard brush.kind.way == .distance else { for k in 0..<Side.count { out[k] = Float(w.a[k]) }; return }
        let flow = Float(brush.flow), rim = Float(brush.rim), grain = Float(brush.grain), size = Float(brush.size)
        switch brush.kind {
        case .water:
            let clouds = Paper.clouds, wobble = min(size * 0.16, 13), edge = min(max(size * 0.035, 1.6), 5), soft = max(1.2, (1 - Float(brush.hardness)) * size * 0.45), crisp = max(0, Float(brush.hardness) * 1.6 - 0.6)
            for y in 0..<n { for x in 0..<n {
                let k = y * n + x, d0 = Float(w.a[k])
                if d0 < -wobble - 2 { out[k] = 0; continue }
                let fx = Float(b.x0 + x), fy = Float(b.y0 + y), h = w.h.map { Float($0[k]) } ?? 0.5
                let run = clouds.at(fx * 0.9 + 91, fy * 0.9 + 17), blot = clouds.at(fx * 0.31 + 300, fy * 0.31 + 41)
                let d = d0 + (run - 0.55) * wobble + (h - 0.5) * 2.4 * grain
                if d <= 0 { out[k] = 0; continue }
                let e = min(d / soft, 1), body = e * e * (3 - 2 * e)
                // The colour runs to the edge and dries there
                let q = max(0, 1 - d / edge), dark = q > 0 ? min(d, 1) * q.squareRoot() : 0, near = max(0, 1 - d / (edge * 5))
                let light = 0.86 + (blot - 0.5) * 0.5 + (0.5 - h) * 0.42 * grain
                out[k] = min(1, max(0, flow * (body * (light * (1 - 0.18 * rim) + 0.3 * rim * near * near) + dark * rim * crisp * 1.15)))
            } }
        default:
            for k in 0..<Side.count {
                let d = Float(w.a[k]) + 0.5
                if d <= 0 { out[k] = 0; continue }
                var a = min(d, 1) * flow
                if rim > 0 { a *= 1 - 0.3 * rim + 0.3 * rim * max(0, 1 - d / 3) }
                if let h = w.h { a *= 1 - grain * 0.6 * (1 - Float(h[k])) }
                out[k] = a
            }
        }
    }
}
private extension SIMD2<Float> { init(_ v: V) { self.init(Float(v.x), Float(v.y)) } }
