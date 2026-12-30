// swift-tools-version:6.2
import PackageDescription

let mainActor: [SwiftSetting] = [.defaultIsolation(MainActor.self)]

let kit: Target.Dependency = .product(name: "FamilyKit", package: "family-kit")

/// One module of a tool: its own code in `Main`, and beside it what connects it to Mantel.
func module(_ name: String, _ needs: [Target.Dependency] = [], _ settings: [SwiftSetting] = []) -> Target {
    .target(name: name, dependencies: needs, path: "Tools/\(name)", swiftSettings: settings)
}
/// The tool's own tests.
func tests(_ name: String, _ needs: [Target.Dependency], _ settings: [SwiftSetting] = [], resources: [Resource] = []) -> Target {
    .testTarget(name: name, dependencies: needs, path: "ToolTests/\(name)", resources: resources, swiftSettings: settings)
}

let package = Package(
    name: "Mantel",
    platforms: [.macOS("27.0")],
    dependencies: [.package(path: "family-kit")],
    targets: [
        .target(name: "MantelCore", dependencies: [kit], swiftSettings: mainActor),
        .executableTarget(name: "Mantel", dependencies: ["MantelCore", "Hourglass", "Lantern", "Oblong", "Abacus", "Tray", "Kettle", kit], swiftSettings: mainActor),
        .testTarget(name: "MantelCoreTests", dependencies: ["MantelCore"], swiftSettings: mainActor),
        .testTarget(name: "MantelTests", dependencies: ["Mantel", "Hourglass", "Lantern", "LanternCore", "Oblong", "Abacus", "Tray", "Kettle"], swiftSettings: mainActor),

        module("HourglassCore"),
        module("Hourglass", ["HourglassCore", "MantelCore", kit]),
        module("LanternCore"),
        module("LanternDisplay"),
        module("LanternSupport"),
        module("Lantern", ["LanternCore", "LanternDisplay", "LanternSupport", "MantelCore", kit]),
        module("OblongCore"),
        module("Oblong", ["OblongCore", "MantelCore", kit], mainActor),
        module("AbacusData"),
        module("AbacusEngine", ["AbacusData"]),
        module("AbacusSupport", ["MantelCore", kit]),
        module("Abacus", ["AbacusEngine", "AbacusData", "AbacusSupport", "MantelCore", kit]),
        module("Kettle", ["MantelCore", kit], mainActor),
        module("Tray", ["MantelCore", kit], mainActor),
        module("GrabCore"),
        .executableTarget(name: "Grab", dependencies: ["GrabCore", kit], path: "Tools/Grab"),

        tests("HourglassCoreTests", ["HourglassCore"]),
        tests("HourglassTests", ["Hourglass", "HourglassCore", "MantelCore"], resources: [.copy("Main/Fixtures")]),
        tests("LanternCoreTests", ["LanternCore"]),
        tests("LanternDisplayTests", ["LanternDisplay"]),
        tests("LanternSupportTests", ["LanternSupport"]),
        tests("LanternTests", ["Lantern", "MantelCore"], resources: [.copy("Main/Fixtures")]),
        tests("OblongCoreTests", ["OblongCore"], resources: [.copy("Main/Fixtures")]),
        tests("OblongTests", ["Oblong", "OblongCore", kit], mainActor),
        tests("AbacusDataTests", ["AbacusData"]),
        tests("AbacusEngineTests", ["AbacusEngine", "AbacusData"]),
        tests("AbacusSupportTests", ["AbacusSupport", kit]),
        tests("KettleTests", ["Kettle", "MantelCore", kit], mainActor),
        tests("TrayTests", ["Tray", "MantelCore", kit], mainActor),
        // Replaces parts of AppKit, so it is a program of its own. See scripts/check-tray.sh.
        .executableTarget(name: "TrayCheck", dependencies: ["Tray"], path: "ToolTests/TrayCheck", swiftSettings: mainActor),
        tests("GrabCoreTests", ["GrabCore"]),
        tests("GrabTests", ["Grab", "GrabCore", kit]),
    ],
    swiftLanguageModes: [.v6]
)
