import Foundation

// Undo, redo and history as recipe snapshots, named versions, and copying edits between photos.

/// One step of the history: the recipe after the change and what the change was.
struct PhotoEditHistoryEntry: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var label: String
    var document: PhotoEditDocument
    var date: Date

    init(id: UUID = UUID(), label: String, document: PhotoEditDocument, date: Date = Date()) {
        self.id = id
        self.label = label
        self.document = document
        self.date = date
    }
}

/// Unlimited undo and redo. Entry 0 is the state the photo was opened in; `index` is the current
/// entry. Committing after an undo drops the redo branch, as in every editor. Snapshots are small
/// (a recipe), so the whole list is kept; `persistedTail` bounds only what is written to disk.
struct PhotoEditHistory: Codable, Hashable, Sendable {
    private(set) var entries: [PhotoEditHistoryEntry]
    private(set) var index: Int

    /// History entries written to disk with the edit.
    static let persistedTail = 200
    /// At most this much recipe (see `PhotoEditDocument.storageWeight`) is written to disk with the
    /// history, so many brush strokes never make each save slow and large.
    static let persistedWeight = 60_000

    init(initial: PhotoEditDocument, label: String = "Opened") {
        entries = [PhotoEditHistoryEntry(label: label, document: initial)]
        index = 0
    }

    var current: PhotoEditDocument { entries[index].document }
    var canUndo: Bool { index > 0 }
    var canRedo: Bool { index < entries.count - 1 }

    /// What Undo would undo ("Undo Exposure").
    var undoLabel: String? { canUndo ? entries[index].label : nil }
    var redoLabel: String? { canRedo ? entries[index + 1].label : nil }

    /// Records a new state. Returns false (and records nothing) when it equals the current one.
    @discardableResult
    mutating func commit(_ document: PhotoEditDocument, label: String, date: Date = Date()) -> Bool {
        guard !document.sameEdit(as: current) else { return false }
        if canRedo { entries.removeSubrange((index + 1)...) }
        entries.append(PhotoEditHistoryEntry(label: label, document: document, date: date))
        index = entries.count - 1
        return true
    }

    @discardableResult
    mutating func undo() -> PhotoEditDocument? {
        guard canUndo else { return nil }
        index -= 1
        return current
    }

    @discardableResult
    mutating func redo() -> PhotoEditDocument? {
        guard canRedo else { return nil }
        index += 1
        return current
    }

    /// Jumps to an entry of the history list (redo stays available).
    @discardableResult
    mutating func jump(to id: UUID) -> PhotoEditDocument? {
        guard let target = entries.firstIndex(where: { $0.id == id }) else { return nil }
        index = target
        return current
    }

    /// The tail kept on disk: at most `persistedTail` entries and `persistedWeight` of recipe,
    /// the current entry always included.
    func trimmedForStorage() -> PhotoEditHistory {
        var start = 0
        var end = entries.count
        if entries.count > PhotoEditHistory.persistedTail {
            // A window of `persistedTail` entries that contains the current one, as late as possible.
            start = max(0, min(entries.count - PhotoEditHistory.persistedTail, index))
            end = start + PhotoEditHistory.persistedTail
        }
        // Then by weight: the oldest steps go first, then the furthest redo steps.
        var weight = entries[start..<end].reduce(0) { $0 + $1.document.storageWeight }
        while weight > PhotoEditHistory.persistedWeight && start < index {
            weight -= entries[start].document.storageWeight
            start += 1
        }
        while weight > PhotoEditHistory.persistedWeight && end - 1 > index {
            end -= 1
            weight -= entries[end].document.storageWeight
        }
        guard start > 0 || end < entries.count else { return self }
        var copy = self
        copy.entries = Array(entries[start..<end])
        copy.index = index - start
        return copy
    }

    enum CodingKeys: String, CodingKey { case entries, index }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let entries = try c.decode([PhotoEditHistoryEntry].self, forKey: .entries)
        guard !entries.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .entries, in: c, debugDescription: "empty history")
        }
        self.entries = entries
        index = min(max(try c.decodeIfPresent(Int.self, forKey: .index) ?? entries.count - 1, 0), entries.count - 1)
    }
}

/// A version the user named ("Warm", "Square for Instagram"). Restoring one is a normal, undoable
/// step.
struct PhotoEditNamedVersion: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var document: PhotoEditDocument
    var created: Date

    init(id: UUID = UUID(), name: String, document: PhotoEditDocument, created: Date = Date()) {
        self.id = id
        self.name = name
        self.document = document
        self.created = created
    }
}

/// Copying, pasting and syncing edits.
enum PhotoEditSync {
    /// What "Copy Edits" offers by default: everything that does not depend on the photo's own
    /// content or framing. Crop, masks, retouching and layers are opt-in.
    static let defaultSections: Set<PhotoEditSection> = [.rawDevelop, .light, .color, .curve, .hsl, .grading, .blackWhite, .levels, .detail, .effects, .optics]

    /// Sections a user can choose from.
    static let choosable: [PhotoEditSection] = [.rawDevelop, .light, .color, .curve, .hsl, .grading, .blackWhite, .levels, .detail, .effects, .optics, .geometry, .local, .retouch, .layers]

    /// `target` with the chosen sections taken from `source`. Sections not chosen stay as they are.
    /// White balance in RAW develop is copied only between RAW originals (`bothRAW`), because a
    /// Kelvin value means nothing to a JPEG. A target that is not RAW gets no RAW develop at all
    /// (`targetIsRAW` false): the renderer ignores it there, and it would only mark the photo as edited.
    static func apply(_ source: PhotoEditDocument, to target: PhotoEditDocument, sections: Set<PhotoEditSection>,
                      bothRAW: Bool = true, targetIsRAW: Bool = true) -> PhotoEditDocument {
        var result = target
        if sections.contains(.rawDevelop), targetIsRAW {
            var develop = source.develop
            if !bothRAW {
                develop.temperature = target.develop.temperature
                develop.tint = target.develop.tint
            }
            result.develop = develop
        }
        result.groups[0].copy(sections, from: source.groups[0])
        if sections.contains(.geometry) {
            result.geometry = source.geometry
        }
        if sections.contains(.local) {
            // Local groups are replaced as a whole (with new ids, so the two photos stay independent).
            let locals = source.groups.dropFirst().map { group -> PhotoEditAdjustmentGroup in
                var copy = group
                copy.id = UUID()
                return copy
            }
            result.groups = [result.groups[0]] + locals
        }
        if sections.contains(.retouch) {
            result.retouch = source.retouch.map { var op = $0; op.id = UUID(); return op }
        }
        if sections.contains(.layers) {
            result.layers = source.layers.map { var layer = $0; layer.id = UUID(); return layer }
        }
        return result
    }

    /// The sections in which `document` changes something (for the copy sheet's defaults).
    static func editedSections(_ document: PhotoEditDocument) -> Set<PhotoEditSection> {
        var sections: Set<PhotoEditSection> = []
        if !document.develop.isDefault { sections.insert(.rawDevelop) }
        for section in PhotoEditSection.valueSections where !document.groups[0].isIdentity(in: section) {
            sections.insert(section)
        }
        if !document.geometry.isIdentity { sections.insert(.geometry) }
        if document.groups.count > 1 { sections.insert(.local) }
        if !document.retouch.isEmpty { sections.insert(.retouch) }
        if !document.layers.isEmpty { sections.insert(.layers) }
        return sections
    }
}

/// A saved look: a recipe and the sections it applies.
struct PhotoEditPreset: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var document: PhotoEditDocument
    var sections: Set<PhotoEditSection>
    var isBuiltIn: Bool

    init(id: UUID = UUID(), name: String, document: PhotoEditDocument, sections: Set<PhotoEditSection>, isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.document = document
        self.sections = sections
        self.isBuiltIn = isBuiltIn
    }

    func apply(to target: PhotoEditDocument, bothRAW: Bool, targetIsRAW: Bool = true) -> PhotoEditDocument {
        PhotoEditSync.apply(document, to: target, sections: sections, bothRAW: bothRAW, targetIsRAW: targetIsRAW)
    }

    /// A few starting points that ship with the app. Each is only a recipe.
    static let builtIn: [PhotoEditPreset] = {
        func make(_ name: String, _ id: String, _ sections: Set<PhotoEditSection>, _ edit: (inout PhotoEditAdjustmentGroup) -> Void) -> PhotoEditPreset {
            var group = PhotoEditAdjustmentGroup()
            edit(&group)
            return PhotoEditPreset(id: UUID(uuidString: id) ?? UUID(), name: name,
                                   document: PhotoEditDocument(groups: [group]), sections: sections, isBuiltIn: true)
        }
        return [
            make("Natural Pop", "6E1F0000-0000-4000-8000-000000000001", [.light, .color]) { g in
                g[.contrast] = 12; g[.shadows] = 15; g[.highlights] = -15; g[.vibrance] = 20
            },
            make("Warm Evening", "6E1F0000-0000-4000-8000-000000000002", [.light, .color, .grading]) { g in
                g[.temperature] = 18; g[.vibrance] = 10; g[.gradeHue(.highlights)] = 40; g[.gradeSaturation(.highlights)] = 20
                g[.gradeHue(.shadows)] = 210; g[.gradeSaturation(.shadows)] = 12
            },
            make("Matte Film", "6E1F0000-0000-4000-8000-000000000003", [.light, .curve, .color]) { g in
                g[.contrast] = -10; g[.saturation] = -12
                g.curves.rgb = PhotoEditCurve(points: [PhotoEditCurvePoint(0, 0.08), PhotoEditCurvePoint(0.5, 0.5), PhotoEditCurvePoint(1, 0.95)])
            },
            make("Classic Mono", "6E1F0000-0000-4000-8000-000000000004", [.blackWhite, .light]) { g in
                g[.monochrome] = 1; g[.contrast] = 20; g[.bwMix(.red)] = 15; g[.bwMix(.blue)] = -20
            },
            make("High-Key Mono", "6E1F0000-0000-4000-8000-000000000005", [.blackWhite, .light]) { g in
                g[.monochrome] = 1; g[.exposure] = 0.5; g[.contrast] = -15; g[.blacks] = 20
            }
        ]
    }()
}
