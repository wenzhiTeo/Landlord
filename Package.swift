// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Landlord",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "LandlordCore",
            targets: ["LandlordCore"]
        ),
        .executable(
            name: "Landlord",
            targets: ["Landlord"]
        )
    ],
    targets: [
        .target(
            name: "LandlordCore",
            path: "Sources/LandlordCore"
        ),
        .executableTarget(
            name: "Landlord",
            dependencies: ["LandlordCore"],
            path: "Sources/Landlord"
        ),
        .testTarget(
            name: "LandlordCoreTests",
            dependencies: ["LandlordCore"],
            path: "Tests/LandlordCoreTests"
        )
    ]
)
