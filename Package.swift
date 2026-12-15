// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SnapMark",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SnapMark",
            path: "Sources/SnapMark",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
