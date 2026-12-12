// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Sidegleam",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Sidegleam"),
        .testTarget(name: "SidegleamTests", dependencies: ["Sidegleam"])
    ]
)
