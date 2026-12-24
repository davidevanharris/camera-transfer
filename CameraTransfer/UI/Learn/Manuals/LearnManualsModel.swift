import SwiftUI
import Observation

/// The Manuals screen's state: the manuals, adding several at once, search across all of them.
@MainActor
@Observable
final class LearnManualsModel {
    /// What happened to one picked file.
    struct AddResult: Identifiable, Equatable {
        enum Outcome: Equatable {
            /// Added, and assigned to the camera found in it (nil: none found).
            case added(LearnManual, suggestion: LearnCamera?)
            case failed(String)
        }

        var id = UUID()
        var fileName: String
        var outcome: Outcome
    }

    private(set) var manuals: [LearnManual] = []
    private(set) var isAdding = false
    /// The results of the last add, for the review sheet.
    var addResults: [AddResult]?
    private(set) var totalSize: Int64 = 0

    let library: LearnManualLibrary
    let center: LearnManualIndexCenter
    /// Cameras from your photos (Learn's profile), offered first when choosing a manual's camera.
    var yourCameras: [LearnCamera]
    /// Sample mode: nothing is indexed or written in the background.
    let isSample: Bool

    init(library: LearnManualLibrary = .shared, center: LearnManualIndexCenter? = nil,
         yourCameras: [LearnCamera] = [], isSample: Bool = false) {
        self.library = library
        self.center = center ?? .shared
        self.yourCameras = yourCameras
        self.isSample = isSample
    }

    func load() {
        manuals = library.manuals().sorted { $0.added > $1.added }
        totalSize = library.totalSize()
        center.ensureIndexed(manuals, library: library)
    }

    /// Clears what an earlier add or index build left half done. Run once when the screen first opens.
    func tidy() {
        guard !isSample else { return }
        Task.detached(priority: .background) { [library] in library.removeLeftovers() }
    }

    var shelf: [LearnManualShelfItem] {
        LearnManualShelf.items(manuals: manuals, isSearchable: { self.center.isReady($0, library: self.library) })
    }

    var otherManuals: [LearnManual] { LearnManualShelf.others(manuals: manuals) }

    /// The cameras to choose from for a manual: yours, then the five with guides, then the manual's own.
    func cameraChoices(including camera: LearnCamera? = nil) -> [LearnCamera] {
        var list: [LearnCamera] = []
        func add(_ candidate: LearnCamera) {
            let key = CameraGuide.normalized(candidate.key)
            guard !list.contains(where: { CameraGuide.normalized($0.key) == key || $0.name == candidate.name }) else { return }
            list.append(candidate)
        }
        yourCameras.forEach(add)
        LearnManualShelf.entries.map(LearnManualShelf.camera(for:)).forEach(add)
        if let camera { add(camera) }
        return list
    }

    // MARK: Adding

    /// Adds every picked PDF, one after the other, off the main thread; each is given the camera found in
    /// it (you can change it in the review). Then shows what happened to each file.
    func add(_ urls: [URL]) {
        guard !urls.isEmpty, !isAdding else { return }
        isAdding = true
        let library = library
        let cameras = yourCameras
        Task {
            var results: [AddResult] = []
            for url in urls {
                let name = url.lastPathComponent
                let outcome: AddResult.Outcome = await Task.detached(priority: .userInitiated) {
                    do {
                        let added = try library.add(from: url, yourCameras: cameras)
                        if let suggestion = added.suggestion { library.assign(added.manual.id, to: suggestion) }
                        let manual = library.manual(added.manual.id) ?? added.manual
                        return .added(manual, suggestion: added.suggestion)
                    } catch {
                        return .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
                    }
                }.value
                results.append(AddResult(fileName: name, outcome: outcome))
            }
            isAdding = false
            load()
            addResults = results
        }
    }

    func assign(_ manual: LearnManual, to camera: LearnCamera?) {
        library.assign(manual.id, to: camera)
        load()
        if var results = addResults {
            for index in results.indices {
                if case .added(let added, let suggestion) = results[index].outcome, added.id == manual.id {
                    results[index].outcome = .added(library.manual(manual.id) ?? added, suggestion: suggestion)
                }
            }
            addResults = results
        }
    }

    func rename(_ manual: LearnManual, to title: String) {
        library.rename(manual.id, to: title)
        load()
    }

    /// Removes the app's copy of the manual and its index.
    func remove(_ manual: LearnManual) {
        center.forget(manual.id)
        library.remove(manual.id)
        load()
    }

    // MARK: Search

    /// Every searchable manual's pages with `query`, grouped by manual.
    func search(_ query: String) async -> [LearnManualHitGroup] {
        let ready = manuals.filter { center.isReady($0, library: library) }
        let store = library.indexStore
        return await Task.detached(priority: .userInitiated) {
            LearnManualIndexSearch.searchAll(query, manuals: ready, store: store)
        }.value
    }

    /// Manuals still being made searchable (left out of search for now).
    var notYetSearchable: [LearnManual] {
        manuals.filter { !center.isReady($0, library: library) }
    }

    static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
