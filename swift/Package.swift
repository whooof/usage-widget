// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "UsageWidget",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "UsageWidgetKit", targets: ["UsageWidgetKit"]),
        .executable(name: "UsageWidgetApp", targets: ["UsageWidgetApp"]),
        .executable(name: "UsageWidgetStatusline", targets: ["UsageWidgetStatusline"]),
    ],
    targets: [
        .target(name: "UsageWidgetKit"),
        .testTarget(
            name: "UsageWidgetKitTests",
            dependencies: ["UsageWidgetKit"],
            resources: [.copy("Fixtures")]
        ),
        .executableTarget(
            name: "UsageWidgetApp",
            dependencies: ["UsageWidgetKit"],
            exclude: [
                "Resources/Info.plist",
                "Resources/AppIcon.png",
                "Resources/AppIcon-v2.png",
                "Resources/AppIcon-glass.png",
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Sources/UsageWidgetApp/Resources/Info.plist",
                ])
            ]
        ),
        .executableTarget(name: "UsageWidgetStatusline", dependencies: ["UsageWidgetKit"]),
    ]
)
