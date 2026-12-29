import CoreGraphics
import Foundation
import os
import ImageIO
@testable import PaintCore
import Testing

private func files(_ f: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: f.path))?.sorted() ?? [] }
private func trouble(_ body: () throws -> Void) -> Trouble.Kind? { do { try body(); return nil } catch let t as Trouble { return t.kind } catch { return nil } }

@Suite struct Packing {
    @Test func everythingComesBack() throws {
        for c in [1, 4] {
            let bytes = Packed.size(c), a = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 64), b = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 64)
            defer { a.deallocate(); b.deallocate() }
            let v = a.assumingMemoryBound(to: UInt16.self)
            var x: UInt64 = 7
            for kind in 0..<4 {
                for i in 0..<bytes / 2 { x = x &* 6364136223846793005 &+ 1442695040888963407; v[i] = kind == 0 ? UInt16(truncatingIfNeeded: x >> 33) : kind == 1 ? UInt16(i / 40 % 15360) : kind == 2 ? [5, 9, 70, 15360][i % c] : UInt16(x >> 60) }
                let p = Packed.make(a, channels: c)
                try p.unpack(into: b, channels: c)
                #expect(memcmp(a, b, bytes) == 0); #expect(p.packing == [0, 1, 2, 1][kind])
                for cut in [0, 1, p.data.count / 2, p.data.count - 1] { #expect(throws: Trouble.self) { try Packed(packing: p.packing, data: Array(p.data.prefix(cut))).unpack(into: b, channels: c) } }
            }
            #expect(throws: Trouble.self) { try Packed(packing: 9, data: [1]).unpack(into: b, channels: c) }
            let f = a.assumingMemoryBound(to: Float16.self)
            for (i, n) in [Float16.nan, -1, 2, .infinity, 0.5, -0.0].enumerated() { f[i] = n }
            for i in 6..<bytes / 2 { f[i] = 1 }
            #expect(!Packed.isSound(a, channels: c)); Packed.repair(a, channels: c)
            #expect(Packed.isSound(a, channels: c) && f[0] == 0 && f[1] == 0 && f[2] == 1 && f[3] == 1 && f[4] == 0.5)
        }
    }
}

@Suite struct Saving {
    let f = Place()
    @Test func exactlyTheSame() throws {
        let s = Store(folder: nil), p = try rich(s), u = f["a.npaint"]
        var w = Work(p); w.film.add(Data([1, 2, 3])); _ = w.film.isDue()
        let stamp = try PaintingFile.save(w, to: u, expected: nil)
        #expect(files(f.url) == ["a.npaint"])
        for store in [Store(folder: nil), Store(folder: Place().url)] where store.folder == nil || (try? FileManager.default.createDirectory(at: store.folder!, withIntermediateDirectories: true)) != nil {
            let r = try PaintingFile.open(u, store)
            #expect(r.missing == 0 && everything(r.work.picture) == everything(p) && r.work.film.frames == [Data([1, 2, 3])])
            #expect(p.image()!.dataProvider!.data == r.work.picture.image()!.dataProvider!.data)
            if let g = store.folder { try? FileManager.default.removeItem(at: g) }
        }
        // Saved again over itself, and the same bytes for the same picture
        let first = try Data(contentsOf: u)
        let again = try PaintingFile.save(w, to: u, expected: stamp)
        #expect(try Data(contentsOf: u) == first); #expect(again != stamp)
        // Nothing about this Mac in it
        for n in [NSUserName(), NSFullUserName(), "/Users/"] where !n.isEmpty { #expect(first.range(of: Data(n.utf8)) == nil) }
    }
    @Test func neverOverSomethingElse() throws {
        let s = Store(folder: nil), p = Picture.new(200, 200), u = f["b.npaint"]
        let one = try PaintingFile.save(Work(p), to: u, expected: nil)
        #expect(trouble { try PaintingFile.save(Work(p), to: u, expected: nil) } == .changedOutside)
        try Data("other".utf8).write(to: u)
        #expect(trouble { try PaintingFile.save(Work(p), to: u, expected: one) } == .changedOutside)
        #expect(try Data(contentsOf: u) == Data("other".utf8))
        try PaintingFile.save(Work(p), to: u, expected: one, replacing: true); #expect(try PaintingFile.open(u, s).work.picture.width == 200)
        try FileManager.default.removeItem(at: u)
        #expect(trouble { try PaintingFile.save(Work(p), to: u, expected: one) } == .gone)
        // A folder with this name, a folder that is not there, one that cannot be written
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        #expect(trouble { try PaintingFile.save(Work(p), to: u, expected: nil, replacing: true) } != nil)
        #expect(trouble { try PaintingFile.save(Work(p), to: f["no/way.npaint"], expected: nil) } == .disk)
        chmod(f.url.path, 0o500); defer { chmod(f.url.path, 0o700) }
        #expect(trouble { try PaintingFile.save(Work(p), to: f["c.npaint"], expected: nil) } == .disk)
        chmod(f.url.path, 0o700)
        #expect(files(f.url) == ["b.npaint"])
    }
    @Test func linksRightsAndMarksStay() throws {
        let p = Picture.new(100, 100), u = f["real.npaint"], l = f["link.npaint"]
        try PaintingFile.save(Work(p), to: u, expected: nil); chmod(u.path, 0o600)
        "blue".withCString { _ = setxattr(u.path, "org.novrin.test", $0, 4, 0, 0) }
        try FileManager.default.createSymbolicLink(at: l, withDestinationURL: u)
        try PaintingFile.save(Work(Picture.new(120, 100)), to: l, expected: Stamp(l))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: l.path) == u.path)
        #expect(try PaintingFile.open(u, Store(folder: nil)).work.picture.width == 120)
        var st = stat(); stat(u.path, &st); #expect(st.st_mode & 0o777 == 0o600); #expect(getxattr(u.path, "org.novrin.test", nil, 0, 0, 0) == 4)
    }
    @Test func damagedNewerAndCut() throws {
        let s = Store(folder: nil), p = try rich(s, 300, 200), u = f["d.npaint"], v = f["e.npaint"]
        try PaintingFile.save(Work(p), to: u, expected: nil)
        let d = try Data(contentsOf: u)
        func open(_ x: Data, rescue: Bool = false) -> Result<Int, any Error> { try! x.write(to: v); return Result { try PaintingFile.open(v, s, rescue: rescue).missing } }
        for n in [0, 5, 16, 39, 40, d.count / 2, d.count - 1] { #expect(throws: Trouble.self) { try open(d.prefix(n)).get() } }
        #expect(throws: Trouble.self) { try open(d + Data([0])).get() }
        var x = d; x[12] = 9
        #expect(trouble { _ = try open(x).get() } == .newer)
        // One wrong bit anywhere: refused or without effect, never a crash and never a silent change
        let whole = everything(p); var seed: UInt64 = 3, refused = 0
        for _ in 0..<250 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            var y = d; let at = Int(seed >> 20) % d.count; y[at] ^= 1 << UInt8(seed >> 61)
            try y.write(to: v)
            do { let r = try PaintingFile.open(v, s); if everything(r.work.picture) != whole { Issue.record("silent change at \(at)") } } catch { refused += 1; #expect(error is Trouble) }
        }
        #expect(refused > 200)
        // What is left of a damaged one
        var z = d; for i in 60..<90 { z[i] ^= 0xFF }
        #expect(trouble { _ = try open(z).get() } == .damaged)
        #expect(try open(z, rescue: true).get() >= 1)
        #expect(trouble { _ = try PaintingFile.open(f["none"], s) } == .gone)
        #expect(trouble { _ = try PaintingFile.open(f.url, s) } == .damaged)
        mkfifo(f["pipe"].path, 0o600); #expect(trouble { _ = try PaintingFile.open(f["pipe"], s) } == .damaged)
    }
    /// A file made by hand, with right check numbers.
    func made(_ info: String, _ before: [UInt8] = []) throws -> URL { try made(Array(info.utf8), before) }
    func made(_ i: [UInt8], _ before: [UInt8] = []) throws -> URL {
        var d = Form1.magic + Form1.bytes(UInt32(1)) + before
        let at = UInt64(d.count)
        d += Form1.bytes(Form1.Kind.info) + Form1.bytes(UInt32(0)) + Form1.bytes(UInt32(i.count)) + Form1.bytes(CRC.of(i)) + i
        let t = Form1.bytes(at) + Form1.bytes(UInt32(i.count + 16)); d += t + Form1.bytes(CRC.of(t)) + Form1.end
        let u = f["made.npaint"]; try Data(d).write(to: u); return u
    }
    func info(_ w: Int, _ h: Int, layers: String, more: String = "") -> String { #"{"app":"x","width":\#(w),"height":\#(h),"space":"?","dpi":-1,"paper":{"kind":"canvas","scale":1e9,"relief":7},"guide":{"kind":"line","points":[],"mirror":"turned","centre":{"x":0,"y":1e99},"times":99999,"isMirrored":true},"active":77,"isOnMask":true,"layers":[\#(layers)]\#(more)}"# }
    func layer(_ id: Int, _ more: String = "") -> String { #"{"id":\#(id),"name":"\u0007x","maskOn":true,"opacity":5,"blend":"??","visible":true,"locked":false,"keepsClear":false,"clipped":false,"folded":false\#(more)}"# }
    @Test func strangersFiles() throws {
        let s = Store(folder: nil)
        let r = try PaintingFile.open(try made(info(500, 300, layers: layer(4) + "," + layer(4) + "," + layer(-3))), s).work.picture
        #expect(Set(r.all.map(\.id)).count == 3 && r.all.allSatisfy { $0.opacity == 1 && $0.blend == .normal && $0.name == "x" && $0.id > 0 } && r[r.active] != nil && !r.isOnMask && r.guide.times == 16 && r.dpi >= 1)
        var t = r; _ = try t.addLayer(); #expect(Set(t.all.map(\.id)).count == 4)
        #expect(trouble { _ = try PaintingFile.open(try made(info(90_000, 3, layers: layer(1))), s) } == .tooLarge)
        #expect(trouble { _ = try PaintingFile.open(try made(info(-4, 3, layers: layer(1))), s) } == .tooLarge)
        #expect(trouble { _ = try PaintingFile.open(try made(info(50, 50, layers: "")), s) } == .damaged)
        #expect(trouble { _ = try PaintingFile.open(try made(info(50, 50, layers: (1...201).map { layer($0) }.joined(separator: ","))), s) } == .tooLarge)
        #expect(trouble { _ = try PaintingFile.open(try made(info(8000, 8000, layers: (1...60).map { layer($0) }.joined(separator: ","))), s) } == .tooLarge)
        let deep = String(repeating: #"{"id":1,"name":"","maskOn":true,"opacity":1,"blend":"normal","visible":true,"locked":false,"keepsClear":false,"clipped":false,"folded":false,"group":["#, count: 40) + String(repeating: "]}", count: 40)
        #expect(trouble { _ = try PaintingFile.open(try made(info(50, 50, layers: deep)), s) } == .tooLarge)
        #expect(trouble { _ = try PaintingFile.open(try made(String(repeating: "[", count: 3_000_000)), s) } == .tooLarge)
        // The same depth hidden from the check by another way to write letters
        let wide = "[\"\u{2261}\"," + String(repeating: "[", count: 200_000), pair = Array(wide.utf16).flatMap { [UInt8($0 & 255), UInt8($0 >> 8)] }
        #expect(trouble { _ = try PaintingFile.open(try made(pair), s) } == .damaged)
        // A playback that names one large picture again and again
        let big = [UInt8](repeating: 1, count: 1_900_000), blob = Form1.bytes(Form1.Kind.blob) + Form1.bytes(UInt32(0)) + Form1.bytes(UInt32(big.count)) + Form1.bytes(CRC.of(big)) + big
        let film = (0..<240).map { _ in #"{"at":16,"length":1900000}"# }.joined(separator: ",")
        #expect(try PaintingFile.open(try made(info(50, 50, layers: layer(1), more: ",\"film\":[\(film)]"), blob), s).work.film.bytes <= Film.room)
        // A list that points at itself, outside, and at a tile of the wrong kind
        #expect(trouble { _ = try PaintingFile.open(try made(info(50, 50, layers: layer(1, #","dots":{"at":16,"blank":0}"#))), s) } == .damaged)
        #expect(trouble { _ = try PaintingFile.open(try made(info(50, 50, layers: layer(1, #","dots":{"at":18446744073709551615,"blank":0}"#))), s) } == .damaged)
        // One small tile named by every place of every layer is read only once a list
        let one = Form1.bytes(UInt16(0x3C00)) + Form1.bytes(UInt16(0)) + Form1.bytes(UInt16(0)) + Form1.bytes(UInt16(0x7E00))
        var before = Form1.bytes(Form1.Kind.tile) + Form1.bytes(UInt32(2)) + Form1.bytes(UInt32(8)) + Form1.bytes(CRC.of(one)) + one
        let list = (0..<3969).flatMap { _ in Form1.bytes(UInt32(0)) + Form1.bytes(UInt32(8)) + Form1.bytes(UInt64(16)) }, at = 16 + before.count
        before += Form1.bytes(Form1.Kind.list) + Form1.bytes(UInt32(0)) + Form1.bytes(UInt32(list.count)) + Form1.bytes(CRC.of(list)) + list
        let q = try PaintingFile.open(try made(info(8000, 8000, layers: (1...40).map { layer($0, #","dots":{"at":\#(at),"blank":0}"#) }.joined(separator: ",")), before), s).work.picture
        #expect(q.all.count == 40 && q.layers[3].sheet[7000, 7000] == Dot(1, 0, 0, 0)); #expect(s.resident < 200 << 20)
    }
}

@Suite struct WorkCopies {
    let f = Place()
    @Test func comesBackAfterACrash() throws {
        var p: Picture, url: URL
        do {
            let c = try WorkCopy.new(in: f.url); url = c.folder
            #expect(WorkCopy.left(in: f.url).isEmpty)
            p = try rich(c.store)
            try c.save(Work(p, origin: Origin(path: "/x/y", stamp: nil, isChanged: true)))
            for k in 0..<6 { p.choose(p.layers[0].id); p.paint(.standard(.flat), Tint(hue: Double(k) / 6, 1, 1), c.store, hand(30) { V(20 + 600 * $0, 80 * Double(k) + 20) }); try c.save(Work(p, origin: Origin(path: "/x/y", stamp: nil, isChanged: true))) }
            #expect(throws: Trouble.self) { _ = try WorkCopy.reopen(c.folder) }
            // Not saved any more, half a state beside it
            p.keep(); var q = p; try q.fill(.white, c.store); c.relieve()
            try Data("half".utf8).write(to: url.appendingPathComponent("state.new"))
        }
        #expect(WorkCopy.left(in: f.url).map(\.lastPathComponent) == [url.lastPathComponent])
        let look = everything(p); p = Picture.new(8, 8)
        let r = try WorkCopy.reopen(url)
        #expect(r.missing == 0 && everything(r.work.picture) == look && r.work.origin?.path == "/x/y")
        // Goes on from there
        var n = r.work.picture; n.paint(.standard(.oil), .black, r.copy.store, hand(20) { V(50 + 300 * $0, 50) }); try r.copy.save(Work(n))
        #expect(files(url).filter { $0.hasPrefix("tiles") }.count >= 1)
        r.copy.discard(); #expect(files(f.url).isEmpty)
    }
    @Test func aDamagedOneGivesTheRest() throws {
        var url: URL!
        do { let c = try WorkCopy.new(in: f.url); url = c.folder; try c.save(Work(try rich(c.store))) }
        let log = url.appendingPathComponent("tiles-000001.log")
        var d = try Data(contentsOf: log); for i in 200..<400 { d[i] ^= 0x55 }; try d.prefix(d.count - 100).write(to: log)
        let r = try WorkCopy.reopen(url)
        #expect(r.missing >= 2 && r.missing < 20 && r.work.picture.all.count == 6)
        try r.copy.save(r.work)
        // Another without a state goes away, strange folders stay
        try FileManager.default.createDirectory(at: f[UUID().uuidString], withIntermediateDirectories: true); try FileManager.default.createDirectory(at: f["mine"], withIntermediateDirectories: true)
        #expect(WorkCopy.left(in: f.url).isEmpty); #expect(files(f.url).count == 2)
    }
    @Test func littleMemoryAndTidying() throws {
        let c = try WorkCopy.new(in: f.url, budget: 6 << 20)
        var e = Editor(Picture.new(1200, 1200)), looks: [[String]] = []
        for k in 0..<30 {
            var p = e.picture; try p.gradient(V(0, 0), V(Double(300 + k * 20), 900), Tint(hue: Double(k) / 30, 0.8, 0.9), Tint(0.1, 0.2, 0.3), round: k % 2 == 0, c.store)
            e.commit("G", p); looks.append(everything(p)); c.store.tick(); c.relieve(); try c.save(Work(p))
            #expect(c.store.resident <= 6 << 20)
        }
        for k in stride(from: 28, through: 0, by: -1) { e.undo(); if everything(e.picture) != looks[k] { Issue.record("step \(k)") } }
        #expect(c.store.lost == 0)
        // Without undo, files that nobody needs go away
        e.forget(); looks = []
        let many = c.store.onDisk
        for k in 0..<4 { var p = e.picture; try p.fill(Tint(Double(k) / 4, 0, 0), c.store); e.commit("F", p); e.forget(); try c.save(Work(p)) }
        #expect(c.store.onDisk <= many + 1_000_000)
    }
    @Test func oneLargeJobStaysNearTheBudget() throws {
        let few = 12 << 20, c = try WorkCopy.new(in: f.url, budget: few), free = Store(folder: nil), most = OSAllocatedUnfairLock(initialState: 0), ends = OSAllocatedUnfairLock(initialState: false)
        let watch = DispatchQueue(label: "watch"), done = DispatchSemaphore(value: 0)
        watch.async { while !ends.withLock({ $0 }) { let n = c.store.resident; most.withLock { $0 = max($0, n) }; usleep(200) }; done.signal() }
        // Six full layers of 1,500 × 1,500 dots are 108 MB
        func made(_ s: Store) throws -> PaintCore.Picture {
            var p = Picture.new(1500, 1500)
            for i in 0..<6 { if i > 0 { try p.addLayer("L\(i)") }; try p.gradient(V(0, 0), V(1500, 900), Tint(hue: Double(i) / 6, 0.8, 0.9), Tint(0.1, 0.2, 0.3), round: i % 2 == 0, s); p.change(p.active) { $0.opacity = 0.4 } }
            return try p.turned(.right, s)
        }
        let p = try made(c.store), look = everything(p)
        _ = p.image()
        ends.withLock { $0 = true }; done.wait()
        #expect(most.withLock { $0 } < few * 5 / 4 + (8 << 20), "\(most.withLock { $0 } >> 20) MB")
        #expect(c.store.lost == 0); #expect(look == everything(try made(free)))
        // A disk that takes nothing: the job still ends, and all is there
        let d = try WorkCopy.new(in: f.url, budget: few); d.store.refuses.withLock { $0 = true }
        let q = try made(d.store)
        #expect(everything(q) == look); #expect(d.store.resident > few); withExtendedLifetime(q) {}
    }
    @Test func aBadSpotOnTheDiskIsNoLossWhileTheDotsAreInMemory() throws {
        let c = try WorkCopy.new(in: f.url), u = f["m.npaint"]
        var p = Picture.new(600, 600); p.paint(.standard(.oil), .black, c.store, hand { V(50 + 500 * $0, 50 + 500 * $0) }); let look = everything(p)
        try c.save(Work(p))
        func junk() { for n in try! FileManager.default.contentsOfDirectory(atPath: c.folder.path) where n.hasPrefix("tiles-") { let h = open(c.folder.appendingPathComponent(n).path, O_WRONLY); var j = [UInt8](repeating: 7, count: 4000); pwrite(h, &j, 4000, 100); close(h) } }
        junk(); try PaintingFile.save(Work(p), to: u, expected: nil)
        #expect(c.store.lost == 0); #expect(everything(try PaintingFile.open(u, Store(folder: nil)).work.picture) == look)
        // It goes to the disk again, at a good place
        try c.save(Work(p)); c.store.tick(); c.store.trim(to: 0); #expect(everything(p) == look); #expect(c.store.lost == 0)
        // Not in memory: the loss is counted when it is met, so the app can offer the rest
        try c.save(Work(p)); c.store.tick(); c.store.trim(to: 0)
        for n in try FileManager.default.contentsOfDirectory(atPath: c.folder.path) where n.hasPrefix("tiles-") { truncate(c.folder.appendingPathComponent(n).path, 200) }
        #expect(trouble { try PaintingFile.save(Work(p), to: f["n.npaint"], expected: nil) } == .damaged); #expect(c.store.lost > 0)
    }
    @Test func onlyWhatNobodyHasOpenIsDeleted() throws {
        var c: WorkCopy? = try WorkCopy.new(in: f.url); try c!.save(Work(Picture.new(50, 50))); let u = c!.folder
        #expect(!WorkCopy.delete(left: u)); #expect(FileManager.default.fileExists(atPath: u.path))
        c = nil; #expect(WorkCopy.delete(left: u)); #expect(!FileManager.default.fileExists(atPath: u.path))
    }
    func spoil(_ c: WorkCopy, all: Bool) { for n in try! FileManager.default.contentsOfDirectory(atPath: c.folder.path) where n.hasPrefix("tiles-") { let u = c.folder.appendingPathComponent(n).path; if all { truncate(u, 200) } else { let h = open(u, O_WRONLY); var j = [UInt8](repeating: 7, count: 4000); pwrite(h, &j, 4000, 100); close(h) } } }
    @Test func onlyTheLossThatIsKnownIsAccepted() throws {
        let c = try WorkCopy.new(in: f.url), u = f["a.npaint"], pic = f["a.png"]
        var p = Picture.new(600, 600); p.paint(.standard(.oil), .black, c.store, hand { V(50 + 500 * $0, 50 + 500 * $0) })
        let stamp = try PaintingFile.save(Work(p), to: u, expected: nil), good = try Data(contentsOf: u)
        try Export().write(p, to: pic); let seen = try Data(contentsOf: pic)
        try c.save(Work(p)); c.store.tick(); c.store.trim(to: 0); spoil(c, all: false); _ = p.image()
        let known = c.store.lost; #expect(known > 0); c.store.tick(); c.store.trim(to: 0); spoil(c, all: true)
        #expect(trouble { try PaintingFile.save(Work(p), to: u, expected: stamp, losing: known) } == .damaged); #expect(try Data(contentsOf: u) == good)
        let all = PaintingFile.lost(p); #expect(all > known && all == p.layers[0].sheet.tiles.compactMap { $0 }.count)
        #expect(trouble { try Export().write(p, to: pic) } == .damaged); #expect(try Data(contentsOf: pic) == seen)
        try Export().write(p, to: pic, losing: all); try PaintingFile.save(Work(p), to: f["rest.npaint"], expected: nil, losing: all)
    }
    @Test(arguments: [false, true]) func aLossIsRememberedAfterAStart(isKnown: Bool) throws {
        var c: WorkCopy? = try WorkCopy.new(in: f.url); let folder = c!.folder
        var p = Picture.new(600, 600); p.paint(.standard(.oil), .black, c!.store, hand { V(50 + 500 * $0, 50 + 500 * $0) })
        try c!.save(Work(p)); c!.store.tick(); c!.store.trim(to: 0); spoil(c!, all: false); _ = p.image()
        let n = c!.store.lost; #expect(n > 0)
        // Painted over: all tiles are good again, but not what they were
        try p.fill(.white, c!.store)
        var o = Origin(path: "/x/y", stamp: nil, isChanged: true); if isKnown { o.lost = n }
        try c!.save(Work(p, origin: o)); c = nil
        let r = try WorkCopy.reopen(folder)
        // What the file lacks as well by the user's wish is no reason to part from it
        #expect(isKnown ? r.missing == 0 && r.copy.store.lost == n : r.missing == n)
    }
    @Test func lostPartsAreNotSavedSilently() throws {
        let c = try WorkCopy.new(in: f.url, budget: 1 << 20)
        var p = Picture.new(600, 600); p.paint(.standard(.oil), .black, c.store, hand { V(50 + 500 * $0, 50 + 500 * $0) })
        try c.save(Work(p)); c.store.tick(); c.store.trim(to: 0)
        let log = c.folder.appendingPathComponent("tiles-000001.log"), h = open(log.path, O_WRONLY); var junk = [UInt8](repeating: 7, count: 4000); pwrite(h, &junk, 4000, 100); close(h)
        _ = p.image(); #expect(c.store.lost > 0)
        let u = f["x.npaint"]
        #expect(trouble { try PaintingFile.save(Work(p), to: u, expected: nil) } == .damaged); #expect(!FileManager.default.fileExists(atPath: u.path))
        try PaintingFile.save(Work(p), to: u, expected: nil, losing: c.store.lost); #expect(try PaintingFile.open(u, Store(folder: nil)).missing == 0)
    }
}
private extension Picture { func keep() {} }

@Suite struct Exporting {
    let s = Store(folder: nil), f = Place()
    @Test func pictureFiles() throws {
        var p = Picture.new(300, 200, space: .wide)
        p.choose(.box(V(0, 0), V(150, 200)), .new, s); try p.fill(Tint(0.8, 0.2, 0.4), s); p.chooseNothing()
        for k in [Export.Kind.png, .jpeg, .tiff, .heic] { for deep in [false, true] { for paper in [true, false] {
            var e = Export(); e.kind = k; e.isDeep = deep; e.hasPaper = paper; e.quality = 1
            let d = try e.data(p), src = CGImageSourceCreateWithData(d as CFData, nil)!, i = CGImageSourceCreateImageAtIndex(src, 0, nil)!
            #expect(i.width == 300 && i.height == 200)
            if k == .png || k == .tiff {
                #expect(i.colorSpace?.name == CGColorSpace.displayP3 || i.colorSpace?.name == nil, "\(k)"); #expect(i.bitsPerComponent == (k == .tiff || deep ? 16 : 8))
                let a = i.redraw(p.space.cg)
                #expect(abs(a.dot(50, 50).x - 0.8) < 0.005 && abs(a.dot(50, 50).z - 0.4) < 0.005); #expect(a.dot(250, 50).w == (paper ? 1 : 0))
            } else if k == .jpeg { let a = i.redraw(p.space.cg); #expect(abs(a.dot(50, 50).x - 0.8) < 0.03 && a.dot(250, 50).y > 0.98) }
            #expect(d.range(of: Data(NSUserName().utf8)) == nil)
        } } }
        var e = Export(); e.kind = .pdf
        let doc = CGPDFDocument(CGDataProvider(data: try e.data(p) as CFData)!)!
        #expect(doc.numberOfPages == 1 && abs(doc.page(at: 1)!.getBoxRect(.mediaBox).width - 72) < 0.01)
        e.kind = .png; e.shrink = 4; let half = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(try e.data(p) as CFData, nil)!, 0, nil)!; #expect(half.width == 75 && half.height == 50)
        try e.write(p, to: f["a.png"]); #expect(files(f.url) == ["a.png"])
        #expect(trouble { _ = try e.data(p) { false } } == .stopped)
    }
    @Test func importAsALayer() throws {
        var p = Picture.new(300, 200, space: .wide), e = Export()
        try p.gradient(V(0, 0), V(300, 0), Tint(1, 0, 0), Tint(0, 0, 1), round: false, s)
        e.isDeep = true; try e.write(p, to: f["g.png"])
        var q = Picture.new(300, 200, space: .wide)
        try q.add(try Import.image(f["g.png"], largest: CGSize(width: 300, height: 200)), name: "In", s)
        for x in stride(from: 0, to: 300, by: 17) { let a = p.layers[0].sheet[x, 70], b = q.layers[1].sheet[x, 70]; #expect(abs(a.x - b.x) < 0.002 && abs(a.z - b.z) < 0.002 && b.w == 1) }
        let small = try Import.image(f["g.png"], largest: CGSize(width: 100, height: 100)); #expect(small.width == 100 && small.height <= 67)
        // Turned the way a camera marks it
        let d = CGImageDestinationCreateWithURL(f["t.jpg"] as CFURL, "public.jpeg" as CFString, 1, nil)!; CGImageDestinationAddImage(d, p.image()!, [kCGImagePropertyOrientation: 6] as CFDictionary); CGImageDestinationFinalize(d)
        let t = try Import.image(f["t.jpg"], largest: CGSize(width: 300, height: 300)); #expect(t.width == 200 && t.height == 300)
        try Data("no picture".utf8).write(to: f["n.png"]); #expect(trouble { _ = try Import.image(f["n.png"], largest: CGSize(width: 9, height: 9)) } == .damaged)
        #expect(trouble { _ = try Import.image(f["none.png"], largest: CGSize(width: 9, height: 9)) } == .gone)
        // Says it has 60 000 × 60 000 dots
        var big = try Data(contentsOf: f["g.png"]); big.replaceSubrange(16..<24, with: [0, 0, 0xEA, 0x60, 0, 0, 0xEA, 0x60])
        var crc = Array(big[12..<29]); crc = withUnsafeBytes(of: CRC.of(crc).bigEndian) { Array($0) }; big.replaceSubrange(29..<33, with: crc); try big.write(to: f["big.png"])
        #expect(trouble { _ = try Import.image(f["big.png"], largest: CGSize(width: 9, height: 9)) } != nil)
    }
    @Test func film() async throws {
        var p = Picture.new(1500, 900), film = Film()
        for k in 0..<5 { p.paint(.standard(.round), Tint(hue: Double(k) / 5, 1, 1), s, hand { V(100 + 1300 * $0, 150 * Double(k + 1)) }); film.add(try #require(Film.frame(p))) }
        let i = film.images(); #expect(i.count == 5 && i[0].width == 960 && i[0].height == 576)
        try await Film.write(i, to: f["m.mp4"]); #expect(files(f.url) == ["m.mp4"] && Stamp(f["m.mp4"])!.size > 5000)
        for _ in 0..<1000 where film.isDue() { film.add(Data([0])) }
        #expect(film.frames.count <= Film.most && film.every > 1)
    }
}
private extension CGImage {
    /// The same numbers, as plain 8 bit in a space.
    func redraw(_ s: CGColorSpace) -> CGImage { let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: s, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height)); return c.makeImage()! }
}
