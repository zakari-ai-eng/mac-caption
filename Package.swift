// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LiveCaptionTransparent",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "LiveCaptionTransparent",
            targets: ["LiveCaptionTransparent"]
        )
    ],
    targets: [
        .executableTarget(
            name: "LiveCaptionTransparent"
        )
    ]
)
