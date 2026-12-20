// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SSDLife",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "SSDLife"),
        .testTarget(name: "SSDLifeTests", dependencies: ["SSDLife"])
    ]
)
