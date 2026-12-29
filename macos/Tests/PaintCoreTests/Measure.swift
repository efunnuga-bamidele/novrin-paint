import Foundation
@testable import PaintCore
import Testing

/// `NOVRIN_MEASURE=1`: how long things take on the largest canvas. Nothing here can fail; the numbers are for docs/design.md.
@Suite struct Measuring {
    static let isOn = ProcessInfo.processInfo.environment["NOVRIN_MEASURE"] != nil
    func ms(_ n: String, _ f: () throws -> Void) rethrows { let t = ContinuousClock.now; try f(); print("MEASURE", n, (ContinuousClock.now - t) / .milliseconds(1), "ms") }
    @Test(.enabled(if: isOn)) func large() throws {
        let f = Place(), c = try WorkCopy.new(in: f.url), s = c.store
        var p = Picture.new(8000, 8000)
        // Twenty layers, each painted over about half of it
        for i in 0..<20 {
            if i > 0 { try p.addLayer() }
            var b = Brush.standard([.round, .oil, .water, .air, .marker][i % 5]); b.size = 900
            ms("layer \(i) \(b.name)") { p.paint(b, Tint(hue: Double(i) / 20, 0.7, 0.8), s, hand(60, press: { _ in 0.9 }) { V(300 + 7400 * $0, 4000 + 3400 * sin(Double(i) + $0 * 5)) }) }
        }
        print("MEASURE memory", s.resident >> 20, "MB")
        ms("safety copy, first") { try! c.save(Work(p)) }
        print("MEASURE on the disk", s.onDisk >> 20, "MB")
        for k in Brush.Kind.allCases { for size in [60.0, 500, 2000] {
            var b = Brush.standard(k); b.size = size
            let t = hand(60, seconds: 1, press: { _ in 0.8 }) { V(1500 + 5000 * $0, 4000 + 600 * sin($0 * 6)) }, st = Stroke(p, b, .black, s, at: t[0].p)!, clock = ContinuousClock()
            var worst = 0.0, all = 0.0, look = 0.0, q = p
            for one in t {
                let a = clock.now, ids = st.add([one]), m = (clock.now - a) / .milliseconds(1)
                q.set(target: { var x = q.target!; st.show(in: &x, ids); return x }())
                let v = clock.now; let r = q; parallel(ids.count) { let d = Scratch.take(); r.finished(ids[$0], into: d); Scratch.give(d) }; look += (clock.now - v) / .milliseconds(1)
                worst = max(worst, m); all += m
            }
            let a = clock.now; _ = st.finish(); _ = st.laid(isFinal: true); let e = (clock.now - a) / .milliseconds(1)
            print("MEASURE", k, Int(size), String(format: "for 1/60 s: %.1f ms, worst %.1f, to show %.1f, end %.0f", all / 61, worst, look / 61, e))
        } }
        var q = p; q.paint(.standard(.oil), .black, s, hand { V(100 + 3000 * $0, 3000) })
        ms("safety copy after a stroke") { try! c.save(Work(q)) }
        let u = f["big.npaint"]
        ms("save") { try! PaintingFile.save(Work(p), to: u, expected: nil) }
        print("MEASURE file", Stamp(u)!.size >> 20, "MB")
        ms("open") { _ = try! PaintingFile.open(u, s) }
        ms("everything shown again") { let r = p; parallel(p.grid.count) { let d = Scratch.take(); r.finished($0, into: d); Scratch.give(d) } }
        ms("picture") { _ = p.image() }
        ms("lift and turn a layer") { let l = try! p.lift(s); _ = l.laid(Form(l.box).changed { $0.turned(0.2) }, s) }
        ms("turn the canvas") { _ = try! p.turned(.left, s) }
        ms("fill") { try! q.fill(at: 5, 5, .white, tolerance: 0.1, all: true, s) }
        ms("flatten") { q.flatten(s) }
        ms("play frame") { _ = Film.frame(p) }
        s.tick(); ms("leave memory") { s.trim(to: 0) }
        ms("everything from the disk") { let r = p; parallel(p.grid.count) { let d = Scratch.take(); r.finished($0, into: d); Scratch.give(d) } }
    }
}
