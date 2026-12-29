import Foundation

/// How a brush behaves. All sizes in dots of the canvas.
public struct Brush: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case pencil, ink, marker, round, flat, dry, water, oil, air, chalk, smudge, rubber
        public var title: String {
            switch self {
            case .pencil: "Pencil"; case .ink: "Ink pen"; case .marker: "Marker"; case .round: "Round brush"; case .flat: "Flat brush"; case .dry: "Dry brush"
            case .water: "Watercolour"; case .oil: "Oil"; case .air: "Airbrush"; case .chalk: "Chalk"; case .smudge: "Smudge"; case .rubber: "Rubber"
            }
        }
        enum Way { case distance, flow, bristles, smudge }
        var way: Way { switch self { case .ink, .marker, .water: .distance; case .pencil, .chalk, .air, .rubber: .flow; case .round, .flat, .dry, .oil: .bristles; case .smudge: .smudge } }
    }
    public var id = UUID()
    public var name: String
    public var kind: Kind
    /// Across, at full pressure.
    public var size = 20.0
    /// How strong the whole stroke is.
    public var strength = 1.0
    /// How much comes at once.
    public var flow = 1.0
    public var hardness = 1.0
    /// 1 round, near 0 a thin edge.
    public var roundness = 1.0
    /// In degrees. The turn of a pen is added.
    public var angle = 0.0
    /// The edge turns with the way of the stroke.
    public var follows = false
    /// How much the paper is felt.
    public var grain = 0.0
    public var scatter = 0.0
    /// How far the paint lasts, in widths of the brush; 0 is for ever.
    public var lasts = 0.0
    /// How much paint is taken up from the canvas.
    public var takes = 0.0
    /// How close the bristles stand.
    public var bristles = 0.6
    /// Light and shadow on the ridges.
    public var relief = 0.0
    /// The dark rim of watercolour.
    public var rim = 0.0
    public var steady = 0.15
    /// What pressure and tilt change: 0 nothing, 1 everything.
    public var pressureSize = 0.0, pressureFlow = 0.0, tiltSize = 0.0
    /// Without a pen: how much a fast hand presses less.
    public var speed = 0.6

    public init(_ kind: Kind, _ name: String? = nil) { self.kind = kind; self.name = name ?? kind.title }

    public var checked: Brush {
        var b = self
        b.name = Limits.name(name)
        b.size = size.within(0.5, 2000, 20)
        b.lasts = lasts.within(0, 200, 0)
        b.angle = angle.within(-360, 360, 0)
        b.roundness = roundness.within(0.04, 1, 1)
        for k: WritableKeyPath<Brush, Double> in [\.strength, \.flow, \.hardness, \.grain, \.scatter, \.takes, \.bristles, \.relief, \.rim, \.steady, \.pressureSize, \.pressureFlow, \.tiltSize, \.speed] { b[keyPath: k] = b[keyPath: k].within(0, 1, 0) }
        return b
    }
    public init(from decoder: any Decoder) throws {
        // Fields that are missing get what a new brush of this kind has
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let k = try c.decode(Kind.self, forKey: .kind)
        self = Self.standard(k)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? k.title
        follows = (try? c.decode(Bool.self, forKey: .follows)) ?? follows
        func take(_ key: CodingKeys, _ path: WritableKeyPath<Brush, Double>) { if let v = try? c.decode(Double.self, forKey: key) { self[keyPath: path] = v } }
        take(.size, \.size); take(.strength, \.strength); take(.flow, \.flow); take(.hardness, \.hardness); take(.roundness, \.roundness); take(.angle, \.angle); take(.grain, \.grain)
        take(.scatter, \.scatter); take(.lasts, \.lasts); take(.takes, \.takes); take(.bristles, \.bristles); take(.relief, \.relief); take(.rim, \.rim); take(.steady, \.steady)
        take(.pressureSize, \.pressureSize); take(.pressureFlow, \.pressureFlow); take(.tiltSize, \.tiltSize); take(.speed, \.speed)
        self = checked
    }

    public static func standard(_ k: Kind) -> Brush {
        var b = Brush(k)
        switch k {
        case .pencil: b.size = 5; b.flow = 0.55; b.hardness = 0.5; b.grain = 0.8; b.pressureSize = 0.35; b.pressureFlow = 0.8; b.tiltSize = 1; b.steady = 0.1
        case .ink: b.size = 14; b.pressureSize = 0.9; b.steady = 0.35; b.speed = 0.8
        case .marker: b.size = 34; b.strength = 0.75; b.roundness = 0.4; b.angle = -35; b.speed = 0; b.rim = 0.2
        case .round: b.size = 46; b.bristles = 0.7; b.pressureSize = 0.65; b.pressureFlow = 0.3; b.lasts = 26; b.grain = 0.5; b.relief = 0.12
        case .flat: b.size = 70; b.bristles = 0.8; b.roundness = 0.16; b.pressureSize = 0.2; b.pressureFlow = 0.4; b.lasts = 18; b.grain = 0.6; b.relief = 0.15; b.follows = true
        case .dry: b.size = 80; b.bristles = 0.35; b.roundness = 0.35; b.pressureSize = 0.25; b.pressureFlow = 0.7; b.lasts = 9; b.flow = 0.5; b.grain = 1; b.relief = 0.1; b.follows = true
        case .water: b.size = 90; b.flow = 0.5; b.rim = 0.8; b.grain = 0.5; b.pressureSize = 0.7; b.hardness = 1; b.steady = 0.2
        case .oil: b.size = 60; b.bristles = 0.9; b.roundness = 0.6; b.takes = 0.5; b.relief = 0.5; b.lasts = 40; b.pressureSize = 0.4; b.pressureFlow = 0.3; b.grain = 0.3
        case .air: b.size = 140; b.flow = 0.18; b.hardness = 0; b.pressureFlow = 0.9; b.speed = 0; b.steady = 0.1
        case .chalk: b.size = 30; b.flow = 0.8; b.hardness = 0.75; b.grain = 1; b.pressureSize = 0.15; b.pressureFlow = 0.75; b.tiltSize = 0.6; b.scatter = 0.05
        case .smudge: b.size = 50; b.strength = 0.8; b.hardness = 0.2; b.pressureFlow = 0.6; b.speed = 0
        case .rubber: b.size = 40; b.hardness = 0.85; b.pressureSize = 0.5; b.speed = 0; b.steady = 0.05
        }
        return b
    }
    /// The brushes every painter starts with.
    public static let box: [Brush] = {
        func make(_ k: Kind, _ name: String, _ n: Int, _ body: (inout Brush) -> Void = { _ in }) -> Brush {
            var b = standard(k); b.name = name; b.id = UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))!; body(&b); return b
        }
        return [
            make(.pencil, "Pencil", 1), make(.pencil, "Soft pencil", 2) { $0.size = 12; $0.flow = 0.7; $0.hardness = 0.3; $0.grain = 1; $0.pressureFlow = 0.9 },
            make(.ink, "Ink pen", 3), make(.ink, "Fineliner", 4) { $0.size = 5; $0.pressureSize = 0.1; $0.speed = 0.2 },
            make(.ink, "Broad nib", 5) { $0.size = 26; $0.roundness = 0.14; $0.angle = -40; $0.pressureSize = 0.25; $0.steady = 0.3 },
            make(.marker, "Marker", 6), make(.round, "Round brush", 7), make(.flat, "Flat brush", 8), make(.dry, "Dry brush", 9),
            make(.water, "Watercolour", 10), make(.water, "Wet wash", 11) { $0.size = 260; $0.flow = 0.28; $0.rim = 0.3; $0.hardness = 0.3; $0.pressureSize = 0.3 },
            make(.oil, "Oil", 12), make(.oil, "Palette knife", 13) { $0.size = 80; $0.roundness = 0.08; $0.bristles = 1; $0.takes = 0.7; $0.relief = 0.7; $0.follows = true; $0.pressureSize = 0.1; $0.lasts = 14 },
            make(.air, "Airbrush", 14), make(.air, "Spray", 15) { $0.size = 180; $0.flow = 0.3; $0.scatter = 1; $0.grain = 1 },
            make(.chalk, "Chalk", 16), make(.chalk, "Charcoal", 17) { $0.size = 46; $0.flow = 0.45; $0.hardness = 0.3; $0.roundness = 0.4; $0.angle = -30 },
            make(.smudge, "Smudge", 18), make(.rubber, "Rubber", 19), make(.rubber, "Soft rubber", 20) { $0.size = 120; $0.hardness = 0; $0.flow = 0.35; $0.pressureFlow = 0.8; $0.pressureSize = 0 },
        ]
    }()
}
