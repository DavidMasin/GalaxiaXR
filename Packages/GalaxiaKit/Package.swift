// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GalaxiaKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "GalaxiaCore", targets: ["GalaxiaCore"]),
        .library(name: "AprilTagKit", targets: ["AprilTagKit"]),
    ],
    targets: [
        // AprilTag 3 (BSD-2, University of Michigan), only the tag36h11 family that FRC uses.
        .target(
            name: "CAprilTag",
            path: "Sources/CAprilTag",
            exclude: ["LICENSE-apriltag.md"],
            sources: ["src"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("src"),
                .define("NDEBUG"),
                .unsafeFlags(["-O3", "-w"]),
            ]
        ),
        .target(name: "AprilTagKit", dependencies: ["CAprilTag"]),
        .target(
            name: "GalaxiaCore",
            resources: [.copy("Resources/Layouts")]
        ),
        .testTarget(name: "GalaxiaCoreTests", dependencies: ["GalaxiaCore"]),
        .testTarget(name: "AprilTagKitTests", dependencies: ["AprilTagKit", "GalaxiaCore"]),
    ]
)
