import Foundation
import NovrinKit
import Observation
import PaintCore

struct Colours: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var all: [Tint]
    init(id: UUID = UUID(), name: String, all: [Tint]) { self.id = id; self.name = name; self.all = all }
}
/// A painting that was open lately.
struct Recent: Codable, Equatable, Identifiable { var path: String, width: Int, height: Int, date: Date; var id: String { path } }

/// What belongs to the painter and not to a painting: brushes, palettes, last colours.
@MainActor @Observable final class Drawer {
    struct Content: Codable, Equatable {
        var brushes = Brush.box, brush = Brush.box[6].id, rubber = Brush.box[18].id
        var colour = Tint(hex: 0x1F3A8A), other = Tint.white, last: [Tint] = []
        var palettes = Content.palettes, palette = Content.palettes[0].id
        var recents: [Recent] = [], isWheel = true
        /// Below 1 a light hand is enough, above 1 the pen wants to be pressed.
        var pen = 1.0
        var showsBrushes = true
        static let palettes = [
            Colours(id: UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!, name: "Paint box", all: [0xF7D417, 0xF29A1F, 0xE0502A, 0xC4203A, 0x8E1F5C, 0x5A2A86, 0x1F3A8A, 0x1E6FBF, 0x2AA6C8, 0x0A8F5B, 0x6BA32E, 0xB9C94A, 0x7A4A22, 0xC08A4E, 0xE8C9A0, 0x101010, 0x6E6A68, 0xFFFFFF].map { Tint(hex: $0) }),
            Colours(id: UUID(uuidString: "00000000-0000-4000-8000-0000000000A2")!, name: "Evening", all: [0x141B3C, 0x2B2F6B, 0x5B4A8A, 0x9C5C91, 0xD9788A, 0xF2A279, 0xF9D29A, 0xFFF1D6, 0x3E5C76, 0x748CAB, 0x23394D, 0x0B1320].map { Tint(hex: $0) }),
            Colours(id: UUID(uuidString: "00000000-0000-4000-8000-0000000000A3")!, name: "Forest", all: [0x16261B, 0x274B32, 0x47703E, 0x7E9A4B, 0xB7BF73, 0xE6DFA7, 0x5B3E27, 0x8C6239, 0xC19A5B, 0x9FB8AD, 0x51767A, 0x2A3F4A].map { Tint(hex: $0) }),
        ]
        init() {}
        init(from d: any Decoder) throws {
            // What cannot be read is left out; the rest stays
            struct Soft<T: Decodable>: Decodable { let v: T?; init(from d: any Decoder) { v = try? T(from: d) } }
            let c = try d.container(keyedBy: CodingKeys.self)
            if let b = try? c.decode([Soft<Brush>].self, forKey: .brushes).compactMap(\.v) { brushes = Array(b.prefix(Drawer.most)) }
            for b in Brush.box where !brushes.contains(where: { $0.id == b.id }) { brushes.append(b) }
            brush = (try? c.decode(UUID.self, forKey: .brush)) ?? brush; rubber = (try? c.decode(UUID.self, forKey: .rubber)) ?? rubber
            colour = (try? c.decode(Tint.self, forKey: .colour)) ?? colour; other = (try? c.decode(Tint.self, forKey: .other)) ?? other
            last = Array(((try? c.decode([Tint].self, forKey: .last)) ?? []).prefix(18))
            if let p = try? c.decode([Soft<Colours>].self, forKey: .palettes).compactMap(\.v), !p.isEmpty { palettes = Array(p.prefix(200)) }
            palette = (try? c.decode(UUID.self, forKey: .palette)) ?? palette
            recents = Array(((try? c.decode([Soft<Recent>].self, forKey: .recents))?.compactMap(\.v) ?? []).prefix(30))
            isWheel = (try? c.decode(Bool.self, forKey: .isWheel)) ?? true; showsBrushes = (try? c.decode(Bool.self, forKey: .showsBrushes)) ?? true
            pen = min(max((try? c.decode(Double.self, forKey: .pen)) ?? 1, 0.3), 3)
        }
    }
    var content: Content { didSet { if content != oldValue { saveSoon() } } }
    private let store: JSONStore<Content>
    private var waiting: Task<Void, Never>?
    /// The file was there but could not be read: nothing is written over it.
    private var isKept = false
    /// What the user should know about the brushes and palettes, once.
    var notice: String?
    nonisolated static let most = 500
    var isFull: Bool { content.brushes.count >= Self.most }

    init(_ folder: AppFolder) {
        store = JSONStore(folder: folder, name: "drawer.json")
        let old = try? Data(contentsOf: folder.file("drawer.json"))
        do {
            switch try store.load() {
            case .value(let v):
                content = v
                // Something in it is not understood here, such as a brush of a newer version: the file as it was stays beside the new one
                if let old, let all = try? JSONSerialization.jsonObject(with: old) as? [String: Any], Self.misses(all["brushes"], v.brushes.map(\.id)) || Self.misses(all["palettes"], v.palettes.map(\.id)) {
                    let name = "drawer.json.kept-\(UUID().uuidString.prefix(8))"
                    do { try folder.write(old, to: name); notice = "Some brushes or palettes could not be read. They are kept in “\(name)” in the app's folder." } catch { isKept = true; notice = "Some brushes or palettes could not be read. So that they are not lost, changes to brushes are not kept this time." }
                }
            case .missing: content = Content()
            case .damaged(let u): content = Content(); notice = "The file with your brushes and palettes is damaged. It was kept as “\(u.lastPathComponent)” in the app's folder, and the app begins with its own brushes."
            }
        } catch { content = Content(); isKept = true; notice = "Your brushes and palettes could not be read. So that they are not lost, changes to brushes are not kept this time." }
        if !content.brushes.contains(where: { $0.id == content.brush }) { content.brush = Brush.box[6].id }
        if content.brushes.first(where: { $0.id == content.rubber })?.kind != .rubber { content.rubber = Brush.box[18].id }
        if !content.palettes.contains(where: { $0.id == content.palette }) { content.palette = content.palettes[0].id }
    }
    private func saveSoon() { waiting?.cancel(); waiting = Task { [weak self] in try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { self?.save() } } }
    func save() { waiting?.cancel(); waiting = nil; guard !isKept else { return }; do { try store.save(content); hasFailed = false } catch { if !hasFailed { hasFailed = true; onTrouble("Your brushes and palettes could not be kept. \(error.localizedDescription)") } } }
    private var hasFailed = false
    @ObservationIgnored var onTrouble: (String) -> Void = { _ in }
    /// Whether the file names something that is not here.
    private static func misses(_ a: Any?, _ here: [UUID]) -> Bool {
        guard let a else { return false }
        guard let all = a as? [Any] else { return true }
        let ids = Set(here)
        return all.contains { (($0 as? [String: Any])?["id"] as? String).flatMap(UUID.init).map { !ids.contains($0) } ?? true }
    }

    subscript(b: UUID) -> Brush {
        get { content.brushes.first { $0.id == b } ?? Brush.box[6] }
        set { if let i = content.brushes.firstIndex(where: { $0.id == b }) { content.brushes[i] = newValue.checked } }
    }
    static func isOwn(_ id: UUID) -> Bool { !Brush.box.contains { $0.id == id } }
    /// A new brush with the settings of another.
    @discardableResult func keep(_ b: Brush, as name: String) -> UUID {
        // The next start would read no more than this
        if isFull { onTrouble("There are \(Self.most) brushes already. Delete one first."); return b.id }
        var n = b
        n.id = UUID(); n.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? "My \(b.name.lowercased())" : name
        content.brushes.append(n.checked)
        return n.id
    }
    func reset(_ id: UUID) { if let b = Brush.box.first(where: { $0.id == id }) { self[id] = b } }
    func delete(_ id: UUID) {
        guard Self.isOwn(id) else { return }
        content.brushes.removeAll { $0.id == id }
        if content.brush == id { content.brush = Brush.box[6].id }
        if content.rubber == id { content.rubber = Brush.box[18].id }
    }
    func used(_ c: Tint) { if content.last.first?.hex == c.hex { return }; content.last.removeAll { $0.hex == c.hex }; content.last.insert(c, at: 0); if content.last.count > 18 { content.last.removeLast() } }
    var palette: Colours { get { content.palettes.first { $0.id == content.palette } ?? content.palettes[0] } set { if let i = content.palettes.firstIndex(where: { $0.id == newValue.id }) { content.palettes[i] = newValue } } }
    func opened(_ u: URL, _ w: Int, _ h: Int) { content.recents.removeAll { $0.path == u.path }; content.recents.insert(Recent(path: u.path, width: w, height: h, date: .now), at: 0); if content.recents.count > 30 { content.recents.removeLast() } }
}
