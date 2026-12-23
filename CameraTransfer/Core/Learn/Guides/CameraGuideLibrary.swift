import Foundation

/// The bundled camera guides, loaded once.
struct CameraGuideLibrary: Sendable {
    /// File names start with this ("CameraGuide-om-3.json").
    static let filePrefix = "CameraGuide-"
    /// Display order of the guides (others follow by name).
    static let order = ["om-3", "om-5", "gr-iv", "osmo-action-6", "a7cr"]

    let guides: [CameraGuide]

    static let shared = CameraGuideLibrary.bundled()

    init(guides: [CameraGuide]) {
        self.guides = guides.sorted { lhs, rhs in
            let l = Self.order.firstIndex(of: lhs.id) ?? Int.max
            let r = Self.order.firstIndex(of: rhs.id) ?? Int.max
            return l == r ? lhs.camera < rhs.camera : l < r
        }
    }

    /// Every CameraGuide-*.json in the bundle. A file that does not decode, or has another schema
    /// version, is left out (the unit tests make sure none does).
    static func bundled(_ bundle: Bundle = .main) -> CameraGuideLibrary {
        let urls = (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            + (bundle.urls(forResourcesWithExtension: "json", subdirectory: "Guides") ?? [])
        var seen = Set<String>()
        var guides: [CameraGuide] = []
        for url in urls where url.lastPathComponent.hasPrefix(filePrefix) && seen.insert(url.lastPathComponent).inserted {
            guard let data = try? Data(contentsOf: url), let guide = try? decode(data) else { continue }
            guides.append(guide)
        }
        return CameraGuideLibrary(guides: guides)
    }

    enum LoadError: Error, Equatable {
        case unsupportedVersion(Int)
    }

    static func decode(_ data: Data) throws -> CameraGuide {
        let guide = try JSONDecoder().decode(CameraGuide.self, from: data)
        guard guide.schemaVersion == CameraGuide.schemaVersion else { throw LoadError.unsupportedVersion(guide.schemaVersion) }
        return guide
    }

    func guide(id: String) -> CameraGuide? { guides.first { $0.id == id } }

    /// The guide for an EXIF model name, if there is one.
    func guide(forModel model: String) -> CameraGuide? { guides.first { $0.matches(model: model) } }

    /// The guide for a camera Learn knows ("OM DIGITAL SOLUTIONS|OM-3").
    func guide(for camera: LearnCamera) -> CameraGuide? {
        let model = camera.key.split(separator: "|", omittingEmptySubsequences: false).dropFirst().first.map(String.init) ?? ""
        return guide(forModel: model)
    }

    /// The guide for one of the app's cameras.
    func guide(for camera: CameraModel) -> CameraGuide? {
        switch camera {
        case .olympus: return guide(id: "om-3")
        case .om5: return guide(id: "om-5")
        case .ricoh: return guide(id: "gr-iv")
        case .djiAction6: return guide(id: "osmo-action-6")
        case .sony: return guide(id: "a7cr")
        }
    }

    /// The setup a Learn tip points to: the situation in that camera's guide that lists the tip's rule.
    func setup(forRule ruleID: String, camera: LearnCamera) -> (guide: CameraGuide, situation: CameraGuideSituation)? {
        guard let guide = guide(for: camera),
              let situation = guide.situations.first(where: { $0.learnRules.contains(ruleID) }) else { return nil }
        return (guide, situation)
    }

    /// The setup for one of Learn's drills (its situation name, such as "perched-birds"), on this camera:
    /// a setup named like the drill ("perched-small-birds") first, among those linked to the drill's rules and
    /// then among all; otherwise the first setup linked to one of its rules. Generic words ("birds", "light")
    /// do not count as a match.
    func setup(forDrillSituation situation: String, cameraKey: String) -> (guide: CameraGuide, situation: CameraGuideSituation)? {
        guard let drill = LearnCoach.drills.first(where: { $0.situation == situation }) else { return nil }
        let camera = LearnCamera(key: cameraKey, name: "", family: .other)
        guard let guide = guide(for: camera) else { return nil }
        let words = Set(situation.split(separator: "-").map(String.init).filter { $0.count >= 4 && !["birds", "light"].contains($0) })
        func named(_ candidate: CameraGuideSituation) -> Bool {
            !words.isDisjoint(with: candidate.id.split(separator: "-").map(String.init))
        }
        let linked = drill.rules.sorted().compactMap { setup(forRule: $0, camera: camera)?.situation }
        guard let chosen = linked.first(where: named) ?? guide.situations.first(where: named) ?? linked.first else { return nil }
        return (guide, chosen)
    }

    /// Lets Learn's weekly focus card name the matching setup ("Setup in the OM-3 guide: Small perched birds, C1").
    static func installLearnHook(_ library: CameraGuideLibrary = .shared) {
        LearnGuideHook.setupTitle = { cameraKey, situation in
            guard let match = library.setup(forDrillSituation: situation, cameraKey: cameraKey) else { return nil }
            let slot = match.situation.slot.isEmpty ? "" : ", \(match.situation.slot)"
            return "Setup in the \(match.guide.shortName) guide: \(match.situation.title)\(slot)"
        }
    }
}
