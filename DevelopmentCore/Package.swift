// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TripperDevelopmentCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "TripperDevelopmentCore", targets: ["TripperDevelopmentCore"])],
    targets: [
        .target(name: "TripperDevelopmentCore"),
        .testTarget(name: "TripperDevelopmentCoreTests", dependencies: ["TripperDevelopmentCore"])
    ]
)
