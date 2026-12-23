// swift-tools-version: 5.9
import PackageDescription

// Two command line tools that read a CMS operations library with the app's own code. See README.md.
// The engine keeps its plans to its own package, and these tools are its checks: they are built as part of it.
let engine: [SwiftSetting] = [.unsafeFlags(["-package-name", "ripul_ios_sdk"])]
let package = Package(
    name: "cms-library",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "RipulAgent", path: "../..")],
    targets: [
        .executableTarget(name: "library-check", dependencies: [.product(name: "RipulAgent", package: "RipulAgent")], swiftSettings: engine),
        .executableTarget(name: "run-plan", dependencies: [.product(name: "RipulAgent", package: "RipulAgent")], swiftSettings: engine),
    ]
)
