// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AgogikCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "AgogikCore", targets: ["AgogikCore"]),
        .executable(name: "agogik", targets: ["agogik"])
    ],
    targets: [
        .target(name: "AgogikCore"),
        .executableTarget(name: "agogik", dependencies: ["AgogikCore"]),
        .testTarget(name: "AgogikCoreTests", dependencies: ["AgogikCore"])
    ]
)
