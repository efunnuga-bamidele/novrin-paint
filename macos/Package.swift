// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "novrin-paint",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../novrin-kit")],
    targets: [
        // Without optimising, a stroke in a debug build would take fifty times as long
        .target(name: "PaintCore", swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .executableTarget(name: "NovrinPaint", dependencies: [
            "PaintCore", .product(name: "NovrinKit", package: "novrin-kit"), .product(name: "NovrinUI", package: "novrin-kit"),
        ], swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]),
        .testTarget(name: "PaintCoreTests", dependencies: ["PaintCore"]),
        .testTarget(name: "NovrinPaintTests", dependencies: ["NovrinPaint"]),
    ],
    swiftLanguageModes: [.v6]
)
