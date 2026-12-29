import CoreGraphics
import Foundation
import ImageIO
@testable import PaintCore
import Testing
import UniformTypeIdentifiers

/// A folder that goes away with the test.
final class Place {
    let url: URL
    init() { url = FileManager.default.temporaryDirectory.appendingPathComponent("novrin-paint-test-\(UUID().uuidString)"); try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    subscript(n: String) -> URL { url.appendingPathComponent(n) }
}
/// A hand that draws `f` in `seconds`.
func hand(_ n: Int = 60, seconds: Double = 0.8, pen: Bool = true, zoom: Double = 1, tilt: V = V(0, 0), press: (Double) -> Double = { 0.25 + 0.75 * sin($0 * .pi) }, _ f: (Double) -> V) -> [Touch] {
    (0...n).map { let t = Double($0) / Double(n); return Touch(f(t), time: 10 + t * seconds, pressure: press(t), tilt: tilt, isPen: pen, zoom: zoom) }
}
extension Picture {
    /// Paints one stroke, in pieces of `by` moments.
    @discardableResult mutating func paint(_ b: Brush, _ c: Tint, _ s: Store, by: Int = 1000, _ t: [Touch]) -> [Int] {
        guard let k = Stroke(self, b, c, s, at: t[0].p) else { return [] }
        for i in stride(from: 0, to: t.count, by: by) { _ = k.add(Array(t[i..<min(i + by, t.count)])) }
        _ = k.finish()
        set(target: k.laid(isFinal: true))
        return k.touched.sorted()
    }
}
func write(_ i: CGImage, _ u: URL) {
    let d = CGImageDestinationCreateWithURL(u as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, i, nil); CGImageDestinationFinalize(d)
}
/// The check number of every tile.
func content(_ s: Sheet) -> [Int: UInt32] {
    var o: [Int: UInt32] = [:]
    for (i, t) in s.tiles.enumerated() { if let t { o[i] = t.read { CRC.of(UnsafeRawBufferPointer(start: $0, count: t.bytes)) } } }
    return o
}
