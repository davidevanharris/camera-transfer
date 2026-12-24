import AVFoundation
import Foundation
import UIKit

/// Animal voices. The scene page (web/js/voice.js) decides who calls and moves the mouths; the app plays the
/// recordings (`AnimalSoundPlayer`, below), which lie in the app beside the page as `snd-<animal id>.m4a`. This reads
/// the list of recordings (`sounds-index.json`, the same file as web/sounds/index.json) to hand it to the page, to
/// know which recordings may be played and to credit every recording in Settings.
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
        /// The index's note about the recording (where it was made, or whose call it is). Empty when there is none.
        var note: String = ""
    }

    /// True for an entry the index switches off (`"off": true`): it is never played and never credited.
    /// Only a real JSON `true` counts, as on the web.
    static func isOff(_ entry: [String: Any]) -> Bool {
        guard let flag = entry["off"] as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { return false }
        return flag.boolValue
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

    /// Every recording in the index, except those switched off. An index that cannot be read gives none.
    static func recordings(from data: Data?) -> [Recording] {
        guard let data = data,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sounds = root["sounds"] as? [String: Any] else { return [] }
        var out: [Recording] = []
        for (id, value) in sounds {
            guard let entry = value as? [String: Any], !isOff(entry) else { continue }
            // The relative's name: "standinName" beside a true "standin", or "standin" itself when it is a name.
            let name: String = clean((entry["standinName"] as? String) ?? (entry["standin"] as? String))
            let flag: Bool = (entry["standin"] as? Bool) ?? false
            out.append(Recording(id: id,
                                 credit: clean(entry["credit"] as? String),
                                 licence: clean(entry["licence"] as? String),
                                 source: clean(entry["source"] as? String),
                                 standIn: flag || !name.isEmpty,
                                 standInName: name,
                                 note: clean(entry["note"] as? String)))
        }
        return out
    }

    /// One plain line for one recording, the same words as the web's list (voiceCreditLines in web/js/voice.js):
    /// "Santa Catarina's guinea pig. Recording: A. Person. Licence: Public domain. Source: Wikimedia Commons. This is a recording of a close relative: Domestic guinea pig (Cavia porcellus)."
    /// The index's note, when there is one, comes last: "... Source: iNaturalist. Wild koala, Millbrook, Victoria."
    static func creditLine(name: String, recording: Recording) -> String {
        var bits: [String] = [clean(name)]
        bits.append("Recording: " + (recording.credit.isEmpty ? "recordist not named" : recording.credit))
        if !recording.licence.isEmpty { bits.append("Licence: " + recording.licence) }
        if !recording.source.isEmpty { bits.append("Source: " + recording.source) }
        if recording.standIn {
            bits.append("This is a recording of a close relative" + (recording.standInName.isEmpty ? "" : ": " + recording.standInName))
        }
        if !recording.note.isEmpty { bits.append(recording.note) }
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

// MARK: - Playing the recordings

extension AnimalSounds {
    /// The ids of the recordings that may be played: listed in the index with a loudness envelope (as the page
    /// asks, web/js/voice.js `usable`) and not switched off. An index that cannot be read gives none.
    static func playableIDs(from data: Data?) -> Set<String> {
        guard let data = data,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let sounds = root["sounds"] as? [String: Any] else { return [] }
        var out: Set<String> = []
        for (id, value) in sounds {
            guard let entry = value as? [String: Any], !isOff(entry),
                  let envelope = entry["env"] as? [Any], envelope.count >= 2 else { continue }
            out.insert(id)
        }
        return out
    }

    /// True for an id made only of plain letters, digits, dashes and underscores: nothing that could be part of a
    /// path (no dot, slash, space or percent sign).
    static func isPlainID(_ id: String) -> Bool {
        let bytes = Array(id.utf8)
        guard !bytes.isEmpty, bytes.count <= 64 else { return false }
        return bytes.allSatisfy { byte in
            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) || byte == 45 || byte == 95
        }
    }

    /// The name of a recording's file in the app, without ".m4a" ("snd-koala-nsw"), or nil when the id is not one
    /// of the playable recordings. The page only ever names an animal; the file's name is made here.
    static func resourceName(for id: String, among playable: Set<String>) -> String? {
        guard isPlainID(id), playable.contains(id) else { return nil }
        return "snd-" + id
    }
}

/// One recording, ready to play. (`AVAudioPlayer` in the app; tests bring their own.)
protocol AnimalSoundClip: AnyObject {
    /// Starts the sound; false when it could not start.
    func start() -> Bool
    func halt()
}

extension AVAudioPlayer: AnimalSoundClip {
    func start() -> Bool { play() }
    func halt() { stop() }
}

/// Plays the animals' recordings for the scene page, which only says which animal is calling.
///
/// The sound is "ambient": it obeys the silent switch, mixes with whatever else is playing and never interrupts
/// music. One recording at a time. Nothing plays with "Animal sounds" switched off, with the app not in front, or
/// while speaking practice (`SpeechCoach`) is listening or talking: the audio session is `SpeechCoach`'s then, and
/// this never touches it. The ambient category is set only at the moment a recording starts.
@MainActor
final class AnimalSoundPlayer {
    static let shared = AnimalSoundPlayer()

    enum Outcome: Equatable {
        case played
        /// "Animal sounds" is switched off in Settings.
        case switchedOff
        /// The app is not in front.
        case notActive
        /// Speaking practice is listening, thinking, talking or playing a recording back.
        case speechBusy
        /// Not one of the app's playable recordings (or not a plain id at all).
        case unknown
        /// The file is missing or would not play.
        case failed
    }

    /// The ids that may be played (from the app's own index, read once).
    var playable: Set<String>
    var soundsOn: () -> Bool
    var appActive: () -> Bool
    var speechBusy: () -> Bool
    /// Makes the clip for a file name such as "snd-koala-nsw".
    var makeClip: (String) -> AnimalSoundClip?
    /// Called just before a clip starts, never when a clip is refused: sets the ambient audio session.
    var prepareSession: () -> Void

    private var clip: AnimalSoundClip?
    /// The animal whose recording was started last and not stopped since. (It may have played to its end.)
    private(set) var currentID: String?
    private var observers: [NSObjectProtocol] = []

    init(playable: Set<String>? = nil,
         soundsOn: (() -> Bool)? = nil,
         appActive: (() -> Bool)? = nil,
         speechBusy: (() -> Bool)? = nil,
         makeClip: ((String) -> AnimalSoundClip?)? = nil,
         prepareSession: (() -> Void)? = nil,
         watchesApp: Bool = true) {
        self.playable = playable ?? AnimalSounds.playableIDs(from: AnimalSounds.indexData())
        self.soundsOn = soundsOn ?? {
            let defaults = UserDefaults.standard
            return defaults.object(forKey: AnimalSounds.defaultsKey) == nil ? true : defaults.bool(forKey: AnimalSounds.defaultsKey)
        }
        self.appActive = appActive ?? { MainActor.assumeIsolated { UIApplication.shared.applicationState == .active } }
        self.speechBusy = speechBusy ?? { MainActor.assumeIsolated { SpeechCoach.anyBusy } }
        self.makeClip = makeClip ?? { name in
            guard let url = Bundle.main.url(forResource: name, withExtension: "m4a"),
                  let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
            player.volume = 0.9
            return player
        }
        self.prepareSession = prepareSession ?? {
            let session = AVAudioSession.sharedInstance()
            if session.category != .ambient {
                try? session.setCategory(.ambient, mode: .default, options: [])
            }
        }
        guard watchesApp else { return }
        // The app leaving the front (the Home screen, a phone call, another app) stops the sound.
        let center = NotificationCenter.default
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.stop() }
            })
        }
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// Plays one animal's recording, stopping any other first. `id` is the animal's id as the page gave it; it is
    /// used only if it is one of the app's playable recordings.
    @discardableResult
    func play(id: String) -> Outcome {
        stop()
        guard soundsOn() else { return .switchedOff }
        guard appActive() else { return .notActive }
        guard !speechBusy() else { return .speechBusy }
        guard let name = AnimalSounds.resourceName(for: id, among: playable) else { return .unknown }
        guard let next = makeClip(name) else { return .failed }
        prepareSession()
        guard next.start() else { return .failed }
        clip = next
        currentID = id
        return .played
    }

    /// Stops the recording, if one is playing. Leaves the audio session alone.
    func stop() {
        clip?.halt()
        clip = nil
        currentID = nil
    }
}
