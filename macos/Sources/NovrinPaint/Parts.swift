import NovrinUI
import PaintCore
import SwiftUI

extension Color { init(_ c: Tint, _ s: PaintCore.Picture.Space = .standard) { self.init(s == .wide ? .displayP3 : .sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1) } }

/// A small button with a sign.
struct Sign: View {
    let symbol: String, help: String
    var isOn = false, size = 15.0, width = 32.0, height = 32.0
    let action: () -> Void
    @State private var isOver = false
    @Environment(\.isEnabled) private var isEnabled
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).frame(width: width, height: height)
                .background(.white.opacity(isOn ? 0.32 : isOver && isEnabled ? 0.16 : 0), in: .rect(cornerRadius: 9)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(isEnabled ? 1 : 0.35).onHover { isOver = $0 }.help(help).accessibilityLabel(help).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
struct Rule: View { var body: some View { Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: 20).padding(.horizontal, 3).accessibilityHidden(true) } }
struct Words: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 12.5)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true) }
}
struct Heading: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader) }
}
/// A panel beside the canvas.
struct Beside: ViewModifier { func body(content: Content) -> some View { content.background(.white.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tone.edge)) } }
struct Floating: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Color(hex: 0x261A36).opacity(0.94), in: .rect(cornerRadius: 12, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.16))).shadow(color: .black.opacity(0.28), radius: 9, y: 3)
    }
}

/// A bar that is pulled to a value, with its name and number in it.
struct Bar: View {
    let title: String
    let value: Double, range: ClosedRange<Double>
    var unit = "", factor = 1.0, digits = 0
    /// Small values get more room than large ones.
    var curve = 1.0
    var width: CGFloat? = nil
    var ended: () -> Void = {}
    let set: (Double) -> Void
    @State private var isOver = false
    private var part: Double { pow(min(max((value - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1), 1 / curve) }
    private var words: String { (value * factor).formatted(.number.grouping(.never).precision(.fractionLength(digits))) + unit }
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8).fill(.white.opacity(isOver ? 0.15 : 0.1))
                Rectangle().fill(.white.opacity(0.24)).frame(width: g.size.width * part)
                HStack(spacing: 4) { Text(title).lineLimit(1); Spacer(minLength: 2); Text(words).monospacedDigit().lineLimit(1).fixedSize() }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 9)
            }
            .clipShape(.rect(cornerRadius: 8)).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { set(at($0.location.x / max(g.size.width, 1))) }.onEnded { _ in ended() })
        }
        .frame(width: width, height: 26).onHover { isOver = $0 }
        .accessibilityElement().accessibilityLabel(title).accessibilityValue(words)
        .accessibilityAdjustableAction { set(at(part + ($0 == .increment ? 0.05 : -0.05))); ended() }
    }
    private func at(_ x: Double) -> Double {
        let v = range.lowerBound + pow(min(max(x, 0), 1), curve) * (range.upperBound - range.lowerBound), step = pow(10, -Double(digits)) / factor
        return min(max((v / step).rounded() * step, range.lowerBound), range.upperBound)
    }
}
/// A few choices beside each other.
struct Choices<T: Hashable>: View {
    let title: String, all: [(String, T)], chosen: T
    var fills = false, isSmall = false
    let set: (T) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(all, id: \.1) { name, v in
                let on = v == chosen
                Button { set(v) } label: { Text(name).font(.system(size: isSmall ? 12 : 12.5, weight: on ? .semibold : .medium)).lineLimit(1).fixedSize(horizontal: !fills, vertical: true).padding(.horizontal, fills ? 2 : 9).frame(maxWidth: fills ? .infinity : nil).frame(height: isSmall ? 22 : 24).background(.white.opacity(on ? 0.3 : 0), in: .rect(cornerRadius: 7)).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("\(title): \(name)").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2).background(.white.opacity(0.1), in: .rect(cornerRadius: 9))
    }
}
/// A menu that looks like a field.
struct Pick<Value: Hashable>: View {
    let title: String, value: Value, all: [(String, Value)]
    let set: (Value) -> Void
    init(_ title: String, _ value: Value, _ all: [(String, Value)], set: @escaping (Value) -> Void) { self.title = title; self.value = value; self.all = all; self.set = set }
    var body: some View {
        let name = all.first { $0.1 == value }?.0 ?? "–"
        Menu { Picker(title, selection: Binding { value } set: { if $0 != value { set($0) } }) { ForEach(all, id: \.1) { Text($0.0).tag($0.1) } }.pickerStyle(.inline).labelsHidden() } label: {
            HStack(spacing: 4) { Text(name).lineLimit(1); Spacer(minLength: 0); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.7) }
                .font(.system(size: 12.5, weight: .medium)).padding(.horizontal, 9).frame(height: 26).background(.white.opacity(0.13), in: .rect(cornerRadius: 8)).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("\(title): \(name)")
    }
}
struct Tick: View {
    let title: String, isOn: Bool
    let set: (Bool) -> Void
    var body: some View {
        Button { set(!isOn) } label: {
            HStack(spacing: 6) { Image(systemName: isOn ? "checkmark.square.fill" : "square").font(.system(size: 13)); Text(title).font(.system(size: 12.5, weight: .medium)).lineLimit(1) }.fixedSize().frame(height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
/// Text where every key press counts at once.
struct Entry: View {
    let title: String, hint: String, text: String
    var ended: () -> Void = {}
    let set: (String) -> Void
    @FocusState private var isFocused: Bool
    var body: some View {
        TextField(title, text: Binding { text } set: { set(String($0.replacingOccurrences(of: "\n", with: " ").prefix(Limits.name))) }, prompt: Text(hint).foregroundStyle(.white.opacity(0.6))).textFieldStyle(.plain).font(.system(size: 13)).focused($isFocused)
            .padding(.horizontal, 9).frame(height: 28).background(.white.opacity(0.13), in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(isFocused ? 0.5 : 0.14)))
            .accessibilityLabel(title).onSubmit(ended).onChange(of: isFocused) { if !isFocused { ended() } }
    }
}
struct Checker: View { var body: some View { Canvas { c, s in c.fill(Path(CGRect(origin: .zero, size: s)), with: .color(Color(white: 0.9))); for y in 0..<Int(s.height / 5) + 1 { for x in 0..<Int(s.width / 5) + 1 where (x + y) % 2 == 0 { c.fill(Path(CGRect(x: x * 5, y: y * 5, width: 5, height: 5)), with: .color(Color(white: 0.72))) } } } } }

// MARK: How a brush looks

/// Strokes for the list of brushes, painted by the same engine.
enum Sample {
    private static let queue = DispatchQueue(label: "org.novrin.paint.samples", qos: .userInitiated)
    @MainActor private struct Key: Hashable { let brush: PaintCore.Brush, w: Int, h: Int }
    @MainActor private static var known: [Key: CGImage] = [:]
    @MainActor static func image(_ b: PaintCore.Brush, _ w: Int, _ h: Int) async -> CGImage? {
        let key = Key(brush: b, w: w, h: h)
        if let i = known[key] { return i }
        let i = await withCheckedContinuation { c in queue.async { c.resume(returning: make(b, w, h)) } }
        if known.count > 300 { known = [:] }
        if let i { known[key] = i }
        return i
    }
    static func make(_ b: PaintCore.Brush, _ w: Int, _ h: Int) -> CGImage? {
        let store = Store(folder: nil)
        var p = PaintCore.Picture.new(w, h, paper: Paper(.drawing, colour: nil))
        var b = b
        let H = Double(h), W = Double(w)
        b.size = min(max(b.size * 0.8, 3), H * ([.air, .water, .smudge].contains(b.kind) ? 0.6 : 0.46))
        b.steady = 0
        func stroke(_ b: PaintCore.Brush, _ c: Tint, _ f: (Double) -> V) {
            let n = 90
            func touch(_ i: Int) -> Touch { let t = Double(i) / Double(n); return Touch(f(t), time: Double(i) / 90, pressure: 0.12 + 0.88 * pow(sin(t * .pi), 0.8), tilt: V(0.25, 0.2), isPen: true) }
            guard let s = PaintCore.Stroke(p, b, c, store, erases: false, at: f(0)) else { return }
            s.add((0...n).map(touch)); s.finish()
            p.set(target: s.laid(isFinal: true))
        }
        let ink = Tint(hex: 0xF7ECFF)
        if b.kind == .smudge || b.kind == .rubber {
            var under = PaintCore.Brush.standard(.marker)
            under.size = H * 0.2; under.strength = 1; under.flow = 1; under.steady = 0
            for (i, c) in [0xE8A33D, 0xD9626B, 0x9C7BD8].enumerated() { stroke(under, Tint(hex: UInt32(c))) { V(W * (0.06 + 0.88 * $0), H * (0.27 + 0.23 * Double(i))) } }
        }
        stroke(b, ink) { V(W * (0.09 + 0.82 * $0), H * (0.5 - 0.2 * sin($0 * 2 * .pi))) }
        return p.image(paper: false)
    }
}
extension PaintCore.Brush: Hashable { public func hash(into h: inout Hasher) { h.combine(id); h.combine(size); h.combine(kind) } }
struct SampleView: View {
    let brush: PaintCore.Brush
    var width = 140.0, height = 30.0
    @State private var image: CGImage?
    var body: some View {
        ZStack { if let i = image { Image(decorative: i, scale: 2) } }
            .frame(width: width, height: height)
            .task(id: brush) { if image != nil { try? await Task.sleep(for: .milliseconds(60)); if Task.isCancelled { return } }; if let i = await Sample.image(brush, Int(width * 2), Int(height * 2)), !Task.isCancelled { image = i } }
            .accessibilityHidden(true)
    }
}
