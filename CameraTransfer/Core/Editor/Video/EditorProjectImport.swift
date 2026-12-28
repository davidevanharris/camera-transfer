import Foundation

// Video editor: the entry point for other features (Story Edit, Find Clips) to open their result in the
// editor. They describe the cut in plain numbers (source seconds), the editor turns it into a project,
// saves it, and the caller presents `VideoEditorScreen(projectID:)`.
//
//   let clips = plan.items.map { item in
//       EditorImportClip(media: EditorProjectImport.mediaRef(photosIdentifier: video.item.assetIdentifier,
//                                                            fileURL: video.item.url),
//                        start: item.range.start, end: item.range.end, mediaDuration: video.duration,
//                        label: "Moment \(n)", note: item.text)
//   }
//   let project = try EditorProjectImport.importAndSave(title: "Story: Sat, Dec 12", clips: clips,
//                                                       transition: .crossDissolve, origin: "Story Edit")
//   // then: .fullScreenCover { VideoEditorScreen(projectID: project.id) }

/// One clip of an imported cut. Times are seconds in the source video.
struct EditorImportClip: Hashable, Sendable {
    var media: EditorMediaRef
    var start: Double
    var end: Double
    var mediaDuration: Double?
    var label: String = ""
    /// Shown with the clip (the spoken words of a Story Edit moment).
    var note: String = ""
    var hasAudio = true
    /// A still photo shown for `end - start` seconds.
    var isPhoto = false

    init(media: EditorMediaRef, start: Double, end: Double, mediaDuration: Double? = nil, label: String = "",
         note: String = "", hasAudio: Bool = true, isPhoto: Bool = false) {
        self.media = media
        self.start = start
        self.end = end
        self.mediaDuration = mediaDuration
        self.label = label
        self.note = note
        self.hasAudio = hasAudio
        self.isPhoto = isPhoto
    }
}

/// A caption for an imported clip, in that clip's source seconds (Story Edit's recognised words).
struct EditorImportCaption: Hashable, Sendable {
    var clipIndex: Int
    var start: Double
    var end: Double
    var text: String
}

enum EditorProjectImport {
    /// The reference for a video known by a Photos identifier or a file URL. Files inside this app's
    /// Documents folder are stored relative to it (the absolute path changes with app updates).
    static func mediaRef(photosIdentifier: String?, fileURL: URL?, documents: URL = LibraryStore.shared.documentsURL) -> EditorMediaRef {
        if let photosIdentifier, !photosIdentifier.isEmpty { return .photos(photosIdentifier) }
        guard let fileURL else { return .none }
        let path = fileURL.standardizedFileURL.path
        let root = documents.standardizedFileURL.path
        let prefix = root.hasSuffix("/") ? root : root + "/"
        if path.hasPrefix(prefix) { return .appFile(String(path.dropFirst(prefix.count))) }
        return .file(path)
    }

    /// Builds a project (not saved). Clips shorter than one frame are left out.
    static func makeProject(title: String, clips: [EditorImportClip], transition: EditorTransitionKind? = nil,
                            transitionSeconds: Double = 0.5, captions: [EditorImportCaption] = [],
                            origin: String, detail: String = "") -> EditorProject {
        var project = EditorProject(title: title.isEmpty ? "Untitled Project" : title)
        project.settings.matchFirstClip = true
        project.origin = EditorProjectOrigin(source: origin, detail: detail)
        let frame = project.settings.frameRate.frameDuration
        var indexMap: [Int: Int] = [:]
        for (index, item) in clips.enumerated() {
            let start = EditorTime(seconds: max(0, item.start))
            let end = EditorTime(seconds: max(item.start, item.end))
            guard end - start >= frame, !item.media.isNone else { continue }
            var clip: EditorClip
            if item.isPhoto {
                clip = .photo(item.media, duration: end - start, name: item.label)
            } else {
                clip = .video(item.media, range: EditorTimeRange(start: start, end: end),
                              mediaDuration: item.mediaDuration.map { EditorTime(seconds: $0) },
                              name: item.label, hasAudio: item.hasAudio)
            }
            clip.note = item.note
            if let transition, index + 1 < clips.count {
                clip.transitionToNext = EditorTransition(kind: transition, duration: EditorTime(seconds: transitionSeconds))
            }
            indexMap[index] = project.clips.count
            project.clips.append(clip)
        }
        if let last = project.clips.indices.last { project.clips[last].transitionToNext = nil }
        for caption in captions {
            guard let position = indexMap[caption.clipIndex] else { continue }
            let clip = project.clips[position]
            // A sentence that began just before the moment is shown from the moment's start (it was
            // dropped whole when its first word came a few milliseconds early).
            let local = Swift.max(.zero, clip.localTime(atSource: EditorTime(seconds: caption.start)))
            let localEnd = clip.localTime(atSource: EditorTime(seconds: caption.end))
            let duration = localEnd - local
            guard duration.ticks > 0, local < clip.timelineDuration else { continue }
            project.captions.segments.append(EditorCaption(anchor: EditorAnchor(clipID: clip.id, offset: local),
                                                           duration: Swift.min(duration, clip.timelineDuration - local),
                                                           text: caption.text))
        }
        return project.normalized()
    }

    /// Builds and saves a project; returns it (present `VideoEditorScreen(projectID: project.id)`).
    @discardableResult
    static func importAndSave(title: String, clips: [EditorImportClip], transition: EditorTransitionKind? = nil,
                              transitionSeconds: Double = 0.5, captions: [EditorImportCaption] = [],
                              origin: String, detail: String = "", store: EditorProjectStore = .shared) throws -> EditorProject {
        let project = makeProject(title: title, clips: clips, transition: transition, transitionSeconds: transitionSeconds,
                                  captions: captions, origin: origin, detail: detail)
        try store.save(project)
        return project
    }
}
