import Foundation

/// What can be done with layers. Everything here gives a new picture or says why not.
public extension Picture {
    private func room(_ more: Int, masks: Int = 0) throws(Trouble) {
        guard all.count + more <= Limits.layers, most + more * grid.count + masks * grid.count / 4 <= Limits.tiles else {
            throw Trouble(.refused, "A painting of this size can have at most \(Limits.most(width, height)) layers. Merge some first.")
        }
    }
    private func free(_ id: Int) throws(Trouble) { if isLocked(id) { throw Trouble(.refused, "This layer is locked.") } }
    func name(for base: String) -> String {
        let used = Set(all.map(\.name))
        var n = 1
        while used.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }
    /// A new layer above the active one.
    mutating func addLayer(_ name: String? = nil) throws(Trouble) {
        try room(1)
        let l = Layer(nextID, name.map(Limits.name) ?? self.name(for: "Layer"), grid)
        nextID += 1
        insert(l)
    }
    internal mutating func insert(_ l: Layer) {
        let p = place(of: active)
        if let a = self[active], a.isGroup, !a.isFolded { put(l, in: active, at: a.children.count) } else {
            // Not between a layer and those clipped to it
            var i = (p?.index ?? layers.count - 1) + 1
            let around = p.flatMap { self[$0.group]?.children } ?? layers
            if !l.isClipped { while i < around.count, around[i].isClipped { i += 1 } }
            put(l, in: p?.group ?? 0, at: i)
        }
        active = l.id; isOnMask = false
    }
    mutating func choose(_ id: Int, mask: Bool = false) { guard let l = self[id] else { return }; active = id; isOnMask = mask && l.mask != nil }
    mutating func remove(_ id: Int) throws(Trouble) {
        try free(id)
        guard let p = place(of: id), let l = self[id] else { return }
        guard all.count > l.count else { throw Trouble(.refused, "A painting needs at least one layer.") }
        take(id)
        let next = self[p.group]?.children ?? layers
        active = next.isEmpty ? (p.group != 0 ? p.group : layers.last!.id) : next[min(max(0, p.index - 1), next.count - 1)].id
        isOnMask = false
    }
    mutating func duplicate(_ id: Int) throws(Trouble) {
        guard let l = self[id], let p = place(of: id) else { return }
        let paint = [l] + { func f(_ x: [Layer]) -> [Layer] { x.flatMap { [$0] + f($0.children) } }; return f(l.children) }()
        try room(paint.count, masks: paint.filter { $0.mask != nil }.count)
        func copy(_ l: Layer) -> Layer {
            var n = Layer(nextID, l.name, grid)
            nextID += 1
            n.isGroup = l.isGroup; n.sheet = l.sheet; n.mask = l.mask; n.isMaskOn = l.isMaskOn; n.opacity = l.opacity; n.blend = l.blend; n.isVisible = l.isVisible
            n.keepsClear = l.keepsClear; n.isClipped = l.isClipped; n.isFolded = l.isFolded; n.isLocked = false
            n.children = l.children.map(copy)
            return n
        }
        var n = copy(l)
        n.name = Limits.name(l.name + " copy")
        put(n, in: p.group, at: p.index + 1)
        active = n.id; isOnMask = false
    }
    /// Puts a layer into a group (0 is the top) at a place counted from below.
    mutating func move(_ id: Int, to group: Int, at i: Int) throws(Trouble) {
        guard let l = self[id], let p = place(of: id), group == 0 || self[group]?.isGroup == true else { return }
        try free(id)
        if group != 0 { try free(group) }
        guard group != id, !groups(around: group).contains(id) else { throw Trouble(.refused, "A group cannot go into itself.") }
        guard (group == 0 ? 0 : groups(around: group).count + 1) + l.deep <= Limits.depth else { throw Trouble(.refused, "Groups can be \(Limits.depth) deep at most.") }
        take(id)
        put(l, in: group, at: p.group == group && p.index < i ? i - 1 : i)
    }
    /// One place up or down among its neighbours.
    mutating func shift(_ id: Int, up: Bool) throws(Trouble) { if let p = place(of: id) { try move(id, to: p.group, at: up ? p.index + 2 : p.index - 1) } }
    /// Puts a layer into a new group.
    mutating func group(_ id: Int) throws(Trouble) {
        guard let l = self[id], let p = place(of: id) else { return }
        try free(id)
        guard all.count < Limits.layers else { return try room(1) }
        guard groups(around: id).count + 1 + l.deep <= Limits.depth else { throw Trouble(.refused, "Groups can be \(Limits.depth) deep at most.") }
        var g = Layer(nextID, name(for: "Group"), grid)
        nextID += 1
        g.isGroup = true
        take(id)
        g.isClipped = l.isClipped
        var inner = l
        inner.isClipped = false
        g.children = [inner]
        put(g, in: p.group, at: p.index)
        active = g.id; isOnMask = false
    }
    mutating func ungroup(_ id: Int) throws(Trouble) {
        guard let g = self[id], g.isGroup, let p = place(of: id) else { return }
        try free(id)
        guard all.count > 1 else { throw Trouble(.refused, "A painting needs at least one layer.") }
        take(id)
        for (k, l) in g.children.enumerated() { put(l, in: p.group, at: p.index + k) }
        active = g.children.last?.id ?? all.last!.id; isOnMask = false
    }
    mutating func addMask(_ id: Int) throws(Trouble) {
        guard let l = self[id], l.mask == nil else { return }
        try free(id)
        try room(0, masks: 1)
        var m = Sheet(grid, channels: 1, blank: 1)
        if let s = selection, let store = s.tiles.lazy.compactMap({ $0 }).first?.store {
            // What is not chosen is hidden
            m.change(Array(m.tiles.indices), store) { i, _, p in if let t = s.tiles[i] { t.readValues { p.update(from: $0, count: Side.count) } } else { p.update(repeating: 0, count: Side.count) } }
        }
        change(id) { $0.mask = m; $0.isMaskOn = true }
        active = id; isOnMask = true
    }
    mutating func removeMask(_ id: Int, applying: Bool, _ store: Store) throws(Trouble) {
        guard let l = self[id], let m = l.mask else { return }
        try free(id)
        if applying {
            if l.isGroup { throw Trouble(.refused, "The mask of a group cannot be worked in. Merge the group first.") }
            var s = l.sheet
            s.change(s.tiles.indices.filter { s.tiles[$0] != nil && m.tiles[$0] != nil }, store) { i, _, p in
                m.tiles[i]!.readValues { v in for k in 0..<Side.count { for c in 0..<4 { p[k * 4 + c] *= v[k] } } }
            }
            change(id) { $0.sheet = s }
        }
        change(id) { $0.mask = nil }
        isOnMask = false
    }
    /// The layers named, blended into one sheet.
    private func melted(_ l: [Layer], _ store: Store) -> Sheet {
        var p = Picture(width, height), out = Sheet(grid)
        p.layers = l
        let source = p
        out.change(Array(out.tiles.indices), store) { i, _, d in source.blended(i, into: UnsafeMutableRawPointer(d).assumingMemoryBound(to: Dot.self)) }
        return out
    }
    /// Blends a layer into the one below, or a group into one layer.
    mutating func merge(_ id: Int, _ store: Store) throws(Trouble) {
        guard let l = self[id], let p = place(of: id) else { return }
        try free(id)
        if l.isGroup {
            var plain = l
            plain.opacity = 1; plain.blend = .normal; plain.isVisible = true; plain.isClipped = false
            var n = Layer(id, l.name, grid)
            n.sheet = melted([plain], store); n.opacity = l.opacity; n.blend = l.blend; n.isVisible = l.isVisible; n.isClipped = l.isClipped
            change(id) { $0 = n }
            isOnMask = false
            return
        }
        let around = self[p.group]?.children ?? layers
        guard p.index > 0 else { throw Trouble(.refused, "There is no layer below it.") }
        let below = around[p.index - 1]
        guard !below.isGroup else { throw Trouble(.refused, "Below it is a group. Merge the group first.") }
        try free(below.id)
        guard l.isVisible, below.isVisible else { throw Trouble(.refused, "Both layers must be visible.") }
        // What the upper one has beside the base would disappear
        guard !below.isClipped || l.isClipped else { throw Trouble(.refused, "The layer below shows only where another one has paint. Merge that one first.") }
        var base = below, top = l
        base.blend = .normal; base.isClipped = false
        // Clipped to something further down: both keep to it
        if below.isClipped { top.isClipped = false }
        let s = melted([base, top], store)
        take(id)
        change(below.id) { $0.sheet = s; $0.opacity = 1; $0.mask = nil }
        active = below.id; isOnMask = false
    }
    /// Everything that is seen, in one layer.
    mutating func flatten(_ store: Store) {
        var n = Layer(nextID, "Painting", grid)
        nextID += 1
        n.sheet = melted(layers, store)
        layers = [n]; active = n.id; isOnMask = false
    }

    // MARK: The canvas

    /// Another canvas: the picture moves by dx, dy. What does not fit is cut off.
    func cut(to b: Box, _ store: Store) throws(Trouble) -> Picture {
        guard Limits.fits(b.width, b.height) else { throw Trouble(.refused, "A canvas can have \(Limits.smallest) to \(Limits.side) dots on a side.") }
        let g = Grid(b.width, b.height)
        let p = try onto(g) { $0.moved(-b.x0, -b.y0, to: g, store) }
        return p.adjusted { V(($0.x * Double(width) - Double(b.x0)) / Double(g.width), ($0.y * Double(height) - Double(b.y0)) / Double(g.height)) }
    }
    enum Turn: Sendable { case left, right, over, across, down }
    /// The whole painting turned or mirrored, exactly.
    func turned(_ t: Turn, _ store: Store) throws(Trouble) -> Picture {
        let w = width, h = height, g = t == .left || t == .right ? Grid(h, w) : grid
        let p = try onto(g) { s in
            var o = Sheet(g, channels: s.channels, blank: s.blank)
            if s.isEmpty { return o }
            let c = s.channels, all = UnsafeMutablePointer<Float16>.allocate(capacity: w * h * c), from = Free(all)
            defer { all.deallocate() }
            s.copy(s.grid.box, into: all)
            o.change(Array(o.tiles.indices), store) { _, b, p in
                for y in b.y0..<b.y1 { for x in b.x0..<b.x1 {
                    let (sx, sy) = switch t { case .right: (y, h - 1 - x); case .left: (w - 1 - y, x); case .over: (w - 1 - x, h - 1 - y); case .across: (w - 1 - x, y); case .down: (x, h - 1 - y) }
                    let q = from.p + (sy * w + sx) * c, d = p + ((y - b.y0) * Side.n + x - b.x0) * c
                    for k in 0..<c { d[k] = q[k] }
                } }
            }
            return o
        }
        return p.adjusted { switch t { case .right: V(1 - $0.y, $0.x); case .left: V($0.y, 1 - $0.x); case .over: V(1 - $0.x, 1 - $0.y); case .across: V(1 - $0.x, $0.y); case .down: V($0.x, 1 - $0.y) } }
    }
    /// The whole painting in another size.
    func scaled(_ w: Int, _ h: Int, _ store: Store) throws(Trouble) -> Picture {
        guard Limits.fits(w, h) else { throw Trouble(.refused, "A canvas can have \(Limits.smallest) to \(Limits.side) dots on a side.") }
        if w == width, h == height { return self }
        let g = Grid(w, h), b = grid.box, form = Form(corners: [V(0, 0), V(Double(w), 0), V(Double(w), Double(h)), V(0, Double(h))])
        return try onto(g) { s in s.isEmpty ? Sheet(g, channels: s.channels, blank: s.blank) : Warp.lay(s, b, form, onto: Sheet(g, channels: s.channels, blank: s.blank), store, isWhole: true) }
    }
    private func onto(_ g: Grid, _ body: (Sheet) -> Sheet) throws(Trouble) -> Picture {
        var p = Picture(g.width, g.height)
        p.space = space; p.paper = paper; p.dpi = dpi; p.guide = guide; p.active = active; p.isOnMask = isOnMask; p.nextID = nextID
        func go(_ l: Layer) -> Layer {
            var n = Layer(l.id, l.name, g)
            n.isGroup = l.isGroup; n.isMaskOn = l.isMaskOn; n.opacity = l.opacity; n.blend = l.blend; n.isVisible = l.isVisible; n.isLocked = l.isLocked
            n.keepsClear = l.keepsClear; n.isClipped = l.isClipped; n.isFolded = l.isFolded
            if !l.isGroup { n.sheet = body(l.sheet) }
            n.mask = l.mask.map(body)
            n.children = l.children.map(go)
            return n
        }
        p.layers = layers.map(go)
        guard p.most <= Limits.tiles else { throw Trouble(.refused, "With \(all.count) layers the canvas cannot be that large. Merge some first.") }
        if let s = selection { let n = body(s); p.selection = n.isEmpty ? nil : n }
        return p
    }
    private func adjusted(_ f: (V) -> V) -> Picture {
        var p = self
        func go(_ a: Guide.Place) -> Guide.Place { let v = f(V(a.x, a.y)); return Guide.Place(v.x, v.y).checked }
        p.guide.points = guide.points.map(go); p.guide.centre = go(guide.centre)
        return p
    }
}
extension Sheet {
    func with(blank v: Float16) -> Sheet { Sheet(grid, channels: channels, blank: v) }
}
