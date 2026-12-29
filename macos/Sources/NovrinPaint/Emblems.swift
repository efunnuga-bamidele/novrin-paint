import NovrinUI

extension Emblem {
    /// A stroke of paint that a round brush has just left.
    static let paint = Emblem(light: 0xFFE0A8, middle: 0xE0563F, dark: 0x6A1743, body: circle, marks: [
        .init("M56 150c22-30 40-38 58-24s34 10 66-22", stroke: 26, opacity: 0.55),
        .init("M150 44l28 22-52 66c-8 10-20 12-30 18 2-12 0-24 8-34Z"),
        .init("M66 178h70", stroke: 9, opacity: 0.6),
    ])
}
extension Palette { static let plum = Palette(main: 0x6E4684, deep: 0x3C2856, dark: 0x140E22, bright: 0xF5C8F0) }
