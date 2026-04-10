// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "VibeController",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "VibeController", targets: ["VibeController"])
    ],
    targets: [
        .target(
            name: "MultitouchSupportShim",
            path: "Sources/MultitouchSupportShim",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include")
            ]
        ),
        .executableTarget(
            name: "VibeController",
            dependencies: ["MultitouchSupportShim"],
            path: "Sources/VibeController",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("IOKit"),
                .linkedFramework("Carbon"),
                .unsafeFlags([
                    "-F", "/System/Library/PrivateFrameworks",
                    "-framework", "MultitouchSupport"
                ])
            ]
        )
    ]
)
