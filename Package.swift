// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MacChargePilot",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(
            name: "MacChargePilotCore",
            targets: ["MacChargePilotCore"]
        ),
        .executable(
            name: "MacChargePilotHelper",
            targets: ["MacChargePilotHelper"]
        ),
        .executable(
            name: "MacChargePilot",
            targets: ["MacChargePilot"]
        )
    ],
    targets: [
        .target(
            name: "MacChargePilotCore",
            path: "Sources/MacChargePilotCore"
        ),
        .executableTarget(
            name: "MacChargePilotHelper",
            dependencies: ["MacChargePilotCore"],
            path: "Sources/MacChargePilotHelper",
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("IOKit")
            ]
        ),
        .executableTarget(
            name: "MacChargePilot",
            dependencies: ["MacChargePilotCore"],
            path: "Sources/MacChargePilot",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Charts"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "MacChargePilotCoreTests",
            dependencies: ["MacChargePilotCore"],
            path: "Tests/MacChargePilotCoreTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
