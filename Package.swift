// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "AirADB",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(name: "AirADBCore", targets: ["AirADBCore"]),
        .executable(name: "AirADB", targets: ["AirADBApp"]),
        .executable(name: "AirADBCoreSelfTest", targets: ["AirADBCoreSelfTest"])
    ],
    targets: [
        .target(
            name: "AirADBCore",
            path: "Sources/AirADBCore",
            linkerSettings: [
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "AirADBApp",
            dependencies: ["AirADBCore"],
            path: "Sources/AirADBApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Foundation")
            ]
        ),
        .executableTarget(
            name: "AirADBCoreSelfTest",
            dependencies: ["AirADBCore"],
            path: "Sources/AirADBCoreSelfTest"
        )
    ]
)
