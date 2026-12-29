import CoreGraphics
import Foundation

/// Layered files for other programs: 8 bits, red, green, blue and cover.
enum PSD {
    private struct Bytes {
        var d: [UInt8] = []
        mutating func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { d.append(contentsOf: $0) } }
        mutating func put(_ s: String) { d += Array(s.utf8) }
        /// Puts a length in front of what `body` writes, and fills up to a multiple.
        mutating func sized(to pad: Int = 1, countsPad: Bool = true, _ body: (inout Bytes) throws -> Void) rethrows {
            var b = Bytes()
            try body(&b)
            let n = b.d.count, more = (pad - n % pad) % pad
            put(UInt32(countsPad ? n + more : n)); d += b.d; d += [UInt8](repeating: 0, count: more)
        }
    }
    static func key(_ b: Blend) -> String {
        switch b {
        case .normal: "norm"; case .multiply: "mul "; case .darken: "dark"; case .colourBurn: "idiv"; case .screen: "scrn"; case .lighten: "lite"; case .colourDodge: "div "; case .add: "lddg"
        case .overlay: "over"; case .softLight: "sLit"; case .hardLight: "hLit"; case .difference: "diff"; case .exclusion: "smud"; case .hue: "hue "; case .saturation: "sat "; case .colour: "colr"; case .luminosity: "lum "
        }
    }
    /// One row packed as runs, the way Macs did it long ago.
    static func pack(_ r: UnsafeBufferPointer<UInt8>, into o: inout [UInt8]) {
        var i = 0
        let n = r.count
        while i < n {
            var k = 1
            while i + k < n, k < 128, r[i + k] == r[i] { k += 1 }
            if k >= 3 || (k == 2 && i + 2 >= n) { o.append(UInt8(bitPattern: Int8(1 - k))); o.append(r[i]); i += k; continue }
            let from = i
            while i < n, i - from < 128 { if i + 2 < n, r[i] == r[i + 1], r[i] == r[i + 2] { break }; i += 1 }
            o.append(UInt8(i - from - 1)); o.append(contentsOf: r[from..<i])
        }
    }
    /// One channel: how it is packed, the length of each row, the rows.
    private static func channel(_ p: [UInt8], _ w: Int, _ h: Int) -> [UInt8] {
        var rows = [UInt8](), sizes = Bytes()
        sizes.put(UInt16(1))
        rows.reserveCapacity(p.count / 2)
        p.withUnsafeBufferPointer { b in for y in 0..<h { let was = rows.count; pack(UnsafeBufferPointer(rebasing: b[y * w..<(y + 1) * w]), into: &rows); sizes.put(UInt16(rows.count - was)) } }
        return sizes.d + rows
    }
    /// The four channels of a part: cover, red, green, blue; colours not multiplied with the cover.
    private static func planes(_ s: Sheet, _ b: Box) -> [[UInt8]] {
        let n = b.width * b.height
        let all = UnsafeMutablePointer<Float16>.allocate(capacity: n * 4)
        defer { all.deallocate() }
        s.copy(b, into: all)
        let from = Free(all)
        var out = [[UInt8]](repeating: [], count: 4)
        out.withUnsafeMutableBufferPointer { o in let o = Free(o.baseAddress!); parallel(4) { c in
            o.p[c] = [UInt8](unsafeUninitializedCapacity: n) { q, count in
                for k in 0..<n {
                    let a = Float(from.p[k * 4 + 3])
                    let v = c == 0 ? a : a > 0 ? Float(from.p[k * 4 + c - 1]) / a : 0
                    q[k] = UInt8(min(max(v * 255, 0), 255).rounded())
                }
                count = n
            }
        } }
        return out
    }
    /// For the layers; the finished picture needs up to 256 MB more.
    private static let psdRoom = 1_850_000_000
    private struct Record { var layer: Layer?, box = Box.none, channels: [(id: Int16, data: [UInt8])] = [], maskBox = Box.none, section: UInt32 = 0, name = "", blend = Blend.normal, colour: Tint? }

    static func data(_ p: Picture, hasPaper: Bool, isGoing: @escaping @Sendable () -> Bool = { true }) throws -> Data {
        let stopped = Trouble(.stopped, "Stopped."), empty = [(id: Int16(-1), data: [UInt8]([0, 0])), (0, [0, 0]), (1, [0, 0]), (2, [0, 0])]
        var records: [Record] = [], size = 0
        let tooLarge = Trouble(.tooLarge, "A PSD file can have 2 GB at most. Merge some layers or make the painting smaller.")
        if hasPaper, let c = p.paper.colour {
            // The paper as the lowest layer
            var r = Record(name: "Paper", colour: c)
            r.box = p.grid.box
            let n = p.width * p.height
            r.channels = [(-1, 1.0), (0, c.r), (1, c.g), (2, c.b)].map { (Int16($0.0), channel([UInt8](repeating: UInt8(($0.1 * 255).rounded()), count: n), p.width, p.height)) }
            records.append(r)
        }
        func add(_ l: Layer) throws {
            guard isGoing() else { throw stopped }
            var r = Record(layer: l, name: l.name, blend: l.blend)
            if l.isGroup {
                // A group is a line below what is in it and one above
                records.append(Record(channels: empty, section: 3, name: "</Layer group>"))
                try l.children.forEach(add)
                r.channels = empty; r.section = l.isFolded ? 2 : 1
            } else {
                r.box = l.sheet.bounds
                let v = r.box.isEmpty ? [] : planes(l.sheet, r.box)
                r.channels = v.isEmpty ? empty : zip([-1, 0, 1, 2], v).map { (Int16($0), channel($1, r.box.width, r.box.height)) }
            }
            if let m = l.mask {
                r.maskBox = p.grid.box
                let n = p.width * p.height, all = UnsafeMutablePointer<Float16>.allocate(capacity: n)
                defer { all.deallocate() }
                m.copy(p.grid.box, into: all)
                r.channels.append((-2, channel((0..<n).map { UInt8((Float(all[$0]) * 255).rounded()) }, p.width, p.height)))
            }
            size += r.channels.reduce(0) { $0 + $1.data.count }
            guard size < Self.psdRoom else { throw tooLarge }
            records.append(r)
        }
        // Here the layers are blended with each other and then laid on the paper. Where that makes a difference, a group keeps them apart from it
        if hasPaper, p.paper.colour != nil, p.layers.contains(where: { $0.blend != .normal }) {
            var g = Layer(0, "Painting", p.grid)
            g.isGroup = true; g.children = p.layers
            try add(g)
        } else { try p.layers.forEach(add) }

        var f = Bytes()
        f.put("8BPS"); f.put(UInt16(1)); f.d += [0, 0, 0, 0, 0, 0]
        // With a clear ground the finished picture has a cover of its own
        let isClear = !(hasPaper && p.paper.colour != nil)
        f.put(UInt16(isClear ? 4 : 3)); f.put(UInt32(p.height)); f.put(UInt32(p.width)); f.put(UInt16(8)); f.put(UInt16(3))
        f.put(UInt32(0))
        f.sized { r in
            func piece(_ id: UInt16, _ body: (inout Bytes) -> Void) { r.put("8BIM"); r.put(id); r.put(UInt16(0)); var b = Bytes(); body(&b); r.put(UInt32(b.d.count)); r.d += b.d; if b.d.count % 2 == 1 { r.d.append(0) } }
            piece(1005) { let v = UInt32((p.dpi * 65536).rounded()); $0.put(v); $0.put(UInt16(1)); $0.put(UInt16(1)); $0.put(v); $0.put(UInt16(1)); $0.put(UInt16(1)) }
            if let icc = p.space.cg.copyICCData() as Data? { piece(1039) { $0.d += Array(icc) } }
        }
        f.sized { m in
            m.sized(to: 4) { l in
                // Below zero: the first cover of the finished picture is how clear it is
                l.put(Int16(isClear ? -records.count : records.count))
                for r in records {
                    for v in [r.box.y0, r.box.x0, r.box.y1, r.box.x1] { l.put(Int32(v)) }
                    l.put(UInt16(r.channels.count))
                    for c in r.channels { l.put(c.id); l.put(UInt32(c.data.count)) }
                    l.put("8BIM"); l.put(key(r.blend))
                    l.d.append(UInt8(((r.layer?.opacity ?? 1) * 255).rounded())); l.d.append(r.layer?.isClipped == true ? 1 : 0)
                    // 1 clear parts are locked, 2 hidden, 8 + 16 does not matter for the look
                    l.d.append((r.layer?.keepsClear == true ? 1 : 0) | (r.layer?.isVisible == false ? 2 : 0) | 8 | (r.section != 0 ? 16 : 0)); l.d.append(0)
                    l.sized { x in
                        if r.maskBox.isEmpty { x.put(UInt32(0)) } else {
                            x.put(UInt32(20))
                            for v in [r.maskBox.y0, r.maskBox.x0, r.maskBox.y1, r.maskBox.x1] { x.put(Int32(v)) }
                            x.d.append(255); x.d.append(r.layer?.isMaskOn == false ? 2 : 0); x.put(UInt16(0))
                        }
                        // Blending ranges: everything
                        x.put(UInt32(40)); for _ in 0..<10 { x.put(UInt32(0x0000_FFFF)) }
                        var short = Array(r.name.unicodeScalars.map { $0.isASCII ? UInt8($0.value) : 63 }.prefix(255))
                        short.insert(UInt8(short.count), at: 0)
                        while short.count % 4 != 0 { short.append(0) }
                        x.d += short
                        func more(_ k: String, _ body: (inout Bytes) -> Void) { x.put("8BIM"); x.put(k); x.sized(to: 4, body) }
                        more("luni") { let u = Array(r.name.utf16); $0.put(UInt32(u.count)); for c in u { $0.put(c) } }
                        if let id = r.layer?.id, id > 0 { more("lyid") { $0.put(UInt32(truncatingIfNeeded: id)) } }
                        if r.section != 0 { more("lsct") { $0.put(r.section); if r.section != 3 { $0.put("8BIM"); $0.put(key(r.blend)) } } }
                        if r.layer?.isLocked == true { more("lspf") { $0.put(UInt32(0x8000_0000)) } }
                    }
                }
                for r in records { for c in r.channels { l.d += c.data } }
            }
            m.put(UInt32(0))
        }
        guard isGoing() else { throw stopped }
        guard f.d.count < Self.psdRoom else { throw tooLarge }
        // The finished picture, row by row
        var plain = p
        plain.paper.relief = 0
        guard let i = plain.image(paper: hasPaper, isGoing: isGoing), let raw = i.dataProvider?.data, let q = CFDataGetBytePtr(raw) else { throw Trouble(.memory, "There is not enough memory for this picture.") }
        let n = p.width * p.height
        nonisolated(unsafe) let q8 = q
        var done = [[UInt8]](repeating: [], count: isClear ? 4 : 3)
        done.withUnsafeMutableBufferPointer { o in let o = Free(o.baseAddress!); parallel(isClear ? 4 : 3) { c in
            let v = [UInt8](unsafeUninitializedCapacity: n) { b, count in
                // On a clear ground, colours stand on white, as other programs expect it
                for k in 0..<n {
                    let v = Int(q8[k * 4 + c])
                    if c == 3 || !isClear { b[k] = UInt8(v); continue }
                    let ground = 255 - Int(q8[k * 4 + 3])
                    b[k] = UInt8(min(255, v + ground))
                }
                count = n
            }
            o.p[c] = channel(v, p.width, p.height)
        } }
        f.put(UInt16(1))
        for c in done { f.d += c[2..<2 + p.height * 2] }
        for c in done { f.d += c[(2 + p.height * 2)...] }
        guard f.d.count < 2_000_000_000 else { throw Trouble(.tooLarge, "A PSD file can have 2 GB at most. Merge some layers or make the painting smaller.") }
        return Data(f.d)
    }
}
