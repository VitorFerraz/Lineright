// swift-tools-version:6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "Lineright",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Lineright", targets: ["Lineright"]),
    ],
    targets: [
        // Thin typed wrappers around the AX C API.
        .target(name: "AXKit", swiftSettings: v5),
        // Pure logic: LanguageTool client, language choice, offsets, policies. No UI.
        .target(name: "LinerightCore", swiftSettings: v5),
        // The menu-bar app: focus tracking, overlay, popup, applying fixes.
        .executableTarget(name: "Lineright", dependencies: ["AXKit", "LinerightCore"], swiftSettings: v5),
        .testTarget(name: "LinerightCoreTests", dependencies: ["LinerightCore", "AXKit"],
                    resources: [.copy("Fixtures")], swiftSettings: v5),
        // The real engine on real AppKit fields, read through Accessibility, with a stand-in checker.
        .testTarget(name: "LinerightE2ETests", dependencies: ["Lineright", "LinerightCore", "AXKit"], swiftSettings: v5),
    ]
)
