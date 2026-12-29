import CoreGraphics
import Foundation

/// Makes finished pictures of a painting, on all cores.
public extension Picture {
    enum Depth: Sendable { case eight, sixteen }
    /// The painting, or a part of it, `shrink` times smaller. Without paper it can be clear in places.
    /// `isGoing` is asked between tiles; nil when it said no.
    func image(_ part: Box? = nil, shrink: Int = 1, depth: Depth = .eight, paper: Bool = true, only layer: Int? = nil, isGoing: @escaping @Sendable () -> Bool = { true }) -> CGImage? {
        let b = (part ?? grid.box).cut(grid.box), k = max(1, min(shrink, Side.n))
        guard !b.isEmpty else { return nil }
        // Shrunk pictures start at whole steps, so that tiles can be worked on by themselves
        let step = k == 1 ? 1 : 1 << Int(ceil(log2(Double(k)))), x0 = b.x0 / step, y0 = b.y0 / step, w = (b.x1 + step - 1) / step - x0, h = (b.y1 + step - 1) / step - y0
        let bytes = depth == .eight ? 4 : 8, row = w * bytes
        guard let data = NSMutableData(length: row * h) else { return nil }
        let out = Free(data.mutableBytes.assumingMemoryBound(to: UInt8.self)), ids = grid.tiles(in: b)
        let one: Picture? = layer.flatMap { id in self[id].map { l in var p = Picture(width, height); var l = l; l.opacity = 1; l.isVisible = true; l.blend = .normal; l.isClipped = false; p.layers = [l]; return p } }
        let source = one ?? self
        parallel(ids.count) { n in
            guard isGoing() else { return }
            let i = ids[n], full = grid.box(i), s = Scratch.take()
            defer { Scratch.give(s) }
            source.finished(i, into: s, paper: paper && layer == nil)
            var side = Side.n
            for _ in 0..<step.trailingZeroBitCount { Self.half(s, side, full, step); side /= 2 }
            let tx = full.x0 / step, ty = full.y0 / step, tw = (full.width + step - 1) / step, th = (full.height + step - 1) / step
            for y in max(ty, y0)..<min(ty + th, y0 + h) {
                for x in max(tx, x0)..<min(tx + tw, x0 + w) {
                    let d = SIMD4<Float>(s[(y - ty) * side + x - tx]), at = out.p + (y - y0) * row + (x - x0) * bytes
                    if depth == .eight {
                        let v = SIMD4<UInt8>((d * 255).rounded(.toNearestOrAwayFromZero).clamped(lowerBound: SIMD4(repeating: 0), upperBound: SIMD4(repeating: 255)))
                        UnsafeMutableRawPointer(at).storeBytes(of: v, as: SIMD4<UInt8>.self)
                    } else {
                        let v = SIMD4<UInt16>((d * 65535).rounded(.toNearestOrAwayFromZero).clamped(lowerBound: SIMD4(repeating: 0), upperBound: SIMD4(repeating: 65535)))
                        UnsafeMutableRawPointer(at).storeBytes(of: v, as: SIMD4<UInt16>.self)
                    }
                }
            }
        }
        guard isGoing(), let from = CGDataProvider(data: data) else { return nil }
        let isClear = !(paper && self.paper.colour != nil) || layer != nil
        let alpha: CGImageAlphaInfo = isClear ? .premultipliedLast : .noneSkipLast
        let info = CGBitmapInfo(rawValue: alpha.rawValue | (depth == .sixteen ? CGBitmapInfo.byteOrder16Little.rawValue : 0))
        return CGImage(width: w, height: h, bitsPerComponent: depth == .eight ? 8 : 16, bitsPerPixel: bytes * 8, bytesPerRow: row, space: space.cg, bitmapInfo: info, provider: from, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    /// Half as wide and high, packed into the start of the same room. At the edge of the canvas only what lies on it counts.
    internal static func half(_ s: UnsafeMutablePointer<Dot>, _ side: Int, _ box: Box? = nil, _ step: Int = 1) {
        let h = side / 2, q = Float16(0.25)
        for y in 0..<h { for x in 0..<h {
            let a = (y * 2) * side + x * 2
            s[y * h + x] = (s[a] + s[a + 1] + s[a + side] + s[a + side + 1]) * q
        } }
    }
}
