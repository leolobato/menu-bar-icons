// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MenuBarIconsCore",
    platforms: [.macOS(.v15)],
    products: [.library(name: "MenuBarIconsCore", targets: ["MenuBarIconsCore"])],
    targets: [
        .target(name: "MenuBarIconsCore", path: "MenuBarIcons/Core"),
        .testTarget(name: "MenuBarIconsCoreTests", dependencies: ["MenuBarIconsCore"])
    ]
)
