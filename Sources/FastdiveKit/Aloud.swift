import Foundation

extension String {
    /// The text in the words that somebody would say. A person names a file without its folders and
    /// a site without the rest of its address, and nobody says "slash".
    public var aloud: String {
        var text = self
        text.replace(#/https?://(?:www\.)?([^\s/?#:]+)[^\s”")]*?([.,;!?”")]*)(?=\s|$)/#) { "\($0.1)\($0.2)" }
        text.replace(#/(^|[\s(“"])~?/(?:[^\s/]+/)*([^\s/]+)/?/#) { "\($0.1)\($0.2)" }
        // The dot in a name, and not one that ends a sentence or stands in a number or in "a.m."
        text.replace(#/([A-Za-z0-9_-]{2,})\.(?=[A-Za-z][A-Za-z0-9]+)/#) { "\($0.1) dot " }
        text.replace(#/(\w)@(?=\w)/#) { "\($0.1) at " }
        for (sign, key) in [("⌘", "Command"), ("⌥", "Option"), ("⇧", "Shift"), ("⌃", "Control")] { text = text.replacingOccurrences(of: sign, with: "\(key) ") }
        text.replace(#/\b(Cmd|Command|Ctrl|Control|Opt|Option|Alt|Shift)(?: ?\+ ?|-)(?=\S)/#.ignoresCase()) { Self.keys[$0.1.lowercased(), default: String($0.1)] + " " }
        text.replace(#/\b(Cmd|Ctrl)\b/#.ignoresCase()) { Self.keys[$0.1.lowercased(), default: ""] }
        text.replace(#/\s+[>→]\s+/#, with: ", then ")
        text.replace(#/(\d)–(?=\d)/#) { "\($0.1) to " }
        text.replace(#/\s*—\s*|\s+–\s+/#, with: ", ")
        text.replace(#/₹ ?(\d+(?:,\d+)*(?:\.\d+)?)/#) { "\($0.1) rupees" }
        text.replace(#/\be\.g\.,?/#.ignoresCase(), with: "for example,")
        text.replace(#/\bi\.e\.,?/#.ignoresCase(), with: "that is,")
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static let keys = ["cmd": "Command", "ctrl": "Control", "opt": "Option", "command": "Command", "control": "Control", "option": "Option", "shift": "Shift", "alt": "Alt"]
}
