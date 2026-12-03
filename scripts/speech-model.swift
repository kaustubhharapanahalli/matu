// Check or download Apple's on-device speech model for one language.
//
//   swift scripts/speech-model.swift status en_US
//   swift scripts/speech-model.swift install en_US
//
// Uses the same calls as AppleSpeechTranscriber (Sources/MatuPlatform/
// Speech/), so a model installed here is the one Matu uses. The download
// comes from Apple; audio never leaves the Mac.
import Foundation
import Speech

let args = CommandLine.arguments.dropFirst()
guard let action = args.first, ["status", "install"].contains(action) else {
    FileHandle.standardError.write(Data("usage: swift scripts/speech-model.swift status|install [locale, default en_US]\n".utf8))
    exit(2)
}
let locale = Locale(identifier: args.dropFirst().first ?? "en_US")

guard let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
      resolved.language.languageCode == locale.language.languageCode else {
    print("\(locale.identifier): not supported by on-device transcription")
    exit(1)
}
let module = SpeechTranscriber(locale: resolved, transcriptionOptions: [],
                               reportingOptions: [], attributeOptions: [.audioTimeRange])

func status() async -> String {
    switch await AssetInventory.status(forModules: [module]) {
    case .installed: return "installed"
    case .downloading: return "downloading"
    case .supported: return "not installed (available to download)"
    case .unsupported: return "unsupported"
    @unknown default: return "unknown"
    }
}

print("\(resolved.identifier): \(await status())")
guard action == "install" else { exit(0) }

do {
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
        print("Downloading from Apple…")
        let progress = request.progress
        let reporter = Task {
            while !Task.isCancelled {
                print(String(format: "  %.0f%%", progress.fractionCompleted * 100))
                try? await Task.sleep(for: .seconds(2))
            }
        }
        defer { reporter.cancel() }
        try await request.downloadAndInstall()
    }
    print("\(resolved.identifier): \(await status())")
} catch {
    print("Download failed: \(error.localizedDescription)")
    exit(1)
}
