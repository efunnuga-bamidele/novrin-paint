import Foundation
import os

/// The working copy of one open painting: tiles and state in a folder of their own. After a crash it is all that is needed.
public final class WorkCopy: @unchecked Sendable {
    public let folder: URL
    public let store: Store
    private let lock: Int32
    /// What the state on the disk names. Held, so that its tiles stay on the disk. Only on the store's queue.
    private var written: Work?
    private let writes = OSAllocatedUnfairLock(initialState: 0)

    private init(_ f: URL, _ lock: Int32, budget: Int?) { folder = f; self.lock = lock; store = Store(folder: f, budget: budget) }
    deinit { close(lock) }

    /// nil when another copy of the app has it.
    private static func take(_ f: URL) -> Int32? {
        let h = open(f.appendingPathComponent("lock").path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard h >= 0 else { return nil }
        if flock(h, LOCK_EX | LOCK_NB) != 0 { close(h); return nil }
        return h
    }
    /// A new empty one in the folder of all working copies.
    public static func new(in root: URL, budget: Int? = nil) throws -> WorkCopy {
        // It gets its name when it is locked: another copy of the app takes an empty one that nobody holds for a leftover
        let name = UUID().uuidString, f = root.appendingPathComponent(name, isDirectory: true), young = root.appendingPathComponent("." + name, isDirectory: true)
        do { try FileManager.default.createDirectory(at: young, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) } catch { throw Trouble(.disk, "The app's own folder cannot be written. \(error.localizedDescription)") }
        guard let l = take(young) else { throw Trouble.disk("The working copy could not be written.") }
        guard rename(young.path, f.path) == 0 else { let t = Trouble.disk("The working copy could not be written."); close(l); try? FileManager.default.removeItem(at: young); throw t }
        return WorkCopy(f, l, budget: budget)
    }
    /// Working copies that nobody has open, the newest first.
    public static func left(in root: URL) -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var out: [(URL, Stamp)] = []
        for f in all where UUID(uuidString: f.lastPathComponent) != nil {
            guard let l = take(f) else { continue }
            if let s = Stamp(f.appendingPathComponent("state")) { out.append((f, s)) } else {
                // Began, but nothing was ever kept in it
                try? FileManager.default.removeItem(at: f)
            }
            close(l)
        }
        return out.sorted { ($0.1.seconds, $0.1.parts) > ($1.1.seconds, $1.1.parts) }.map(\.0)
    }
    /// Opens one that was left. `missing` counts tiles that could not be read.
    public static func reopen(_ f: URL, budget: Int? = nil) throws -> (copy: WorkCopy, work: Work, missing: Int) {
        guard let l = take(f) else { throw Trouble(.refused, "This painting is open in another copy of the app.") }
        let c = WorkCopy(f, l, budget: budget), s = try In(f.appendingPathComponent("state")), i = try s.info()
        var named = Set<UInt32>()
        let r = try PaintingFile.read(s, i, c.store, rescue: true, progress: nil) { spots, channels in
            var out = [Tile?](repeating: nil, count: spots.count), missing = 0
            var places: [String: [Int]] = [:], order: [(UInt32, UInt32, UInt64)] = []
            for (k, s) in spots.enumerated() where s.at != 0 || s.file != 0 { let n = "\(s.file)/\(s.at)"; if places[n] == nil { order.append(s) }; places[n, default: []].append(k) }
            var segments: [UInt32: Segment] = [:]
            named.formUnion(order.map(\.0))
            for n in Set(order.map(\.0)) { segments[n] = try? c.store.reopen(n) }
            var got = [Place?](repeating: nil, count: order.count)
            let files = segments, list = order
            got.withUnsafeMutableBufferPointer { b in
                guard let base = b.baseAddress else { return }
                let o = Free(base)
                parallel(list.count) { k in
                    let (file, length, at) = list[k]
                    guard let s = files[file], length <= Packed.size(channels) else { return }
                    var h = [UInt8](repeating: 0, count: Form1.recordHead)
                    guard (try? s.read(&h, at: at)) != nil, Form1.number(h, 0, UInt32.self) == Form1.Kind.tile, Form1.number(h, 8, UInt32.self) == length else { return }
                    let p = Place(segment: s, offset: at + UInt64(Form1.recordHead), length: length, crc: Form1.number(h, 12), packing: Form1.number(h, 4))
                    // The power may have gone while it was written
                    if (try? p.read()) != nil { o.p[k] = p }
                }
            }
            for (s, p) in zip(order, got) {
                let at = places["\(s.0)/\(s.2)"]!
                if let p { let t = c.store.tile(channels: channels, at: p); for k in at { out[k] = t } } else { missing += at.count }
            }
            return (out, missing)
        }
        c.store.settle(named: named)
        // Lost before, and painted over since: the painting is still not the one of the file
        let before = max(0, min(i.lost ?? 0, 1 << 30)), known = max(0, r.work.origin?.lost ?? 0)
        if r.missing == 0, before <= known { c.store.remember(lost: before) }
        c.store.queue.sync { c.written = r.work }
        return (c, r.work, r.missing + max(0, before - known))
    }

    /// Writes what is new, and then the state. Waits for the disk: not on the main thread while painting.
    public func save(_ w: Work) throws {
        try store.queue.sync {
            try store.flush()
            try store.sync()
            let new = folder.appendingPathComponent("state.new")
            unlink(new.path)
            try PaintingFile.write(w, to: new, inWorkFolder: true, lost: store.lost)
            if rename(new.path, folder.appendingPathComponent("state").path) != 0 { throw Trouble.disk("The working copy could not be written.") }
            var numbers = Set<UInt32>()
            func each(_ s: Sheet?) { for case let t? in s?.tiles ?? [] { if let p = t.spot { numbers.insert(p.segment.number) } } }
            for l in w.picture.all { each(l.sheet); each(l.mask) }
            each(w.picture.selection)
            written = w
            store.named(numbers)
            try? store.tidy()
            writes.withLock { $0 += 1 }
        }
    }
    /// Tiles go to the disk without a new state, so that memory gets free.
    public func relieve() { store.queue.sync { try? store.flush() }; store.trim() }
    public var count: Int { writes.withLock { $0 } }

    /// The painting is closed: nothing of it is needed any more.
    public func discard() {
        store.queue.sync { written = nil }
        try? FileManager.default.removeItem(at: folder)
    }
    /// Bytes that are free on the disk of the working copy, nil when unknown.
    public var free: Int? { (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage.map { Int(clamping: $0) } }
}
public extension WorkCopy {
    /// Deletes one that nobody has open. False when another copy of the app has it.
    static func delete(left f: URL) -> Bool {
        guard let l = take(f) else { return !FileManager.default.fileExists(atPath: f.path) }
        defer { close(l) }
        return (try? FileManager.default.removeItem(at: f)) != nil
    }
    /// What a list of left paintings shows, without opening them.
    struct About: Sendable { public let origin: Origin?, width, height: Int, date: Date, bytes: Int }
    static func about(_ f: URL) -> About? {
        let u = f.appendingPathComponent("state")
        guard let s = try? In(u), let i = try? s.info() else { return nil }
        let bytes = ((try? FileManager.default.contentsOfDirectory(at: f, includingPropertiesForKeys: [.fileSizeKey])) ?? []).reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
        return About(origin: i.origin, width: i.width, height: i.height, date: Date(timeIntervalSince1970: Double(s.stamp.seconds)), bytes: bytes)
    }
}
