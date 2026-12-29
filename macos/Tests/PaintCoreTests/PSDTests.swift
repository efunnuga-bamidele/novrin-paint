import CoreGraphics
import Foundation
import ImageIO
@testable import PaintCore
import Testing

/// Reads a PSD the way Adobe's description says, and complains about every byte that is not where it should be.
private struct Reader {
    struct Bad: Error { let what: String }
    struct Rec { var box = Box.none, ids: [(Int16, Int)] = [], blend = "", opacity = 0, clip = 0, flags = 0, mask: Box?, maskFlags = 0, maskColour = 0, name = "", section = 0, sectionBlend = "", planes: [Int16: [UInt8]] = [:] }
    private(set) var d: [UInt8], at = 0
    var width = 0, height = 0, channels = 0, records: [Rec] = [], isAlphaFirst = false, merged: [[UInt8]] = [], resources: [Int: [UInt8]] = [:]

    mutating func take(_ n: Int) throws -> ArraySlice<UInt8> { guard n >= 0, at + n <= d.count else { throw Bad(what: "end at \(at)+\(n)") }; defer { at += n }; return d[at..<at + n] }
    mutating func num(_ n: Int) throws -> Int { try take(n).reduce(0) { $0 << 8 | Int($1) } }
    mutating func signed(_ n: Int) throws -> Int { let v = try num(n); return v >= 1 << (n * 8 - 1) ? v - 1 << (n * 8) : v }
    mutating func text(_ n: Int) throws -> String { String(decoding: try take(n), as: UTF8.self) }
    func need(_ ok: Bool, _ what: String) throws { if !ok { throw Bad(what: what + " at \(at)") } }

    static func unpack(_ r: ArraySlice<UInt8>, _ w: Int) throws -> [UInt8] {
        var o: [UInt8] = [], i = r.startIndex
        while i < r.endIndex {
            let n = Int(Int8(bitPattern: r[i])); i += 1
            if n >= 0 { guard i + n + 1 <= r.endIndex else { throw Bad(what: "row") }; o += r[i...(i + n)]; i += n + 1 } else if n > -128 { guard i < r.endIndex else { throw Bad(what: "row") }; o += [UInt8](repeating: r[i], count: 1 - n); i += 1 }
        }
        guard o.count == w else { throw Bad(what: "row of \(o.count) for \(w)") }
        return o
    }
    init(_ data: Data) throws {
        d = [UInt8](data)
        try need(text(4) == "8BPS" && num(2) == 1 && take(6).allSatisfy { $0 == 0 }, "head")
        channels = try num(2); height = try num(4); width = try num(4)
        try need(num(2) == 8 && num(2) == 3, "depth"); try need(num(4) == 0, "colours")
        let rEnd = try num(4) + at
        while at < rEnd { try need(text(4) == "8BIM", "resource"); let id = try num(2); try need(num(2) == 0, "name"); let n = try num(4); resources[id] = Array(try take(n)); if n % 2 == 1 { _ = try take(1) } }
        try need(at == rEnd, "resources")
        let lmEnd = try num(4) + at, liLength = try num(4), liEnd = liLength + at
        try need(liLength % 2 == 0, "even")
        let c = try signed(2); isAlphaFirst = c < 0
        for _ in 0..<abs(c) {
            var r = Rec()
            let t = try signed(4), l = try signed(4), b = try signed(4), q = try signed(4); r.box = Box(l, t, q, b)
            for _ in 0..<(try num(2)) { r.ids.append((Int16(try signed(2)), try num(4))) }
            try need(text(4) == "8BIM", "blend"); r.blend = try text(4); r.opacity = try num(1); r.clip = try num(1); r.flags = try num(1); try need(num(1) == 0, "fill")
            let xEnd = try num(4) + at
            let m = try num(4)
            if m > 0 { try need(m == 20, "mask"); let t = try signed(4), l = try signed(4), b = try signed(4), q = try signed(4); r.mask = Box(l, t, q, b); r.maskColour = try num(1); r.maskFlags = try num(1); _ = try take(2) }
            _ = try take(try num(4))
            let n = try num(1); _ = try take(n); let pad = (4 - (n + 1) % 4) % 4; _ = try take(pad)
            while at < xEnd {
                try need(text(4) == "8BIM", "block"); let k = try text(4), n = try num(4), end = at + n
                if k == "luni" { let u = try num(4); r.name = String(decoding: try (0..<u).map { _ in UInt16(try num(2)) }, as: UTF16.self) }
                if k == "lsct" { r.section = try num(4); if n >= 12 { try need(text(4) == "8BIM", "section"); r.sectionBlend = try text(4) } }
                try need(at <= end, "block length"); at = end
            }
            try need(at == xEnd, "extra")
            records.append(r)
        }
        for i in records.indices { for (id, n) in records[i].ids {
            let end = at + n, b = id == -2 ? records[i].mask! : records[i].box, w = b.width, h = b.height, kind = try num(2)
            if kind == 0 { records[i].planes[id] = Array(try take(w * h)) } else {
                try need(kind == 1, "packing"); let sizes = try (0..<h).map { _ in try num(2) }
                records[i].planes[id] = try sizes.flatMap { try Self.unpack(try take($0), w) }
            }
            try need(at == end, "channel length")
        } }
        try need(liEnd - at < 4 && liEnd >= at, "layers"); at = liEnd
        try need(num(4) == 0 && at == lmEnd, "global mask")
        try need(num(2) == 1, "merged packing")
        let sizes = try (0..<channels * height).map { _ in try num(2) }
        for c in 0..<channels { merged.append(try (0..<height).flatMap { try Self.unpack(try take(sizes[c * height + $0]), width) }) }
        try need(at == d.count, "rest")
    }
}

@Suite struct Layered {
    let s = Store(folder: nil)
    /// Builds the picture again from the layers of the file.
    private func again(_ r: Reader) throws -> Picture {
        var p = Picture(r.width, r.height), stack: [[Layer]] = [[]], id = 1
        p.paper = Paper(.smooth, colour: nil)
        for x in r.records {
            if x.section == 3 { stack.append([]); continue }
            var l = Layer(id, x.name, p.grid); id += 1
            if x.section != 0 { l.isGroup = true; l.children = stack.removeLast() } else if !x.box.isEmpty {
                let w = x.box.width, a = x.planes[-1]!, c = (0..<3).map { x.planes[Int16($0)]! }
                l.sheet.change(p.grid.tiles(in: x.box), s) { _, b, q in
                    let k = b.cut(x.box)
                    for yy in k.y0..<k.y1 { for xx in k.x0..<k.x1 { let i = (yy - x.box.y0) * w + xx - x.box.x0, o = q + ((yy - b.y0) * 128 + xx - b.x0) * 4, cover = Float(a[i]) / 255; for j in 0..<3 { o[j] = Float16(Float(c[j][i]) / 255 * cover) }; o[3] = Float16(cover) } }
                }
            }
            if let m = x.mask { var t = Sheet(p.grid, channels: 1, blank: 1); let v = x.planes[-2]!; t.change(Array(0..<p.grid.count), s) { _, b, q in for yy in b.y0..<b.y1 { for xx in b.x0..<b.x1 { q[(yy - b.y0) * 128 + xx - b.x0] = Float16(Float(v[yy * m.width + xx]) / 255) } } }; l.mask = t; l.isMaskOn = x.maskFlags & 2 == 0 }
            l.opacity = Double(x.opacity) / 255; l.blend = Blend.allCases.first { PSD.key($0) == x.blend }!; l.isVisible = x.flags & 2 == 0; l.isClipped = x.clip == 1; l.keepsClear = x.flags & 1 == 1
            stack[stack.count - 1].append(l)
        }
        #expect(stack.count == 1)
        p.layers = stack[0]
        return p
    }
    private func far(_ a: CGImage, _ b: CGImage, clear: Bool = false) -> Float16 {
        var w: Float16 = 0
        for y in stride(from: 0, to: a.height, by: 3) { for x in stride(from: 0, to: a.width, by: 3) { let d = a.dot(x, y) - b.dot(x, y); w = max(w, abs(d.x), abs(d.y), abs(d.z), clear ? abs(d.w) : 0) } }
        return w
    }
    @Test func strictReaderFindsTheSamePicture() throws {
        for paper in [true, false] {
            var p = try rich(s, 330, 250)
            p.paper.relief = 0
            p[p.layers[0].id]!.isLocked = true; try p.addLayer("Hidden"); try p.fill(.black, s); p[p.active]!.isVisible = false; try p.addLayer("Empty")
            var e = Export(); e.kind = .psd; e.hasPaper = paper
            let r = try Reader(try e.data(p))
            #expect(r.width == 330 && r.height == 250 && r.channels == (paper ? 3 : 4) && r.isAlphaFirst == !paper)
            let q = try again(r)
            #expect(q.all.filter { !["Paper", "Painting"].contains($0.name) }.map(\.name) == p.all.map(\.name) && (q.layers[0].name == "Paper") == paper)
            #expect(q.all.contains { $0.isGroup && $0.blend == .multiply && $0.mask != nil } && q.all.contains { $0.isClipped && $0.blend == .overlay })
            #expect(far(q.image(paper: false)!, p.image(paper: paper)!, clear: !paper) < 0.025)
            // The finished picture for programs that do not know layers
            let i = p.image(paper: paper)!
            for (x, y) in [(5, 5), (100, 100), (200, 50), (300, 240)] { let k = y * 330 + x, a = i.dot(x, y); #expect(abs(Float(r.merged[0][k]) / 255 - Float(a.x) - (1 - Float(a.w))) < 0.006); if !paper { #expect(abs(Float(r.merged[3][k]) / 255 - Float(a.w)) < 0.003) } }
            #expect(r.resources[1039]!.count > 100 && r.resources[1005]!.count == 16)
            for n in ["Users", NSUserName()] { #expect(try e.data(p).range(of: Data(n.utf8)) == nil) }
        }
    }
    @Test func macOSReadsItToo() throws {
        let p = try rich(s, 330, 250); var e = Export(); e.kind = .psd
        let src = CGImageSourceCreateWithData(try e.data(p) as CFData, nil)!
        #expect(CGImageSourceGetType(src) as String? == "com.adobe.photoshop-image")
        let i = try #require(CGImageSourceCreateImageAtIndex(src, 0, nil)); #expect(i.width == 330 && i.height == 250)
        var flat = p; flat.paper.relief = 0
        let c = CGContext(data: nil, width: 330, height: 250, bitsPerComponent: 8, bytesPerRow: 0, space: p.space.cg, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; c.draw(i, in: CGRect(x: 0, y: 0, width: 330, height: 250))
        #expect(far(c.makeImage()!, flat.image()!) < 0.012)
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as! [CFString: Any], eight = props[kCGImageProperty8BIMDictionary] as? [CFString: Any]
        #expect((eight?[kCGImageProperty8BIMLayerNames] as? [String])?.contains("Layer “1” ü 🎨") == true)
    }
    @Test func runs() throws {
        var seed: UInt64 = 5
        for n in [1, 2, 3, 127, 128, 129, 130, 300, 1000] { for kind in 0..<4 {
            let row = (0..<n).map { i -> UInt8 in seed = seed &* 6364136223846793005 &+ 1442695040888963407; return kind == 0 ? 7 : kind == 1 ? UInt8(truncatingIfNeeded: seed >> 40) : kind == 2 ? UInt8(i / 2 & 255) : UInt8(seed >> 62) }
            var o: [UInt8] = []; row.withUnsafeBufferPointer { PSD.pack($0, into: &o) }
            #expect(try Reader.unpack(o[...], n) == row); #expect(o.count <= n + n / 128 + 1)
        } }
    }
}
