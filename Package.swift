// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PortScope",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "PortScopeCore",
            targets: ["PortScopeCore"]
        ),
        .executable(
            name: "PortScope",
            targets: ["PortScope"]
        )
    ],
    targets: [
        .target(
            name: "PortScopeCore",
            path: "Sources/PortScopeCore"
        ),
        .executableTarget(
            name: "PortScope",
            dependencies: ["PortScopeCore"],
            path: "Sources/PortScope"
        ),
        .testTarget(
            name: "PortScopeCoreTests",
            dependencies: ["PortScopeCore"],
            path: "Tests/PortScopeCoreTests"
        )
    ]
)
