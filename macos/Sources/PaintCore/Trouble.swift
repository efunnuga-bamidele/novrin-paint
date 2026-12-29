import Foundation

/// What went wrong, in words for the user.
public struct Trouble: Error, Equatable, Sendable, LocalizedError {
    public enum Kind: Sendable { case damaged, newer, tooLarge, disk, changedOutside, gone, refused, stopped, memory }
    public let kind: Kind, text: String
    public init(_ kind: Kind, _ text: String) { self.kind = kind; self.text = text }
    public var errorDescription: String? { text }

    static func disk(_ what: String, _ code: Int32 = errno) -> Trouble {
        if code == ENOSPC || code == EDQUOT { return Trouble(.disk, "The disk is full.") }
        return Trouble(.disk, "\(what) (\(String(cString: strerror(code))))")
    }
}

/// What a painting may hold. The same in the window and when reading a file.
public enum Limits {
    public static let side = 8000, smallest = 8, layers = 200, depth = 8, name = 200
    /// Tiles of four numbers if every layer were full; a mask counts as a quarter.
    public static let tiles = 160_000
    public static let file: UInt64 = 40 << 30, info = 16 << 20
    public static let importBytes = 200_000_000, importDots = 100_000_000
    public static let undoSteps = 500, undoBytes = 8 << 30

    public static func fits(_ width: Int, _ height: Int) -> Bool { (smallest...side).contains(width) && (smallest...side).contains(height) }
    /// How many layers a canvas of this size may have.
    public static func most(_ width: Int, _ height: Int) -> Int { min(layers, tiles / max(1, Grid(width, height).count)) }
    static func name(_ s: String) -> String { String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(name).map(Character.init)) }
}

/// Runs `body` for 0..<count on all cores.
@inline(__always) func parallel(_ count: Int, _ body: (Int) -> Void) {
    if count < 2 { for i in 0..<count { body(i) }; return }
    withoutActuallyEscaping(body) { body in
        nonisolated(unsafe) let run = body
        DispatchQueue.concurrentPerform(iterations: count) { run($0) }
    }
}

/// Lets a pointer go into work on several cores that never touch the same place.
struct Free<T>: @unchecked Sendable { let p: UnsafeMutablePointer<T>; init(_ p: UnsafeMutablePointer<T>) { self.p = p } }
