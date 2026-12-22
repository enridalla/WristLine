// swift-tools-version: 6.0
import PackageDescription

// The analysis has no UI code, so it is also a package. `swift test` runs in seconds and needs no simulator.
// The app doesn't use this file, it compiles the same sources from app/WristLine.xcodeproj.
let package = Package(
    name: "WristLineCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "WristLineCore",
            path: "app/WristLine",
            exclude: ["Acquisition/WatchReceiver.swift", "App", "Assets.xcassets", "Resources", "ViewModels", "Views"],
            sources: ["Acquisition/SensorCSV.swift", "Analysis", "Models"]
        ),
        .testTarget(
            name: "WristLineCoreTests",
            dependencies: ["WristLineCore"],
            exclude: ["Fixtures"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
