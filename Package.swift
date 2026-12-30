// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SecondTake",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "SecondTake", targets: ["SecondTake"])],
    targets: [
        .executableTarget(name: "SecondTake"),
        .testTarget(name: "SecondTakeTests", dependencies: ["SecondTake"]),
    ]
)
