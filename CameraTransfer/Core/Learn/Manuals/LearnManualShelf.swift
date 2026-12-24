import Foundation

// The manual shelf: one place per camera the app has a guide for, with the manual's official title to
// search for on the maker's support site when it is not added yet. Titles were checked on the makers'
// support and manual pages on 24 December 2026. No addresses here: the app never goes online.

struct LearnManualShelfItem: Identifiable, Equatable, Sendable {
    /// The camera guide id ("om-3").
    var id: String
    /// "OM System OM-3".
    var cameraName: String
    var shortName: String
    /// The maker, as its support site names itself.
    var maker: String
    /// The title to search for ("OM-3 Instruction Manual").
    var officialTitle: String
    /// One plain line on which file to choose when the maker offers more than one.
    var hint: String
    /// The camera to assign a manual to.
    var camera: LearnCamera
    /// The user's manual for this camera, if added (newest first when several).
    var manual: LearnManual?
    var isSearchable: Bool

    /// "Manual added, 412 pages" or "No manual yet".
    var status: String {
        guard let manual else { return "No manual yet" }
        let pages = manual.pageCount == 1 ? "1 page" : "\(manual.pageCount.formatted()) pages"
        return isSearchable ? "Manual added, \(pages)" : "Manual added, \(pages), making it searchable"
    }

    /// "OM-3: manual added, 412 pages".
    var accessibilitySummary: String {
        "\(shortName): \(status.prefix(1).lowercased() + status.dropFirst())"
    }
}

enum LearnManualShelf {
    struct Entry: Sendable {
        var guideID: String
        var maker: String
        var title: String
        var hint: String
        /// EXIF make and model, for a camera key that matches the photos' own.
        var make: String
        var model: String
        var name: String
        var shortName: String
        var family: LearnCameraFamily
    }

    /// The cameras with guides, in the guides' order.
    static let entries: [Entry] = [
        Entry(guideID: "om-3", maker: "OM System", title: "OM-3 Instruction Manual",
              hint: "Choose the full instruction manual PDF, not the short basic manual that comes in the box.",
              make: "OM Digital Solutions", model: "OM-3", name: "OM System OM-3", shortName: "OM-3", family: .omSystem),
        Entry(guideID: "om-5", maker: "OM System", title: "OM-5 Instruction Manual",
              hint: "The OM-5 Mark II has its own manual: pick the one for your body.",
              make: "OM Digital Solutions", model: "OM-5", name: "OM System OM-5", shortName: "OM-5", family: .omSystem),
        Entry(guideID: "gr-iv", maker: "Ricoh Imaging", title: "RICOH GR IV Operating Manual",
              hint: "Features added by later firmware may be described in the maker's firmware notes, not in the manual.",
              make: "RICOH IMAGING COMPANY, LTD.", model: "RICOH GR IV", name: "Ricoh GR IV", shortName: "GR IV", family: .ricohGR),
        Entry(guideID: "osmo-action-6", maker: "DJI", title: "Osmo Action 6 User Manual",
              hint: "Pick the one for the Osmo Action 6, not for an earlier Osmo Action.",
              make: "DJI", model: "Osmo Action 6", name: "DJI Osmo Action 6", shortName: "Osmo Action 6", family: .dji),
        Entry(guideID: "a7cr", maker: "Sony", title: "ILCE-7CR Help Guide",
              hint: "Sony's full manual is the Help Guide: choose its PDF version, not the Startup Guide.",
              make: "SONY", model: "ILCE-7CR", name: "Sony Alpha 7CR", shortName: "A7CR", family: .sony),
    ]

    static func camera(for entry: Entry) -> LearnCamera {
        LearnCamera(key: "\(entry.make.uppercased())|\(entry.model.uppercased())", name: entry.name, family: entry.family)
    }

    /// The five places, each with the user's manual if added.
    static func items(manuals: [LearnManual], isSearchable: (LearnManual) -> Bool,
                      guides: CameraGuideLibrary = .shared) -> [LearnManualShelfItem] {
        let newestFirst = manuals.sorted { $0.added > $1.added }
        return entries.map { entry in
            let camera = camera(for: entry)
            let manual = newestFirst.first { guideID(of: $0, guides: guides) == entry.guideID }
            return LearnManualShelfItem(id: entry.guideID, cameraName: entry.name, shortName: entry.shortName,
                                        maker: entry.maker, officialTitle: entry.title, hint: entry.hint,
                                        camera: camera, manual: manual, isSearchable: manual.map(isSearchable) ?? false)
        }
    }

    /// The guide a manual's camera has, if any ("om-3").
    static func guideID(of manual: LearnManual, guides: CameraGuideLibrary = .shared) -> String? {
        guard let key = manual.cameraKey else { return nil }
        let model = key.split(separator: "|", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        if let guide = guides.guide(forModel: model) { return guide.id }
        // Without the bundled guides (tests): the shelf's own models.
        let normalized = CameraGuide.normalized(model)
        return entries.first { CameraGuide.normalized($0.model) == normalized }?.guideID
    }

    /// Manuals that are for none of the five cameras.
    static func others(manuals: [LearnManual], guides: CameraGuideLibrary = .shared) -> [LearnManual] {
        let shelved = Set(items(manuals: manuals, isSearchable: { _ in true }, guides: guides).compactMap(\.manual?.id))
        return manuals.filter { !shelved.contains($0.id) }
    }

    /// Detection candidates for the five cameras, with the names their manuals use on the cover.
    static func candidates() -> [LearnManualCandidate] {
        entries.map { entry in
            var names = [entry.name, entry.shortName, entry.model]
            switch entry.guideID {
            case "a7cr": names += ["ILCE-7CR", "Alpha 7CR", "a7CR"]
            case "gr-iv": names += ["GR IV", "GRIV"]
            case "osmo-action-6": names += ["Osmo Action 6", "OSMO ACTION 6"]
            default: break
            }
            return LearnManualCandidate(camera: camera(for: entry), names: names)
        }
    }
}
