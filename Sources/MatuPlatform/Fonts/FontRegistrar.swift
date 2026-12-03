import CoreText
import Foundation
import MatuCore

/// Registers the bundled fonts with Core Text for this process.
public enum FontRegistrar {
    /// Loads each font in `FontPlan.fonts` from `directory`.
    ///
    /// A file counts only if it contains the expected PostScript face and
    /// Core Text registers it (or already has it registered from that file).
    /// Anything else falls back to the system font; the returned choice says
    /// which, and carries a warning per fallback for the caller to log.
    /// - Parameter directory: The fonts folder.
    /// - Returns: The face per role.
    public static func register(directory: URL) -> FontChoice {
        var loaded: Set<String> = []
        for font in FontPlan.fonts {
            let url = directory.appendingPathComponent(font.file)
            guard FileManager.default.fileExists(atPath: url.path),
                  let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
                  descriptors.contains(where: {
                      (CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String) == font.postScriptName
                  })
            else { continue }
            var error: Unmanaged<CFError>?
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                loaded.insert(font.postScriptName)
            } else if let e = error?.takeRetainedValue(),
                      CFErrorGetCode(e) == CTFontManagerError.alreadyRegistered.rawValue {
                loaded.insert(font.postScriptName)
            }
        }
        return FontPlan.choice(registered: loaded)
    }
}
