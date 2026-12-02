// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Studio",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Studio", targets: ["Studio"])],
    targets: [
        .executableTarget(name: "Studio", path: "Sources/Studio", exclude: ["App/Studio.entitlements", "Widgets/Info.plist", "Widgets/StudioWidgets.swift", "Widgets/StudioWidgets.entitlements"]),
        .testTarget(name: "StudioTests", dependencies: ["Studio"], path: "Tests")
    ]
)
