import NovrinUI
import PaintCore
import SwiftUI

struct StartPage: View {
    let desk: Desk, actions: Actions
    var body: some View {
        HStack(spacing: 44) {
            VStack(alignment: .leading, spacing: 0) {
                EmblemView(.paint).frame(width: 168).padding(.bottom, 16)
                Text("Novrin Paint").font(.system(size: 38, weight: .light)).padding(.bottom, 8).accessibilityAddTraits(.isHeader)
                Text("Natural brushes, layers and pen pressure.").font(.system(size: 16, weight: .light)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 26)
                HStack(spacing: 22) {
                    GoButton("New") { desk.showsNew = true }.disabled(!desk.isReady || desk.isOpening)
                    Button("Open…") { actions.run(.open) }.buttonStyle(.chip).disabled(!desk.isReady || desk.isOpening)
                }
                if desk.isOpening { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Opening…" + (desk.progress.map { $0 > 0.02 ? " \(Int($0 * 100)) %" : "" } ?? "")).font(.system(size: 13)) }.padding(.top, 18) }
                else if !desk.said.isEmpty { Words(desk.said).padding(.top, 18) }
            }
            .frame(width: 270, alignment: .leading)
            VStack(alignment: .leading, spacing: 12) {
                if desk.lefts.isEmpty, desk.drawer.content.recents.isEmpty {
                    Card { VStack(alignment: .leading, spacing: 12) {
                        Text("Your paintings will stand here.").font(.system(size: 16, weight: .medium))
                        Words("While you paint, the app keeps a safety copy every few seconds. A painting that you leave without saving waits here too.")
                        Words("A pen gives pressure, tilt and turning. With a mouse the speed of the hand takes the place of pressure.")
                    } }.frame(height: 190)
                } else {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 14) {
                            if !desk.lefts.isEmpty {
                                Heading("Go on painting")
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 240), spacing: 12)], alignment: .leading, spacing: 12) { ForEach(desk.lefts) { LeftCard(desk: desk, left: $0) } }
                            }
                            if !desk.drawer.content.recents.isEmpty {
                                Heading("Saved files").padding(.top, 4)
                                VStack(spacing: 4) { ForEach(desk.drawer.content.recents) { r in RecentLine(desk: desk, recent: r) } }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: 620, maxHeight: .infinity, alignment: .leading).padding(.vertical, 60)
        }
        .padding(.horizontal, 46).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
private struct LeftCard: View {
    let desk: Desk, left: Desk.Left
    @State private var image: NSImage?
    @State private var isOver = false
    var body: some View {
        Button { Task { await desk.reopen(left) } } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack { RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.08)); if let image { Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).clipShape(.rect(cornerRadius: 4)).padding(8) } else { Image(systemName: "paintbrush.pointed").font(.system(size: 26)).opacity(0.5) } }.frame(height: 120)
                Text(left.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(left.about.date.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 11.5)).foregroundStyle(Tone.secondary).lineLimit(1)
            }
            .padding(9).background(.white.opacity(isOver ? 0.18 : 0.1), in: .rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(desk.isOpening).onHover { isOver = $0 }.accessibilityLabel("Go on with “\(left.name)”, \(left.about.date.formatted(date: .abbreviated, time: .shortened))")
        .contextMenu { Button("Delete…", role: .destructive) { desk.delete(left) } }
        .overlay(alignment: .topTrailing) { Sign(symbol: "trash", help: "Delete “\(left.name)”", size: 11, width: 24, height: 24) { desk.delete(left) }.background(Color(hex: 0x261A36).opacity(0.8), in: .rect(cornerRadius: 8)).padding(14).opacity(isOver ? 1 : 0.55) }
        .task { image = NSImage(contentsOf: left.look) }
    }
}
private struct RecentLine: View {
    let desk: Desk, recent: Recent
    @State private var isOver = false
    var body: some View {
        let u = URL(fileURLWithPath: recent.path)
        Button { Task { await desk.open(u) } } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.richtext").font(.system(size: 14)).opacity(0.8)
                VStack(alignment: .leading, spacing: 1) { Text(u.deletingPathExtension().lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1); Text(u.deletingLastPathComponent().lastPathComponent).font(.system(size: 11.5)).foregroundStyle(Tone.secondary).lineLimit(1) }
                Spacer(minLength: 0)
                Text(verbatim: "\(recent.width) × \(recent.height)").font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Tone.secondary)
            }
            .padding(.horizontal, 12).frame(height: 42).background(.white.opacity(isOver ? 0.16 : 0.07), in: .rect(cornerRadius: 10)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(desk.isOpening).onHover { isOver = $0 }.accessibilityLabel("Open “\(u.deletingPathExtension().lastPathComponent)”")
        .contextMenu { Button("Take Out of This List") { desk.drawer.content.recents.removeAll { $0.id == recent.id } } }
    }
}

// MARK: Sheets

struct PaperChoice: View {
    @Binding var paper: PaintCore.Paper
    private static let colours: [(String, Tint)] = [("White", .white), ("Cream", Tint(hex: 0xF7F0E0)), ("Grey", Tint(hex: 0xB9B7B4)), ("Sand", Tint(hex: 0xD8C3A0)), ("Night", Tint(hex: 0x23252E)), ("Black", Tint(hex: 0x0C0C0E))]
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Choices(title: "Paper", all: PaintCore.Paper.Kind.allCases.map { ($0 == .drawing ? "Drawing" : $0 == .watercolour ? "Watercolour" : $0 == .laid ? "Laid" : $0.title, $0) }, chosen: paper.kind, fills: true) { paper.kind = $0 }
            HStack(spacing: 6) {
                ForEach(Self.colours, id: \.0) { n, c in dot(n, paper.colour == c) { Circle().fill(Color(c)) } action: { paper.colour = c } }
                dot("Clear", paper.colour == nil) { Checker().clipShape(Circle()) } action: { paper.colour = nil }
                Spacer(minLength: 6)
                Bar(title: "Seen grain", value: paper.relief, range: 0...1, unit: " %", factor: 100, width: 140) { paper.relief = $0 }
            }
            Bar(title: "Size of the grain", value: paper.scale, range: 0.5...4, digits: 1) { paper.scale = $0 }.opacity(paper.kind == .smooth ? 0.4 : 1).disabled(paper.kind == .smooth)
        }
    }
    private func dot(_ n: String, _ on: Bool, @ViewBuilder _ v: () -> some View, action: @escaping () -> Void) -> some View { Button(action: action) { v().frame(width: 20, height: 20).overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1)).padding(3.5).overlay(Circle().strokeBorder(.white, lineWidth: on ? 2 : 0)).contentShape(Rectangle()) }.buttonStyle(.plain).help(n).accessibilityLabel("Paper colour: \(n)").accessibilityAddTraits(on ? .isSelected : []) }
}
struct NewSheet: View {
    let desk: Desk
    @Environment(\.dismiss) private var dismiss
    @State private var width = 2400.0
    @State private var height = 1800.0
    @State private var paper = PaintCore.Paper(.drawing)
    @State private var space = PaintCore.Picture.Space.standard
    private static let sizes: [(String, Double, Double, Double)] = [("Sketch", 2400, 1800, 300), ("Square", 2400, 2400, 300), ("A4", 2480, 3508, 300), ("A4 wide", 3508, 2480, 300), ("A3 wide", 4961, 3508, 300), ("Screen", 3840, 2160, 144), ("Large", 8000, 6000, 300)]
    var body: some View {
        let isRight = Limits.fits(Int(width), Int(height))
        VStack(alignment: .leading, spacing: 16) {
            Text("New painting").font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) { ForEach(Self.sizes, id: \.0) { n, w, h, _ in
                let on = width == w && height == h
                Button { width = w; height = h } label: { VStack(spacing: 5) { ZStack { RoundedRectangle(cornerRadius: 2).strokeBorder(.white.opacity(0.9), lineWidth: 1.5).frame(width: 30 * w / max(w, h), height: 30 * h / max(w, h)) }.frame(height: 32); Text(n).font(.system(size: 11.5)) }.frame(width: 66, height: 62).background(.white.opacity(on ? 0.28 : 0.09), in: .rect(cornerRadius: 10)).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Size \(n)").accessibilityAddTraits(on ? .isSelected : [])
            } }
            HStack(spacing: 12) {
                NumberField("Width", value: $width, in: Double(Limits.smallest)...Double(Limits.side), unit: "wide"); NumberField("Height", value: $height, in: Double(Limits.smallest)...Double(Limits.side), unit: "high")
                Text("dots · up to \(Limits.most(Int(width), Int(height))) layers").font(.system(size: 12)).foregroundStyle(Tone.secondary)
            }
            Heading("Paper")
            PaperChoice(paper: $paper)
            HStack { Heading("Colours"); Spacer(); Choices(title: "Colours", all: PaintCore.Picture.Space.allCases.map { ($0.title, $0) }, chosen: space) { space = $0 } }
            HStack { Button("Cancel") { dismiss() }.buttonStyle(.chip).keyboardShortcut(.cancelAction); Spacer(); Button("Start Painting") { let w = Int(width), h = Int(height); let dpi = Self.sizes.first { $0.1 == width && $0.2 == height }?.3 ?? 300; dismiss(); Task { await desk.new(w, h, space: space, paper: paper, dpi: dpi) } }.buttonStyle(.chip).keyboardShortcut(.defaultAction).disabled(!isRight) }
        }
        .frame(width: 540)
    }
}
struct PaperSheet: View {
    let desk: Desk
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Paper").font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
            PaperChoice(paper: Binding { desk.picture.paper } set: { p in desk.change("Paper", key: "paper") { $0.paper = p } })
            Words("What is painted already stays as it is. New strokes feel the new paper.")
            HStack { Spacer(); Button("Done") { desk.close(); dismiss() }.buttonStyle(.chip).keyboardShortcut(.defaultAction) }
        }
        .frame(width: 520)
    }
}
struct SizeSheet: View {
    let desk: Desk
    @Environment(\.dismiss) private var dismiss
    @State private var width = 0.0
    @State private var height = 0.0
    var body: some View {
        let p = desk.picture, r = Double(p.width) / Double(p.height), range = Double(Limits.smallest)...Double(Limits.side)
        VStack(alignment: .leading, spacing: 16) {
            Text("Size of the painting").font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                NumberField("Width", value: Binding { width } set: { width = $0; height = min(max(($0 / r).rounded(), range.lowerBound), range.upperBound) }, in: range, unit: "wide")
                NumberField("Height", value: Binding { height } set: { height = $0; width = min(max(($0 * r).rounded(), range.lowerBound), range.upperBound) }, in: range, unit: "high")
                Text("dots").font(.system(size: 12)).foregroundStyle(Tone.secondary)
            }
            Words("Everything is scaled. To cut something off, use the Cut the Canvas tool (C).")
            HStack { Button("Cancel") { dismiss() }.buttonStyle(.chip).keyboardShortcut(.cancelAction); Spacer(); Button("Scale") { desk.scale(Int(width), Int(height)); dismiss() }.buttonStyle(.chip).keyboardShortcut(.defaultAction).disabled(!Limits.fits(Int(width), Int(height))) }
        }
        .frame(width: 420).onAppear { width = Double(p.width); height = Double(p.height) }
    }
}
struct ExportSheet: View {
    let desk: Desk, actions: Actions
    @Environment(\.dismiss) private var dismiss
    @State private var e = Export()
    var body: some View {
        let p = desk.picture
        VStack(alignment: .leading, spacing: 16) {
            Text("Export").font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
            Choices(title: "Kind", all: Export.Kind.allCases.map { ($0.rawValue, $0) }, chosen: e.kind, fills: true) { e.kind = $0 }
            Words(words)
            if e.kind != .psd { Choices(title: "Size", all: [1, 2, 4].map { ("\(max(1, p.width / $0)) × \(max(1, p.height / $0))", $0) }, chosen: e.shrink, fills: true) { e.shrink = $0 } }
            if e.kind == .jpeg || e.kind == .heic { Bar(title: "Quality", value: e.quality, range: 0.3...1, unit: " %", factor: 100) { e.quality = $0 } }
            if e.kind == .png || e.kind == .tiff { Tick(title: "16 bits for each colour (larger file)", isOn: e.isDeep) { e.isDeep = $0 } }
            if e.kind != .jpeg, p.paper.colour != nil { Tick(title: "With the paper", isOn: e.hasPaper) { e.hasPaper = $0 } }
            HStack { Button("Cancel") { dismiss() }.buttonStyle(.chip).keyboardShortcut(.cancelAction); Spacer(); Button("Export…") { let e = e; dismiss(); actions.export(e) }.buttonStyle(.chip).keyboardShortcut(.defaultAction) }
        }
        .frame(width: 440)
    }
    private var words: String { switch e.kind {
    case .png: "Exact, and clear parts stay clear."
    case .jpeg: "Small, for sending and the web. Clear parts become white."
    case .tiff: "Exact, for printing and other programs."
    case .heic: "Small and good, for Apple devices."
    case .pdf: "One page, as large as the painting when printed."
    case .psd: "With all layers, groups and masks, for other painting programs. 8 bits for each colour."
    } }
}
struct FilmSheet: View {
    let desk: Desk, actions: Actions
    @Environment(\.dismiss) private var dismiss
    @State private var images: [CGImage] = []
    @State private var at = 0
    @State private var isPlaying = true
    @Environment(\.accessibilityReduceMotion) private var calm
    var body: some View {
        VStack(spacing: 14) {
            ZStack { RoundedRectangle(cornerRadius: 12).fill(.black.opacity(0.25)); if images.indices.contains(at) { Image(decorative: images[at], scale: 1).resizable().aspectRatio(contentMode: .fit).padding(8) } else { ProgressView() } }.frame(width: 640, height: 440).accessibilityElement().accessibilityLabel("The painting after step \(at + 1) of \(images.count)")
            HStack(spacing: 10) {
                Sign(symbol: isPlaying ? "pause.fill" : "play.fill", help: isPlaying ? "Stop" : "Play") { if !isPlaying, at >= images.count - 1 { at = 0 }; isPlaying.toggle() }
                Bar(title: "Step", value: Double(at + 1), range: 1...Double(max(images.count, 2))) { isPlaying = false; at = min(max(Int($0) - 1, 0), max(images.count - 1, 0)) }
                Button("Save as a Film…") { let f = desk.film; dismiss(); actions.film(f) }.buttonStyle(.chip).disabled(images.isEmpty)
                Button("Done") { dismiss() }.buttonStyle(.chip).keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 640)
        .task { let f = desk.film; images = await Desk.apart { f.images() }; if calm { isPlaying = false; at = max(images.count - 1, 0) } }
        .task(id: isPlaying) { while isPlaying, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(90)); if Task.isCancelled || images.isEmpty { continue }; if at < images.count - 1 { at += 1 } else { isPlaying = false } } }
    }
}
