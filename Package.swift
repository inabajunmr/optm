// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "TBTMiniEditor",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "TBTMiniEditor", targets: ["TBTMiniEditor"])
    ],
    targets: [
        .executableTarget(
            name: "TBTMiniEditor",
            path: "Sources/optm",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)
