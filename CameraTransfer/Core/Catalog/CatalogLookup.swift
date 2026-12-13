import Foundation

// Pure lookups over the camera catalog: which camera wrote a file (EXIF make/model, DCIM folder,
// extension), what the app can do with a camera today, the file types the importer should know, and
// grouping a card's files by camera.

/// A catalog brand, and the model when it is known.
struct CatalogMatch: Hashable, Sendable {
    var brandID: String
    var modelID: String?
}

/// How a file's camera was decided.
enum CatalogEvidence: String, Hashable, Sendable, Comparable {
    case exifModel
    case exifMake
    case sameFolder
    case dcimFolder
    case fileExtension

    private var rank: Int {
        switch self {
        case .exifModel: return 0
        case .exifMake: return 1
        case .sameFolder: return 2
        case .dcimFolder: return 3
        case .fileExtension: return 4
        }
    }

    static func < (lhs: CatalogEvidence, rhs: CatalogEvidence) -> Bool { lhs.rank < rhs.rank }
}

struct CatalogIdentification: Hashable, Sendable {
    var match: CatalogMatch
    var evidence: CatalogEvidence
}

/// File kinds as the catalog lists them.
enum CatalogFileKind: String, Hashable, Sendable, CaseIterable {
    case raw
    case photo
    case video
    case sidecar
}

extension CameraCatalog {
    // MARK: EXIF

    /// The brand whose EXIF Make matches (case-insensitive; "OLYMPUS IMAGING CORP." style variants included).
    func brand(forMake make: String?) -> CatalogBrand? {
        let key = CameraCatalog.normalized(make)
        guard !key.isEmpty else { return nil }
        if let exact = brands.first(where: { $0.exifMakes.contains { CameraCatalog.normalized($0) == key } }) {
            return exact
        }
        // "NIKON CORPORATION" vs "NIKON": the first word of the make.
        let firstWord = key.split(whereSeparator: { $0 == " " || $0 == "," }).first.map(String.init) ?? key
        return brands.first { brand in
            brand.exifMakes.contains { CameraCatalog.normalized($0).split(whereSeparator: { $0 == " " || $0 == "," }).first.map(String.init) == firstWord }
        }
    }

    /// The model whose EXIF Model alias matches. With a make, only that brand is searched; the model
    /// alone is accepted too (some files carry no make).
    func match(make: String?, model: String?) -> CatalogMatch? {
        let modelKey = CameraCatalog.normalized(model)
        let brand = brand(forMake: make)
        if !modelKey.isEmpty {
            let candidates = brand.map { [$0] } ?? brands
            for candidate in candidates {
                if let found = candidate.models.first(where: { $0.exifModels.contains { CameraCatalog.normalized($0) == modelKey } }) {
                    return CatalogMatch(brandID: candidate.id, modelID: found.id)
                }
            }
            // "Canon EOS R5" written as "EOS R5" (or the reverse): compare without the brand word.
            if let brand {
                let stripped = CameraCatalog.strippingBrandWord(modelKey, brand: brand)
                if let found = brand.models.first(where: { model in
                    model.exifModels.contains { CameraCatalog.strippingBrandWord(CameraCatalog.normalized($0), brand: brand) == stripped }
                }) {
                    return CatalogMatch(brandID: brand.id, modelID: found.id)
                }
            }
        }
        if let brand { return CatalogMatch(brandID: brand.id, modelID: nil) }
        return nil
    }

    private static func strippingBrandWord(_ key: String, brand: CatalogBrand) -> String {
        let words = brand.exifMakes.compactMap { normalized($0).split(separator: " ").first.map(String.init) } + [normalized(brand.name)]
        for word in words where key.hasPrefix(word + " ") {
            return String(key.dropFirst(word.count + 1))
        }
        return key
    }

    // MARK: Files and folders

    /// Brands that list a DCIM folder pattern matching `folder` (the last path component is used).
    func brands(forDCIMFolder folder: String) -> [CatalogBrand] {
        let name = (folder as NSString).lastPathComponent.uppercased()
        guard !name.isEmpty else { return [] }
        return brands.filter { brand in
            brand.files.dcimFolderPatterns.contains { pattern in
                name.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
            }
        }
    }

    /// Brands that write files with this extension ("ARW", ".arw" or a file name).
    func brands(forExtension text: String) -> [CatalogBrand] {
        let ext = CameraCatalog.extensionKey(text)
        return brands.filter { brand in
            let files = brand.files
            return (files.raw + files.photo + files.video + files.sidecars).contains(ext)
        }
    }

    /// The catalog's kind for an extension, across all brands (RAW wins over the others when brands
    /// disagree, which the data does not do today).
    func kind(ofExtension text: String) -> CatalogFileKind? {
        let ext = CameraCatalog.extensionKey(text)
        if extensions(.raw).contains(ext) { return .raw }
        if extensions(.photo).contains(ext) { return .photo }
        if extensions(.video).contains(ext) { return .video }
        if extensions(.sidecar).contains(ext) { return .sidecar }
        return nil
    }

    /// Every extension of one kind, over all brands.
    func extensions(_ kind: CatalogFileKind) -> Set<String> {
        Set(brands.flatMap { brand -> [String] in
            switch kind {
            case .raw: return brand.files.raw
            case .photo: return brand.files.photo
            case .video: return brand.files.video
            case .sidecar: return brand.files.sidecars
            }
        })
    }

    static func extensionKey(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let ext = (trimmed as NSString).pathExtension
        return (ext.isEmpty ? trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".")) : ext).lowercased()
    }

    /// Best identification of one file. EXIF wins; then the DCIM folder (if exactly one brand claims
    /// it); then a RAW extension only one brand writes.
    func identify(make: String?, model: String?, relativePath: String) -> CatalogIdentification? {
        if let match = match(make: make, model: model) {
            return CatalogIdentification(match: match, evidence: match.modelID != nil ? .exifModel : .exifMake)
        }
        let directory = (relativePath as NSString).deletingLastPathComponent
        let byFolder = brands(forDCIMFolder: directory)
        if byFolder.count == 1, let brand = byFolder.first {
            return CatalogIdentification(match: CatalogMatch(brandID: brand.id, modelID: CameraCatalog.singleModelID(brand)), evidence: .dcimFolder)
        }
        let ext = CameraCatalog.extensionKey(relativePath)
        if kind(ofExtension: ext) == .raw {
            let byExtension = brands.filter { $0.files.raw.contains(ext) }
            if byExtension.count == 1, let brand = byExtension.first {
                return CatalogIdentification(match: CatalogMatch(brandID: brand.id, modelID: nil), evidence: .fileExtension)
            }
        }
        return nil
    }

    private static func singleModelID(_ brand: CatalogBrand) -> String? {
        brand.models.count == 1 ? brand.models.first?.id : nil
    }

    // MARK: Routes and capabilities

    /// The routes that apply to one model: entries naming the model replace brand-wide entries of the
    /// same route kind.
    func routes(forModelID id: String) -> [CatalogRoute] {
        guard let found = model(id: id) else { return [] }
        let brand = found.brand, model = found.model
        let specific = brand.routes.filter { $0.models?.contains(model.id) == true }
        let specificKinds = Set(specific.map(\.route))
        let general = brand.routes.filter { $0.models == nil && !specificKinds.contains($0.route) }
        return (general + specific).sorted { lhs, rhs in
            let order = CatalogRouteKind.allCases
            return (order.firstIndex(of: lhs.route) ?? 0, lhs.status.sortRank) < (order.firstIndex(of: rhs.route) ?? 0, rhs.status.sortRank)
        }
    }

    /// "What can this app do with this camera today", in plain sentences.
    func capabilitySummary(forModelID id: String) -> String {
        guard let found = model(id: id) else { return "This camera is not in the app's catalog yet." }
        let brand = found.brand, model = found.model
        let routes = routes(forModelID: id)
        let name = CameraCatalog.displayName(brand: brand, model: model)
        var lines: [String] = []
        let supported = routes.filter { $0.status == .supportedInApp }
        let supportedKinds = CameraCatalog.uniqueLabels(supported.map(\.route))
        if supportedKinds.isEmpty {
            lines.append("\(name): the app has no route to this camera yet.")
        } else {
            lines.append("\(name): this app can import from it by \(CameraCatalog.listText(supportedKinds)), and cull its photos on the device.")
        }
        let wireless = supported.filter { $0.route == .wifiAPI || $0.route == .bluetooth || $0.route == .ftpPush }
        for route in wireless {
            var text = "\(route.route.label.prefix(1).uppercased() + route.route.label.dropFirst()): \(route.family)"
            if let notes = route.notes, !notes.isEmpty { text += " (\(notes))" }
            lines.append(text + ".")
        }
        let documented = routes.filter { $0.status == .protocolDocumented }
        if !documented.isEmpty {
            lines.append("Officially documented but not built into the app yet: " + documented.map(\.family).joined(separator: "; ") + ".")
        }
        let community = routes.filter { $0.status == .communityReverseEngineered }
        if !community.isEmpty {
            lines.append("Known from community projects, not built into the app yet: " + community.map(\.family).joined(separator: "; ") + ".")
        }
        if let tested = model.testedFirmware {
            lines.append("Last tested with firmware \(tested.version).")
        }
        return lines.joined(separator: "\n")
    }

    /// "Ricoh GR IV", "Sony Alpha 7CR": the brand's short name and the model name, without repeating it.
    static func displayName(brand: CatalogBrand, model: CatalogModel) -> String {
        if brand.id == "omsystem" { return model.name.hasPrefix("OM-") || model.name.hasPrefix("TG-") ? "OM System \(model.name)" : "Olympus \(model.name)" }
        if brand.id == "ricoh", model.name.hasPrefix("PENTAX") { return model.name }
        let brandWord = brand.name.split(separator: " ").first.map(String.init) ?? brand.name
        if model.name.uppercased().hasPrefix(brandWord.uppercased()) { return model.name }
        return brandWord + " " + model.name
    }

    private static func uniqueLabels(_ kinds: [CatalogRouteKind]) -> [String] {
        var seen: [String] = []
        for kind in kinds where !seen.contains(kind.label) { seen.append(kind.label) }
        return seen
    }

    static func listText(_ items: [String]) -> String {
        switch items.count {
        case 0: return ""
        case 1: return items[0]
        case 2: return "\(items[0]) or \(items[1])"
        default: return items.dropLast().joined(separator: ", ") + " or " + (items.last ?? "")
        }
    }
}

private extension CatalogRouteStatus {
    var sortRank: Int {
        switch self {
        case .supportedInApp: return 0
        case .protocolDocumented: return 1
        case .communityReverseEngineered: return 2
        case .unknown: return 3
        }
    }
}

// MARK: - Importer file types

/// One extension the catalog lists whose handling by the importer differs.
struct CatalogExtensionGap: Hashable, Sendable {
    var ext: String
    /// What the catalog says it is.
    var catalogKind: CatalogFileKind
    /// What the importer makes of it today; nil = not recognised (ignored as "other").
    var importerKind: CatalogFileKind?
    var brandIDs: [String]

    var description: String {
        let importer = importerKind.map(\.rawValue) ?? "not recognised"
        return ".\(ext): \(catalogKind.rawValue) for \(brandIDs.joined(separator: ", ")); importer: \(importer)"
    }
}

extension CameraCatalog {
    /// Compares the catalog's extension lists with the importer's sets (passed in so the comparison
    /// stays pure). HEIF variants count as photos in both.
    func extensionGaps(photo: Set<String>, raw: Set<String>, video: Set<String>, sidecar: Set<String>) -> [CatalogExtensionGap] {
        func importerKind(_ ext: String) -> CatalogFileKind? {
            if photo.contains(ext) { return .photo }
            if raw.contains(ext) { return .raw }
            if video.contains(ext) { return .video }
            if sidecar.contains(ext) { return .sidecar }
            return nil
        }
        var gaps: [CatalogExtensionGap] = []
        for kind in CatalogFileKind.allCases {
            for ext in extensions(kind).sorted() {
                let current = importerKind(ext)
                guard current != kind else { continue }
                // A sidecar the importer does not know is still ignored, as intended: report it anyway
                // so the list can be completed, but only when it is not classified as media.
                let owners = brands.filter { brand in
                    switch kind {
                    case .raw: return brand.files.raw.contains(ext)
                    case .photo: return brand.files.photo.contains(ext)
                    case .video: return brand.files.video.contains(ext)
                    case .sidecar: return brand.files.sidecars.contains(ext)
                    }
                }.map(\.id)
                gaps.append(CatalogExtensionGap(ext: ext, catalogKind: kind, importerKind: current, brandIDs: owners))
            }
        }
        return gaps
    }

    /// The same comparison against the importer as it is today (`CardFileKind` and `RawPairing`).
    func extensionGapsInCurrentImporter() -> [CatalogExtensionGap] {
        extensionGaps(photo: CardFileKind.photoExtensions, raw: RawPairing.rawExtensions,
                      video: CardFileKind.videoExtensions, sidecar: CardFileKind.sidecarExtensions)
    }
}

// MARK: - Grouping a card by camera

/// What grouping needs to know about one file.
struct CatalogFileInfo: Hashable, Sendable {
    var relativePath: String
    var make: String?
    var model: String?

    init(relativePath: String, make: String? = nil, model: String? = nil) {
        self.relativePath = relativePath
        self.make = make
        self.model = model
    }
}

struct CatalogCameraGroup: Hashable, Sendable {
    /// nil = files no camera could be decided for.
    var match: CatalogMatch?
    /// The weakest evidence used for a file of this group.
    var evidence: CatalogEvidence?
    var title: String
    var relativePaths: [String]
}

extension CameraCatalog {
    /// Groups a card's files by camera. Files without EXIF inherit the camera that EXIF identified for
    /// other files in the same folder (cameras write one folder each); then the DCIM folder and RAW
    /// extension rules apply. Groups are ordered by size (largest first), unknown last.
    func groupByCamera(_ files: [CatalogFileInfo]) -> [CatalogCameraGroup] {
        var identified: [String: CatalogIdentification] = [:]
        var folderModels: [String: Set<CatalogMatch>] = [:]
        for file in files {
            if let id = identify(make: file.make, model: file.model, relativePath: file.relativePath),
               id.evidence == .exifModel || id.evidence == .exifMake {
                identified[file.relativePath] = id
                folderModels[CameraCatalog.folderKey(file.relativePath), default: []].insert(id.match)
            }
        }
        for file in files where identified[file.relativePath] == nil {
            let folder = CameraCatalog.folderKey(file.relativePath)
            if let matches = folderModels[folder], matches.count == 1, let only = matches.first {
                identified[file.relativePath] = CatalogIdentification(match: only, evidence: .sameFolder)
            } else if let id = identify(make: file.make, model: file.model, relativePath: file.relativePath) {
                identified[file.relativePath] = id
            }
        }
        var order: [CatalogMatch?] = []
        var paths: [CatalogMatch?: [String]] = [:]
        var weakest: [CatalogMatch?: CatalogEvidence] = [:]
        for file in files {
            let id = identified[file.relativePath]
            let key = id?.match
            if paths[key] == nil { order.append(key) }
            paths[key, default: []].append(file.relativePath)
            if let evidence = id?.evidence {
                weakest[key] = max(weakest[key] ?? evidence, evidence)
            }
        }
        let groups = order.map { key in
            CatalogCameraGroup(match: key, evidence: weakest[key], title: title(for: key), relativePaths: paths[key] ?? [])
        }
        return groups.enumerated().sorted { lhs, rhs in
            if (lhs.element.match == nil) != (rhs.element.match == nil) { return rhs.element.match == nil }
            if lhs.element.relativePaths.count != rhs.element.relativePaths.count {
                return lhs.element.relativePaths.count > rhs.element.relativePaths.count
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    func title(for match: CatalogMatch?) -> String {
        guard let match, let brand = brand(id: match.brandID) else { return "Unknown camera" }
        if let modelID = match.modelID, let model = brand.models.first(where: { $0.id == modelID }) {
            return CameraCatalog.displayName(brand: brand, model: model)
        }
        return "\(brand.name) (model unknown)"
    }

    private static func folderKey(_ relativePath: String) -> String {
        (relativePath as NSString).deletingLastPathComponent.uppercased()
    }
}

// MARK: - RAW + JPEG pairing

/// One shot on a card: its RAW files and its JPEG / HEIF renditions, keyed by the shared stem.
struct CatalogShot: Hashable, Sendable {
    var stem: String
    var raws: [String]
    var renditions: [String]
    var videos: [String]
    var sidecars: [String]

    /// The RAW to keep when there are several (OM System: the .ORF before the .ORI).
    var preferredRAW: String? {
        raws.sorted { (RawPairing.rawPriority($0), $0) < (RawPairing.rawPriority($1), $1) }.first
    }
}

extension CameraCatalog {
    /// Groups file names into shots with the catalog's "same-stem" rule (folder + stem, so the same
    /// counter in two folders stays apart). Files whose extension the catalog does not list are left out.
    func shots(_ relativePaths: [String]) -> [CatalogShot] {
        var order: [String] = []
        var shots: [String: CatalogShot] = [:]
        for path in relativePaths {
            guard let kind = kind(ofExtension: path) else { continue }
            let folder = (path as NSString).deletingLastPathComponent.uppercased()
            let stem = RawPairing.stem(of: path)
            let key = folder + "/" + stem
            if shots[key] == nil {
                order.append(key)
                shots[key] = CatalogShot(stem: stem, raws: [], renditions: [], videos: [], sidecars: [])
            }
            switch kind {
            case .raw: shots[key]?.raws.append(path)
            case .photo: shots[key]?.renditions.append(path)
            case .video: shots[key]?.videos.append(path)
            case .sidecar: shots[key]?.sidecars.append(path)
            }
        }
        return order.compactMap { shots[$0] }
    }
}
