// swift-tools-version:5.9
import PackageDescription

// Sources/CBrotli is the encoder of Google's Brotli 1.2.1, unchanged:
// https://github.com/google/brotli (MIT, see LICENSE). Of the original's c/ folder
// it has common/, enc/ and include/. The decoder is left out, since macOS has one.
// To update, replace those three folders with the ones of a newer release.
let package = Package(
    name: "Brotli",
    platforms: [.macOS(.v14)],
    products: [.library(name: "Brotli", targets: ["Brotli"])],
    targets: [
        .target(name: "CBrotli"),
        .target(name: "Brotli", dependencies: ["CBrotli"]),
    ]
)
