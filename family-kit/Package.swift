// swift-tools-version:6.2
import PackageDescription

let mainActor: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "family-kit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "FamilyKit", targets: ["FamilyKit"])],
    targets: [
        .target(name: "FamilyKit", swiftSettings: mainActor),
        .executableTarget(name: "Gallery", dependencies: ["FamilyKit"], swiftSettings: mainActor),
        .testTarget(name: "FamilyKitTests", dependencies: ["FamilyKit", "Gallery"], swiftSettings: mainActor),
    ],
    swiftLanguageModes: [.v6]
)
