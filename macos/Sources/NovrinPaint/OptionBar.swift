import NovrinUI
import PaintCore
import SwiftUI

/// The settings of the tool, above the canvas.
struct OptionBar: View {
    let desk: Desk
    var body: some View {
        HStack(spacing: 8) {
            switch desk.tool {
            case .brush, .rubber: paint
            case .fill:
                Bar(title: "Tolerance", value: desk.tolerance, range: 0...1, unit: " %", factor: 100, width: 150) { desk.tolerance = $0 }
                Tick(title: "Look at all layers", isOn: desk.looksAtAll) { desk.looksAtAll = $0 }
                Button("Fill All") { desk.fillAll() }.buttonStyle(.chip)
            case .gradient:
                Choices(title: "Gradient", all: [("Straight", false), ("Round", true)], chosen: desk.gradientIsRound) { desk.gradientIsRound = $0 }
                Choices(title: "Ends in", all: [("Second colour", false), ("Clear", true)], chosen: desk.gradientToClear) { desk.gradientToClear = $0 }
                Words("Pull a line")
            case .box, .ellipse, .lasso, .like:
                Choices(title: "Choosing", all: [("New", .new), ("Add", .add), ("Less", .less)], chosen: desk.join) { desk.join = $0 }
                Bar(title: "Soft edge", value: desk.soft, range: 0...200, curve: 2.5, width: 120) { desk.soft = $0 }
                if desk.tool == .like { Bar(title: "Tolerance", value: desk.tolerance, range: 0...1, unit: " %", factor: 100, width: 120) { desk.tolerance = $0 }; Tick(title: "Joined", isOn: desk.isJoined) { desk.isJoined = $0 }; Tick(title: "All layers", isOn: desk.looksAtAll) { desk.looksAtAll = $0 } }
                if desk.picture.selection != nil { Button("Nothing") { desk.chooseNothing() }.buttonStyle(.chip) }
            case .move:
                if let f = desk.form {
                    Tick(title: "Keep the shape", isOn: desk.keepsShape) { desk.keepsShape = $0 }
                    Choices(title: "Move", all: [("Straight", false), ("Bend", true)], chosen: f.net != nil) { desk.bend($0) }
                    Sign(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Mirror left and right", size: 13) { let m = f.middle; desk.pull(f.changed { V(2 * m.x - $0.x, $0.y) }) }
                    Sign(symbol: "rotate.right", help: "Turn by a quarter", size: 13) { let m = f.middle; desk.pull(f.changed { m + ($0 - m).turned(.pi / 2) }) }
                    Button("Cancel") { desk.cancelMoving() }.buttonStyle(.chip)
                    Button("Done") { desk.endMoving() }.buttonStyle(.chip)
                } else { Words("There is nothing painted here that could be moved.") }
            case .crop:
                if let c = desk.crop { Text(verbatim: "\(c.width) × \(c.height)").font(.system(size: 12.5, weight: .medium)).monospacedDigit() }
                Button("Cancel") { desk.crop = nil; desk.tool = .brush }.buttonStyle(.chip)
                Button("Cut") { desk.endCrop() }.buttonStyle(.chip)
            case .guide: GuideOptions(desk: desk)
            case .pick: Words("Click a colour. ⇧ takes the second colour. While painting, ⌥ does the same.")
            case .hand: Words("Pull the canvas. While painting, hold the space bar.")
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1).frame(height: 32)
    }
    @ViewBuilder private var paint: some View {
        let b = desk.brush
        Text(b.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(maxWidth: 110, alignment: .leading).fixedSize(horizontal: true, vertical: false)
        Bar(title: "Size", value: b.size, range: 1...2000, curve: 3) { v in put { $0.size = v } }.frame(maxWidth: 190)
        Bar(title: "Strength", value: b.strength, range: 0.01...1, unit: " %", factor: 100) { v in put { $0.strength = v } }.frame(maxWidth: 150)
        Bar(title: "Steady", value: b.steady, range: 0...1, unit: " %", factor: 100) { v in put { $0.steady = v } }.frame(maxWidth: 130).help("Calms a shaking hand; the line follows a little behind")
        Sign(symbol: "slider.horizontal.3", help: "Change this brush", size: 14) { desk.showsBrush = true }
    }
    private func put(_ f: (inout PaintCore.Brush) -> Void) { var b = desk.brush; f(&b); desk.brush = b }
}
struct GuideOptions: View {
    let desk: Desk
    var body: some View {
        let g = desk.picture.guide
        Pick("Guide", g.kind, [("No guide", .none), ("Line", .line), ("Circle", .circle), ("Perspective", .perspective)]) { k in desk.guide { $0.kind = k; $0.points = PaintCore.Guide.standard(k) } }.frame(width: 116)
        if g.kind == .perspective { Choices(title: "Points", all: [("1", 1), ("2", 2), ("3", 3)], chosen: g.points.count) { n in desk.guide { g in
            let all = [PaintCore.Guide.Place(0.1, 0.4), .init(0.9, 0.4), .init(0.5, -0.6)]
            g.points = n == 1 ? [.init(0.5, 0.4)] : g.points.count == 1 ? Array(all.prefix(n)) : Array((g.points + all.dropFirst(g.points.count)).prefix(n))
        } } }
        Rule()
        Pick("Mirror", g.mirror, [("No mirror", .none), ("Left and right", .across), ("Top and bottom", .down), ("Both", .both), ("Around a point", .turned)]) { m in desk.guide { $0.mirror = m } }.frame(width: 130)
        if g.mirror == .turned { Bar(title: "Times", value: Double(g.times), range: 2...16, width: 90) { v in desk.guide { $0.times = Int(v) } }; Tick(title: "Mirrored", isOn: g.isMirrored) { on in desk.guide { $0.isMirrored = on } } }
        if g != PaintCore.Guide() { Button("Off") { desk.guide { $0 = PaintCore.Guide() } }.buttonStyle(.chip) } else { Words("Strokes follow the guide.") }
    }
}
