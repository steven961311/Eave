// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Eave",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "Eave", path: "Sources/Eave")
    ]
)
