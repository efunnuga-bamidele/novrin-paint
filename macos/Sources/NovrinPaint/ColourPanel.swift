import AppKit
import NovrinUI
import PaintCore
import SwiftUI

struct ColourPanel: View {
    let desk: Desk
    enum Way: Hashable { case wheel, numbers, mix }
    @State private var way = first
    #if DEBUG
    private static let first: Way = switch ProcessInfo.processInfo.environment["NOVRIN_SCENE"] { case "mix": .mix; case "sliders": .numbers; default: .wheel }
    #else
    private static let first = Way.wheel
    #endif
    var body: some View {
        let d = desk.drawer
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Wells(desk: desk)
                Choices(title: "Colour", all: [("Wheel", .wheel), ("Sliders", .numbers), ("Mix", .mix)], chosen: way, fills: true, isSmall: true) { way = $0 }
            }
            Group {
                switch way {
                case .wheel: Wheel(colour: d.content.colour, space: desk.picture.space) { d.content.colour = $0 }.frame(width: 150, height: 150).frame(maxWidth: .infinity)
                case .numbers: Sliders(desk: desk).frame(height: 150)
                case .mix: MixArea(desk: desk).frame(height: 150)
                }
            }
            if !d.content.last.isEmpty { Row(title: "Last colour", all: Array(d.content.last.prefix(9)), space: desk.picture.space) { d.content.colour = $0 } }
            Palettes(desk: desk)
        }
        .padding(10).modifier(Beside())
    }
}
/// The two colours in the hand.
private struct Wells: View {
    let desk: Desk
    var body: some View {
        let d = desk.drawer, s = desk.picture.space
        Button { desk.swapColours() } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color(d.content.other, s)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.6))).frame(width: 20, height: 20).offset(x: 9, y: 5)
                RoundedRectangle(cornerRadius: 7).fill(Color(d.content.colour, s)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.white, lineWidth: 1.5)).frame(width: 26, height: 26).offset(x: -4, y: -1)
            }
            .frame(width: 42, height: 32).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Change the two colours over (X)").accessibilityLabel("Colour \(d.content.colour.hex), other colour \(d.content.other.hex). Change over")
    }
}
private struct Row: View {
    let title: String, all: [Tint], space: PaintCore.Picture.Space
    let set: (Tint) -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(all.enumerated()), id: \.offset) { _, c in
                Button { set(c) } label: { RoundedRectangle(cornerRadius: 5).fill(Color(c, space)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.22))).frame(width: 20, height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).help("#\(c.hex)").accessibilityLabel("\(title) \(c.hex)")
            }
        }
        .frame(height: 20)
    }
}
struct Wheel: View {
    let colour: Tint, space: PaintCore.Picture.Space
    let set: (Tint) -> Void
    /// Grey has no hue; the wheel remembers the last one.
    @State private var hue = 0.0
    @State private var drags: Bool?
    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width, g.size.height), ring = side * 0.11, inner = side / 2 - ring - 3, half = inner * 0.707, h = colour.hsb, now = h.s > 0.002 && h.b > 0.002 ? h.h : hue, m = CGPoint(x: g.size.width / 2, y: g.size.height / 2)
            ZStack {
                Circle().strokeBorder(AngularGradient(colors: (0...24).map { Color(Tint(hue: Double($0) / 24, 1, 1), space) }, center: .center), lineWidth: ring)
                ZStack {
                    Rectangle().fill(LinearGradient(colors: [.white, Color(Tint(hue: now, 1, 1), space)], startPoint: .leading, endPoint: .trailing))
                    Rectangle().fill(LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom))
                }
                .frame(width: half * 2, height: half * 2).clipShape(.rect(cornerRadius: 4))
                knob(Color(Tint(hue: now, 1, 1), space)).position(x: m.x + cos(now * 2 * .pi) * (side - ring) / 2, y: m.y + sin(now * 2 * .pi) * (side - ring) / 2)
                knob(Color(colour, space)).position(x: m.x - half + h.s * half * 2, y: m.y + half - h.b * half * 2)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { e in
                let d = CGPoint(x: e.location.x - m.x, y: e.location.y - m.y), onRing = drags ?? (hypot(d.x, d.y) > inner)
                drags = onRing
                if onRing {
                    var a = atan2(d.y, d.x) / (2 * .pi)
                    if a < 0 { a += 1 }
                    hue = a
                    // A grey stays grey until it gets some colour
                    set(Tint(hue: a, h.s, h.b))
                } else { hue = now; set(Tint(hue: now, min(max((d.x + half) / (half * 2), 0), 1), min(max((half - d.y) / (half * 2), 0), 1))) }
            }.onEnded { _ in drags = nil })
        }
        .onChange(of: colour) { let h = colour.hsb; if h.s > 0.002, h.b > 0.002 { hue = h.h } }.onAppear { hue = colour.hsb.h }
        .accessibilityElement().accessibilityLabel("Colour wheel").accessibilityValue(colour.hex)
        .accessibilityAdjustableAction { let h = colour.hsb; set(Tint(hue: (h.h + ($0 == .increment ? 0.02 : 0.98)).truncatingRemainder(dividingBy: 1), h.s, h.b)) }
    }
    private func knob(_ c: Color) -> some View { Circle().fill(c).frame(width: 13, height: 13).overlay(Circle().strokeBorder(.white, lineWidth: 2)).overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 0.7).padding(-0.7)) }
}
private struct Sliders: View {
    let desk: Desk
    @State private var isRGB = false
    @State private var hue = 0.0
    @State private var text = ""
    @FocusState private var isTyping: Bool
    var body: some View {
        let c = desk.drawer.content.colour, s = desk.picture.space, h = c.hsb, now = h.s > 0.002 && h.b > 0.002 ? h.h : hue
        func put(_ t: Tint) { desk.drawer.content.colour = t }
        return VStack(spacing: 9) {
            if isRGB {
                Track(title: "Red", value: c.r, most: 255, colours: [Color(Tint(0, c.g, c.b), s), Color(Tint(1, c.g, c.b), s)]) { put(Tint($0, c.g, c.b)) }
                Track(title: "Green", value: c.g, most: 255, colours: [Color(Tint(c.r, 0, c.b), s), Color(Tint(c.r, 1, c.b), s)]) { put(Tint(c.r, $0, c.b)) }
                Track(title: "Blue", value: c.b, most: 255, colours: [Color(Tint(c.r, c.g, 0), s), Color(Tint(c.r, c.g, 1), s)]) { put(Tint(c.r, c.g, $0)) }
            } else {
                Track(title: "Hue", value: now, most: 360, colours: (0...12).map { Color(Tint(hue: Double($0) / 12, 1, 1), s) }) { hue = $0; put(Tint(hue: $0, h.s, h.b)) }
                Track(title: "Strength", value: h.s, most: 100, colours: [Color(Tint(hue: now, 0, h.b), s), Color(Tint(hue: now, 1, h.b), s)]) { hue = now; put(Tint(hue: now, $0, h.b)) }
                Track(title: "Light", value: h.b, most: 100, colours: [.black, Color(Tint(hue: now, h.s, 1), s)]) { hue = now; put(Tint(hue: now, h.s, $0)) }
            }
            HStack(spacing: 6) {
                Text("#").font(.system(size: 12.5)).accessibilityHidden(true)
                TextField("Colour as text", text: $text).textFieldStyle(.plain).font(.system(size: 12.5)).monospaced().focused($isTyping).padding(.horizontal, 7).frame(width: 78, height: 24).background(.white.opacity(0.13), in: .rect(cornerRadius: 7))
                    .onChange(of: text) { if isTyping, text.count >= 3, let t = Tint(text) { put(t) } }.onAppear { text = c.hex }.onChange(of: c) { if !isTyping { text = c.hex } }.onChange(of: isTyping) { if !isTyping { text = desk.drawer.content.colour.hex } }
                Spacer(minLength: 0)
                Choices(title: "Sliders", all: [("HSB", false), ("RGB", true)], chosen: isRGB, isSmall: true) { isRGB = $0 }
            }
        }
        .onAppear { hue = h.h }
    }
}
private struct Track: View {
    let title: String, value, most: Double
    let colours: [Color]
    let set: (Double) -> Void
    var body: some View {
        HStack(spacing: 7) {
            Text(title).font(.system(size: 11.5)).foregroundStyle(Tone.secondary).frame(width: 50, alignment: .leading)
            GeometryReader { g in
                let w = max(g.size.width - 14, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: colours, startPoint: .leading, endPoint: .trailing)).overlay(Capsule().strokeBorder(.white.opacity(0.3))).frame(height: 14)
                    Circle().strokeBorder(.white, lineWidth: 2.5).background(Circle().fill(.black.opacity(0.18))).frame(width: 16, height: 16).offset(x: value * w - 1)
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { set(min(max(($0.location.x - 7) / w, 0), 1)) })
            }
            Text("\(Int((value * most).rounded()))").font(.system(size: 11.5)).monospacedDigit().frame(width: 26, alignment: .trailing)
        }
        .frame(height: 24).accessibilityElement().accessibilityLabel(title).accessibilityValue("\(Int((value * most).rounded()))")
        .accessibilityAdjustableAction { set(min(max(value + ($0 == .increment ? 0.05 : -0.05), 0), 1)) }
    }
}
private struct Palettes: View {
    let desk: Desk
    @State private var isNaming = false
    var body: some View {
        let d = desk.drawer, p = d.palette, s = desk.picture.space
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                if isNaming { Entry(title: "Name of the palette", hint: "Name", text: p.name, ended: { isNaming = false }) { d.palette.name = $0 } } else {
                    Pick("Palette", p.id, d.content.palettes.map { ($0.name.isEmpty ? "Palette" : $0.name, $0.id) }) { d.content.palette = $0 }
                }
                Sign(symbol: "plus", help: "Put the colour into this palette", size: 12, width: 24, height: 26) { if p.all.count < 200 { d.palette.all.append(d.content.colour) } }
                Menu {
                    Button("New Palette") { let n = Colours(name: "My palette", all: [d.content.colour]); d.content.palettes.append(n); d.content.palette = n.id; isNaming = true }
                    Button("Palette of the Last Colours") { let n = Colours(name: "Last colours", all: d.content.last); d.content.palettes.append(n); d.content.palette = n.id }.disabled(d.content.last.isEmpty)
                    Button("Rename…") { isNaming = true }
                    Button("Delete This Palette", role: .destructive) { d.content.palettes.removeAll { $0.id == p.id }; d.content.palette = d.content.palettes[0].id }.disabled(d.content.palettes.count < 2)
                } label: { Image(systemName: "ellipsis").font(.system(size: 12, weight: .medium)).frame(width: 24, height: 26).contentShape(Rectangle()) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Palettes")
            }
            // Nine beside each other; more than three rows scroll
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(stride(from: 0, to: p.all.count, by: 9)), id: \.self) { from in
                        HStack(spacing: 4) {
                            ForEach(from..<min(from + 9, p.all.count), id: \.self) { i in
                                Button { d.content.colour = p.all[i] } label: { RoundedRectangle(cornerRadius: 5).fill(Color(p.all[i], s)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(p.all[i] == d.content.colour ? 1 : 0.22), lineWidth: p.all[i] == d.content.colour ? 2 : 1)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                                    .buttonStyle(.plain).help("#\(p.all[i].hex)").accessibilityLabel("\(p.name) \(p.all[i].hex)")
                                    .contextMenu { Button("Remove from the Palette") { var q = p; q.all.remove(at: i); d.palette = q } }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            .frame(height: Double(min(3, max(1, (p.all.count + 8) / 9))) * 24 - 4)
        }
    }
}

// MARK: The mixing area

/// A small board to mix colours on, with the oil brush. It is not part of the painting.
private struct MixArea: View {
    let desk: Desk
    @State private var picks = false
    var body: some View {
        VStack(spacing: 6) {
            MixFrame(desk: desk, picks: picks).clipShape(.rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.25)))
            HStack(spacing: 4) {
                Choices(title: "Mixing area", all: [("Mix", false), ("Pick", true)], chosen: picks, isSmall: true) { picks = $0 }
                Spacer(minLength: 0)
                Sign(symbol: "trash", help: "Clean the mixing area", size: 12, width: 26, height: 24) { MixView.shared?.clean() }
            }
        }
    }
}
private struct MixFrame: NSViewRepresentable {
    let desk: Desk, picks: Bool
    func makeNSView(context: Context) -> MixView { let v = MixView.shared ?? MixView(desk); MixView.shared = v; return v }
    func updateNSView(_ v: MixView, context: Context) { v.picks = picks }
}
final class MixView: NSView {
    static var shared: MixView?
    var picks = false
    private let desk: Desk, store = Store(folder: nil)
    private(set) var picture = PaintCore.Picture.new(436, 240, paper: Paper(.smooth, colour: Tint(hex: 0xF3EEE6)))
    private var stroke: PaintCore.Stroke?, image: CGImage?
    init(_ d: Desk) { desk = d; super.init(frame: .zero); setAccessibilityElement(true); setAccessibilityRole(.image); setAccessibilityLabel("Mixing area") }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    func clean() { picture = .new(436, 240, paper: picture.paper); image = nil; needsDisplay = true }
    private func at(_ e: NSEvent) -> V { let p = convert(e.locationInWindow, from: nil); return V(p.x * 436 / max(bounds.width, 1), p.y * 240 / max(bounds.height, 1)) }
    private func touch(_ e: NSEvent) -> Touch { Touch(at(e), time: CanvasView.time(e), pressure: e.subtype == .tabletPoint ? Double(e.pressure) : 0.8, isPen: true, zoom: 0.5) }
    private func pick(_ e: NSEvent) { let p = at(e); if let c = picture.colour(at: Int(p.x), Int(p.y)) { desk.drawer.content.colour = c } }
    private func show() { if let s = stroke { picture.set(target: s.laid(isFinal: false)) }; image = nil; needsDisplay = true }
    override func mouseDown(with e: NSEvent) {
        if picks || e.modifierFlags.contains(.option) { return pick(e) }
        var b = PaintCore.Brush.standard(.oil)
        b.size = 44; b.takes = 0.75; b.lasts = 9; b.steady = 0; b.relief = 0
        stroke = PaintCore.Stroke(picture, b, desk.drawer.content.colour, store, erases: false, at: at(e))
        stroke?.add([touch(e)]); show()
    }
    override func mouseDragged(with e: NSEvent) { if let s = stroke { s.add([touch(e)]); show() } else if picks || e.modifierFlags.contains(.option) { pick(e) } }
    override func mouseUp(with e: NSEvent) { if let s = stroke { s.finish(); picture.set(target: s.laid(isFinal: true)); stroke = nil; image = nil; needsDisplay = true } }
    override func draw(_ r: NSRect) {
        if image == nil { image = picture.image() }
        guard let i = image, let c = NSGraphicsContext.current?.cgContext else { return }
        c.translateBy(x: 0, y: bounds.height); c.scaleBy(x: 1, y: -1); c.interpolationQuality = .high; c.draw(i, in: bounds)
    }
}
