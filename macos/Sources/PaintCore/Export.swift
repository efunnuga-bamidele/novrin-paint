import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Finished pictures as files for others. Nothing about the user or the Mac goes into them.
public struct Export: Sendable, Equatable {
    public enum Kind: String, CaseIterable, Sendable { case png = "PNG", jpeg = "JPEG", tiff = "TIFF", heic = "HEIC", pdf = "PDF", psd = "PSD"
        public var type: UTType { switch self { case .png: .png; case .jpeg: .jpeg; case .tiff: .tiff; case .heic: .heic; case .pdf: .pdf; case .psd: UTType("com.adobe.photoshop-image") ?? .data } }
        public var ending: String { switch self { case .jpeg: "jpg"; default: rawValue.lowercased() } }
    }
    public var kind = Kind.png
    /// Finer steps of colour, for PNG.
    public var isDeep = false
    public var quality = 0.9
    /// With the paper; without it, what is not painted is clear where the file can say so.
    public var hasPaper = true
    /// 1, or a whole number of times smaller.
    public var shrink = 1
    public init() {}

    public func data(_ p: Picture, isGoing: @escaping @Sendable () -> Bool = { true }) throws -> Data {
        let stopped = Trouble(.stopped, "Stopped.")
        if kind == .psd { return try PSD.data(p, hasPaper: hasPaper, isGoing: isGoing) }
        guard let i = p.image(shrink: shrink, depth: kind == .tiff || (kind == .png && isDeep) ? .sixteen : .eight, paper: hasPaper, isGoing: isGoing) else { throw isGoing() ? Trouble(.memory, "There is not enough memory for this picture.") : stopped }
        let out = NSMutableData()
        if kind == .pdf {
            let k = 72 / p.dpi * Double(shrink)
            var box = CGRect(x: 0, y: 0, width: Double(i.width) * k, height: Double(i.height) * k)
            guard let to = CGDataConsumer(data: out), let c = CGContext(consumer: to, mediaBox: &box, [kCGPDFContextCreator: "Novrin Paint"] as CFDictionary) else { throw Trouble(.memory, "The PDF could not be made.") }
            c.beginPDFPage(nil); c.interpolationQuality = .high; c.draw(i, in: box); c.endPDFPage(); c.closePDF()
            return out as Data
        }
        guard let d = CGImageDestinationCreateWithData(out, kind.type.identifier as CFString, 1, nil) else { throw Trouble(.refused, "This Mac cannot write \(kind.rawValue) files.") }
        var set: [CFString: Any] = [kCGImagePropertyDPIWidth: p.dpi / Double(shrink), kCGImagePropertyDPIHeight: p.dpi / Double(shrink)]
        if kind == .jpeg || kind == .heic { set[kCGImageDestinationLossyCompressionQuality] = quality.within(0, 1, 0.9) }
        if kind == .jpeg { set[kCGImageDestinationBackgroundColor] = CGColor(gray: 1, alpha: 1) }
        if kind == .tiff { set[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFCompression: 5] }
        CGImageDestinationAddImage(d, kind == .jpeg ? try onWhite(i) : i, set as CFDictionary)
        guard CGImageDestinationFinalize(d) else { throw Trouble(.memory, "The \(kind.rawValue) file could not be made.") }
        guard isGoing() else { throw stopped }
        return out as Data
    }
    private func onWhite(_ i: CGImage) throws -> CGImage {
        guard ![.none, .noneSkipLast, .noneSkipFirst].contains(i.alphaInfo) else { return i }
        guard let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: i.colorSpace!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Trouble(.memory, "There is not enough memory for this picture.") }
        let r = CGRect(x: 0, y: 0, width: i.width, height: i.height)
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(r); c.draw(i, in: r)
        guard let o = c.makeImage() else { throw Trouble(.memory, "There is not enough memory for this picture.") }
        return o
    }
    /// Writes a new file and puts it in its place in one step.
    /// `losing`: so many lost parts the user knows of.
    public func write(_ p: Picture, to url: URL, losing known: Int = 0, isGoing: @escaping @Sendable () -> Bool = { true }) throws {
        let d = try data(p, isGoing: isGoing)
        if let s = p.store, s.lost > known { throw Trouble(.damaged, "Some parts of the painting could not be read back from the disk. Nothing was written. Export it again to write it without them.") }
        do { try d.write(to: url, options: .atomic) } catch { throw Trouble(.disk, "“\(url.lastPathComponent)” could not be written. \(error.localizedDescription)") }
    }
}

/// Pictures from elsewhere.
public enum Import {
    /// Reads the first picture of a file, upright, at most as large as `box`.
    public static func image(_ url: URL, largest: CGSize) throws -> CGImage {
        guard let s = Stamp(url) else { throw Trouble(.gone, "The file is not there.") }
        guard s.size <= Limits.importBytes else { throw Trouble(.tooLarge, "“\(url.lastPathComponent)” is larger than \(Limits.importBytes / 1_000_000) MB.") }
        let bad = Trouble(.damaged, "“\(url.lastPathComponent)” is not a picture that can be read.")
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, let d = try? Data(contentsOf: url) else { throw bad }
        return try image(d, name: url.lastPathComponent, largest: largest)
    }
    public static func image(_ d: Data, name: String, largest: CGSize) throws -> CGImage {
        let bad = Trouble(.damaged, "“\(name)” is not a picture that can be read.")
        guard d.count <= Limits.importBytes else { throw Trouble(.tooLarge, "“\(name)” is too large.") }
        guard let s = CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(s) > 0,
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any], let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { throw bad }
        guard w <= 50_000, h <= 50_000, w * h <= Limits.importDots else { throw Trouble(.tooLarge, "“\(name)” has \(w) × \(h) dots. That is too many.") }
        let turned = (p[kCGImagePropertyOrientation] as? Int ?? 1) > 4, tw = Double(turned ? h : w), th = Double(turned ? w : h)
        let k = min(1, largest.width / tw, largest.height / th)
        // As it is, when nothing has to change
        if k >= 1, (p[kCGImagePropertyOrientation] as? Int ?? 1) == 1 { guard let i = CGImageSourceCreateImageAtIndex(s, 0, nil) else { throw bad }; return i }
        guard let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: Int(max(tw * k, th * k).rounded(.down))] as CFDictionary) else { throw bad }
        return i
    }
}
public extension Picture {
    /// Puts a picture on a layer of its own, in the middle or at a place.
    mutating func add(_ i: CGImage, name: String, at middle: V? = nil, _ store: Store) throws(Trouble) {
        let w = i.width, h = i.height, m = middle ?? V(Double(width) / 2, Double(height) / 2)
        let x0 = Int((m.x - Double(w) / 2).rounded()), y0 = Int((m.y - Double(h) / 2).rounded()), b = Box(x0, y0, x0 + w, y0 + h)
        try addLayer(name)
        // Drawn by macOS into our numbers and colours, a strip at a time
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        let all = UnsafeMutablePointer<Float16>.allocate(capacity: w * h * 4)
        defer { all.deallocate() }
        all.initialize(repeating: 0, count: w * h * 4)
        guard let c = CGContext(data: all, width: w, height: h, bitsPerComponent: 16, bytesPerRow: w * 8, space: space.cg, bitmapInfo: info.rawValue) else { throw Trouble(.memory, "There is not enough memory for this picture.") }
        c.setBlendMode(.copy)
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        let from = Free(all)
        var s = Sheet(grid)
        s.change(grid.tiles(in: b), store) { _, tb, p in
            let part = tb.cut(b)
            for y in part.y0..<part.y1 { for x in part.x0..<part.x1 {
                let q = from.p + ((y - y0) * w + x - x0) * 4, d = p + ((y - tb.y0) * Side.n + x - tb.x0) * 4, a = min(max(q[3], 0), 1)
                for k in 0..<3 { d[k] = q[k].isNaN ? 0 : min(max(q[k], 0), a) }
                d[3] = a.isNaN ? 0 : a
            } }
        }
        change(active) { $0.sheet = s }
    }
}

public extension Film {
    /// Writes the pictures as a film of at most half a minute, the last one shown longer.
    static func write(_ frames: [CGImage], to url: URL, seconds: Double? = nil, isGoing: @escaping @Sendable () -> Bool = { true }) async throws {
        guard let last = frames.last else { throw Trouble(.refused, "There is no playback yet.") }
        let bad = Trouble(.disk, "The film could not be written.")
        let w = max(16, last.width & ~1), h = max(16, last.height & ~1), folder = url.deletingLastPathComponent(), new = folder.appendingPathComponent(".\(UUID().uuidString.prefix(8)).mp4")
        defer { unlink(new.path) }
        guard let out = try? AVAssetWriter(outputURL: new, fileType: .mp4) else { throw bad }
        let into = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h])
        let pool = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: into, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h])
        out.add(into)
        guard out.startWriting() else { throw bad }
        out.startSession(atSourceTime: .zero)
        let each = (seconds ?? min(30, max(2, Double(frames.count) / 12))) / Double(frames.count)
        for (k, f) in (frames + [last]).enumerated() {
            while !into.isReadyForMoreMediaData { if out.status != .writing { throw bad }; try? await Task.sleep(for: .milliseconds(5)) }
            guard isGoing() else { out.cancelWriting(); throw Trouble(.stopped, "Stopped.") }
            var b: CVPixelBuffer?
            guard let from = pool.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, from, &b) == kCVReturnSuccess, let b else { throw bad }
            CVPixelBufferLockBaseAddress(b, [])
            if let c = CGContext(data: CVPixelBufferGetBaseAddress(b), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(b), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                let r = CGRect(x: 0, y: 0, width: w, height: h), k = min(Double(w) / Double(f.width), Double(h) / Double(f.height)), s = CGSize(width: Double(f.width) * k, height: Double(f.height) * k)
                c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(r)
                c.draw(f, in: CGRect(x: (r.width - s.width) / 2, y: (r.height - s.height) / 2, width: s.width, height: s.height))
            }
            CVPixelBufferUnlockBaseAddress(b, [])
            pool.append(b, withPresentationTime: CMTime(seconds: Double(k) * each, preferredTimescale: 600))
        }
        into.markAsFinished()
        out.endSession(atSourceTime: CMTime(seconds: Double(frames.count) * each + 1.5, preferredTimescale: 600))
        await out.finishWriting()
        guard out.status == .completed else { throw bad }
        if rename(new.path, url.path) != 0 { throw Trouble.disk("The film could not be put in its place.") }
    }
    /// A small picture for the playback.
    static func frame(_ p: Picture) -> Data? {
        var k = 1
        while max(p.width, p.height) / k > side { k *= 2 }
        // Halving goes by whole steps; what is left is done by macOS
        return p.image(shrink: max(1, k / 2)).flatMap(frame)
    }
    /// The same from a finished picture that is there already.
    static func frame(_ i: CGImage) -> Data? {
        guard let c = { () -> CGContext? in
            let s = min(1, Double(side) / Double(max(i.width, i.height))), w = max(1, Int(Double(i.width) * s)), h = max(1, Int(Double(i.height) * s))
            return CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: i.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        }() else { return nil }
        let r = CGRect(x: 0, y: 0, width: c.width, height: c.height)
        c.interpolationQuality = .high; c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fill(r); c.draw(i, in: r)
        guard let o = c.makeImage() else { return nil }
        let d = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(d, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(to, o, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
        return CGImageDestinationFinalize(to) ? d as Data : nil
    }
    func images() -> [CGImage] { frames.compactMap { d in (try? Import.image(d, name: "Playback", largest: CGSize(width: 2000, height: 2000))) } }
}
