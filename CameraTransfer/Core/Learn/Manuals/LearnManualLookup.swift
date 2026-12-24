import Foundation

// "Look it up in the manual": the API other parts of Learn call to point from advice to a page of the
// user's own copy of a camera's manual.
//
//     if let match = LearnManualLookup.page(cameraKey: "om-3", phrase: "Pro Capture") {
//         // Open LearnManualReader(manual: match.manual, library: .shared, search: "Pro Capture",
//         //                        startPage: match.page)
//     }
//
// It reads only the manual's small text index (made when the manual was added), never the PDF, so it is
// quick; it does file reads, so call it off the main thread for long lists (`pageAsync`). It returns nil when
// the user has not added that camera's manual, its index is not made yet, or the phrase is not in it.

/// The page found for a phrase.
struct LearnManualPageMatch: Equatable, Sendable {
    var manual: LearnManual
    /// 0-based page index.
    var page: Int
    /// The text around the phrase on that page, the phrase marked (nil when only the contents list names it).
    var snippet: LearnManualSnippet?
    /// True when the phrase itself is on the page; false when only all of its words are.
    var exact: Bool

    /// "Page 112" (the page number people see in the reader: 1-based).
    var pageLabel: String { "Page \(page + 1)" }
}

enum LearnManualLookup {
    /// The best page for `phrase` in the user's own manual of a camera.
    ///
    /// - Parameter cameraKey: any of: a Learn camera key ("OM DIGITAL SOLUTIONS|OM-3"), a camera guide id
    ///   ("om-3"), or a model name ("OM-3", "ILCE-7CR").
    /// - Parameter phrase: a setting or feature name as the manual writes it ("Pro Capture"). Case, accents,
    ///   hyphens and line breaks do not matter.
    static func page(cameraKey: String, phrase: String, library: LearnManualLibrary = .shared,
                     guides: CameraGuideLibrary = .shared) -> LearnManualPageMatch? {
        let store = library.indexStore
        for manual in manuals(forCameraKey: cameraKey, library: library, guides: guides) where store.isReady(manual.id) {
            if let best = LearnManualIndexSearch.bestPage(for: phrase, in: manual.id, store: store) {
                return LearnManualPageMatch(manual: manual, page: best.page, snippet: best.snippet, exact: best.exact)
            }
        }
        return nil
    }

    /// `page(cameraKey:phrase:)` off the main thread.
    static func pageAsync(cameraKey: String, phrase: String, library: LearnManualLibrary = .shared,
                          guides: CameraGuideLibrary = .shared) async -> LearnManualPageMatch? {
        await Task.detached(priority: .userInitiated) {
            LearnManualLookup.page(cameraKey: cameraKey, phrase: phrase, library: library, guides: guides)
        }.value
    }

    /// True when the user has added a manual for the camera (its index may still be in the making).
    static func hasManual(cameraKey: String, library: LearnManualLibrary = .shared, guides: CameraGuideLibrary = .shared) -> Bool {
        !manuals(forCameraKey: cameraKey, library: library, guides: guides).isEmpty
    }

    /// The user's manuals for a camera, newest first.
    static func manuals(forCameraKey cameraKey: String, library: LearnManualLibrary, guides: CameraGuideLibrary) -> [LearnManual] {
        let key = cameraKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return [] }
        let all = library.manuals().sorted { $0.added > $1.added }
        let direct = all.filter { $0.cameraKey?.caseInsensitiveCompare(key) == .orderedSame }
        if !direct.isEmpty { return direct }
        // A guide id or a model name: every manual whose camera is that guide's camera.
        let model = key.split(separator: "|", omittingEmptySubsequences: false).last.map(String.init) ?? key
        guard let guide = guides.guide(id: key.lowercased()) ?? guides.guide(forModel: model) else { return [] }
        return all.filter { manual in
            guard let cameraKey = manual.cameraKey else { return false }
            let camera = LearnCamera(key: cameraKey, name: manual.cameraName ?? "", family: .other)
            return guides.guide(for: camera)?.id == guide.id
        }
    }
}
