import Foundation

/// One font file Matu ships and the face it must contain.
public struct BundledFont: Hashable, Sendable {
    /// File name inside the fonts folder.
    public var file: String
    /// The PostScript name the file must contain, used with `Font.custom`.
    public var postScriptName: String
    /// What the face is used for, in words, for the warning.
    public var use: String
}

/// Which face each text role uses: a bundled PostScript name, or `nil` for
/// the system font.
public struct FontChoice: Hashable, Sendable {
    /// Inter Regular: all text at weight 400.
    public var regular: String?
    /// Inter SemiBold: titles and labels at weight 600.
    public var semibold: String?
    /// IBM Plex Mono Regular: code only (the model-client JSON in Settings).
    public var mono: String?
    /// One sentence per face that could not be loaded, for the log.
    public var warnings: [String]

    /// Whether any role fell back to the system font.
    public var usesSystemFallback: Bool { regular == nil || semibold == nil || mono == nil }
}

/// The fonts Matu bundles and how
/// a failed load falls back to the system font.
///
/// The guide sets Inter for all interface text and IBM Plex Mono for code
/// only; numbers use Inter with tabular digits, not a monospace. Weights are
/// 400 and 600 only, so two Inter files are enough.
public enum FontPlan {
    /// The bundled font files, their PostScript names, and what each is for.
    public static let fonts: [BundledFont] = [
        BundledFont(file: "Inter-Regular.ttf", postScriptName: "Inter-Regular", use: "regular"),
        BundledFont(file: "Inter-SemiBold.ttf", postScriptName: "Inter-SemiBold", use: "semibold"),
        BundledFont(file: "IBMPlexMono-Regular.ttf", postScriptName: "IBMPlexMono-Regular", use: "code"),
    ]

    /// The SIL Open Font License files shipped beside the fonts.
    public static let licences = ["Inter-OFL.txt", "IBMPlexMono-OFL.txt"]

    /// - Parameter registered: PostScript names that were loaded from the
    ///   bundled files and checked to be the expected faces.
    /// - Returns: The face per role, `nil` (system font) for any not loaded,
    ///   and one warning per fallback.
    public static func choice(registered: Set<String>) -> FontChoice {
        var warnings: [String] = []
        func pick(_ font: BundledFont) -> String? {
            if registered.contains(font.postScriptName) { return font.postScriptName }
            warnings.append("Font \(font.file) could not be loaded; using the system font for \(font.use) text.")
            return nil
        }
        let r = pick(fonts[0]), s = pick(fonts[1]), m = pick(fonts[2])
        return FontChoice(regular: r, semibold: s, mono: m, warnings: warnings)
    }

    /// The fonts folder to load from.
    /// - Parameters:
    ///   - candidates: Folders in order of preference: the app bundle's
    ///     `Resources/Fonts`, then the source tree's (for `swift run`).
    ///   - exists: Whether a folder exists.
    /// - Returns: The first that exists, or `nil`.
    public static func directory(candidates: [URL], exists: (URL) -> Bool) -> URL? {
        candidates.first(where: exists)
    }
}
