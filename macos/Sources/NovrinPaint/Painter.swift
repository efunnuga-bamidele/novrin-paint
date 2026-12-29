import Foundation
import PaintCore
import os

/// Turns what the hand does into strokes, on a queue of its own, so the window never waits for a large brush.
/// Moments that arrive while it is busy are painted together; the picture does not depend on that.
@MainActor final class Painter {
    enum Event { case down(Touch, Brush, Tint, erases: Bool), move(Touch), up(Touch?) }
    /// Everything on this queue belongs to `Room`.
    nonisolated let queue = DispatchQueue(label: "org.novrin.paint.strokes", qos: .userInteractive)
    private final class Room: @unchecked Sendable { var stroke: Stroke?, picture: Picture?, touched = Set<Int>(), since = ContinuousClock.now, isRefused = false, kind = Brush.Kind.round }
    private struct Done: Sendable { var final: Picture?, half: Picture?, isRefused = false, ended = false, kind = Brush.Kind.round }
    private nonisolated let room = Room(), box = OSAllocatedUnfairLock<Done?>(initialState: nil)
    let screen: Screen
    private var events: [Event] = [], isBusy = false, isWaiting = false
    /// The hand is down.
    private(set) var isDown = false
    /// How often a painting in the middle of a stroke is handed out, for the safety copy.
    var pause = Duration.seconds(4)

    var picture: () -> Picture? = { nil }, store: () -> Store? = { nil }
    /// The painting after a stroke, and the brush that made it.
    var onStroke: (Picture, Brush.Kind) -> Void = { _, _ in }, onHalf: (Picture) -> Void = { _ in }, onRefused: () -> Void = {}, onShown: () -> Void = {}
    var mayStart: () -> Bool = { true }

    init(_ s: Screen) { screen = s }

    func down(_ t: Touch, _ b: Brush, _ c: Tint, erases: Bool) { if isDown { up(nil) }; isDown = true; events.append(.down(t, b, c, erases: erases)); pump() }
    func move(_ t: Touch) { if isDown { events.append(.move(t)); pump() } }
    func up(_ t: Touch?) { if isDown { isDown = false; events.append(.up(t)); pump() } }
    var isPainting: Bool { isDown || isBusy || !events.isEmpty }

    func pump() {
        guard !isBusy, let first = events.first, let store = store() else { return }
        var start: Picture?
        if case .down = first { guard mayStart(), let p = picture() else { return }; start = p }
        // Up to the end of one stroke
        var n = 0
        while n < events.count { n += 1; if case .up = events[n - 1] { break } }
        let some = Array(events[..<n])
        events.removeFirst(n)
        isBusy = true
        let pause = pause, from = start
        queue.async { [room, box, screen, weak self] in
            var done = Done(), touches: [Touch] = [], ids: [Int] = []
            func paint() { if let s = room.stroke, !touches.isEmpty { ids += s.add(touches); touches = [] } }
            for e in some {
                switch e {
                case .down(let t, let b, let c, let erases):
                    room.picture = from; room.kind = b.kind; room.touched = []; room.since = .now
                    room.stroke = from.flatMap { $0.isLocked($0.active) ? nil : Stroke($0, b, c, store, erases: erases, at: t.p) }
                    room.isRefused = room.stroke == nil; done.isRefused = room.isRefused
                    touches.append(t)
                case .move(let t): touches.append(t)
                case .up(let t):
                    if let t { touches.append(t) }
                    paint()
                    if let s = room.stroke, var p = room.picture { ids += s.finish(); p.set(target: s.laid(isFinal: true)); done.final = p; done.kind = room.kind; room.picture = p }
                    room.stroke = nil; done.ended = true
                }
            }
            paint()
            if let p = room.picture, !ids.isEmpty || done.final != nil {
                var q = p
                if let s = room.stroke, var t = q.target { s.show(in: &t, ids); q.set(target: t); room.picture = q
                    if ContinuousClock.now - room.since > pause { room.since = .now; var h = q; h.set(target: s.laid(isFinal: false)); done.half = h }
                }
                screen.set(q, Array(Set(ids)), choice: false)
                screen.fill(all: false)
            }
            if done.ended { room.picture = nil }
            box.withLock { [done] in $0 = done }
            Task { @MainActor in self?.take() }
        }
    }
    private func take() {
        guard let d = box.withLock({ let d = $0; $0 = nil; return d }) else { return }
        isBusy = false
        if let p = d.final { onStroke(p, d.kind) }
        if let p = d.half { onHalf(p) }
        if d.isRefused { isDown = false; events = Array(events.drop { if case .down = $0 { return false }; return true }); onRefused() }
        onShown()
        pump()
    }
    /// Ends the stroke and waits until everything is painted.
    func settle() {
        up(nil)
        while isBusy || (!events.isEmpty && mayStart()) { queue.sync {}; take(); if !isBusy, !events.isEmpty { pump(); if !isBusy { break } } }
    }
    /// Shows another picture, as soon as what was asked before is shown.
    func show(_ p: Picture, _ changed: [Int]?, choice: Bool) { queue.async { [screen, weak self] in screen.set(p, changed, choice: choice); screen.fill(); Task { @MainActor in self?.onShown() } } }
    private var looks = 0
    func look(_ c: Camera, _ backing: Double) {
        looks += 1
        let mine = looks
        queue.async { [screen, weak self] in
            screen.look(c, backing)
            screen.fill(all: false)
            Task { @MainActor in if let self, mine == self.looks { self.onShown() } }
        }
    }
    func close() { settle(); queue.async { [screen] in screen.close() } }
}
