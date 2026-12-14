// swift-tools-version: 5.10
import PackageDescription

var targets: [Target] = [
    .systemLibrary(name: "CZlib", path: "Sources/CZlib"),
    .target(name: "OsirisCore", dependencies: ["CZlib"]),
    .testTarget(name: "OsirisCoreTests", dependencies: ["OsirisCore"]),
]
var products: [Product] = [
    .library(name: "OsirisCore", targets: ["OsirisCore"]),
]

#if os(macOS)
// The SwiftUI app only builds on macOS. The core library and its tests build anywhere.
targets.append(.executableTarget(name: "OsirisApp", dependencies: ["OsirisCore"]))
products.append(.executable(name: "OsirisMU", targets: ["OsirisApp"]))
#endif

let package = Package(
    name: "OsirisMU",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets,
    swiftLanguageVersions: [.v5]
)
