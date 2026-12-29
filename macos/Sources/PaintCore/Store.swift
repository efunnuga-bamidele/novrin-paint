import Foundation
import os

/// One dot: red, green and blue multiplied with the cover, and the cover.
public typealias Dot = SIMD4<Float16>

public enum Side {
    public static let n = 128, count = 128 * 128
}

/// 128 × 128 dots, or as many single numbers. Once published, its content never changes. It may lie in memory, on the disk, or both.
public final class Tile: @unchecked Sendable {
    public let channels: Int
    let store: Store
    let id: UInt64
    fileprivate var memory: UnsafeMutableRawPointer?
    fileprivate var pins = 0
    fileprivate var place: Place?
    fileprivate var lastUse: UInt64 = 0
    fileprivate var isLost = false
    fileprivate var isPublished = false

    public var bytes: Int { Side.count * channels * 2 }

    /// A new tile that can still be written, until `publish`.
    init(_ store: Store, channels: Int = 4, clear: Bool = true) {
        self.store = store
        self.channels = channels
        id = store.nextID()
        let m = UnsafeMutableRawPointer.allocate(byteCount: Side.count * channels * 2, alignment: 64)
        if clear { memset(m, 0, Side.count * channels * 2) }
        memory = m
        store.count(bytes)
    }
    /// A tile that lies on the disk.
    fileprivate init(_ store: Store, channels: Int, at place: Place) {
        self.store = store
        self.channels = channels
        self.place = place
        id = store.nextID()
        isPublished = true
        place.segment.live(Int(place.length))
    }
    deinit {
        if let memory { memory.deallocate(); store.count(-bytes) }
        if let place { place.segment.live(-Int(place.length)) }
        store.forget(id)
    }

    var lock: UnsafeMutablePointer<os_unfair_lock> { store.stripes + Int(id & 63) }

    /// Only before `publish`, by the one who made it.
    var dots: UnsafeMutablePointer<Dot> { memory!.assumingMemoryBound(to: Dot.self) }
    var values: UnsafeMutablePointer<Float16> { memory!.assumingMemoryBound(to: Float16.self) }

    @discardableResult func publish() -> Tile {
        guard !isPublished else { return self }
        isPublished = true
        store.enrol(self)
        store.brake()
        return self
    }
    /// All dots clear?
    func isAll(_ v: Float16) -> Bool {
        read { p in
            let q = p.bindMemory(to: UInt64.self, capacity: bytes / 8)
            let one = UInt64(v.bitPattern), all = one | one << 16 | one << 32 | one << 48
            for i in 0..<bytes / 8 where q[i] != all { return false }
            return true
        }
    }
    func read<R>(_ body: (UnsafeRawPointer) throws -> R) rethrows -> R {
        os_unfair_lock_lock(lock)
        let wasOut = memory == nil
        if wasOut { load() }
        pins += 1
        lastUse = store.now
        let p = UnsafeRawPointer(memory!)
        os_unfair_lock_unlock(lock)
        if wasOut { store.brake() }
        defer { os_unfair_lock_lock(lock); pins -= 1; os_unfair_lock_unlock(lock) }
        return try body(p)
    }
    public func readDots<R>(_ body: (UnsafePointer<Dot>) throws -> R) rethrows -> R { try read { try body($0.assumingMemoryBound(to: Dot.self)) } }
    public func readValues<R>(_ body: (UnsafePointer<Float16>) throws -> R) rethrows -> R { try read { try body($0.assumingMemoryBound(to: Float16.self)) } }

    /// Under the lock.
    private func load() {
        let m = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 64)
        do { try place!.unpacked(into: m, channels: channels) } catch {
            memset(m, 0, bytes)
            isLost = true
            store.lose()
        }
        memory = m
        store.count(bytes)
    }
    /// The packed content, for a file. Throws when it was lost.
    func packed() throws -> Packed {
        os_unfair_lock_lock(lock)
        let at = place, lost = isLost
        os_unfair_lock_unlock(lock)
        if let at, !lost {
            if let p = try? at.read() { return p }
            // The place on the disk is bad. While the dots are in memory nothing is lost: they go to another place
            os_unfair_lock_lock(lock)
            let isHere = memory != nil && !isLost
            if isHere, let place { place.segment.live(-Int(place.length)); self.place = nil }
            os_unfair_lock_unlock(lock)
            if isHere { store.renew(self) }
        }
        // Loads it when it is not here, and that counts what cannot be read
        let p = read { Packed.make($0, channels: channels) }
        os_unfair_lock_lock(lock)
        let isGone = isLost
        os_unfair_lock_unlock(lock)
        if isGone, !store.acceptsLoss { throw Trouble(.damaged, "A part of the painting could not be read back from the disk.") }
        return p
    }
    fileprivate func put(_ p: Place) {
        os_unfair_lock_lock(lock)
        let old = place
        place = p
        os_unfair_lock_unlock(lock)
        p.segment.live(Int(p.length))
        if let old { old.segment.live(-Int(old.length)) }
    }
    fileprivate var isWritten: Bool { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return place != nil }
    fileprivate var use: (last: UInt64, isIn: Bool, canGo: Bool) { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return (lastUse, memory != nil, memory != nil && pins == 0 && place != nil && !isLost) }
    /// Leaves the memory; the content stays on the disk.
    fileprivate func leave() {
        os_unfair_lock_lock(lock)
        var gone: UnsafeMutableRawPointer?
        if pins == 0, place != nil, !isLost { gone = memory; memory = nil }
        os_unfair_lock_unlock(lock)
        if let gone { gone.deallocate(); store.count(-bytes) }
    }
    /// Where it lies in the working folder.
    var spot: Place? { os_unfair_lock_lock(lock); defer { os_unfair_lock_unlock(lock) }; return place }
}

struct Place {
    let segment: Segment, offset: UInt64, length: UInt32, crc: UInt32, packing: UInt32

    func read() throws -> Packed {
        var d = [UInt8](repeating: 0, count: Int(length))
        try segment.read(&d, at: offset)
        guard CRC.of(d) == crc else { throw Trouble(.damaged, "A part of the painting could not be read back from the disk.") }
        return Packed(packing: packing, data: d, crc: crc)
    }
    func unpacked(into m: UnsafeMutableRawPointer, channels: Int) throws { try read().unpack(into: m, channels: channels) }
}

/// One file with packed tiles in the working folder. It is deleted when nothing in it is used any more.
final class Segment: @unchecked Sendable {
    let url: URL, number: UInt32
    let handle: Int32
    private let lock = OSAllocatedUnfairLock(initialState: 0)
    /// Only the writer's queue changes it.
    fileprivate(set) var size: UInt64 = 0
    /// Named in the state on the disk: stays, whatever happens.
    fileprivate(set) var isNamed = false
    /// 1: can be written, 2: safely on the disk.
    fileprivate var flags = 0

    init(new url: URL, _ number: UInt32) throws {
        self.url = url; self.number = number
        handle = open(url.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        if handle < 0 { throw Trouble.disk("The working copy could not be written.") }
    }
    init(old url: URL, _ number: UInt32) throws {
        self.url = url; self.number = number
        handle = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        if handle < 0 { throw Trouble.disk("The working copy could not be read.") }
        size = UInt64(max(0, lseek(handle, 0, SEEK_END)))
    }
    deinit { close(handle) }

    func live(_ n: Int) { lock.withLock { $0 += n } }
    var used: Int { lock.withLock { $0 } }

    func read(_ d: inout [UInt8], at offset: UInt64) throws {
        let n = d.count
        try d.withUnsafeMutableBytes { b in
            var done = 0
            while done < n {
                let k = pread(handle, b.baseAddress! + done, n - done, off_t(offset) + off_t(done))
                if k < 0, errno == EINTR { continue }
                if k <= 0 { throw k == 0 ? Trouble(.damaged, "A part of the painting is missing.") : Trouble.disk("The working copy could not be read.") }
                done += k
            }
        }
    }
    fileprivate func append(_ d: [UInt8]) throws {
        try d.withUnsafeBytes { b in
            var done = 0
            while done < d.count {
                let k = pwrite(handle, b.baseAddress! + done, d.count - done, off_t(size) + off_t(done))
                if k < 0, errno == EINTR { continue }
                if k <= 0 { throw Trouble.disk("The working copy could not be written.", k == 0 ? ENOSPC : errno) }
                done += k
            }
        }
        size += UInt64(d.count)
    }
}

/// Owns all tiles: counts their memory, writes them into the working folder, and takes those out of memory that were not used for long.
public final class Store: @unchecked Sendable {
    public let folder: URL?
    /// What tiles may take in memory before the oldest go to the disk.
    public let budget: Int
    let stripes: UnsafeMutablePointer<os_unfair_lock>

    private struct Counts { var next: UInt64 = 1, clock: UInt64 = 1, resident = 0, lost = 0, accepts = false, all: [UInt64: Weak] = [:], fresh: [UInt64: Weak] = [:] }
    private struct Weak { weak var tile: Tile? }
    private let counts = OSAllocatedUnfairLock(initialState: Counts())

    /// Everything about the files, one after the other.
    let queue = DispatchQueue(label: "org.novrin.paint.store", qos: .utility)
    private var segments: [Segment] = []
    private var nextNumber: UInt32 = 1
    static let segmentSize: UInt64 = 128 << 20
    #if DEBUG
    /// For tests: the disk takes nothing.
    public let refuses = OSAllocatedUnfairLock(initialState: false)
    #endif

    /// Without a folder all stays in memory (small helpers, tests).
    public init(folder: URL?, budget: Int? = nil) {
        self.folder = folder
        let memory = Int(clamping: ProcessInfo.processInfo.physicalMemory)
        var most = min(max(memory / 4, 1 << 30), 6 << 30)
        #if DEBUG
        // To see how it goes on a Mac with little memory
        if let n = ProcessInfo.processInfo.environment["NOVRIN_BUDGET"].flatMap(Int.init) { most = n << 20 }
        #endif
        self.budget = budget ?? most
        stripes = .allocate(capacity: 64)
        stripes.initialize(repeating: os_unfair_lock(), count: 64)
        queue.setSpecific(key: Self.isMine, value: true)
    }
    deinit { stripes.deallocate() }

    fileprivate func nextID() -> UInt64 { counts.withLock { $0.next += 1; return $0.next } }
    fileprivate var now: UInt64 { counts.withLock { $0.clock } }
    /// Tiles used after this call count as younger than those before.
    public func tick() { counts.withLock { $0.clock += 1 } }
    fileprivate func count(_ n: Int) { counts.withLock { $0.resident += n } }
    fileprivate func lose() { counts.withLock { $0.lost += 1 } }
    fileprivate func enrol(_ t: Tile) { counts.withLock { $0.all[t.id] = Weak(tile: t); if folder != nil { $0.fresh[t.id] = Weak(tile: t) } } }
    fileprivate func renew(_ t: Tile) { counts.withLock { if folder != nil { $0.fresh[t.id] = Weak(tile: t) } } }
    fileprivate func forget(_ id: UInt64) { counts.withLock { $0.all[id] = nil; $0.fresh[id] = nil } }

    public var resident: Int { counts.withLock { $0.resident } }
    /// Parts that could not be read back. Above zero, nothing may be saved, unless the user accepts it.
    public var lost: Int { counts.withLock { $0.lost } }
    /// The user knows about it and wants to keep the rest: while it is on, lost parts are written as clear.
    public func acceptLoss(_ on: Bool = true) { counts.withLock { $0.accepts = on } }
    var acceptsLoss: Bool { counts.withLock { $0.accepts } }
    /// Bytes in memory that are not on the disk yet.
    public var unwritten: Int {
        let fresh = counts.withLock { Array($0.fresh.values) }
        return fresh.reduce(0) { $0 + ($1.tile?.bytes ?? 0) }
    }
    public var onDisk: UInt64 { queue.sync { segments.reduce(0) { $0 + $1.size } } }
    var segmentCount: Int { queue.sync { segments.count } }

    private static let isMine = DispatchSpecificKey<Bool>()
    private let braking = NSLock()
    /// After the disk refused, memory is all there is; asked again a little later. Under `braking`.
    private var isTired = DispatchTime(uptimeNanoseconds: 0)
    /// One job over many layers can make more than fits. Well over the budget, whoever makes or loads a tile waits until older ones are on the disk.
    fileprivate func brake() {
        let most = budget / 4 * 5
        guard folder != nil, resident > most, !Thread.isMainThread, DispatchQueue.getSpecific(key: Self.isMine) == nil else { return }
        braking.lock(); defer { braking.unlock() }
        guard resident > most, isTired < .now() else { return }
        do { try queue.sync { try flush() } } catch { isTired = .now() + 2 }
        tick()
        trim()
    }

    // MARK: Writing, on the queue

    /// Writes all tiles that are not on the disk yet.
    func flush() throws {
        guard folder != nil else { return }
        let fresh = counts.withLock { Array($0.fresh.values) }.compactMap(\.tile).sorted { $0.id < $1.id }
        try write(fresh)
    }
    private func write(_ tiles: [Tile]) throws {
        let step = 256
        for from in stride(from: 0, to: tiles.count, by: step) {
            let part = Array(tiles[from..<min(from + step, tiles.count)])
            var packs = [Packed?](repeating: nil, count: part.count)
            packs.withUnsafeMutableBufferPointer { b in
                let out = Free(b.baseAddress!)
                parallel(part.count) { i in out.p[i] = part[i].spot == nil ? part[i].read { Packed.make($0, channels: part[i].channels) } : try? part[i].spot!.read() }
            }
            try append(zip(part, packs).compactMap { t, p in p.map { (t, $0) } })
        }
    }
    private func append(_ all: [(Tile, Packed)]) throws {
        guard !all.isEmpty else { return }
        #if DEBUG
        if refuses.withLock({ $0 }) { throw Trouble.disk("The working copy could not be written.", ENOSPC) }
        #endif
        var bytes: [UInt8] = []
        bytes.reserveCapacity(all.reduce(0) { $0 + $1.1.data.count + Form1.recordHead })
        for (_, p) in all { bytes += p.record }
        let s = try room()
        var at = s.size
        try s.append(bytes)
        for (t, p) in all {
            at += UInt64(Form1.recordHead)
            t.put(Place(segment: s, offset: at, length: UInt32(p.data.count), crc: p.crc, packing: p.packing))
            at += UInt64(p.data.count)
        }
        counts.withLock { c in for (t, _) in all { c.fresh[t.id] = nil } }
    }
    private func room() throws -> Segment {
        if let s = segments.last, s.size < Self.segmentSize, s.isWritable { return s }
        let s = try Segment(new: folder!.appendingPathComponent(Self.name(nextNumber)), nextNumber)
        s.isWritable = true
        nextNumber += 1
        segments.append(s)
        return s
    }
    /// Takes packed tiles of a file into the store without keeping them in memory. For opening.
    func adopt(_ packs: [Packed], channels: Int) throws -> [Tile] {
        guard folder != nil else {
            return try packs.map { p in let t = Tile(self, channels: channels, clear: false); try p.unpack(into: UnsafeMutableRawPointer(t.values), channels: channels); return t.publish() }
        }
        return try queue.sync {
            var bytes: [UInt8] = []
            for p in packs { bytes += p.record }
            let s = try room()
            var at = s.size
            try s.append(bytes)
            return packs.map { p in
                at += UInt64(Form1.recordHead)
                let t = Tile(self, channels: channels, at: Place(segment: s, offset: at, length: UInt32(p.data.count), crc: p.crc, packing: p.packing))
                counts.withLock { $0.all[t.id] = Weak(tile: t) }
                at += UInt64(p.data.count)
                return t
            }
        }
    }
    /// A file of a working copy that was left.
    func reopen(_ n: UInt32) throws -> Segment {
        try queue.sync {
            if let s = segments.first(where: { $0.number == n }) { return s }
            let s = try Segment(old: folder!.appendingPathComponent(Self.name(n)), n)
            s.isNamed = true
            segments.append(s)
            return s
        }
    }
    static func name(_ n: UInt32) -> String { String(format: "tiles-%06u.log", n) }
    func tile(channels: Int, at p: Place) -> Tile {
        let t = Tile(self, channels: channels, at: p)
        counts.withLock { $0.all[t.id] = Weak(tile: t) }
        return t
    }
    /// After opening a working copy that was left: new files get higher numbers, and files that nothing names go.
    func settle(named used: Set<UInt32>) {
        queue.sync {
            for n in (try? FileManager.default.contentsOfDirectory(atPath: folder!.path)) ?? [] where n.hasPrefix("tiles-") && n.hasSuffix(".log") {
                guard let k = UInt32(n.dropFirst(6).dropLast(4)) else { continue }
                nextNumber = max(nextNumber, k + 1)
                if !used.contains(k) { unlink(folder!.appendingPathComponent(n).path) }
            }
        }
    }

    func sync() throws {
        for s in segments where s.isWritable && !s.isSynced {
            if fcntl(s.handle, F_BARRIERFSYNC) != 0, fsync(s.handle) != 0 { throw Trouble.disk("The working copy could not be written.") }
            s.isSynced = s.size >= Self.segmentSize
        }
    }
    /// After a new state is on the disk that names only these files.
    func named(_ numbers: Set<UInt32>) {
        for s in segments { s.isNamed = numbers.contains(s.number) }
        let gone = segments.filter { $0.used == 0 && !$0.isNamed && $0 !== segments.last }
        for s in gone { unlink(s.url.path) }
        segments.removeAll { s in gone.contains { $0 === s } }
    }
    /// Copies what is still used out of files that are mostly unused. The old ones go after the next state is written.
    func tidy(most bytes: Int = 1 << 30) throws {
        let total = segments.reduce(0) { $0 + Int($1.size) }, used = segments.reduce(0) { $0 + $1.used }
        guard total > 2 * used + Int(4 * Self.segmentSize) else { return }
        let poor = segments.dropLast().filter { $0.used * 2 < Int($0.size) }.sorted { $0.used < $1.used }
        guard !poor.isEmpty else { return }
        var room = bytes, chosen: Set<UInt32> = []
        for s in poor where s.used <= room { room -= s.used; chosen.insert(s.number) }
        let all = counts.withLock { Array($0.all.values) }.compactMap(\.tile).filter { t in t.spot.map { chosen.contains($0.segment.number) } ?? false }
        for from in stride(from: 0, to: all.count, by: 256) {
            let part = Array(all[from..<min(from + 256, all.count)])
            try append(part.compactMap { t in (try? t.spot?.read()).map { (t, $0) } })
        }
    }
    /// Takes the tiles that were not used for the longest time out of memory.
    public func trim(to goal: Int? = nil) {
        let most = goal ?? budget
        guard folder != nil, resident > most else { return }
        let all = counts.withLock { Array($0.all.values) }.compactMap(\.tile).map { ($0, $0.use) }.filter(\.1.canGo).sorted { $0.1.last < $1.1.last }
        let low = most / 10 * 8
        for (t, _) in all { if resident <= low { return }; t.leave() }
    }
}
private extension Segment {
    // Kept beside the class, because only the store's queue uses them
    var isWritable: Bool { get { flags & 1 != 0 } set { flags = newValue ? flags | 1 : flags & ~1 } }
    var isSynced: Bool { get { flags & 2 != 0 } set { flags = newValue ? flags | 2 : flags & ~2 } }
}
