// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "BearShot",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "BearShot",
            path: "Sources/BearShot",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
