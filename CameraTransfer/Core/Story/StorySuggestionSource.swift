import Foundation
import Photos
import AVFoundation
import Vision
import CoreLocation

/// The user's recent videos for suggestions: cheap metadata first (dates, lengths, stored coordinates,
/// a camera guessed from the file name, cached transcripts and measurements). Vision runs only on the
/// sets the user opens (`StorySubjectTagger`).
enum StorySuggestionSource {
    struct Library: Sendable {
        var metas: [StoryVideoMeta] = []
        var items: [String: BestVideoItem] = [:]
        var note: String?
    }

    /// Camera family from typical file names (no metadata reads): a guess, shown only to group clips.
    static func camera(fromName name: String) -> String? {
        let upper = name.uppercased()
        if upper.hasPrefix("DJI_") || upper.hasPrefix("DJI") { return "DJI" }
        if upper.hasPrefix("IMG_") { return "iPhone" }
        if upper.hasPrefix("GX") || upper.hasPrefix("GH") || upper.hasPrefix("GOPR") { return "GoPro" }
        if upper.range(of: #"^C\d{4}"#, options: .regularExpression) != nil { return "Sony" }
        if upper.range(of: #"^R\d{7}"#, options: .regularExpression) != nil { return "Ricoh" }
        if upper.range(of: #"^P[0-9A-C]\d{6}"#, options: .regularExpression) != nil { return "OM System" }
        return nil
    }

    /// Pure: a clear, mid-length sentence for the suggestion card (4 to 14 words, most confident).
    static func heardLine(_ words: [StoryWord]) -> String? {
        let sentences = StorySentences.sentences(words).filter { (4...14).contains($0.lastWord - $0.firstWord + 1) }
        return sentences.max { ($0.meanConfidence ?? 0.5) != ($1.meanConfidence ?? 0.5) ? ($0.meanConfidence ?? 0.5) < ($1.meanConfidence ?? 0.5) : $0.start > $1.start }?.text
    }

    static func load(days: Int = 90, store: StoryTranscriptStore = .shared, cache: BestVideoCache = .shared) async -> Library {
        var library = Library()
        let analyzer = StoryWordOverlapAnalyzer()
        var keywordsByKey: [String: Set<String>] = [:]
        var spokenByKey: [String: Int] = [:]
        var heardByKey: [String: String] = [:]
        for transcript in store.all() {
            spokenByKey[transcript.key] = max(spokenByKey[transcript.key] ?? 0, transcript.words.count)
            guard !transcript.words.isEmpty else { continue }
            keywordsByKey[transcript.key, default: []].formUnion(analyzer.keywords(transcript.text).prefix(10))
            if heardByKey[transcript.key] == nil, let line = heardLine(transcript.words) { heardByKey[transcript.key] = line }
        }
        var items: [BestVideoItem] = []
        if CullPhotosAccess.level.canRead {
            let end = Date().addingTimeInterval(60)
            let start = Calendar.current.date(byAdding: .day, value: -days, to: end) ?? end.addingTimeInterval(-Double(days) * 86400)
            items += BestVideoLibrary.photosVideos(.dateRange(start, end))
        } else {
            library.note = "Allow access to Photos to see suggestions from your library. Videos kept in this app are included."
        }
        let files = BestVideoLibrary.folderVideos(root: LibraryStore.shared.documentsURL, day: nil)
        var locations: [String: CLLocation] = [:]
        let identifiers = items.compactMap(\.assetIdentifier)
        if !identifiers.isEmpty {
            PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil).enumerateObjects { asset, _, _ in
                if let location = asset.location { locations[asset.localIdentifier] = location }
            }
        }
        for item in items + files {
            var duration = item.duration
            if duration <= 0, let url = item.url, let seconds = try? await AVURLAsset(url: url).load(.duration).seconds, seconds.isFinite {
                duration = seconds
            }
            let location = item.assetIdentifier.flatMap { locations[$0] }
            var meta = StoryVideoMeta(id: item.id.rawValue, date: item.date ?? Date.distantPast, duration: duration,
                                      latitude: location?.coordinate.latitude, longitude: location?.coordinate.longitude,
                                      camera: item.camera ?? camera(fromName: item.name))
            meta.keywords = keywordsByKey[item.cacheKey] ?? []
            meta.spokenWords = spokenByKey[item.cacheKey]
            meta.heard = heardByKey[item.cacheKey]
            if let analysis = cache.analysis(forKey: item.cacheKey) {
                meta.highlightCount = StoryBestOfDayScorer.scores(from: analysis).windows.count
            }
            library.metas.append(meta)
            library.items[meta.id] = item
        }
        return library
    }
}

/// Vision on a few frames of each video of an opened set: people, animals, and face look-alikes
/// (feature prints of face crops compared with each other; nobody is identified or named).
enum StorySubjectTagger {
    struct Found: Sendable {
        var subjects: Set<String> = []
        var facePrints: [[Float]] = []
    }

    static func tag(_ asset: AVAsset, duration: Double) async -> Found {
        var found = Found()
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        for fraction in [0.2, 0.5, 0.8] {
            if Task.isCancelled { break }
            guard let frame = try? await generator.image(at: CMTime(seconds: duration * fraction, preferredTimescale: 600)).image else { continue }
            let handler = VNImageRequestHandler(cgImage: frame, orientation: .up, options: [:])
            let humans = VNDetectHumanRectanglesRequest()
            let animals = VNRecognizeAnimalsRequest()
            let faces = VNDetectFaceRectanglesRequest()
            try? handler.performBackgroundSafe([humans, animals, faces])
            if !(humans.results ?? []).isEmpty { found.subjects.insert("people") }
            for observation in animals.results ?? [] {
                found.subjects.insert("animals")
                for label in observation.labels where label.confidence > 0.6 {
                    found.subjects.insert(label.identifier.lowercased())
                }
            }
            for face in (faces.results ?? []).prefix(3) where face.boundingBox.width > 0.06 {
                let box = VNImageRectForNormalizedRect(face.boundingBox, frame.width, frame.height)
                // Vision's origin is bottom-left; CGImage cropping is top-left.
                let crop = CGRect(x: box.minX, y: CGFloat(frame.height) - box.maxY, width: box.width, height: box.height).integral
                guard let image = frame.cropping(to: crop) else { continue }
                let request = VNGenerateImageFeaturePrintRequest()
                try? VNImageRequestHandler(cgImage: image, options: [:]).performBackgroundSafe([request])
                if let print = request.results?.first, let floats = floats(print) { found.facePrints.append(floats) }
            }
        }
        return found
    }

    static func floats(_ observation: VNFeaturePrintObservation) -> [Float]? {
        guard observation.elementType == .float else { return nil }
        let count = observation.elementCount
        return observation.data.withUnsafeBytes { raw in Array(raw.bindMemory(to: Float.self).prefix(count)) }
    }

    /// Pure: links videos whose face prints come closer than `threshold` (Euclidean, normalised), and
    /// returns groups of at least two videos, as "person-group-N" tags per video id.
    static func faceGroups(_ prints: [String: [[Float]]], threshold: Float = 0.6) -> [String: String] {
        let ids = prints.keys.sorted()
        var parent = Dictionary(ids.map { ($0, $0) }, uniquingKeysWith: { first, _ in first })
        func find(_ id: String) -> String { var id = id; while parent[id]! != id { id = parent[id]! }; return id }
        func distance(_ a: [Float], _ b: [Float]) -> Float {
            guard a.count == b.count, !a.isEmpty else { return .infinity }
            let na = a.reduce(0) { $0 + $1 * $1 }.squareRoot(), nb = b.reduce(0) { $0 + $1 * $1 }.squareRoot()
            guard na > 0, nb > 0 else { return .infinity }
            var sum: Float = 0
            for i in a.indices { let d = a[i] / na - b[i] / nb; sum += d * d }
            return sum.squareRoot()
        }
        for (i, a) in ids.enumerated() {
            for b in ids[(i + 1)...] {
                let close = prints[a]!.contains { pa in prints[b]!.contains { pb in distance(pa, pb) < threshold } }
                if close { parent[find(a)] = find(b) }
            }
        }
        let groups = Dictionary(grouping: ids) { find($0) }.values.filter { $0.count >= 2 }.sorted { $0.sorted()[0] < $1.sorted()[0] }
        var result: [String: String] = [:]
        for (index, group) in groups.enumerated() {
            for id in group { result[id] = "person-group-\(index + 1)" }
        }
        return result
    }
}
