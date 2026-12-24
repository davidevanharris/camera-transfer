import Foundation

/// Animal voices. The scene page (web/js/voice.js) decides who calls and plays the recordings, which lie in the app
/// beside the page as `snd-<animal id>.m4a`. This reads the list of recordings (`sounds-index.json`, the same file as
/// web/sounds/index.json) to hand it to the page and to credit every recording in Settings.
enum AnimalSounds {
    /// Where the "Animal sounds" switch is kept. (The web keeps the same switch as "wf-animal-sounds".) On unless switched off.
    static let defaultsKey = "animalSounds"

    /// Who made one recording.
    struct Recording: Equatable, Identifiable {
        var id: String
        var credit: String
        var licence: String
        var source: String
        /// True when this is a recording of a close relative, because none was found of the animal itself.
        var standIn: Bool
        /// The relative's name, when the index gives one.
        var standInName: String
    }

    /// The index file in the app, or nil when the app has no recordings.
    static func indexData(bundle: Bundle = .main) -> Data? {
        guard let url = bundle.url(forResource: "sounds-index", withExtension: "json") else { return nil }
        return try? Data(contentsOf: url)
    }

    /// One run of spaces, no space at either end and no full stop at the end, so the lines read the same everywhere.
    static func clean(_ text: String?) -> String {
        var out = (text ?? "").split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        while out.hasSuffix(".") { out.removeLast() }
        return out
    }

    /// Every recording in the index. An index that cannot be read gives none.
    static func recordings(from data: Data?) -> [Recording] {
        guard let data = data,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sounds = root["sounds"] as? [String: Any] else { return [] }
        var out: [Recording] = []
        for (id, value) in sounds {
            guard let entry = value as? [String: Any] else { continue }
            // The relative's name: "standinName" beside a true "standin", or "standin" itself when it is a name.
            let name: String = clean((entry["standinName"] as? String) ?? (entry["standin"] as? String))
            let flag: Bool = (entry["standin"] as? Bool) ?? false
            out.append(Recording(id: id,
                                 credit: clean(entry["credit"] as? String),
                                 licence: clean(entry["licence"] as? String),
                                 source: clean(entry["source"] as? String),
                                 standIn: flag || !name.isEmpty,
                                 standInName: name))
        }
        return out
    }

    /// One plain line for one recording, the same words as the web's list (voiceCreditLines in web/js/voice.js):
    /// "Santa Catarina's guinea pig. Recording: A. Person. Licence: Public domain. Source: Wikimedia Commons. This is a recording of a close relative: Domestic guinea pig (Cavia porcellus)."
    static func creditLine(name: String, recording: Recording) -> String {
        var bits: [String] = [clean(name)]
        bits.append("Recording: " + (recording.credit.isEmpty ? "recordist not named" : recording.credit))
        if !recording.licence.isEmpty { bits.append("Licence: " + recording.licence) }
        if !recording.source.isEmpty { bits.append("Source: " + recording.source) }
        if recording.standIn {
            bits.append("This is a recording of a close relative" + (recording.standInName.isEmpty ? "" : ": " + recording.standInName))
        }
        return bits.joined(separator: ". ") + "."
    }

    /// The credit lines for Settings, in the order of the animals' names.
    static func credits(from data: Data?, library: [Animal] = AnimalLibrary.all) -> [String] {
        let lines: [(name: String, id: String, text: String)] = recordings(from: data).map { recording in
            let name: String = library.first(where: { $0.id == recording.id })?.common ?? recording.id
            return (clean(name), recording.id, creditLine(name: name, recording: recording))
        }
        return lines.sorted { a, b in a.name == b.name ? a.id < b.id : a.name.localizedCompare(b.name) == .orderedAscending }.map { $0.text }
    }

    /// The line of JavaScript that hands the index to the scene page (`WFScene.sounds(...)`), or nil when there is
    /// no index or it is not JSON. The file is read and written out again, so only real JSON ever reaches the page.
    static func pageScript(from data: Data?) -> String? {
        guard let data = data,
              let root = try? JSONSerialization.jsonObject(with: data),
              root is [String: Any],
              let again = try? JSONSerialization.data(withJSONObject: root),
              let json = String(data: again, encoding: .utf8) else { return nil }
        // (These two line breaks are the only characters JSON allows that a script may not hold inside a string.)
        let safe = json.replacingOccurrences(of: "\u{2028}", with: "\\u2028").replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return "window.WFScene && window.WFScene.sounds && window.WFScene.sounds(\(safe));"
    }
}
