// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Matu",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Matu", targets: ["Matu"]),
        .executable(name: "matu-mcp", targets: ["matu-mcp"]),
        .library(name: "MatuCore", targets: ["MatuCore"]),
    ],
    dependencies: [
        // On-device speaker diarization and voice embeddings on Core ML.
        // Apache 2.0. Used only by MatuPlatform; MatuCore stays free of it.
        // Only the Diarizer trait: no text-to-speech and no NeMo text engine.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.5", traits: ["Diarizer"]),
    ],
    targets: [
        // Pure logic: models, transcript merging, chunking, prompts, LLM client, storage.
        // No AppKit / AVFoundation, so everything here is unit-testable.
        .target(name: "MatuCore"),
        // Adapters to Apple frameworks: audio capture, speech, calendar.
        // Implements the ports declared in MatuCore/Contracts.swift.
        // Catches the Objective-C exceptions some audio calls raise, which
        // Swift cannot: an uncaught one crashed the app on a device change.
        .target(name: "MatuObjC"),
        .target(
            name: "MatuPlatform",
            dependencies: ["MatuCore", "MatuObjC", .product(name: "FluidAudio", package: "FluidAudio")]
        ),
        // The menu-bar app: audio capture, on-device transcription, SwiftUI.
        .executableTarget(
            name: "Matu",
            dependencies: ["MatuCore", "MatuPlatform"]
        ),
        // Read-only MCP server over stdio, for AI tools (Claude, Codex…).
        .executableTarget(name: "matu-mcp", dependencies: ["MatuCore"]),
        // Measures how well the persona book tells people apart. Not shipped
        // in the app: `swift run matu-voice-check`.
        .executableTarget(name: "matu-voice-check", dependencies: ["MatuCore"]),
        .testTarget(
            name: "MatuCoreTests", dependencies: ["MatuCore"],
            // Fixtures are read by #filePath, not bundled as resources.
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "MatuPlatformTests", dependencies: ["MatuPlatform", "MatuCore"]
            // No committed fixtures: the speech clips are made with `say` at
            // test time (Speech/FixtureSentences.swift).
        ),
    ],
    swiftLanguageModes: [.v5]
)
