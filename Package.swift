// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TeleDrive",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TeleDriveCore", targets: ["TeleDriveCore"]),
        .executable(name: "TeleDrive", targets: ["TeleDrive"])
    ],
    dependencies: [
        .package(url: "https://github.com/Swiftgram/TDLibKit", branch: "main")
    ],
    targets: [
        .target(
            name: "TeleDriveCore",
            dependencies: [
                .product(name: "TDLibKit", package: "TDLibKit")
            ],
            path: "Sources/TeleDriveCore"
        ),
        .executableTarget(
            name: "TeleDrive",
            dependencies: ["TeleDriveCore"],
            path: "Sources/TeleDrive",
            exclude: [
                "Resources/TeleDrive.entitlements",
                "Resources/AppIcon.icns",
                "Resources/AppIcon-1024.png",
                "Resources/TeleDrive-AppIcon-1024.png",
                "Resources/Brand"
            ]
        ),
        .executableTarget(
            name: "TeleDriveVerification",
            dependencies: [
                "TeleDriveCore",
                .product(name: "TDLibKit", package: "TDLibKit")
            ],
            path: "Sources/TeleDriveVerification"
        ),
        .testTarget(
            name: "TeleDriveTests",
            dependencies: ["TeleDriveCore"],
            path: "Tests/TeleDriveTests"
        )
    ]
)
