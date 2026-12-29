import Foundation
@testable import PaintCore
import Testing

/// `NOVRIN_PICTURES=<folder>` draws every brush into pictures to look at.
@Suite struct PictureOfBrushes {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["NOVRIN_PICTURES"] != nil)) func draw() throws {
        let to = URL(fileURLWithPath: ProcessInfo.processInfo.environment["NOVRIN_PICTURES"]!), s = Store(folder: nil)
        for (page, from) in stride(from: 0, to: Brush.box.count, by: 7).enumerated() {
            let some = Array(Brush.box[from..<min(from + 7, Brush.box.count)])
            var p = Picture.new(1500, some.count * 210, paper: Paper(.drawing))
            for (i, b) in some.enumerated() {
                let y = Double(i) * 210 + 105, colours = [Tint(hex: 0x1F3A8A), Tint(hex: 0xC2410C), Tint(hex: 0x15803D)]
                if b.kind == .smudge || b.kind == .rubber || b.kind == .oil { for k in 0..<12 { var q = Brush.standard(.ink); q.size = 60; q.pressureSize = 0; p.paint(q, [Tint(hex: 0xF2C230), Tint(hex: 0x2456C8), Tint(hex: 0xC8322B)][k % 3], s, hand(20) { V(80 + Double(k) * 62, y - 70 + 140 * $0) }) } }
                p.paint(b, colours[0], s, hand(80, seconds: 1.2) { V(60 + 640 * $0, y + 55 * sin($0 * 9)) })
                p.paint(b, colours[1], s, hand(80, seconds: 0.7, pen: false) { V(780 + 330 * $0, y - 60 + 120 * $0 * $0) })
                p.paint(b, colours[1], s, hand(60, seconds: 1, press: { _ in 1 }) { V(780 + 330 * $0, y + 70 - 60 * $0) })
                p.paint(b, colours[2], s, hand(60, seconds: 1, press: { $0 }) { V(1160 + 290 * $0, y - 50) })
                p.paint(b, colours[2], s, hand(90, seconds: 1.5, tilt: V(0.6, 0.5), press: { _ in 0.6 }) { V(1200 + 220 * $0, y + 35 + 30 * sin($0 * 40)) })
            }
            write(p.image()!, to.appendingPathComponent("brushes-\(page + 1).png"))
        }
        // Colours mixed like paint
        var m = Picture.new(900, 420)
        let pairs = [(0x1746C9, 0xF7D417), (0xD21F2B, 0xF7D417), (0xD21F2B, 0x1746C9), (0x1746C9, 0xFFFFFF), (0x101010, 0xF7D417), (0x0A8F5B, 0xD21F2B)]
        for (r, q) in pairs.enumerated() { for k in 0..<9 {
            var sheet = m.layers[0].sheet
            let c = Tint(hex: UInt32(q.0)).mixed(with: Tint(hex: UInt32(q.1)), Double(k) / 8)
            sheet.change(m.grid.tiles(in: Box(k * 100, r * 70, k * 100 + 100, r * 70 + 70)), s) { _, b, p in
                let d = UnsafeMutableRawPointer(p).assumingMemoryBound(to: Dot.self)
                for y in max(b.y0, r * 70)..<min(b.y1, r * 70 + 66) { for x in max(b.x0, k * 100)..<min(b.x1, k * 100 + 100) { d[(y - b.y0) * 128 + x - b.x0] = c.dot() } }
            }
            m.change(m.active) { $0.sheet = sheet }
        } }
        write(m.image()!, to.appendingPathComponent("mixing.png"))
    }
}
