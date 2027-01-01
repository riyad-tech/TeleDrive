// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TeleDrive",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "TeleDrive", targets: ["TeleDrive"])],
    dependencies: [
        .package(url: "https://github.com/Swiftgram/TDLibKit", branch: "main")
    ],
    targets: [
        .executableTarget(
            name: "TeleDrive",
            dependencies: [.product(name: "TDLibKit", package: "TDLibKit")],
            path: "Sources/TeleDrive"
        )
    ]
)
