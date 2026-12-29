import CoreGraphics
import Foundation
import Metal
import os
import PaintCore
import QuartzCore

/// Keeps the painting as it is seen on the graphics card: blended tiles in one picture for the present zoom, and a small one of everything.
/// All of it is used only on the painter's queue; only `frame` is read from elsewhere.
final class Screen: @unchecked Sendable {
    /// What is needed to draw. The pictures are only ever filled, never given another meaning.
    struct Frame: @unchecked Sendable { var near: MTLTexture?, nearLevel = 0, far: MTLTexture?, farLevel = 0, chosen: MTLTexture?, chosenLevel = 0, width = 1, height = 1, space = Picture.Space.standard, paper = SIMD3<Float>(1, 1, 1) }
    private struct Level { let level: Int, texture: MTLTexture; var valid: [Bool] }

    let device: any MTLDevice, queue: any MTLCommandQueue
    private let current = OSAllocatedUnfairLock(initialState: Frame())
    var frame: Frame { current.withLock { $0 } }
    /// What is shown now, also in the middle of a stroke.
    private(set) var picture: Picture?
    private var near: Level?, far: Level?, chosen: (Int, MTLTexture)?
    private var camera = Camera(), backing = 2.0

    init(_ d: any MTLDevice) { device = d; queue = d.makeCommandQueue()! }

    private func texture(_ w: Int, _ h: Int, _ f: MTLPixelFormat) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: max(1, w), height: max(1, h), mipmapped: false)
        d.usage = [.shaderRead, .renderTarget]; d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d), let b = queue.makeCommandBuffer() else { return nil }
        // Empty at first: clear parts let the small picture through
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = .clear; p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0); p.colorAttachments[0].storeAction = .store
        b.makeRenderCommandEncoder(descriptor: p)?.endEncoding()
        b.commit(); b.waitUntilCompleted()
        return t
    }
    private func level(_ n: Int, _ g: Grid) -> Level? { texture((g.width + (1 << n) - 1) >> n, (g.height + (1 << n) - 1) >> n, .rgb10a2Unorm).map { Level(level: n, texture: $0, valid: Array(repeating: false, count: g.count)) } }

    func close() { picture = nil; near = nil; far = nil; chosen = nil; publish() }
    /// Another look of the painting. `changed`: the tiles that look different, nil for all.
    func set(_ p: Picture, _ changed: [Int]?, choice isChoice: Bool) {
        let old = picture
        picture = p
        if old?.grid != p.grid {
            near = nil
            var n = 0
            while max(p.width, p.height) >> n > 1024 { n += 1 }
            far = level(n, p.grid)
        } else if let changed { for i in changed { near?.valid[i] = false; far?.valid[i] = false } } else {
            near.map { near!.valid = Array(repeating: false, count: $0.valid.count) }; far.map { far!.valid = Array(repeating: false, count: $0.valid.count) }
        }
        if isChoice || old?.grid != p.grid { choose(p) }
    }
    func look(_ c: Camera, _ b: Double) { camera = c; backing = b }
    /// Blends what can be seen and is not right yet; then, `all`, the rest of the small picture.
    func fill(all: Bool = true) {
        guard let p = picture, let far else { return publish() }
        let n = camera.level(backing), seen = p.grid.tiles(in: camera.sees)
        if n >= far.level { near = nil } else if near?.level != n { near = nil; near = level(n, p.grid) }
        if near != nil {
            let ids = seen.filter { !near!.valid[$0] }
            blend(p, ids, [near!, far]); for i in ids { near!.valid[i] = true; self.far!.valid[i] = true }
        }
        publish()
        let rest = (all ? Array(p.grid.box.isEmpty ? 0..<0 : 0..<p.grid.count) : seen).filter { !self.far!.valid[$0] }
        if all || near == nil { blend(p, rest, [far]); for i in rest { self.far!.valid[i] = true } }
        publish()
    }
    /// The small picture of everything, as it is shown. nil when there is none, or when the paper is clear and shows a pattern.
    func small() -> CGImage? {
        fill()
        guard let p = picture, p.paper.colour != nil, let t = far?.texture else { return nil }
        let w = t.width, h = t.height
        var dots = [UInt32](repeating: 0, count: w * h)
        t.getBytes(&dots, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        func eight(_ v: UInt32) -> UInt32 { ((v & 1023) * 255 + 511) / 1023 }
        for i in dots.indices { let v = dots[i]; dots[i] = eight(v) | (eight(v >> 10) << 8) | (eight(v >> 20) << 16) | (255 << 24) }
        guard let from = CGDataProvider(data: dots.withUnsafeBytes { Data($0) } as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: p.space.cg, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: from, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    private func publish() {
        var f = Frame()
        if let p = picture {
            f.width = p.width; f.height = p.height; f.space = p.space
            if let c = p.paper.colour { f.paper = SIMD3(Float(c.r), Float(c.g), Float(c.b)) }
            f.near = near?.texture; f.nearLevel = near?.level ?? 0; f.far = far?.texture; f.farLevel = far?.level ?? 0; f.chosen = chosen?.1; f.chosenLevel = chosen?.0 ?? 0
        }
        current.withLock { [f] in $0 = f }
    }
    /// Blends tiles on all cores and puts them into the pictures.
    private func blend(_ p: Picture, _ ids: [Int], _ to: [Level]) {
        let sizes = to.map { Side.n >> $0.level }, room = sizes.reduce(0) { $0 + $1 * $1 }, step = 256, isClear = p.paper.colour == nil
        for from in stride(from: 0, to: ids.count, by: step) {
            let part = Array(ids[from..<min(from + step, ids.count)])
            let out = UnsafeMutablePointer<UInt32>.allocate(capacity: room * part.count)
            defer { out.deallocate() }
            nonisolated(unsafe) let o = out
            let levels = to.map(\.level)
            DispatchQueue.concurrentPerform(iterations: part.count) { k in
                let s = Scratch.take()
                defer { Scratch.give(s) }
                p.finished(part[k], into: s)
                var at = o + room * k, side = Side.n
                for (j, n) in levels.enumerated() {
                    while side > sizes[j] { Self.half(s, side); side /= 2 }
                    let full = p.grid.box(part[k]), x0 = full.x0 >> n, y0 = full.y0 >> n
                    for y in 0..<side { for x in 0..<side {
                        var c = SIMD4<Float>(s[y * side + x])
                        if isClear { let g: Float = ((x0 + x) >> 4 + (y0 + y) >> 4) & 1 == 0 ? 0.94 : 0.82; c += SIMD4(g, g, g, 1) * (1 - c.w) }
                        let v = SIMD4<UInt32>((c * 1023).rounded(.toNearestOrAwayFromZero).clamped(lowerBound: SIMD4(repeating: 0), upperBound: SIMD4(repeating: 1023)))
                        at[y * side + x] = v.x | v.y << 10 | v.z << 20 | 3 << 30
                    } }
                    at += side * side
                }
            }
            for (k, i) in part.enumerated() {
                let full = p.grid.box(i)
                var at = out + room * k
                for (j, l) in to.enumerated() {
                    let x = full.x0 >> l.level, y = full.y0 >> l.level, w = min(sizes[j], l.texture.width - x), h = min(sizes[j], l.texture.height - y)
                    if w > 0, h > 0 { l.texture.replace(region: MTLRegionMake2D(x, y, w, h), mipmapLevel: 0, withBytes: at, bytesPerRow: sizes[j] * 4) }
                    at += sizes[j] * sizes[j]
                }
            }
        }
    }
    private static func half(_ s: UnsafeMutablePointer<Dot>, _ side: Int) {
        let h = side / 2, q = Float16(0.25)
        for y in 0..<h { for x in 0..<h { let a = y * 2 * side + x * 2; s[y * h + x] = (s[a] + s[a + 1] + s[a + side] + s[a + side + 1]) * q } }
    }
    /// The chosen part, for its outline.
    private func choose(_ p: Picture) {
        chosen = nil
        guard let s = p.selection else { return }
        var n = 0
        while max(p.width, p.height) >> n > 4096 { n += 1 }
        guard let t = texture((p.width + (1 << n) - 1) >> n, (p.height + (1 << n) - 1) >> n, .r8Unorm) else { return }
        let side = Side.n >> n, step = 1 << n
        for (i, tile) in s.tiles.enumerated() {
            guard let tile else { continue }
            var b = [UInt8](repeating: 0, count: side * side)
            tile.readValues { v in for y in 0..<side { for x in 0..<side {
                var sum: Float = 0
                for yy in 0..<step { for xx in 0..<step { sum += Float(v[(y * step + yy) * Side.n + x * step + xx]) } }
                b[y * side + x] = UInt8(min(255, sum / Float(step * step) * 255))
            } } }
            let full = p.grid.box(i), x = full.x0 >> n, y = full.y0 >> n, w = min(side, t.width - x), h = min(side, t.height - y)
            if w > 0, h > 0 { t.replace(region: MTLRegionMake2D(x, y, w, h), mipmapLevel: 0, withBytes: b, bytesPerRow: side) }
        }
        chosen = (n, t)
    }
}

/// Draws a frame. Used by the main thread.
final class Brushwork {
    private let device: any MTLDevice, queue: any MTLCommandQueue, state: any MTLRenderPipelineState, smooth, hard: any MTLSamplerState, none: any MTLTexture
    static let format = MTLPixelFormat.bgr10a2Unorm

    /// The program for the graphics card is made when the app starts, from this text.
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Out { float4 position [[position]]; };
    vertex Out whole(uint i [[vertex_id]]) { float2 p = float2((i << 1) & 2, i & 2); return { float4(p * 2 - 1, 0, 1) }; }
    fragment float4 show(Out in [[stage_in]], constant float4* u [[buffer(0)]], texture2d<float> near [[texture(0)]], texture2d<float> far [[texture(1)]], texture2d<float> chosen [[texture(2)]], sampler smooth [[sampler(0)]], sampler hard [[sampler(1)]]) {
        float2 q = in.position.xy, p = float2(dot(u[0].xy, q), dot(u[0].zw, q)) + u[1].xy, size = u[2].xy;
        float scale = u[1].z, backing = u[1].w;
        float2 e = min(p, size - p) * scale;
        float inside = saturate(min(e.x, e.y) + 0.5);
        float away = length(max(-e, 0.0)) / backing;
        float3 c = u[4].rgb * (1 - 0.32 * exp(-away / 7));
        if (inside > 0) {
            float4 f = scale > 2 && u[6].z > 0 ? far.sample(hard, p / u[3].xy) : far.sample(smooth, p / u[3].xy);
            float3 col = f.rgb + u[5].rgb * (1 - f.a);
            if (u[3].w > 0) { float4 n = scale > 2 ? near.sample(hard, p / u[2].zw) : near.sample(smooth, p / u[2].zw); col = n.rgb + col * (1 - n.a); }
            if (scale / backing >= 14) {
                // The dots themselves
                float2 g = abs(fract(p + 0.5) - 0.5) * scale;
                if (min(g.x, g.y) < 0.5 * backing) { col = mix(col, dot(col, float3(0.3, 0.59, 0.11)) > 0.5 ? float3(0) : float3(1), 0.13); }
            }
            c = mix(c, col, inside);
        }
        if (u[3].z > 0) {
            float r = 0.6 * backing / scale, low = 1, high = 0;
            for (int i = 0; i < 4; i++) {
                float2 o = p + r * float2(i == 0 ? 1 : i == 1 ? -1 : 0, i == 2 ? 1 : i == 3 ? -1 : 0);
                float v = any(o < 0) || any(o >= size) ? 0 : chosen.sample(smooth, o / u[6].xy).r;
                low = min(low, v); high = max(high, v);
            }
            if (low < 0.5 && high >= 0.5) { c = fract((q.x + q.y) / (9 * backing)) < 0.5 ? float3(0.06) : float3(1); }
        }
        return float4(c, 1);
    }
    """
    init?(_ d: any MTLDevice) {
        device = d
        guard let q = d.makeCommandQueue(), let l = try? d.makeLibrary(source: Self.source, options: nil) else { return nil }
        let p = MTLRenderPipelineDescriptor()
        p.vertexFunction = l.makeFunction(name: "whole"); p.fragmentFunction = l.makeFunction(name: "show"); p.colorAttachments[0].pixelFormat = Self.format
        func sampler(_ f: MTLSamplerMinMagFilter) -> MTLSamplerState { let s = MTLSamplerDescriptor(); s.minFilter = f; s.magFilter = f; return d.makeSamplerState(descriptor: s)! }
        let e = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 1, height: 1, mipmapped: false)
        e.usage = .shaderRead
        guard let s = try? d.makeRenderPipelineState(descriptor: p), let t = d.makeTexture(descriptor: e) else { return nil }
        queue = q; state = s; smooth = sampler(.linear); hard = sampler(.nearest); none = t
    }
    private func encode(_ b: any MTLCommandBuffer, _ to: any MTLTexture, _ f: Screen.Frame, _ c: Camera, _ backing: Double, _ ground: SIMD3<Float>) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = to; pass.colorAttachments[0].loadAction = .dontCare; pass.colorAttachments[0].storeAction = .store
        guard let e = b.makeRenderCommandEncoder(descriptor: pass) else { return }
        func f4(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> SIMD4<Float> { SIMD4(Float(a), Float(b), Float(c), Float(d)) }
        // From a dot of the screen to a dot of the canvas
        let o = c.toCanvas(V(0, 0)), x = (c.toCanvas(V(1, 0)) - o) / backing, y = (c.toCanvas(V(0, 1)) - o) / backing
        func room(_ t: (any MTLTexture)?, _ n: Int) -> (Double, Double) { (Double((t?.width ?? 1) << n), Double((t?.height ?? 1) << n)) }
        let near = room(f.near, f.nearLevel), far = room(f.far, f.farLevel), ch = room(f.chosen, f.chosenLevel)
        var u = [f4(x.x, y.x, x.y, y.y), f4(o.x, o.y, c.zoom * backing, backing), f4(Double(f.width), Double(f.height), near.0, near.1), f4(far.0, far.1, f.chosen == nil ? 0 : 1, f.near == nil ? 0 : 1),
                 SIMD4(ground, 1), SIMD4(f.paper, 1), f4(ch.0, ch.1, f.farLevel == 0 ? 1 : 0, 0)]
        e.setRenderPipelineState(state)
        e.setFragmentBytes(&u, length: MemoryLayout<SIMD4<Float>>.stride * u.count, index: 0)
        e.setFragmentTexture(f.near ?? none, index: 0); e.setFragmentTexture(f.far ?? none, index: 1); e.setFragmentTexture(f.chosen ?? none, index: 2)
        e.setFragmentSamplerState(smooth, index: 0); e.setFragmentSamplerState(hard, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }
    func draw(_ l: CAMetalLayer, _ f: Screen.Frame, _ c: Camera, _ backing: Double, _ ground: SIMD3<Float>) -> Bool {
        guard let d = l.nextDrawable(), let b = queue.makeCommandBuffer() else { return false }
        encode(b, d.texture, f, c, backing, ground)
        b.present(d); b.commit()
        return true
    }
    /// The same as a picture, for windows that nobody sees.
    func image(_ f: Screen.Frame, _ c: Camera, _ backing: Double, _ ground: SIMD3<Float>) -> CGImage? {
        let w = Int(c.size.x * backing), h = Int(c.size.y * backing)
        guard w > 0, h > 0 else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.format, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        guard let t = device.makeTexture(descriptor: d), let b = queue.makeCommandBuffer() else { return nil }
        encode(b, t, f, c, backing, ground)
        b.commit(); b.waitUntilCompleted()
        var p = [UInt32](repeating: 0, count: w * h)
        t.getBytes(&p, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        // Blue lies lowest in this format
        for i in p.indices { let v = p[i]; p[i] = (v >> 22 & 255) | (v >> 12 & 255) << 8 | (v >> 2 & 255) << 16 | 255 << 24 }
        guard let from = CGDataProvider(data: p.withUnsafeBytes { Data($0) } as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: f.space.cg, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: from, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
