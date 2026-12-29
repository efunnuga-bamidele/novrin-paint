import AppKit
import PaintCore

/// Everything the menus can do. The same commands stand in the menu bar and under the right mouse button.
enum Command: Int, CaseIterable {
    case new = 1, open, start, save, saveAs, export, film, addPicture, print
    case clear, fill, nothing, around, painted
    case addLayer, group, ungroup, duplicate, merge, flatten, delete, up, down, mask, hide
    case turnLeft, turnRight, turnOver, across, upsideDown, size, crop, paper
    case zoomIn, zoomOut, full, fit, viewLeft, viewRight, viewUpright, viewMirror, brushes
    case editBrush, larger, smaller, swap, forget
    case brush, rubber, pick, fillTool, gradient, box, ellipse, lasso, like, move, guide, hand

    private var look: (String, String, NSEvent.ModifierFlags) {
        switch self {
        case .new: ("New Painting…", "n", .command)
        case .open: ("Open…", "o", .command)
        case .start: ("All Paintings", "o", [.command, .shift])
        case .save: ("Save", "s", .command)
        case .saveAs: ("Save as Another File…", "s", [.command, .shift])
        case .export: ("Export…", "e", [.command, .shift])
        case .film: ("How It Was Painted…", "", [])
        case .addPicture: ("Add a Picture as a Layer…", "i", [.command, .shift])
        case .print: ("Print…", "p", .command)
        case .clear: ("Clear", "", [])
        case .fill: ("Fill with the Colour", "f", [.command, .shift])
        case .nothing: ("Choose Nothing", "d", .command)
        case .around: ("Turn the Choice Around", "i", [.command, .option])
        case .painted: ("Choose What Is Painted", "", [])
        case .addLayer: ("New Layer", "n", [.command, .shift])
        case .group: ("Group", "g", .command)
        case .ungroup: ("Ungroup", "g", [.command, .shift])
        case .duplicate: ("Duplicate Layer", "j", .command)
        case .merge: ("Merge with the Layer Below", "e", .command)
        case .flatten: ("Make One Layer of All", "", [])
        case .delete: ("Delete Layer", "", [])
        case .up: ("Layer Up", "]", .command)
        case .down: ("Layer Down", "[", .command)
        case .mask: ("Add a Mask", "m", [.command, .shift])
        case .hide: ("Hide Layer", "h", [.command, .shift])
        case .turnLeft: ("Turn Left", "", [])
        case .turnRight: ("Turn Right", "", [])
        case .turnOver: ("Turn Upside Down", "", [])
        case .across: ("Mirror Left and Right", "", [])
        case .upsideDown: ("Mirror Top and Bottom", "", [])
        case .size: ("Size of the Painting…", "", [])
        case .crop: ("Cut the Canvas", "", [])
        case .paper: ("Paper…", "", [])
        case .zoomIn: ("Zoom In", "+", .command)
        case .zoomOut: ("Zoom Out", "-", .command)
        case .full: ("Real Size", "0", .command)
        case .fit: ("Whole Painting", "1", .command)
        case .viewLeft: ("Turn the View Left", "", [])
        case .viewRight: ("Turn the View Right", "", [])
        case .viewUpright: ("View Upright", "", [])
        case .viewMirror: ("Mirror the View", "", [])
        case .brushes: ("Show the Brushes", "b", [.command, .option])
        case .editBrush: ("Change This Brush…", "b", [.command, .shift])
        case .larger: ("Larger  ( ] )", "", [])
        case .smaller: ("Smaller  ( [ )", "", [])
        case .swap: ("Change the Two Colours Over  (X)", "", [])
        case .forget: ("Forget the Undo Steps", "", [])
        default: (tool.map { "\($0.title)  (\($0.key.uppercased()))" } ?? "", "", [])
        }
    }
    var tool: Tool? { switch self { case .brush: .brush; case .rubber: .rubber; case .pick: .pick; case .fillTool: .fill; case .gradient: .gradient; case .box: .box; case .ellipse: .ellipse; case .lasso: .lasso; case .like: .like; case .move: .move; case .guide: .guide; case .hand: .hand; default: nil } }

    @MainActor func item() -> NSMenuItem {
        let (title, key, flags) = look, i = NSMenuItem(title: title, action: #selector(AppDelegate.command(_:)), keyEquivalent: key)
        i.keyEquivalentModifierMask = flags
        i.tag = rawValue
        return i
    }
    @MainActor private static func fill(_ m: NSMenu, _ groups: [[Command]]) -> NSMenu {
        for (n, g) in groups.enumerated() where !g.isEmpty { if n > 0, !m.items.isEmpty { m.addItem(.separator()) }; g.forEach { m.addItem($0.item()) } }
        return m
    }
    @MainActor private static func sub(_ title: String, _ groups: [[Command]]) -> NSMenuItem { let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.submenu = fill(NSMenu(title: title), groups); return i }
    @MainActor static func menus() -> [NSMenuItem] {
        [sub("File", [[.new, .open, .start], [.save, .saveAs], [.addPicture, .export, .film], [.print]]),
         sub("Tools", [[.brush, .rubber, .pick], [.fillTool, .gradient], [.box, .ellipse, .lasso, .like], [.move, .guide, .hand], [.editBrush, .larger, .smaller, .swap]]),
         sub("Layer", [[.addLayer, .duplicate, .delete], [.group, .ungroup, .mask, .hide], [.up, .down], [.merge, .flatten]]),
         sub("Canvas", [[.size, .crop, .paper], [.turnLeft, .turnRight, .turnOver, .across, .upsideDown]]),
         sub("View", [[.zoomIn, .zoomOut, .full, .fit], [.viewLeft, .viewRight, .viewUpright, .viewMirror], [.brushes]])]
    }
    /// Lines that stand in Edit.
    static let edit: [[Command]] = [[.clear, .fill], [.nothing, .around, .painted], [.forget]]
    @MainActor static func context() -> NSMenu {
        let m = NSMenu()
        for (t, a) in [("Cut", #selector(CanvasView.cut(_:))), ("Copy", #selector(CanvasView.copy(_:))), ("Paste", #selector(CanvasView.paste(_:)))] { m.addItem(NSMenuItem(title: t, action: a, keyEquivalent: "")) }
        return fill(m, [[], [.clear, .fill], [.nothing, .around, .painted], [.addLayer, .duplicate, .merge], [.fit, .full, .viewUpright]])
    }

    // MARK: What they do

    @MainActor func isOn(_ d: Desk) -> Bool {
        switch self {
        case .viewMirror: d.isMirrored
        case .brushes: d.drawer.content.showsBrushes
        default: tool.map { d.page == .paint && d.tool == $0 } ?? false
        }
    }
    @MainActor func title(_ d: Desk) -> String? { self == .hide ? (d.picture[d.picture.active]?.isVisible ?? true ? "Hide Layer" : "Show Layer") : nil }
    @MainActor func isPossible(_ d: Desk, typing: Bool) -> Bool {
        if !d.isReady || d.isOpening { return false }
        if self == .new || self == .open { return true }
        guard d.page == .paint else { return false }
        if typing, [.clear, .duplicate, .delete].contains(self) { return false }
        let p = d.picture, l = p[p.active]
        switch self {
        case .film: return !d.film.frames.isEmpty
        case .nothing, .around: return p.selection != nil
        case .painted: return l?.isGroup == false
        case .ungroup: return l?.isGroup == true
        case .mask: return l != nil && l?.mask == nil
        case .group, .duplicate, .merge, .up, .down, .hide: return l != nil
        case .delete, .flatten: return p.all.count > 1
        case .viewUpright: return d.turn != 0
        case .forget: return d.editor.steps > 0
        default: return true
        }
    }
    @MainActor func run(_ d: Desk, _ w: PaintWindow) {
        let c = w.canvas, id = d.picture.active
        if let tool { d.tool = tool; c.focus(); return }
        switch self {
        case .new: d.showsNew = true
        case .open: w.open()
        case .start: d.toStart()
        case .save: Task { _ = await d.save() }
        case .saveAs: Task { _ = await d.saveAs() }
        case .export: d.leaveMoving(); d.showsExport = true
        case .film: d.showsFilm = true
        case .addPicture: w.addPicture()
        case .print: w.printPainting()
        case .clear: d.clear()
        case .fill: d.fillAll()
        case .nothing: d.chooseNothing()
        case .around: d.work("Turn Around", choice: true) { $0.turnAround($1) }
        case .painted: d.work("Choose Layer", choice: true) { $0.choose(painted: id, $1) }
        case .addLayer: d.change("New Layer") { try $0.addLayer() }
        case .group: d.change("Group") { try $0.group(id) }
        case .ungroup: d.change("Ungroup") { try $0.ungroup(id) }
        case .duplicate: d.change("Duplicate") { try $0.duplicate(id) }
        case .merge: d.work("Merge", "Merging…") { try $0.merge(id, $1) }
        case .flatten: d.work("One Layer", "Merging…") { $0.flatten($1) }
        case .delete: d.change("Delete Layer") { try $0.remove(id) }
        case .up: d.change("Move Layer") { try $0.shift(id, up: true) }
        case .down: d.change("Move Layer") { try $0.shift(id, up: false) }
        case .mask: d.change("Add Mask") { try $0.addMask(id) }
        case .hide: d.change(d.picture[id]?.isVisible ?? true ? "Hide Layer" : "Show Layer") { $0.change(id) { $0.isVisible.toggle() } }
        case .turnLeft: d.turn(.left)
        case .turnRight: d.turn(.right)
        case .turnOver: d.turn(.over)
        case .across: d.turn(.across)
        case .upsideDown: d.turn(.down)
        case .size: d.leaveMoving(); d.showsSize = true
        case .crop: d.tool = .crop; c.focus()
        case .paper: d.showsPaper = true
        case .zoomIn: c.zoom(by: 1.25)
        case .zoomOut: c.zoom(by: 0.8)
        case .full: c.zoom(to: 1)
        case .fit: c.fit()
        case .viewLeft: c.turn(to: c.camera.angle - .pi / 12)
        case .viewRight: c.turn(to: c.camera.angle + .pi / 12)
        case .viewUpright: c.turn(to: 0)
        case .viewMirror: c.mirror()
        case .brushes: d.drawer.content.showsBrushes.toggle()
        case .editBrush: d.showsBrush = true
        case .larger: d.size(by: 1.2)
        case .smaller: d.size(by: 1 / 1.2)
        case .swap: d.swapColours()
        case .forget: d.forgetUndo()
        default: break
        }
    }
}
