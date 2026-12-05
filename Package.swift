// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NZBPortDownloader",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "NZBPortDownloader", targets: ["NZBPortDownloader"])],
    targets: [
        .target(name: "DownloaderCore", resources: [.process("Resources")]),
        .executableTarget(name: "NZBPortDownloader", dependencies: ["DownloaderCore"]),
        .testTarget(name: "DownloaderCoreTests", dependencies: ["DownloaderCore"]),
        .testTarget(name: "NZBPortDownloaderTests", dependencies: ["NZBPortDownloader", "DownloaderCore"])
    ],
    swiftLanguageModes: [.v6]
)
