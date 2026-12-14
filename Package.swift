// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "md-viewer",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MarkdownRendererCore",
            targets: ["MarkdownRendererCore"]
        ),
        .executable(
            name: "md-viewer",
            targets: ["MDViewerCLI"]
        ),
        .executable(
            name: "md-viewer-snapshots",
            targets: ["MDViewerVisualSnapshots"]
        )
    ],
    dependencies: [
        // cmark-gfm, GitHub's CommonMark parser and HTML renderer.
        .package(url: "https://github.com/swiftlang/swift-cmark.git", from: "0.9.0"),
        // Pinned to 6.2.x: needed for `swift test` with Command Line Tools only (no Xcode);
        // 6.3+ fails to link `_TestingInterop` against those toolchains.
        .package(url: "https://github.com/swiftlang/swift-testing.git", .upToNextMinor(from: "6.2.4"))
    ],
    targets: [
        .target(
            name: "MarkdownRendererCore",
            dependencies: [
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark")
            ]
        ),
        .executableTarget(
            name: "MDViewerCLI",
            dependencies: ["MarkdownRendererCore"]
        ),
        .executableTarget(
            name: "MDViewerVisualSnapshots",
            dependencies: ["MarkdownRendererCore"]
        ),
        .testTarget(
            name: "MarkdownRendererCoreTests",
            dependencies: [
                "MarkdownRendererCore",
                .product(name: "Testing", package: "swift-testing")
            ]
        )
    ]
)
