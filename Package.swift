// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "MeetAlert",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.0"),
        .package(url: "https://github.com/roypadina/PadinaDesignSystem", exact: "0.1.9"),
    ],
    targets: [
        .executableTarget(
            name: "MeetAlert",
            dependencies: [.product(name: "Sparkle", package: "Sparkle"), "PadinaDesignSystem"],
            path: "Sources/MeetAlert",
            // Sparkle.framework is embedded in Contents/Frameworks (build.sh).
            // platform_version: marked as built with the current SDK, or macOS draws the old switches, buttons and menus.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
                                           "-Xlinker", "-platform_version", "-Xlinker", "macos", "-Xlinker", "14.0", "-Xlinker", "27.0"])]
        ),
        .testTarget(name: "MeetAlertTests", dependencies: ["MeetAlert"], path: "Tests/MeetAlertTests"),
    ]
)
