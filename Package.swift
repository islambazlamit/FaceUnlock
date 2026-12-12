// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FaceUnlock",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "FaceUnlock", path: "Sources/FaceUnlock")
    ]
)
