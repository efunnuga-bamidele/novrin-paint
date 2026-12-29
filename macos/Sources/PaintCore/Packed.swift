import Compression
import Foundation
import zlib

enum CRC {
    static func of(_ d: [UInt8]) -> UInt32 { d.withUnsafeBytes { of($0) } }
    static func of(_ b: UnsafeRawBufferPointer) -> UInt32 {
        guard let p = b.baseAddress else { return 0 }
        return UInt32(truncatingIfNeeded: zlib.crc32_z(0, p.assumingMemoryBound(to: UInt8.self), b.count))
    }
}

/// The content of a tile as it lies in a file. Packing loses nothing.
struct Packed: Sendable {
    /// 0 as it is, 1 packed, 2 one value for all dots.
    let packing: UInt32, data: [UInt8], crc: UInt32

    init(packing: UInt32, data: [UInt8], crc: UInt32? = nil) { self.packing = packing; self.data = data; self.crc = crc ?? CRC.of(data) }

    /// With its head, as it lies in every file.
    var record: [UInt8] { Form1.bytes(Form1.Kind.tile) + Form1.bytes(packing) + Form1.bytes(UInt32(data.count)) + Form1.bytes(crc) + data }

    static func size(_ channels: Int) -> Int { Side.count * channels * 2 }

    static func make(_ p: UnsafeRawPointer, channels c: Int) -> Packed {
        let n = Side.count, bytes = size(c), v = p.assumingMemoryBound(to: UInt16.self)
        var same = true
        for i in c..<n * c where v[i] != v[i - c] { same = false; break }
        if same { return Packed(packing: 2, data: Array(UnsafeRawBufferPointer(start: p, count: c * 2))) }
        return withUnsafeTemporaryAllocation(byteCount: bytes * 2, alignment: 64) { room in
            let plain = room.baseAddress!.assumingMemoryBound(to: UInt8.self), out = plain + bytes
            for k in 0..<c {
                let low = plain + k * 2 * n, high = low + n
                var last: UInt16 = 0
                for i in 0..<n {
                    let x = v[i &* c &+ k], d = x &- last
                    last = x
                    // Small steps up and down both become small numbers
                    let z = (d << 1) ^ UInt16(bitPattern: Int16(bitPattern: d) >> 15)
                    low[i] = UInt8(truncatingIfNeeded: z)
                    high[i] = UInt8(truncatingIfNeeded: z >> 8)
                }
            }
            let k = compression_encode_buffer(out, bytes - 1, plain, bytes, nil, COMPRESSION_LZ4_RAW)
            if k == 0 { return Packed(packing: 0, data: Array(UnsafeRawBufferPointer(start: p, count: bytes))) }
            return Packed(packing: 1, data: Array(UnsafeBufferPointer(start: out, count: k)))
        }
    }
    func unpack(into m: UnsafeMutableRawPointer, channels c: Int) throws {
        let n = Side.count, bytes = Self.size(c), bad = Trouble(.damaged, "A part of the painting is damaged.")
        let v = m.assumingMemoryBound(to: UInt16.self)
        switch packing {
        case 0:
            guard data.count == bytes else { throw bad }
            data.withUnsafeBytes { m.copyMemory(from: $0.baseAddress!, byteCount: bytes) }
        case 1:
            try withUnsafeTemporaryAllocation(byteCount: bytes, alignment: 64) { room in
                let plain = room.baseAddress!.assumingMemoryBound(to: UInt8.self)
                let k = data.withUnsafeBufferPointer { b in b.isEmpty ? 0 : compression_decode_buffer(plain, bytes, b.baseAddress!, b.count, nil, COMPRESSION_LZ4_RAW) }
                guard k == bytes else { throw bad }
                for k in 0..<c {
                    let low = plain + k * 2 * n, high = low + n
                    var last: UInt16 = 0
                    for i in 0..<n {
                        let z = UInt16(low[i]) | UInt16(high[i]) << 8
                        last = last &+ ((z >> 1) ^ (0 &- (z & 1)))
                        v[i &* c &+ k] = last
                    }
                }
            }
        case 2:
            guard data.count == c * 2 else { throw bad }
            data.withUnsafeBytes { b in for i in 0..<n { (m + i * c * 2).copyMemory(from: b.baseAddress!, byteCount: c * 2) } }
        default: throw bad
        }
    }
    /// For files from elsewhere: true when all numbers are between 0 and 1. Otherwise `repair` is needed.
    static func isSound(_ m: UnsafeRawPointer, channels c: Int) -> Bool {
        let v = m.assumingMemoryBound(to: UInt16.self), n = Side.count * c
        var worst: UInt16 = 0
        // As whole numbers, 0…1 are 0…0x3C00. Everything negative, larger or no number is above that
        for i in 0..<n { worst = max(worst, v[i]) }
        return worst <= 0x3C00
    }
    static func repair(_ m: UnsafeMutableRawPointer, channels c: Int) {
        let v = m.assumingMemoryBound(to: Float16.self)
        for i in 0..<Side.count * c { let x = v[i]; v[i] = x.isNaN || x <= 0 ? 0 : min(x, 1) }
    }
}
