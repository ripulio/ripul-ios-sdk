// swift-tools-version: 5.9
import PackageDescription

// Writes the part of a site's Home Screen widgets that Apple reads from an app's build. See README.md.
let package = Package(
    name: "cms-widgets",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "RipulAgent", path: "../..")],
    targets: [
        .target(name: "CmsWidgetsWriter", dependencies: [.product(name: "RipulAgent", package: "RipulAgent")]),
        .executableTarget(name: "cms-widgets", dependencies: ["CmsWidgetsWriter"]),
        .testTarget(name: "CmsWidgetsWriterTests", dependencies: ["CmsWidgetsWriter"]),
    ]
)
