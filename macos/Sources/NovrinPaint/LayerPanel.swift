import NovrinUI
import PaintCore
import SwiftUI
import UniformTypeIdentifiers

/// Small pictures of the layers, made apart from the window.
@MainActor @Observable final class Thumbs {
    private(set) var all: [Int: CGImage] = [:]
    private(set) var masks: [Int: CGImage] = [:]
    @ObservationIgnored private var known: [Int: PaintCore.Sheet] = [:]
    @ObservationIgnored private var knownMasks: [Int: PaintCore.Sheet] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let queue = DispatchQueue(label: "org.novrin.paint.thumbs", qos: .utility)
    func update(_ p: PaintCore.Picture, soon: Bool = false) {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(soon ? 30 : 400))
            guard let self, !Task.isCancelled else { return }
            let old = known, oldMasks = knownMasks
            let r = await withCheckedContinuation { c in queue.async { c.resume(returning: Self.make(p, old, oldMasks)) } }
            if Task.isCancelled { return }
            let ids = Set(p.all.map(\.id))
            all = all.merging(r.0) { $1 }.filter { ids.contains($0.key) }; masks = masks.merging(r.1) { $1 }.filter { ids.contains($0.key) }
            known = Dictionary(uniqueKeysWithValues: p.all.map { ($0.id, $0.sheet) }); knownMasks = Dictionary(uniqueKeysWithValues: p.all.compactMap { l in l.mask.map { (l.id, $0) } })
        }
    }
    private nonisolated static func make(_ p: PaintCore.Picture, _ known: [Int: PaintCore.Sheet], _ knownMasks: [Int: PaintCore.Sheet]) -> ([Int: CGImage], [Int: CGImage]) {
        var a: [Int: CGImage] = [:], b: [Int: CGImage] = [:], shrink = 1
        while max(p.width, p.height) / shrink > 120 { shrink += 1 }
        for l in p.all {
            if !l.isGroup, known[l.id].map({ !$0.isSame(l.sheet) }) ?? true { a[l.id] = p.image(shrink: shrink, paper: false, only: l.id) }
            if let m = l.mask, knownMasks[l.id].map({ !$0.isSame(m) }) ?? true { b[l.id] = m.look(shrink) }
        }
        return (a, b)
    }
    func forget() { task?.cancel(); all = [:]; masks = [:]; known = [:]; knownMasks = [:] }
}

struct LayerPanel: View {
    let desk: Desk, thumbs: Thumbs
    @State private var naming: Int?
    @State private var aim: Aim?
    struct Aim: Equatable { var id: Int, place: Where; enum Where { case above, inside, below } }
    private struct Line: Identifiable { let layer: PaintCore.Layer, depth: Int; var id: Int { layer.id } }
    private func lines(_ l: [PaintCore.Layer], _ depth: Int = 0) -> [Line] { l.reversed().flatMap { [Line(layer: $0, depth: depth)] + ($0.isFolded ? [] : lines($0.children, depth + 1)) } }

    var body: some View {
        let p = desk.picture, l = p[p.active], isLocked = l.map { p.isLocked($0.id) } ?? true
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Pick("How the layer blends", l?.blend ?? .normal, PaintCore.Blend.allCases.map { ($0.title, $0) }) { b in if let l { desk.change("Blend") { $0.change(l.id) { $0.blend = b } } } }
                Bar(title: "", value: l?.opacity ?? 1, range: 0...1, unit: " %", factor: 100, width: 74, ended: { desk.close() }) { v in if let l { desk.change("Opacity", key: "opacity \(l.id)") { $0.change(l.id) { $0.opacity = v } } } }.accessibilityLabel("Opacity of the layer")
            }
            .disabled(l == nil || isLocked).opacity(isLocked ? 0.5 : 1)
            HStack(spacing: 2) {
                toggle("lock.fill", "Lock the layer", l?.isLocked ?? false) { $0.isLocked.toggle() }
                toggle("checkerboard.rectangle", "Paint only where there is paint", l?.keepsClear ?? false) { $0.keepsClear.toggle() }.disabled(l?.isGroup ?? true)
                toggle("arrow.turn.left.down", "Show only where the layer below has paint", l?.isClipped ?? false) { $0.isClipped.toggle() }
                if let l, l.mask != nil {
                    Menu {
                        Button(l.isMaskOn ? "Mask Off" : "Mask On") { desk.change("Mask") { $0.change(l.id) { $0.isMaskOn.toggle() } } }
                        Button("Apply the Mask") { desk.work("Apply Mask") { try $0.removeMask(l.id, applying: true, $1) } }.disabled(l.isGroup)
                        Button("Delete the Mask", role: .destructive) { desk.work("Delete Mask") { try $0.removeMask(l.id, applying: false, $1) } }
                    } label: { Image(systemName: "circle.lefthalf.filled").font(.system(size: 13, weight: .medium)).frame(width: 30, height: 26).background(.white.opacity(0.32), in: .rect(cornerRadius: 9)).contentShape(Rectangle()) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).accessibilityLabel("Mask")
                } else { Sign(symbol: "circle.lefthalf.filled", help: "Add a mask", size: 13, width: 30, height: 26) { if let l { desk.change("Add Mask") { try $0.addMask(l.id) } } }.disabled(l == nil || isLocked) }
                Spacer(minLength: 0)
                Sign(symbol: "chevron.up", help: "Layer up", size: 12, width: 26, height: 26) { if let l { desk.change("Move Layer") { try $0.shift(l.id, up: true) } } }
                Sign(symbol: "chevron.down", help: "Layer down", size: 12, width: 26, height: 26) { if let l { desk.change("Move Layer") { try $0.shift(l.id, up: false) } } }
            }
            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(lines(p.layers)) { i in row(i.layer, i.depth, p) }
                    HStack(spacing: 8) { Swatch(paper: p.paper); Text("Paper").font(.system(size: 12.5)).foregroundStyle(Tone.secondary); Spacer(minLength: 0) }.padding(.horizontal, 6).padding(.leading, 24).frame(height: 32).contentShape(Rectangle())
                        .onTapGesture { desk.showsPaper = true }.accessibilityElement(children: .combine).accessibilityLabel("Paper").accessibilityAddTraits(.isButton).accessibilityAction { desk.showsPaper = true }
                }
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never).frame(maxHeight: .infinity)
            HStack(spacing: 0) {
                Sign(symbol: "plus", help: "New layer (⇧⌘N)", size: 14, width: 30, height: 28) { desk.change("New Layer") { try $0.addLayer() } }
                Sign(symbol: "folder", help: "Put into a group (⌘G)", size: 13, width: 30, height: 28) { if let l { desk.change("Group") { try $0.group(l.id) } } }.disabled(l == nil)
                Sign(symbol: "plus.square.on.square", help: "Duplicate (⌘J)", size: 13, width: 30, height: 28) { if let l { desk.change("Duplicate") { try $0.duplicate(l.id) } } }.disabled(l == nil)
                Sign(symbol: "arrow.down.to.line", help: "Merge with the layer below (⌘E)", size: 13, width: 30, height: 28) { if let l { desk.work("Merge", "Merging…") { try $0.merge(l.id, $1) } } }.disabled(l == nil)
                Spacer(minLength: 0)
                Sign(symbol: "trash", help: "Delete the layer", size: 13, width: 30, height: 28) { if let l { desk.change("Delete Layer") { try $0.remove(l.id) } } }.disabled(l == nil || p.all.count < 2)
            }
        }
        .padding(10).modifier(Beside())
        .onChange(of: desk.editor.version) { thumbs.update(desk.picture) }
        .onAppear { thumbs.update(p, soon: true) }
        .accessibilityElement(children: .contain).accessibilityLabel("Layers")
    }
    private func toggle(_ s: String, _ help: String, _ on: Bool, _ body: @escaping (inout PaintCore.Layer) -> Void) -> some View {
        Sign(symbol: s, help: help, isOn: on, size: 13, width: 30, height: 26) { let id = desk.picture.active; desk.change(help) { $0.change(id, body) } }
    }
    private func row(_ l: PaintCore.Layer, _ depth: Int, _ p: PaintCore.Picture) -> some View {
        let on = p.active == l.id
        return HStack(spacing: 5) {
            Button { desk.change(l.isVisible ? "Hide Layer" : "Show Layer") { $0.change(l.id) { $0.isVisible.toggle() } } } label: { Image(systemName: l.isVisible ? "eye" : "eye.slash").font(.system(size: 11.5)).opacity(l.isVisible ? 0.9 : 0.45).frame(width: 20, height: 30).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("“\(l.name)” is \(l.isVisible ? "shown" : "hidden")")
            if l.isGroup {
                Button { desk.set { $0.change(l.id) { $0.isFolded.toggle() } } } label: { Image(systemName: l.isFolded ? "folder.fill" : "folder").font(.system(size: 15)).frame(width: 34, height: 30).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel(l.isFolded ? "Open the group" : "Close the group")
            } else {
                thumb(thumbs.all[l.id], on && !p.isOnMask).onTapGesture { desk.set { $0.choose(l.id) } }
            }
            if l.mask != nil { thumb(thumbs.masks[l.id], on && p.isOnMask).opacity(l.isMaskOn ? 1 : 0.4).onTapGesture { desk.set { $0.choose(l.id, mask: true) } }.accessibilityElement().accessibilityLabel("Mask of “\(l.name)”").accessibilityAddTraits(.isButton).accessibilityAction { desk.set { $0.choose(l.id, mask: true) } } }
            if naming == l.id {
                Entry(title: "Name of the layer", hint: "Name", text: l.name, ended: { naming = nil; desk.close() }) { t in desk.change("Name", key: "name \(l.id)") { $0.change(l.id) { $0.name = t } } }
            } else {
                Button { desk.set { $0.choose(l.id) } } label: {
                    HStack(spacing: 4) {
                        if l.isClipped { Image(systemName: "arrow.turn.left.down").font(.system(size: 9, weight: .bold)).opacity(0.75) }
                        Text(l.name).font(.system(size: 12.5, weight: on ? .semibold : .regular)).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                        if l.isLocked { Image(systemName: "lock.fill").font(.system(size: 9.5)).opacity(0.75) }
                    }
                    .frame(maxHeight: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain).simultaneousGesture(TapGesture(count: 2).onEnded { naming = l.id })
                .accessibilityLabel("Layer “\(l.name)”").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4).padding(.leading, Double(depth) * 12).frame(height: 36)
        .background(.white.opacity(on ? 0.22 : aim == Aim(id: l.id, place: .inside) ? 0.16 : 0), in: .rect(cornerRadius: 9))
        .overlay(alignment: aim?.place == .above ? .top : .bottom) { if let aim, aim.id == l.id, aim.place != .inside { Capsule().fill(.white).frame(height: 2.5) } }
        .contextMenu {
            Button("Rename…") { naming = l.id }
            Button("Choose What Is Painted") { desk.work("Choose Layer", choice: true) { $0.choose(painted: l.id, $1) } }.disabled(l.isGroup)
            if l.isGroup { Button("Ungroup") { desk.change("Ungroup") { try $0.ungroup(l.id) } } }
        }
        .onDrag { NSItemProvider(object: "layer \(l.id)" as NSString) }
        .onDrop(of: [.plainText], delegate: Drop(desk: desk, layer: l, aim: $aim))
    }
    private func thumb(_ i: CGImage?, _ on: Bool) -> some View {
        ZStack { Checker(); if let i { Image(decorative: i, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fit) } }
            .frame(width: 34, height: 28).clipShape(.rect(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(on ? 1 : 0.25), lineWidth: on ? 2 : 1))
    }
    private struct Swatch: View { let paper: PaintCore.Paper; var body: some View { ZStack { Checker(); if let c = paper.colour { Rectangle().fill(Color(c)) } }.frame(width: 34, height: 24).clipShape(.rect(cornerRadius: 5)).overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.25))) } }
    private struct Drop: DropDelegate {
        let desk: Desk, layer: PaintCore.Layer
        @Binding var aim: Aim?
        private func place(_ i: DropInfo) -> Aim { Aim(id: layer.id, place: layer.isGroup ? i.location.y < 9 ? .above : i.location.y > 27 ? .below : .inside : i.location.y < 18 ? .above : .below) }
        func dropEntered(info: DropInfo) { aim = place(info) }
        func dropUpdated(info: DropInfo) -> DropProposal? { aim = place(info); return DropProposal(operation: .move) }
        func dropExited(info: DropInfo) { aim = nil }
        func performDrop(info: DropInfo) -> Bool {
            let to = place(info)
            aim = nil
            guard let p = info.itemProviders(for: [.plainText]).first else { return false }
            _ = p.loadObject(ofClass: NSString.self) { s, _ in
                guard let t = s as? String, t.hasPrefix("layer "), let id = Int(t.dropFirst(6)) else { return }
                Task { @MainActor in desk.drop(id, on: to.id, to.place) }
            }
            return true
        }
    }
}
extension Desk {
    /// Puts a layer above, below or into another one.
    func drop(_ id: Int, on other: Int, _ w: LayerPanel.Aim.Where) {
        guard id != other else { return }
        change("Move Layer") { p in
            guard let at = p.place(of: other) else { return }
            if w == .inside { try p.move(id, to: other, at: p[other]!.children.count) } else { try p.move(id, to: at.group, at: w == .above ? at.index + 1 : at.index) }
        }
    }
}
extension PaintCore.Sheet {
    /// A small grey picture of a mask.
    func look(_ n: Int) -> CGImage? {
        let w = max(1, grid.width / n), h = max(1, grid.height / n)
        var b = [UInt8](repeating: UInt8(min(max(Float(blank), 0), 1) * 255), count: w * h)
        for (i, t) in tiles.enumerated() { guard let t else { continue }; let o = grid.box(i)
            t.readValues { v in for y in (o.y0 + n - 1) / n..<max((o.y0 + n - 1) / n, min(h, (o.y1 + n - 1) / n)) { for x in (o.x0 + n - 1) / n..<max((o.x0 + n - 1) / n, min(w, (o.x1 + n - 1) / n)) { b[y * w + x] = UInt8(min(max(Float(v[(y * n - o.y0) * Side.n + x * n - o.x0]), 0), 1) * 255) } } } }
        return CGDataProvider(data: Data(b) as CFData).flatMap { CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent) }
    }
}
