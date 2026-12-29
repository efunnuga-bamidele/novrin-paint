import Foundation

/// The painting with its undo. Each step is the whole picture as it was; tiles are shared, so only what changed takes room.
public struct Editor: Sendable {
    public struct Step: Sendable { public let name: String; let picture: Picture; let cost: Int }
    public private(set) var picture: Picture
    private var past: [Step] = [], future: [Step] = [], key: String?
    /// What the tiles kept only for undo may take, before packing.
    public var limit = Limits.undoBytes
    /// Goes up with every change, also with undo.
    public private(set) var version = 0

    public init(_ p: Picture) { picture = p }

    public var undoName: String? { past.last?.name }
    public var redoName: String? { future.last?.name }
    public var steps: Int { past.count }
    public var bytes: Int { past.reduce(0) { $0 + $1.cost } }

    /// Tiles of `new` that `old` does not have, in bytes.
    static func cost(_ old: Picture, _ new: Picture) -> Int {
        var had = Set<ObjectIdentifier>()
        func each(_ p: Picture, _ body: (Tile) -> Void) {
            for l in p.all { for case let t? in l.sheet.tiles { body(t) }; for case let t? in l.mask?.tiles ?? [] { body(t) } }
            for case let t? in p.selection?.tiles ?? [] { body(t) }
        }
        // Either way round: what undo keeps are the tiles that only the older picture still has
        each(new) { had.insert(ObjectIdentifier($0)) }
        var n = 0
        each(old) { if !had.contains(ObjectIdentifier($0)) { n += $0.bytes } }
        return n
    }
    /// Takes a new picture. Changes with the same `key` one after the other are one step.
    public mutating func commit(_ name: String, _ new: Picture, key: String? = nil) {
        defer { picture = new; version += 1; self.key = key; future = [] }
        if let key, key == self.key, !past.isEmpty, future.isEmpty { return }
        past.append(Step(name: name, picture: picture, cost: Self.cost(picture, new)))
        while past.count > Limits.undoSteps || (past.count > 1 && bytes > limit) { past.removeFirst() }
    }
    /// Changes something that undo does not bring back, such as which layer is chosen.
    public mutating func set(_ body: (inout Picture) -> Void) { body(&picture); key = nil }
    /// The next change is a step of its own.
    public mutating func close() { key = nil }

    @discardableResult public mutating func undo() -> Bool {
        guard let s = past.popLast() else { return false }
        future.append(Step(name: s.name, picture: picture, cost: s.cost))
        picture = s.picture; version += 1; key = nil
        return true
    }
    @discardableResult public mutating func redo() -> Bool {
        guard let s = future.popLast() else { return false }
        past.append(Step(name: s.name, picture: picture, cost: s.cost))
        picture = s.picture; version += 1; key = nil
        return true
    }
    /// When memory or disk is short.
    public mutating func forget(keep n: Int = 0) { past.removeFirst(max(0, past.count - n)); future = [] }
}
