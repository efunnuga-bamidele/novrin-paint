import NovrinUI
import PaintCore
import SwiftUI

struct RootView: View {
    @Bindable var desk: Desk
    let canvas: CanvasView, thumbs: Thumbs, actions: Actions
    var body: some View {
        ZStack(alignment: .top) {
            Backdrop(.plum)
            if desk.page == .paint {
                VStack(spacing: 7) {
                    TopBar(desk: desk, canvas: canvas, actions: actions).frame(height: 36)
                    Trouble1(desk: desk, actions: actions)
                    HStack(alignment: .top, spacing: 8) {
                        ToolColumn(desk: desk, canvas: canvas)
                        if desk.drawer.content.showsBrushes { BrushPanel(desk: desk) }
                        VStack(spacing: 6) { OptionBar(desk: desk); CanvasArea(desk: desk, canvas: canvas) }
                        VStack(spacing: 8) { ColourPanel(desk: desk); LayerPanel(desk: desk, thumbs: thumbs) }.frame(width: 236)
                    }
                }
                .padding(EdgeInsets(top: 6, leading: 10, bottom: 11, trailing: 11))
            } else { StartPage(desk: desk, actions: actions) }
        }
        .ignoresSafeArea()
        .sheet(isPresented: $desk.showsNew) { NewSheet(desk: desk).modifier(SheetLook()) }
        .sheet(isPresented: $desk.showsExport) { ExportSheet(desk: desk, actions: actions).modifier(SheetLook()) }
        .sheet(isPresented: $desk.showsFilm) { FilmSheet(desk: desk, actions: actions).modifier(SheetLook()) }
        .sheet(isPresented: $desk.showsSize) { SizeSheet(desk: desk).modifier(SheetLook()) }
        .sheet(isPresented: $desk.showsPaper) { PaperSheet(desk: desk).modifier(SheetLook()) }
        .sheet(isPresented: $desk.showsBrush) { BrushSheet(desk: desk).modifier(SheetLook()) }
        .foregroundStyle(.white).tint(Palette.plum.bright).environment(\.palette, .plum).environment(\.colorScheme, .dark)
    }
}
struct SheetLook: ViewModifier {
    func body(content: Content) -> some View { content.padding(24).background(Backdrop(.plum)).foregroundStyle(.white).tint(Palette.plum.bright).environment(\.palette, .plum).environment(\.colorScheme, .dark) }
}

/// What the user has to know about the safety of the work.
private struct Trouble1: View {
    let desk: Desk, actions: Actions
    var body: some View {
        if let p = desk.keeper.problem { line("The painting is only in memory now. \(p) The app tries again by itself.") { Button("Save as a File…") { actions.run(.saveAs) }.buttonStyle(.chip) } }
        else if desk.isShort { line("Memory is getting short. Forgetting the undo steps, or fewer layers, makes room.") { Button("Forget Undo Steps") { desk.forgetUndo() }.buttonStyle(.chip) } }
    }
    private func line(_ t: String, @ViewBuilder _ b: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tone.warning).accessibilityHidden(true)
            Text(t).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            b()
        }
        .padding(10).background(Palette.plum.dark.opacity(0.8), in: .rect(cornerRadius: 12))
    }
}

// MARK: Above

private struct TopBar: View {
    @Bindable var desk: Desk
    let canvas: CanvasView, actions: Actions
    var body: some View {
        let e = desk.editor
        HStack(spacing: 4) {
            Color.clear.frame(width: 66, height: 1)
            Button { actions.run(.start) } label: {
                HStack(spacing: 6) { Image(systemName: "square.grid.2x2"); Text("Paintings") }.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10).frame(height: 30).background(.white.opacity(0.13), in: .rect(cornerRadius: 9)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("All paintings").accessibilityLabel("Paintings")
            Text(desk.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle).padding(.leading, 6)
            Text(state).font(.system(size: 12)).foregroundStyle(desk.keeper.problem == nil ? Tone.secondary : Tone.warning).lineLimit(1).fixedSize()
            Spacer(minLength: 4)
            Sign(symbol: "arrow.uturn.backward", help: "Undo" + (e.undoName.map { " \($0)" } ?? "")) { desk.undo() }.disabled(e.undoName == nil)
            Sign(symbol: "arrow.uturn.forward", help: "Redo" + (e.redoName.map { " \($0)" } ?? "")) { desk.redo() }.disabled(e.redoName == nil)
            Rule()
            Sign(symbol: "sidebar.left", help: "Show the brushes", isOn: desk.drawer.content.showsBrushes, size: 14) { desk.drawer.content.showsBrushes.toggle() }
            Sign(symbol: "photo.badge.plus", help: "Add a picture as a layer") { actions.run(.addPicture) }
            Sign(symbol: "play.rectangle", help: "See how it was painted") { actions.run(.film) }.disabled(desk.film.frames.isEmpty)
            Rule()
            Sign(symbol: "square.and.arrow.down", help: "Save (⌘S)") { actions.run(.save) }
            Button { actions.run(.export) } label: {
                HStack(spacing: 6) { Image(systemName: "square.and.arrow.up").font(.system(size: 11, weight: .bold)); Text("Export") }.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 30)
                    .background(LinearGradient(colors: [Color(hex: 0xD98BC6), Color(hex: 0x8A4B9E)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 9)).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Export as PNG, JPEG, TIFF, HEIC, PDF or PSD").accessibilityLabel("Export")
        }
    }
    private var state: String { desk.keeper.problem != nil ? "not safe yet" : desk.origin == nil ? "kept in the app" : desk.origin!.isChanged ? "changed" : "saved" }
}

// MARK: Left

private struct ToolColumn: View {
    let desk: Desk, canvas: CanvasView
    private static let groups: [[Tool]] = [[.brush, .rubber, .pick], [.fill, .gradient], [.box, .ellipse, .lasso, .like], [.move, .crop, .guide, .hand]]
    var body: some View { ViewThatFits(in: .vertical) { column(32); column(27) } }
    private func column(_ height: Double) -> some View {
        VStack(spacing: 1) {
            ForEach(Array(Self.groups.enumerated()), id: \.offset) { i, g in
                if i > 0 { Rectangle().fill(.white.opacity(0.16)).frame(width: 24, height: 1).padding(.vertical, height > 30 ? 5 : 3) }
                ForEach(g, id: \.self) { t in Sign(symbol: t.symbol, help: "\(t.title) (\(t.key.uppercased()))", isOn: desk.tool == t, size: 15, width: 38, height: height) { desk.tool = t; canvas.focus() } }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6).frame(width: 46).modifier(Beside()).accessibilityElement(children: .contain).accessibilityLabel("Tools")
    }
}

// MARK: The canvas

private struct CanvasFrame: NSViewRepresentable {
    let canvas: CanvasView
    final class Holder: NSView { override var isFlipped: Bool { true } }
    /// The canvas lives as long as the window; only its place comes and goes.
    func makeNSView(context: Context) -> Holder { let b = Holder(); put(b); return b }
    func updateNSView(_ b: Holder, context: Context) { if canvas.superview !== b { put(b) } }
    private func put(_ b: Holder) { canvas.removeFromSuperview(); canvas.frame = b.bounds; canvas.autoresizingMask = [.width, .height]; b.addSubview(canvas); let c = canvas; Task { @MainActor in c.focus() } }
}
private struct CanvasArea: View {
    let desk: Desk, canvas: CanvasView
    var body: some View {
        ZStack(alignment: .bottom) {
            CanvasFrame(canvas: canvas)
            HStack(alignment: .bottom, spacing: 8) {
                if let b = desk.busy { HStack(spacing: 8) { ProgressView().controlSize(.small); Text(b).font(.system(size: 13)) }.padding(.horizontal, 12).frame(height: 32).modifier(Floating()).allowsHitTesting(false) }
                else if !desk.said.isEmpty { Text(desk.said).font(.system(size: 13)).lineLimit(3).padding(.horizontal, 12).padding(.vertical, 8).modifier(Floating()).allowsHitTesting(false) }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    if desk.turn != 0 { Button { canvas.turn(to: 0) } label: { Text("\(Int((desk.turn * 180 / .pi).rounded()))°").font(.system(size: 12, weight: .semibold)).monospacedDigit().frame(width: 44, height: 30).contentShape(Rectangle()) }.buttonStyle(.plain).help("Upright again").accessibilityLabel("View turned by \(Int((desk.turn * 180 / .pi).rounded())) degrees. Upright again") }
                    Sign(symbol: "rotate.left", help: "Turn the view left", size: 12, width: 28) { canvas.turn(to: canvas.camera.angle - .pi / 12) }
                    Sign(symbol: "rotate.right", help: "Turn the view right", size: 12, width: 28) { canvas.turn(to: canvas.camera.angle + .pi / 12) }
                    Sign(symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Mirror the view. The painting stays as it is", isOn: desk.isMirrored, size: 12, width: 30) { canvas.mirror() }
                    Rule()
                    Sign(symbol: "minus", help: "Zoom out (⌘−)", size: 12, width: 28) { canvas.zoom(by: 0.8) }
                    Button { canvas.zoom(to: 1) } label: { Text("\(desk.zoom < 0.1 ? (desk.zoom * 100).formatted(.number.precision(.fractionLength(1))) : "\(Int((desk.zoom * 100).rounded()))") %").font(.system(size: 12, weight: .semibold)).monospacedDigit().frame(width: 52, height: 30).contentShape(Rectangle()) }.buttonStyle(.plain).help("Real size (⌘0)").accessibilityLabel("Zoom \(Int((desk.zoom * 100).rounded())) percent. Go to real size")
                    Sign(symbol: "plus", help: "Zoom in (⌘+)", size: 12, width: 28) { canvas.zoom(by: 1.25) }
                    Sign(symbol: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left", help: "Whole painting (⌘1)", size: 11, width: 28) { canvas.fit() }
                }
                .modifier(Floating())
            }
            .padding(10)
        }
        .clipShape(.rect(cornerRadius: 14, style: .continuous)).overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tone.edge))
    }
}
