import Foundation
import CryptoKit

// Card naming: recognise memory cards again, keep a nickname per card, suggest good names, and
// optionally rename the card's volume label where the system allows it. A volume rename is a write
// to the card, so it only happens when the caller asks for it (a UI confirmation); otherwise, or when
// the system refuses, the name is kept as an in-app nickname and the result says so.
//
// Apple: URLResourceKey.volumeNameKey is "Settable only if NSURLVolumeSupportsRenamingKey is true".
// Whether iOS/iPadOS lets a sandboxed app rename an external volume it has security-scoped access to
// is not documented, so the renamer tries, re-reads the name to verify, and reports what happened.

// MARK: - Volume facts

enum CardFileSystem: String, Codable, Sendable {
    case fat      // FAT12/16/32 ("MS-DOS")
    case exFAT
    case apfs
    case hfs
    case other

    /// From `volumeLocalizedFormatDescription` ("MS-DOS (FAT32)", "ExFAT", "APFS", "Mac OS Extended").
    static func from(formatDescription text: String?) -> CardFileSystem {
        let value = (text ?? "").lowercased()
        if value.contains("exfat") { return .exFAT }
        if value.contains("fat") || value.contains("ms-dos") || value.contains("msdos") { return .fat }
        if value.contains("apfs") { return .apfs }
        if value.contains("mac os extended") || value.contains("hfs") { return .hfs }
        return .other
    }
}

/// What can be read about a mounted card.
struct CardVolumeInfo: Equatable, Sendable {
    var volumeName: String
    var volumeUUID: String?
    var totalCapacity: Int64?
    var fileSystem: CardFileSystem
    /// Folder names inside DCIM ("100OMSYS", "101RICOH").
    var dcimFolders: [String]
    var supportsRenaming: Bool?

    init(volumeName: String, volumeUUID: String? = nil, totalCapacity: Int64? = nil, fileSystem: CardFileSystem = .other,
         dcimFolders: [String] = [], supportsRenaming: Bool? = nil) {
        self.volumeName = volumeName
        self.volumeUUID = volumeUUID
        self.totalCapacity = totalCapacity
        self.fileSystem = fileSystem
        self.dcimFolders = dcimFolders
        self.supportsRenaming = supportsRenaming
    }
}

enum CardVolumeReader {
    /// The volume root of any URL on the card (a picked DCIM folder works too).
    static func volumeRoot(of url: URL) -> URL {
        (try? url.resourceValues(forKeys: [.volumeURLKey]))?.volume ?? url
    }

    /// Reads the volume facts (start security-scoped access to `url` first, or pass the picked URL).
    static func read(_ url: URL) -> CardVolumeInfo {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let root = volumeRoot(of: url)
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeUUIDStringKey, .volumeTotalCapacityKey,
                                         .volumeLocalizedFormatDescriptionKey, .volumeSupportsRenamingKey]
        let values = try? root.resourceValues(forKeys: keys)
        let dcim = root.appendingPathComponent("DCIM", isDirectory: true)
        let folders = ((try? FileManager.default.contentsOfDirectory(atPath: dcim.path)) ?? [])
            .filter { !$0.hasPrefix(".") }
            .sorted()
        return CardVolumeInfo(volumeName: values?.volumeName ?? root.lastPathComponent,
                              volumeUUID: values?.volumeUUIDString,
                              totalCapacity: values?.volumeTotalCapacity.map { Int64($0) },
                              fileSystem: CardFileSystem.from(formatDescription: values?.volumeLocalizedFormatDescription),
                              dcimFolders: folders,
                              supportsRenaming: values?.volumeSupportsRenaming)
    }
}

// MARK: - Identity

/// A stable key for a card: the volume UUID when the system gives one, otherwise a fingerprint of
/// volume name + capacity + DCIM folder names (which changes when those change; `CardRegistry.match`
/// then recognises the card by a looser comparison).
struct CardIdentity: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case volumeUUID, fingerprint }
    var kind: Kind
    var key: String

    init(kind: Kind, key: String) {
        self.kind = kind
        self.key = key
    }

    init(_ info: CardVolumeInfo) {
        if let uuid = info.volumeUUID?.trimmingCharacters(in: .whitespaces), !uuid.isEmpty {
            self.init(kind: .volumeUUID, key: uuid.uppercased())
        } else {
            self.init(kind: .fingerprint, key: CardIdentity.fingerprint(info))
        }
    }

    static func fingerprint(_ info: CardVolumeInfo) -> String {
        let text = [info.volumeName.uppercased(), String(info.totalCapacity ?? -1),
                    info.dcimFolders.map { $0.uppercased() }.sorted().joined(separator: ",")].joined(separator: "|")
        return String(FileChecksum.hex(SHA256.hash(data: Data(text.utf8))).prefix(24))
    }
}

/// A known card.
struct CardRecord: Codable, Equatable, Identifiable, Sendable {
    var identity: CardIdentity
    var nickname: String?
    var lastVolumeName: String
    var totalCapacity: Int64?
    var dcimFolders: [String]
    var firstSeen: Date
    var lastSeen: Date
    /// Earlier ids of this card: a fingerprint changes when a DCIM folder is added, and `see` then
    /// recognises the card by `CardRegistry.match`'s looser rule. Kept so an import begun under the
    /// old id still knows its card (nil in older records).
    var formerIDs: [String]? = nil
    /// "Import new photos as soon as this card connects" (nil or false: off; see `AutoImportRule`).
    var autoImport: Bool? = nil

    var id: String { identity.kind.rawValue + ":" + identity.key }
    /// What to show: the nickname, else the volume name.
    var displayName: String { nickname ?? lastVolumeName }
}

enum CardRegistry {
    /// The record for a mounted card: same identity; or, for fingerprints, same volume name and
    /// capacity with overlapping DCIM folders (a new "101xxx" folder must not make it a new card).
    /// Ambiguous loose matches return nil rather than guess.
    static func match(_ info: CardVolumeInfo, in records: [CardRecord]) -> CardRecord? {
        let identity = CardIdentity(info)
        if let exact = records.first(where: { $0.identity == identity }) { return exact }
        guard identity.kind == .fingerprint else { return nil }
        let folders = Set(info.dcimFolders.map { $0.uppercased() })
        let loose = records.filter { record in
            guard record.identity.kind == .fingerprint,
                  record.lastVolumeName.uppercased() == info.volumeName.uppercased(),
                  record.totalCapacity == info.totalCapacity else { return false }
            let known = Set(record.dcimFolders.map { $0.uppercased() })
            if known.isEmpty && folders.isEmpty { return true }
            let overlap = known.intersection(folders).count
            return overlap > 0 && Double(overlap) / Double(max(known.union(folders).count, 1)) >= 0.5
        }
        return loose.count == 1 ? loose[0] : nil
    }

    /// Whether `recorded` and `current` (card ids, "kind:key") are the same known card: equal, or
    /// `current`'s record was recognised from `recorded` by the looser rule above.
    static func sameKnownCard(recorded: String, current: String, in records: [CardRecord]) -> Bool {
        if recorded == current { return true }
        return records.contains { $0.id == current && ($0.formerIDs ?? []).contains(recorded) }
    }
}

/// Saves card records as JSON in Application Support (on this device only).
final class CardNicknameStore: @unchecked Sendable {
    let fileURL: URL
    private let lock = NSLock()

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    static let shared = CardNicknameStore(fileURL: ImportPaths.root.appendingPathComponent("cards.json"))

    func records() -> [CardRecord] {
        lock.lock()
        defer { lock.unlock() }
        return load()
    }

    /// Records a sighting of a card and returns its (possibly new) record. The identity is updated to
    /// the current fingerprint so the next match is exact.
    @discardableResult
    func see(_ info: CardVolumeInfo, now: Date = Date()) -> CardRecord {
        lock.lock()
        defer { lock.unlock() }
        var all = load()
        let identity = CardIdentity(info)
        if let found = CardRegistry.match(info, in: all), let index = all.firstIndex(where: { $0.id == found.id }) {
            if found.identity != identity {
                // The newest ten are plenty: one per new DCIM folder.
                all[index].formerIDs = Array(((found.formerIDs ?? []) + [found.id]).suffix(10))
            }
            all[index].identity = identity
            all[index].lastVolumeName = info.volumeName
            all[index].totalCapacity = info.totalCapacity
            all[index].dcimFolders = info.dcimFolders
            all[index].lastSeen = now
            save(all)
            return all[index]
        }
        let record = CardRecord(identity: identity, nickname: nil, lastVolumeName: info.volumeName,
                                totalCapacity: info.totalCapacity, dcimFolders: info.dcimFolders, firstSeen: now, lastSeen: now)
        all.append(record)
        save(all)
        return record
    }

    /// Sets or clears (nil) a nickname.
    func setNickname(_ nickname: String?, for id: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = load()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = nickname?.trimmingCharacters(in: .whitespacesAndNewlines)
        all[index].nickname = (trimmed?.isEmpty ?? true) ? nil : trimmed
        save(all)
    }

    /// Turns "Import new photos as soon as this card connects" on or off for a card.
    func setAutoImport(_ on: Bool, for id: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = load()
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        all[index].autoImport = on ? true : nil
        save(all)
    }

    private func load() -> [CardRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? decoder.decode([CardRecord].self, from: data)) ?? []
    }

    private func save(_ records: [CardRecord]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? encoder.encode(records) { try? data.write(to: fileURL, options: .atomic) }
    }
}

// MARK: - Volume labels (pure)

enum VolumeLabelIssue: Equatable, Sendable {
    case empty
    case tooLong(limit: Int)
    case illegalCharacters(String)
    /// FAT stores labels in upper case.
    case willBeUppercased
    /// FAT labels should be plain ASCII.
    case nonASCII
}

enum VolumeLabelRules {
    /// FAT: 11 bytes, upper case, no * ? . , ; : / \ | + = < > [ ] " (and no control characters).
    static let fatIllegal = Set("*?.,;:/\\|+=<>[]\"")
    /// exFAT: 11 UTF-16 units, case kept, no " * / : < > ? \ |.
    static let exFATIllegal = Set("\"*/:<>?\\|")
    /// APFS/HFS+: no ":" or "/" in a volume name; 255 UTF-8 bytes is the practical limit.
    static let otherIllegal = Set(":/")

    static func limit(for fileSystem: CardFileSystem) -> Int {
        switch fileSystem {
        case .fat, .exFAT: return 11
        case .apfs, .hfs, .other: return 255
        }
    }

    private static func illegal(for fileSystem: CardFileSystem) -> Set<Character> {
        switch fileSystem {
        case .fat: return fatIllegal
        case .exFAT: return exFATIllegal
        case .apfs, .hfs, .other: return otherIllegal
        }
    }

    private static func length(_ text: String, _ fileSystem: CardFileSystem) -> Int {
        switch fileSystem {
        case .fat: return text.utf8.count
        case .exFAT: return text.utf16.count
        case .apfs, .hfs, .other: return text.utf8.count
        }
    }

    /// Problems with `label` as a volume label on `fileSystem`.
    static func issues(_ label: String, fileSystem: CardFileSystem) -> [VolumeLabelIssue] {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [.empty] }
        var result: [VolumeLabelIssue] = []
        let bad = illegal(for: fileSystem)
        let found = label.filter { bad.contains($0) || $0.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F } }
        if !found.isEmpty { result.append(.illegalCharacters(String(Array(Set(found)).sorted()))) }
        if fileSystem == .fat && !label.unicodeScalars.allSatisfy({ $0.isASCII }) { result.append(.nonASCII) }
        let limit = limit(for: fileSystem)
        if length(label, fileSystem) > limit { result.append(.tooLong(limit: limit)) }
        if fileSystem == .fat && label != label.uppercased() { result.append(.willBeUppercased) }
        return result
    }

    /// A valid label made from `text`: illegal characters become "_" (FAT: removed when they are dots
    /// or commas), FAT is upper-cased and ASCII-folded, then cut to the limit and trimmed. nil when
    /// nothing usable is left.
    static func normalized(_ text: String, fileSystem: CardFileSystem) -> String? {
        var value = text
        if fileSystem == .fat {
            value = value.applyingTransform(.toLatin, reverse: false) ?? value
            value = value.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            value = value.uppercased()
        }
        let bad = illegal(for: fileSystem)
        var cleaned = ""
        for character in value {
            if character.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { continue }
            if fileSystem == .fat && !character.unicodeScalars.allSatisfy({ $0.isASCII }) { continue }
            if bad.contains(character) {
                if fileSystem == .fat && (character == "." || character == ",") { continue }
                cleaned.append("_")
            } else {
                cleaned.append(character)
            }
        }
        cleaned = cleaned.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        let limit = limit(for: fileSystem)
        while length(cleaned, fileSystem) > limit { cleaned.removeLast() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? nil : cleaned
    }
}

// MARK: - Suggestions (pure)

struct CardNameSuggestion: Equatable, Sendable {
    /// The in-app nickname.
    var nickname: String
    /// The same name made valid as a volume label for this card (may be shorter or upper-cased).
    var volumeLabel: String?
}

enum CardNameSuggester {
    /// Default labels that say nothing about the card.
    static let genericNames: Set<String> = [
        "NO NAME", "NO_NAME", "NONAME", "UNTITLED", "REMOVABLE DISK", "USB DRIVE", "SD CARD", "SDCARD", "SDXC", "SDHC",
        "CARD", "DCIM", "DISK", "VOLUME", "NEW VOLUME", "EOS_DIGITAL", "NIKON", "CANON", "SONY", "RICOH", "OLYMPUS",
        "OM SYSTEM", "OMSYSTEM", "DJI", "LUMIX", "FUJIFILM", "SANDISK", "LEXAR", "KINGSTON", "SAMSUNG", "PNY", "TRANSCEND"
    ]

    /// Whether a volume name is a default worth replacing ("NO NAME", "Untitled 2", a brand name).
    static func isGeneric(_ name: String) -> Bool {
        let value = name.trimmingCharacters(in: .whitespaces).uppercased()
        if value.isEmpty || genericNames.contains(value) { return true }
        // "UNTITLED 1", "NO NAME 2"
        let base = value.split(separator: " ").filter { Int($0) == nil }.joined(separator: " ")
        return value != base && genericNames.contains(base)
    }

    /// Cameras suggested by DCIM folder names (the camera writes its own suffix).
    static func cameras(fromDCIMFolders folders: [String]) -> [CameraModel] {
        var result: [CameraModel] = []
        for folder in folders {
            let name = folder.uppercased()
            let camera: CameraModel?
            if name.hasSuffix("OMSYS") || name.hasSuffix("OLYMP") { camera = .olympus }
            else if name.hasSuffix("RICOH") { camera = .ricoh }
            else if name.hasSuffix("MSDCF") { camera = .sony }
            else if name.hasPrefix("DJI_") || name.hasSuffix("MEDIA") { camera = .djiAction6 }
            else { camera = nil }
            if let camera, !result.contains(camera) { result.append(camera) }
        }
        return result
    }

    /// "128GB" from bytes (decimal, as printed on cards; rounded to a common card size).
    static func capacityText(_ bytes: Int64?) -> String? {
        guard let bytes, bytes > 0 else { return nil }
        let gb = Double(bytes) / 1_000_000_000
        let sizes: [Double] = [1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048]
        // A card formats to slightly less than its printed size: take the smallest size >= 90 % of it.
        let printed = sizes.first { gb <= $0 && gb >= $0 * 0.85 } ?? gb.rounded()
        return printed >= 1024 ? "\(Int(printed / 1024))TB" : "\(Int(printed))GB"
    }

    /// Up to `limit` suggestions, none equal (case-insensitively) to an existing nickname.
    /// `cameraNames` are short names from EXIF ("OM-3"); DCIM folder names fill in when empty.
    static func suggestions(for info: CardVolumeInfo, cameraNames: [String] = [], captureDates: [Date] = [],
                            existingNicknames: [String], limit: Int = 4) -> [CardNameSuggestion] {
        var cameras: [String] = []
        for name in cameraNames where !name.isEmpty && !cameras.contains(name) { cameras.append(name) }
        if cameras.isEmpty { cameras = self.cameras(fromDCIMFolders: info.dcimFolders).map(\.shortName) }
        let base = cameras.isEmpty ? "Card" : cameras.prefix(2).joined(separator: " + ") + (cameras.count > 2 ? " +" : "")
        let taken = Set(existingNicknames.map { $0.uppercased() })
        var candidates: [String] = []

        // "OM-3 Card A", "OM-3 Card B"... (the first free letter).
        let letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map { String($0) }
        let prefix = cameras.isEmpty ? "Card" : base + " Card"
        if let letter = letters.first(where: { !taken.contains((prefix + " " + $0).uppercased()) }) {
            candidates.append(prefix + " " + letter)
        }
        if let capacity = capacityText(info.totalCapacity) {
            candidates.append(base + " " + capacity)
        }
        if let first = captureDates.min(), let last = captureDates.max() {
            candidates.append(base + " " + monthRange(first, last))
        }
        let current = info.volumeName.trimmingCharacters(in: .whitespaces)
        if !current.isEmpty && !isGeneric(current) { candidates.append(current) }

        var result: [CardNameSuggestion] = []
        var used = taken
        for candidate in candidates {
            var name = candidate
            var n = 2
            while used.contains(name.uppercased()) {
                name = candidate + " \(n)"
                n += 1
            }
            used.insert(name.uppercased())
            result.append(CardNameSuggestion(nickname: name, volumeLabel: VolumeLabelRules.normalized(name, fileSystem: info.fileSystem)))
            if result.count >= limit { break }
        }
        return result
    }

    /// "May 2026" or "May-Jun 2026" or "Dec 2025-Jan 2026" (camera-clock dates, UTC calendar).
    static func monthRange(_ first: Date, _ last: Date) -> String {
        let calendar = RawPairing.utcCalendar
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let a = calendar.dateComponents([.year, .month], from: first)
        let b = calendar.dateComponents([.year, .month], from: last)
        let (ya, ma, yb, mb) = (a.year ?? 0, (a.month ?? 1) - 1, b.year ?? 0, (b.month ?? 1) - 1)
        if ya == yb && ma == mb { return "\(months[ma]) \(ya)" }
        if ya == yb { return "\(months[ma])-\(months[mb]) \(ya)" }
        return "\(months[ma]) \(ya)-\(months[mb]) \(yb)"
    }
}

// MARK: - Renaming

enum VolumeRenameAttempt: Equatable, Sendable {
    case renamed(String)
    /// The volume says it cannot be renamed, or the system refused.
    case refused(String)
}

protocol VolumeRenaming {
    func renameVolume(at url: URL, to label: String) -> VolumeRenameAttempt
}

/// Tries `volumeNameKey` on the card's volume and re-reads the name to verify.
struct SystemVolumeRenamer: VolumeRenaming {
    func renameVolume(at url: URL, to label: String) -> VolumeRenameAttempt {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let root = CardVolumeReader.volumeRoot(of: url)
        let supports = (try? root.resourceValues(forKeys: [.volumeSupportsRenamingKey]))?.volumeSupportsRenaming
        guard supports == true else { return .refused("This card's volume cannot be renamed from this device.") }
        do {
            try (root as NSURL).setResourceValue(label, forKey: .volumeNameKey)
        } catch {
            return .refused(error.localizedDescription)
        }
        let check = URL(fileURLWithPath: root.path, isDirectory: true)
        let now = (try? check.resourceValues(forKeys: [.volumeNameKey]))?.volumeName
        guard let now, now.caseInsensitiveCompare(label) == .orderedSame else {
            return .refused(now.map { "The system accepted the new name but the card still reports \"\($0)\"." } ?? "The system accepted the new name but the card did not report a name afterwards.")
        }
        return .renamed(now)
    }
}

enum CardRenameResult: Equatable, Sendable {
    /// The card's own label was changed (and the nickname saved).
    case volumeRenamed(label: String)
    /// Only the in-app nickname was saved; `reason` says why the card itself was not renamed.
    case nicknameOnly(reason: String)
    case invalid([VolumeLabelIssue])
}

/// Saves a nickname and, when asked, also renames the card's volume.
struct CardNamer {
    var store: CardNicknameStore
    var renamer: VolumeRenaming = SystemVolumeRenamer()

    /// `renameVolume` should only be true after the user confirmed writing to the card.
    func apply(nickname: String, to record: CardRecord, volumeURL: URL?, fileSystem: CardFileSystem,
               renameVolume: Bool) -> CardRenameResult {
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .invalid([.empty]) }
        store.setNickname(trimmed, for: record.id)
        guard renameVolume else { return .nicknameOnly(reason: "Saved as a name in this app; the card itself was not changed.") }
        guard let volumeURL else { return .nicknameOnly(reason: "The card is not connected.") }
        guard let label = VolumeLabelRules.normalized(trimmed, fileSystem: fileSystem) else {
            return .nicknameOnly(reason: "This name cannot be used as a card label.")
        }
        switch renamer.renameVolume(at: volumeURL, to: label) {
        case .renamed(let actual):
            return .volumeRenamed(label: actual)
        case .refused(let reason):
            return .nicknameOnly(reason: "Saved as a name in this app. The card could not be renamed: \(reason)")
        }
    }
}
