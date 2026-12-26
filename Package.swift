// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Stillworks",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Stillworks", targets: ["Stillworks"]),
        .executable(name: "stillworks-cli", targets: ["stillworks-cli"]),
    ],
    targets: [
        .target(name: "ScanKit", resources: [.copy("Resources/scanners.json")]),
        .target(name: "FilmKit"),
        .target(name: "RollKit", dependencies: ["ScanKit", "FilmKit"]),
        .executableTarget(name: "Stillworks", dependencies: ["RollKit"]),
        .executableTarget(name: "stillworks-cli", dependencies: ["ScanKit", "FilmKit"]),
        .testTarget(name: "FilmKitTests", dependencies: ["FilmKit"]),
        .testTarget(name: "StillworksTests", dependencies: ["Stillworks"]),
        .testTarget(name: "RollKitTests", dependencies: ["RollKit"]),
        .testTarget(name: "ScanKitTests", dependencies: ["ScanKit"], resources: [.copy("Fixtures")]),
    ]
)
