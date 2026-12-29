import Foundation

/// The form of a painting on the disk, and of the small file that describes the working copy. See docs/design.md.
enum Form1 {
    static let magic = Array("NOVRINPAINT\n".utf8), end = Array("NPAINTED".utf8), version: UInt32 = 1
    static let headLength = 16, tailLength = 24, recordHead = 16
    enum Kind { static let tile: UInt32 = 0x454C4954, list: UInt32 = 0x5453494C, blob: UInt32 = 0x424F4C42, info: UInt32 = 0x4F464E49 }

    /// What INFO holds.
    struct Info: Codable {
        var app = "Novrin Paint", width: Int, height: Int, space: String, dpi: Double, paper: Paper, guide: Guide
        var layers: [L], selection: List?, active: Int, isOnMask: Bool, film: [Blob]?, filmEvery: Int?
        /// Only in the working copy: the file it belongs to.
        var origin: Origin?
        /// Also only there: how many parts were lost, even when they are painted over by now.
        var lost: Int?
        struct Blob: Codable { var at: UInt64, length: Int }
        struct List: Codable { var at: UInt64, blank: Int }
        struct L: Codable {
            var id: Int, name: String, group: [L]?, dots: List?, mask: List?, maskOn: Bool, opacity: Double, blend: String
            var visible: Bool, locked: Bool, keepsClear: Bool, clipped: Bool, folded: Bool
        }
    }
    static func bytes<T: FixedWidthInteger>(_ v: T) -> [UInt8] { withUnsafeBytes(of: v.littleEndian) { Array($0) } }
    static func number<T: FixedWidthInteger>(_ b: [UInt8], _ at: Int, _: T.Type = T.self) -> T { b.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: T.self)) } }
}

/// The file a painting was opened from or saved to, and how it looked then.
public struct Origin: Codable, Equatable, Sendable {
    public var path: String
    public var stamp: Stamp?
    /// Changed since it was saved.
    public var isChanged: Bool
    /// So many lost parts are clear in the file already; the user wanted it so.
    public var lost: Int?
    public init(path: String, stamp: Stamp?, isChanged: Bool) { self.path = path; self.stamp = stamp; self.isChanged = isChanged }
}
/// Tells whether a file is still the same one.
public struct Stamp: Codable, Equatable, Sendable {
    public var number: UInt64, size: Int64, seconds: Int, parts: Int
    public init?(_ url: URL) {
        var s = stat()
        guard stat(url.path, &s) == 0 else { return nil }
        self.init(s)
    }
    init(_ s: stat) { number = UInt64(s.st_ino); size = Int64(s.st_size); seconds = s.st_mtimespec.tv_sec; parts = s.st_mtimespec.tv_nsec }
}

/// Small pictures of how the painting was made.
public struct Film: Sendable {
    public static let most = 240, side = 960
    /// All of them together, in bytes.
    public static let room = 25_000_000
    public internal(set) var frames: [Data] = []
    /// Every how many steps one is kept.
    public internal(set) var every = 1
    var waiting = 0
    public init() {}
    /// True when this step should be kept.
    public mutating func isDue() -> Bool { waiting += 1; if waiting >= every { waiting = 0; return true }; return false }
    public mutating func add(_ d: Data) {
        guard d.count <= 2_000_000 else { return }
        frames.append(d)
        while frames.count > Self.most || bytes > Self.room { frames = frames.enumerated().filter { $0.offset % 2 == 1 }.map(\.element); every = min(every * 2, 1 << 20) }
    }
    public var bytes: Int { frames.reduce(0) { $0 + $1.count } }
}

extension Picture {
    var sheets: [Sheet] { all.flatMap { [$0.sheet] + ($0.mask.map { [$0] } ?? []) } + (selection.map { [$0] } ?? []) }
    /// Where its dots are; nil when there are none.
    var store: Store? { for s in sheets { for case let t? in s.tiles { return t.store } }; return nil }
}

/// Everything that is saved together.
public struct Work: Sendable {
    public var picture: Picture
    public var film = Film()
    public var origin: Origin?
    public init(_ p: Picture, film: Film = Film(), origin: Origin? = nil) { picture = p; self.film = film; self.origin = origin }
}

/// Writes bytes one after the other, in large pieces.
private final class Out {
    let handle: Int32
    private var room: [UInt8] = []
    private(set) var at: UInt64 = 0
    init(_ h: Int32) { handle = h; room.reserveCapacity(9 << 20) }
    func put(_ b: [UInt8]) throws { room += b; at += UInt64(b.count); if room.count > 8 << 20 { try flush() } }
    func record(_ kind: UInt32, _ packing: UInt32, _ d: [UInt8], _ crc: UInt32? = nil) throws -> UInt64 {
        let place = at
        try put(Form1.bytes(kind) + Form1.bytes(packing) + Form1.bytes(UInt32(d.count)) + Form1.bytes(crc ?? CRC.of(d)))
        try put(d)
        return place
    }
    func flush() throws {
        try room.withUnsafeBytes { b in
            var done = 0
            while done < b.count {
                let k = write(handle, b.baseAddress! + done, b.count - done)
                if k < 0, errno == EINTR { continue }
                if k <= 0 { throw Trouble.disk("The file could not be written.", k == 0 ? ENOSPC : errno) }
                done += k
            }
        }
        room.removeAll(keepingCapacity: true)
    }
}
/// Reads pieces of a file, never outside it.
final class In: @unchecked Sendable {
    let handle: Int32, size: UInt64, stamp: Stamp
    init(_ url: URL) throws {
        // Not waiting for a pipe that somebody put there
        handle = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK)
        if handle < 0 { throw errno == ENOENT ? Trouble(.gone, "The file is not there any more.") : Trouble.disk("The file could not be read.") }
        var s = stat()
        guard fstat(handle, &s) == 0, s.st_mode & S_IFMT == S_IFREG else { close(handle); throw Trouble(.damaged, "This is not a file with a painting.") }
        size = UInt64(max(0, s.st_size)); stamp = Stamp(s)
    }
    deinit { close(handle) }
    func read(_ at: UInt64, _ n: Int) throws -> [UInt8] {
        guard at <= size, UInt64(n) <= size - at else { throw Trouble(.damaged, "The file is not complete.") }
        var d = [UInt8](repeating: 0, count: n)
        try d.withUnsafeMutableBytes { b in
            var done = 0
            while done < n {
                let k = pread(handle, b.baseAddress! + done, n - done, off_t(at) + off_t(done))
                if k < 0, errno == EINTR { continue }
                if k <= 0 { throw k == 0 ? Trouble(.damaged, "The file is not complete.") : Trouble.disk("The file could not be read.") }
                done += k
            }
        }
        return d
    }
    func record(_ at: UInt64, _ kind: UInt32, most: Int) throws -> (packing: UInt32, data: [UInt8], crc: UInt32) {
        let h = try read(at, Form1.recordHead), n = Int(Form1.number(h, 8, UInt32.self)), crc: UInt32 = Form1.number(h, 12)
        guard Form1.number(h, 0, UInt32.self) == kind, n <= most else { throw Trouble(.damaged, "A part of the painting is damaged.") }
        let d = try read(at + UInt64(Form1.recordHead), n)
        guard CRC.of(d) == crc else { throw Trouble(.damaged, "A part of the painting is damaged.") }
        return (Form1.number(h, 4), d, crc)
    }
    /// Checks beginning and end and gives INFO.
    func info() throws -> Form1.Info {
        let bad = Trouble(.damaged, "The file is damaged or not complete.")
        guard size >= UInt64(Form1.headLength + Form1.tailLength), size <= Limits.file else { throw size > Limits.file ? Trouble(.tooLarge, "The file is too large.") : bad }
        let head = try read(0, Form1.headLength)
        guard Array(head[0..<12]) == Form1.magic else { throw Trouble(.damaged, "This is not a painting of Novrin Paint, or its beginning is damaged.") }
        let v: UInt32 = Form1.number(head, 12)
        if v > Form1.version { throw Trouble(.newer, "This painting comes from a newer version of Novrin Paint.") }
        guard v == Form1.version else { throw bad }
        let tail = try read(size - UInt64(Form1.tailLength), Form1.tailLength)
        guard Array(tail[16..<24]) == Form1.end, CRC.of(Array(tail[0..<12])) == Form1.number(tail, 12) else { throw bad }
        let r = try record(Form1.number(tail, 0), Form1.Kind.info, most: Limits.info)
        // Our own letters never hold a zero. Others (UTF-16) would hide the depth from the next check
        guard !r.data.contains(0) else { throw bad }
        // A reader that calls itself for each group must not be sent down for ever
        var deep = 0, inText = false, skip = false
        for b in r.data {
            if skip { skip = false; continue }
            if inText { if b == 92 { skip = true } else if b == 34 { inText = false }; continue }
            switch b { case 34: inText = true; case 91, 123: deep += 1; if deep > 64 { throw Trouble(.tooLarge, "The groups of this painting are too deep.") }; case 93, 125: deep -= 1; default: break }
        }
        guard r.packing == 0, let i = try? JSONDecoder().decode(Form1.Info.self, from: Data(r.data)) else { throw bad }
        return i
    }
}

/// Whole paintings, to and from files.
public enum PaintingFile {
    public static let ending = "npaint"

    // MARK: Writing

    /// Where a tile lies, as a LIST says it.
    private struct Spot { var file: UInt32 = 0, length: UInt32 = 0, at: UInt64 = 0 }

    /// Writes everything into a new file at `url`, which must not be there yet, and puts it on the disk for good.
    /// `inWorkFolder`: tiles are not written but named where they lie in the working folder.
    static func write(_ w: Work, to url: URL, inWorkFolder: Bool, losing known: Int = 0, lost: Int = 0, progress: ((Double) -> Void)? = nil) throws {
        let h = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, inWorkFolder ? 0o600 : 0o644)
        if h < 0 { throw Trouble.disk("The file could not be written.") }
        defer { close(h) }
        let out = Out(h), p = w.picture
        try out.put(Form1.magic + Form1.bytes(Form1.version))
        var written: [ObjectIdentifier: Spot] = [:]
        let sheets = p.sheets
        let total = max(1, sheets.reduce(0) { $0 + $1.tiles.count })
        var done = 0
        func list(_ s: Sheet) throws -> Form1.Info.List? {
            defer { done += s.tiles.count; progress?(Double(done) / Double(total)) }
            if s.isEmpty { return s.blank == 0 ? nil : .init(at: 0, blank: 1) }
            // Read and packed on all cores, written in order
            let new = s.tiles.compactMap { $0 }.filter { written[ObjectIdentifier($0)] == nil }
            for from in stride(from: 0, to: new.count, by: 512) {
                let part = Array(new[from..<min(from + 512, new.count)])
                if inWorkFolder {
                    for t in part {
                        guard let q = t.spot else { throw Trouble(.disk, "The working copy could not be written.") }
                        written[ObjectIdentifier(t)] = Spot(file: q.segment.number, length: q.length, at: q.offset - UInt64(Form1.recordHead))
                    }
                    continue
                }
                var packs = [Result<Packed, any Error>?](repeating: nil, count: part.count)
                packs.withUnsafeMutableBufferPointer { b in let o = Free(b.baseAddress!); parallel(part.count) { i in o.p[i] = Result { try part[i].packed(losing: known) } } }
                for (t, r) in zip(part, packs) where written[ObjectIdentifier(t)] == nil {
                    let k = try r!.get(), at = try out.record(Form1.Kind.tile, k.packing, k.data, k.crc)
                    written[ObjectIdentifier(t)] = Spot(length: UInt32(k.data.count), at: at)
                }
                progress?((Double(done) + Double(from + part.count)) / Double(total))
            }
            var d: [UInt8] = []
            d.reserveCapacity(s.tiles.count * 16)
            for t in s.tiles { let q = t.map { written[ObjectIdentifier($0)]! } ?? Spot(); d += Form1.bytes(q.file) + Form1.bytes(q.length) + Form1.bytes(q.at) }
            return .init(at: try out.record(Form1.Kind.list, 0, d), blank: s.blank == 0 ? 0 : 1)
        }
        func layer(_ l: Layer) throws -> Form1.Info.L {
            try .init(id: l.id, name: l.name, group: l.isGroup ? l.children.map(layer) : nil, dots: l.isGroup ? nil : list(l.sheet), mask: l.mask.flatMap { try list($0) }, maskOn: l.isMaskOn, opacity: l.opacity, blend: l.blend.rawValue,
                      visible: l.isVisible, locked: l.isLocked, keepsClear: l.keepsClear, clipped: l.isClipped, folded: l.isFolded)
        }
        let layers = try p.layers.map(layer), sel = try p.selection.flatMap { try list($0) }
        let film = try w.film.frames.map { Form1.Info.Blob(at: try out.record(Form1.Kind.blob, 0, Array($0)), length: $0.count) }
        let info = Form1.Info(width: p.width, height: p.height, space: p.space.rawValue, dpi: p.dpi, paper: p.paper.checked, guide: p.guide.checked, layers: layers, selection: sel, active: p.active, isOnMask: p.isOnMask,
                              film: film.isEmpty ? nil : film, filmEvery: w.film.every, origin: inWorkFolder ? w.origin : nil, lost: inWorkFolder && lost > 0 ? lost : nil)
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let d = [UInt8](try e.encode(info))
        guard d.count <= Limits.info else { throw Trouble(.tooLarge, "The painting has too many parts to be saved.") }
        let at = try out.record(Form1.Kind.info, 0, d), tail = Form1.bytes(at) + Form1.bytes(UInt32(d.count + Form1.recordHead))
        try out.put(tail + Form1.bytes(CRC.of(tail)) + Form1.end)
        try out.flush()
        // The working copy may lose a second when the power goes; a file of the user may not
        if inWorkFolder { _ = fcntl(h, F_BARRIERFSYNC) } else if fcntl(h, F_FULLFSYNC) != 0, fsync(h) != 0 { throw Trouble.disk("The file could not be written.") }
    }

    /// Reads every part of a file again and compares its check numbers.
    static func check(_ url: URL, against p: Picture) throws {
        let f = try In(url), i = try f.info()
        guard i.width == p.width, i.height == p.height else { throw Trouble(.damaged, "The new file could not be read back.") }
        var seen = Set<UInt64>(), all: [UInt64] = []
        func go(_ l: Form1.Info.List?, _ s: Sheet?) throws {
            guard let s else { return }
            guard let l, l.at != 0 else { if s.isEmpty { return }; throw Trouble(.damaged, "The new file could not be read back.") }
            let d = try f.record(l.at, Form1.Kind.list, most: s.tiles.count * 16).data
            guard d.count == s.tiles.count * 16 else { throw Trouble(.damaged, "The new file could not be read back.") }
            for (k, t) in s.tiles.enumerated() {
                let at: UInt64 = Form1.number(d, k * 16 + 8)
                guard (at == 0) == (t == nil) else { throw Trouble(.damaged, "The new file could not be read back.") }
                if at != 0, seen.insert(at).inserted { all.append(at) }
            }
        }
        func layers(_ a: [Form1.Info.L], _ b: [Layer]) throws {
            guard a.count == b.count else { throw Trouble(.damaged, "The new file could not be read back.") }
            for (x, y) in zip(a, b) { try go(x.dots, y.isGroup ? nil : y.sheet); try go(x.mask, y.mask); try layers(x.group ?? [], y.children) }
        }
        try layers(i.layers, p.layers); try go(i.selection, p.selection)
        let list = all
        var bad = [Bool](repeating: false, count: list.count)
        bad.withUnsafeMutableBufferPointer { b in guard let base = b.baseAddress else { return }; let o = Free(base); parallel(list.count) { k in if (try? f.record(list[k], Form1.Kind.tile, most: Packed.size(4))) == nil { o.p[k] = true } } }
        if bad.contains(true) { throw Trouble(.damaged, "The new file could not be read back.") }
    }

    /// Saves over `url` in one step. `expected` is how the file looked when it was last read or written; nil: there should be none, or the user said yes to replacing it.
    /// `losing`: so many lost parts the user knows of; with one more, nothing is written.
    @discardableResult public static func save(_ w: Work, to url: URL, expected: Stamp?, replacing: Bool = false, losing known: Int = 0, progress: ((Double) -> Void)? = nil) throws -> Stamp {
        func mayReplace() throws {
            guard !replacing else { return }
            let now = Stamp(url)
            if now != expected { throw now == nil ? Trouble(.gone, "The file is not where it was. Save the painting under a name again.") : Trouble(.changedOutside, "Something else has changed the file since it was opened here.") }
        }
        try mayReplace()
        // Through a link, the file itself is replaced, not the link
        let real = url.resolvingSymlinksInPath()
        let new = real.deletingLastPathComponent().appendingPathComponent(".\(real.lastPathComponent.prefix(60)).novrin-paint-\(UUID().uuidString.prefix(8))")
        var isDone = false
        defer { if !isDone { unlink(new.path) } }
        try write(w, to: new, inWorkFolder: false, losing: known) { progress?($0 * 0.8) }
        try check(new, against: w.picture)
        if let s = w.picture.store, s.lost > known { throw Trouble(.damaged, "A part of the painting could not be read back from the disk. The file was not touched.") }
        try mayReplace()
        // Rights and marks of the old file go with the new one
        var old = stat()
        if stat(real.path, &old) == 0 {
            guard old.st_mode & S_IFMT == S_IFREG else { throw Trouble(.refused, "There is something else with this name.") }
            _ = copyfile(real.path, new.path, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR))
            chmod(new.path, old.st_mode & 0o777)
        }
        if rename(new.path, real.path) != 0 { throw Trouble.disk("The file could not be put in its place.") }
        isDone = true
        let folder = Darwin.open(real.deletingLastPathComponent().path, O_RDONLY | O_CLOEXEC)
        if folder >= 0 { fsync(folder); close(folder) }
        progress?(1)
        guard let s = Stamp(url) else { throw Trouble(.gone, "The file is not where it was. Save the painting under a name again.") }
        return s
    }

    /// Reads everything once, so that it is known how much is lost.
    public static func lost(_ p: Picture) -> Int {
        var seen = Set<ObjectIdentifier>(), all: [Tile] = []
        for s in p.sheets { for case let t? in s.tiles where seen.insert(ObjectIdentifier(t)).inserted { all.append(t) } }
        let list = all
        parallel(list.count) { _ = try? list[$0].packed() }
        return p.store?.lost ?? 0
    }

    // MARK: Reading

    /// Reads a painting. All dots go into the store, so the file is not needed afterwards.
    /// `rescue` takes what can still be read of a damaged one and counts what is missing.
    public static func open(_ url: URL, _ store: Store, rescue: Bool = false, progress: ((Double) -> Void)? = nil) throws -> (work: Work, missing: Int) {
        let f = try In(url), i = try f.info()
        return try read(f, i, store, rescue: rescue, progress: progress) { try tiles($0, $1, f, store, rescue) }
    }
    typealias Take = (_ spots: [(file: UInt32, length: UInt32, at: UInt64)], _ channels: Int) throws -> (tiles: [Tile?], missing: Int)

    static func read(_ f: In, _ i: Form1.Info, _ store: Store, rescue: Bool, progress: ((Double) -> Void)?, _ take: Take) throws -> (work: Work, missing: Int) {
        let bad = Trouble(.damaged, "The file is damaged.")
        guard Limits.fits(i.width, i.height) else { throw Trouble(.tooLarge, "A canvas of \(i.width) × \(i.height) dots cannot be opened here.") }
        var p = Picture(i.width, i.height), missing = 0, ids = Set<Int>(), count = 0
        let g = p.grid
        // Counted before anything is unpacked
        var units = 0
        func measure(_ l: [Form1.Info.L], _ deep: Int) throws {
            guard deep <= Limits.depth else { throw Trouble(.tooLarge, "The groups of this painting are too deep.") }
            for x in l { count += 1; units += (x.group == nil ? 4 : 0) + (x.mask != nil ? 1 : 0); try measure(x.group ?? [], deep + 1) }
        }
        try measure(i.layers, 0)
        guard count > 0 else { throw bad }
        guard count <= Limits.layers, units * g.count / 4 <= Limits.tiles else { throw Trouble(.tooLarge, "This painting has too many layers for its size.") }
        var done = 0
        func sheet(_ l: Form1.Info.List?, _ channels: Int, mask: Bool = false) throws -> Sheet {
            defer { done += channels; progress?(Double(done) / Double(max(units, 1))) }
            var s = Sheet(g, channels: channels, blank: mask && l?.blank == 1 ? 1 : 0)
            guard let l, l.at != 0 else { return s }
            do {
                let d = try f.record(l.at, Form1.Kind.list, most: g.count * 16).data
                guard d.count == g.count * 16 else { throw bad }
                let spots = (0..<g.count).map { (file: Form1.number(d, $0 * 16, UInt32.self), length: Form1.number(d, $0 * 16 + 4, UInt32.self), at: Form1.number(d, $0 * 16 + 8, UInt64.self)) }
                let r = try take(spots, channels)
                s.tiles = r.tiles; missing += r.missing
            } catch let e as Trouble where rescue && e.kind == .damaged { missing += g.count }
            return s
        }
        func layer(_ x: Form1.Info.L) throws -> Layer {
            var id = x.id
            if id < 1 || id > 1 << 40 || !ids.insert(id).inserted { id = (ids.max() ?? 0) + 1 << 1; while !ids.insert(id).inserted { id += 1 } }
            var l = Layer(id, Limits.name(x.name), g)
            l.isGroup = x.group != nil
            if !l.isGroup { l.sheet = try sheet(x.dots, 4) }
            l.mask = try x.mask.map { try sheet($0, 1, mask: true) }
            l.isMaskOn = x.maskOn; l.opacity = x.opacity.within(0, 1, 1); l.blend = Blend(rawValue: x.blend) ?? .normal
            l.isVisible = x.visible; l.isLocked = x.locked; l.keepsClear = x.keepsClear; l.isClipped = x.clipped; l.isFolded = x.folded
            l.children = try (x.group ?? []).map(layer)
            return l
        }
        p.layers = try i.layers.map(layer)
        p.space = Picture.Space(rawValue: i.space) ?? .standard
        p.dpi = i.dpi.within(1, 10_000, 300); p.paper = i.paper.checked; p.guide = i.guide.checked
        if let s = i.selection { let n = try sheet(s, 1); p.selection = n.isEmpty ? nil : n }
        p.nextID = (ids.max() ?? 0) + 1
        p.active = ids.contains(i.active) ? i.active : p.all.last { !$0.isGroup }?.id ?? p.all[0].id
        p.isOnMask = i.isOnMask && p[p.active]?.mask != nil
        var w = Work(p)
        w.film.every = min(max(i.filmEvery ?? 1, 1), 1 << 20)
        for b in (i.film ?? []).prefix(Film.most) where b.length <= 2_000_000 { if w.film.bytes + max(0, b.length) <= Film.room, let d = try? f.record(b.at, Form1.Kind.blob, most: 2_000_000).data, w.film.bytes + d.count <= Film.room { w.film.frames.append(Data(d)) } }
        w.origin = i.origin
        return (w, missing)
    }

    /// Takes the tiles of one LIST out of a file into the store, after checking each one.
    private static func tiles(_ spots: [(file: UInt32, length: UInt32, at: UInt64)], _ channels: Int, _ f: In, _ store: Store, _ rescue: Bool) throws -> (tiles: [Tile?], missing: Int) {
        var out = [Tile?](repeating: nil, count: spots.count), missing = 0
        // A tile that is used in many places is read once
        var places: [UInt64: [Int]] = [:], order: [UInt64] = []
        for (k, s) in spots.enumerated() where s.at != 0 { if places[s.at] == nil { order.append(s.at) }; places[s.at, default: []].append(k) }
        for from in stride(from: 0, to: order.count, by: 512) {
            let part = Array(order[from..<min(from + 512, order.count)])
            var packs = [Result<Packed, any Error>?](repeating: nil, count: part.count)
            packs.withUnsafeMutableBufferPointer { b in
                let o = Free(b.baseAddress!)
                parallel(part.count) { k in o.p[k] = Result {
                    let r = try f.record(part[k], Form1.Kind.tile, most: Packed.size(channels)), p = Packed(packing: r.packing, data: r.data, crc: r.crc)
                    // Unpacked once to be sure, and brought into range when a stranger wrote it
                    let room = UnsafeMutableRawPointer.allocate(byteCount: Packed.size(channels), alignment: 64)
                    defer { room.deallocate() }
                    try p.unpack(into: room, channels: channels)
                    if Packed.isSound(room, channels: channels) { return p }
                    Packed.repair(room, channels: channels)
                    return Packed.make(room, channels: channels)
                } }
            }
            var good: [Packed] = [], names: [UInt64] = []
            for (at, r) in zip(part, packs) {
                switch r! {
                case .success(let p): good.append(p); names.append(at)
                case .failure(let e): if rescue, (e as? Trouble)?.kind == .damaged { missing += places[at]!.count } else { throw e }
                }
            }
            for (at, t) in zip(names, try store.adopt(good, channels: channels)) { for k in places[at]! { out[k] = t } }
        }
        return (out, missing)
    }
}
