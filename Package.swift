// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "DanielDisk",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "DanielDisk",
            path: "Sources/DanielDisk"
        )
    ],
    swiftLanguageVersions: [.v5]
)
