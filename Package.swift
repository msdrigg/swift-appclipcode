// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "swift-appclipcode",
    platforms: [.macOS(.v12), .iOS(.v15), .tvOS(.v15), .watchOS(.v8), .visionOS(.v1)],
    products: [
        .library(name: "AppClipCode", targets: ["AppClipCode"]),
        .executable(name: "appclipcode", targets: ["AppClipCodeCLI"]),
    ],
    targets: [
        .target(name: "AppClipCode", resources: [.copy("Resources")]),
        .executableTarget(name: "AppClipCodeCLI", dependencies: ["AppClipCode"]),
        .testTarget(
            name: "AppClipCodeTests",
            dependencies: ["AppClipCode"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
