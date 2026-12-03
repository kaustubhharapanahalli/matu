// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Matu",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "MatuCore", targets: ["MatuCore"]),
    ],
    targets: [
        // Pure logic: models, transcript merging, chunking, prompts, LLM client, storage.
        // No AppKit / AVFoundation, so everything here is unit-testable.
        .target(name: "MatuCore"),
        .testTarget(
            name: "MatuCoreTests", dependencies: ["MatuCore"],
            // Fixtures are read by #filePath, not bundled as resources.
            exclude: ["Fixtures"]
        ),
    ],
    swiftLanguageModes: [.v5]
)
