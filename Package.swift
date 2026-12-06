// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dotport",
    platforms: [.macOS("14.0")],
    targets: [
        .executableTarget(
            name: "Dotport",
            path: "Sources/Dotport",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
    ]
)
