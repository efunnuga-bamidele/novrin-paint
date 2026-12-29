import NovrinUI
import PaintCore
import SwiftUI

struct BrushPanel: View {
    let desk: Desk
    var body: some View {
        let d = desk.drawer, now = desk.brush.id
        VStack(spacing: 6) {
            HStack { Heading("Brushes"); Spacer(minLength: 0); Sign(symbol: "slider.horizontal.3", help: "Change this brush", isOn: desk.showsBrush, size: 13, width: 28, height: 24) { desk.showsBrush = true } }.padding(.leading, 4)
            ScrollViewReader { r in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 3) {
                        ForEach(d.content.brushes) { b in
                            let on = b.id == now
                            Button { desk.take(b); desk.canvas()?.focus() } label: {
                                VStack(alignment: .leading, spacing: 0) {
                                    SampleView(brush: b, width: 136, height: 30)
                                    HStack(spacing: 4) { Text(b.name).lineLimit(1); Spacer(minLength: 0); Text(verbatim: "\(Int(b.size.rounded()))").monospacedDigit().foregroundStyle(Tone.secondary) }.font(.system(size: 11.5, weight: on ? .semibold : .regular))
                                }
                                .padding(.horizontal, 7).padding(.vertical, 4).background(.white.opacity(on ? 0.24 : 0.05), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(on ? 0.55 : 0))).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).id(b.id).accessibilityLabel("Brush \(b.name)").accessibilityAddTraits(on ? .isSelected : [])
                            .contextMenu {
                                Button("Change…") { desk.take(b); desk.showsBrush = true }
                                Button("Duplicate") { desk.take(d[d.keep(b, as: b.name + " copy")]) }
                                if Drawer.isOwn(b.id) { Button("Delete…", role: .destructive) { desk.delete(b) } } else { Button("As It Was at First") { d.reset(b.id) } }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                .onChange(of: now) { r.scrollTo(now) }.onAppear { r.scrollTo(now) }
            }
        }
        .padding(8).frame(width: 166).modifier(Beside()).accessibilityElement(children: .contain).accessibilityLabel("Brushes")
    }
}
extension Desk {
    func delete(_ b: PaintCore.Brush) {
        let a = NSAlert()
        a.messageText = "Delete the brush “\(b.name)”?"; a.informativeText = "What was painted with it stays as it is."
        a.addButton(withTitle: "Delete").hasDestructiveAction = true; a.addButton(withTitle: "Cancel")
        if ask(a) == .alertFirstButtonReturn { drawer.delete(b.id); if tool == .rubber, b.kind != .rubber { tool = .brush } }
    }
}

/// Everything about one brush, with a place to try it.
struct BrushSheet: View {
    let desk: Desk
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let b = desk.brush
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Entry(title: "Name of the brush", hint: "Name", text: b.name) { var n = desk.brush; n.name = $0; desk.brush = n }.frame(width: 220)
                Text(b.kind.title).font(.system(size: 12.5)).foregroundStyle(Tone.secondary)
                Spacer()
            }
            SampleView(brush: b, width: 660, height: 96).background(.white.opacity(0.06), in: .rect(cornerRadius: 12))
            HStack(alignment: .top, spacing: 18) {
                column("Tip") {
                    bar("Size", \.size, 1...2000, curve: 3); part("Strength", \.strength, 0.01...1); part(b.kind == .smudge ? "Pull" : "Flow", \.flow, 0.01...1)
                    if ![.water, .ink].contains(b.kind) { part("Hardness", \.hardness) }
                    part("Roundness", \.roundness, 0.05...1)
                    bar("Angle", \.angle, -180...180, unit: "°")
                    Tick(title: "Turns with the stroke", isOn: b.follows) { on in put { $0.follows = on } }
                }
                column("Paint") {
                    part("Paper is felt", \.grain)
                    part("Scatter", \.scatter)
                    if [.round, .flat, .dry, .oil].contains(b.kind) { bar("Paint lasts", \.lasts, 0...60, unit: b.lasts == 0 ? " = always" : " widths"); part("Mixes with the canvas", \.takes); part("Bristles", \.bristles, 0.05...1); part("Thickness", \.relief) }
                    if b.kind == .smudge { part("Mixes with the canvas", \.takes) }
                    if b.kind == .water { part("Darker edge", \.rim) }
                }
                column("Hand") {
                    part("Steadying", \.steady); part("Pressure changes size", \.pressureSize); part("Pressure changes flow", \.pressureFlow); part("Leaning makes it wider", \.tiltSize); part("Speed as pressure", \.speed)
                    Words("Speed counts where there is no pen: a fast mouse paints lighter.")
                    Bar(title: "Pen feel", value: desk.drawer.content.pen, range: 0.3...3, digits: 1) { desk.drawer.content.pen = $0 }.help("For all brushes. Below 1 a light hand is enough")
                }
            }
            HStack(spacing: 8) {
                Button("Save as a New Brush") { desk.take(desk.drawer[desk.drawer.keep(b, as: Drawer.isOwn(b.id) ? b.name + " copy" : "")]) }.buttonStyle(.chip)
                if Drawer.isOwn(b.id) { Button("Delete…") { desk.delete(b) }.buttonStyle(.chip) } else { Button("As It Was at First") { desk.drawer.reset(b.id) }.buttonStyle(.chip) }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.chip).keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 660)
    }
    private func put(_ f: (inout PaintCore.Brush) -> Void) { var b = desk.brush; f(&b); desk.brush = b }
    private func bar(_ t: String, _ k: WritableKeyPath<PaintCore.Brush, Double>, _ r: ClosedRange<Double>, unit: String = "", curve: Double = 1) -> some View { Bar(title: t, value: desk.brush[keyPath: k], range: r, unit: unit, curve: curve) { v in put { $0[keyPath: k] = v } } }
    private func part(_ t: String, _ k: WritableKeyPath<PaintCore.Brush, Double>, _ r: ClosedRange<Double> = 0...1) -> some View { Bar(title: t, value: desk.brush[keyPath: k], range: r, unit: " %", factor: 100) { v in put { $0[keyPath: k] = v } } }
    private func column(_ t: String, @ViewBuilder _ c: () -> some View) -> some View { VStack(alignment: .leading, spacing: 7) { Heading(t); c() }.frame(maxWidth: .infinity, alignment: .topLeading) }
}
