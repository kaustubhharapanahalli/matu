import Foundation
import MatuCore

// matu-voice-check: how well Matu tells your people apart, measured on
// the voice samples in your own persona book. Reads `personas.json` in the
// meetings folder and changes nothing. Prints counts only, unless --names.
//
//   swift run matu-voice-check [meetings-folder] [--names]
//
// Why a separate tool: the matcher's threshold and margin were chosen,
// not measured, and the only voices to measure them on are the user's own,
// which never leave their Mac.

let args = Array(CommandLine.arguments.dropFirst())
let showNames = args.contains("--names")
let folder = args.first { !$0.hasPrefix("--") } ?? "~/Meetings"
let root = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true)

let book: PersonaBook
do {
    book = try PersonaStore(root: root).load()
} catch {
    FileHandle.standardError.write(Data("Could not read the persona book in \(root.path): \(error)\n".utf8))
    exit(1)
}

let r = VoiceSeparation.check(book)
var number: [String: Int] = [:]
func who(_ id: String) -> String {
    if showNames, let p = book.persona(id) { return p.name }
    if number[id] == nil { number[id] = number.count + 1 }
    return "person \(number[id]!)"
}
func line(_ label: String, _ t: VoiceSeparation.Tally) -> String {
    func pct(_ n: Int) -> String { t.total == 0 ? "-" : String(format: "%.0f%%", 100 * Double(n) / Double(t.total)) }
    return "\(label): \(t.right) right (\(pct(t.right))), \(t.wrong) wrong (\(pct(t.wrong))), \(t.unsure) unsure (\(pct(t.unsure)))"
}

print("People with two or more samples: \(r.people); samples checked: \(r.trimmed.total)")
print("Each sample is taken out in turn and matched against everyone (threshold 0.70, margin 0.05).")
print(line("Every sample counted   ", r.plain))
print(line("Odd samples left out   ", r.trimmed))
print("")
print("Samples that sound more like someone else (\(r.misfits.count)):")
for m in r.misfits.prefix(20) {
    print("  tagged \(who(m.personaID)), sounds like \(who(m.soundsLike))" + (showNames ? "  [\(m.meetingID) line \(m.segmentIndex + 1)]" : ""))
}
print("")
print("Most alike pairs of voices (1.00 = the same; Matu needs 0.70 to name someone):")
for p in r.closestPairs.prefix(8) {
    print(String(format: "  %.2f  ", p.similarity) + "\(who(p.a)) and \(who(p.b))")
}
