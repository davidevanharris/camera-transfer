import SwiftUI
import UIKit

// Screenshot mode (`-SampleScreen library-analysis…`): Library Analysis on a made-up library. Every record is
// synthetic (generic camera and lens names, generated dates and scores), every picture is drawn here, and the
// numbers come from the real statistics and suggestion code. Nothing reads or writes Photos.

/// The fixed state a sample screen shows.
struct LibraryAnalysisSample {
    var state: LARunState
    var progress: LAProgress
    var results: LAResults
    var access: LAAccess = .full
    var mode: LAStatsMode = .all
}

enum LibraryAnalysisSampleData {
    /// A deterministic generator, so every capture is the same.
    struct Generator {
        var seed: UInt64
        mutating func next() -> UInt64 {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return seed >> 33
        }
        mutating func unit() -> Double { Double(next() % 10_000) / 10_000 }
        mutating func pick<T>(_ items: [T]) -> T { items[Int(next() % UInt64(items.count))] }
    }

    /// About 2,400 synthetic photos over six years.
    static func records() -> [LARecord] {
        var rng = Generator(seed: 42)
        var result: [LARecord] = []
        let base = 1_796_083_200.0 // 1 Dec 2026
        let bodies: [(make: String, model: String, weight: Double)] = [
            ("OM Digital Solutions", "OM-1", 0.42), ("SONY", "ILCE-7M4", 0.23), ("Apple", "iPhone 15 Pro", 0.30), ("Canon", "Canon EOS R6", 0.05),
        ]
        let omLenses: [(String, Double, Double)] = [("M.Zuiko Digital ED 150-400mm F4.5 TC1.25x IS PRO", 2.0, 300), ("M.Zuiko Digital ED 12-40mm F2.8 PRO", 2.0, 24),
                                                     ("M.Zuiko Digital ED 300mm F4.0 IS PRO", 2.0, 300)]
        let sonyLenses: [(String, Double, Double)] = [("FE 24-70mm F2.8 GM II", 1.0, 35), ("FE 100-400mm F4.5-5.6 GM OSS", 1.0, 300), ("FE 50mm F1.4 GM", 1.0, 50)]
        let phoneLenses: [(String, Double, Double)] = [("iPhone 15 Pro back triple camera 6.765mm f/1.78", 3.55, 24),
                                                        ("iPhone 15 Pro back triple camera 2.22mm f/2.2", 6.3, 13),
                                                        ("iPhone 15 Pro back triple camera 9mm f/2.8", 8.6, 77)]
        var time = base
        var index = 0
        while index < 2400 {
            let roll = rng.unit()
            var cumulative = 0.0
            var body = bodies[0]
            for candidate in bodies {
                cumulative += candidate.weight
                if roll <= cumulative { body = candidate; break }
            }
            let lens: (String, Double, Double)?
            switch body.model {
            case "OM-1": lens = rng.pick(omLenses)
            case "ILCE-7M4": lens = rng.pick(sonyLenses)
            case "iPhone 15 Pro": lens = rng.pick(phoneLenses)
            default: lens = nil
            }
            // Bursts: wildlife cameras shoot runs of frames a tenth of a second apart.
            let burst = body.model == "OM-1" && rng.unit() < 0.35 ? Int(rng.next() % 8) + 3 : 1
            time -= 3600 * (2 + rng.unit() * 20)
            let hour = [7, 8, 9, 10, 16, 17, 18, 13, 11, 19][Int(rng.next() % 10)]
            let fNumbers = [1.8, 2.8, 4.0, 5.6, 5.6, 6.3, 8.0]
            let isos = [100, 200, 400, 800, 1600, 3200, 6400]
            let favorite = rng.unit() < (lens?.2 ?? 0 >= 300 ? 0.08 : 0.03)
            for frame in 0..<burst where index < 2400 {
                var stub = LAAssetStub(id: "sample-\(index)", modified: 1, created: time + Double(frame) * 0.1)
                stub.favorite = favorite && frame == 0
                stub.pixelWidth = body.model == "iPhone 15 Pro" ? 4032 : 5184
                stub.pixelHeight = body.model == "iPhone 15 Pro" ? 3024 : 3888
                var record = LARecord(stub: stub)
                record.exif = LAExif(make: body.make, model: body.model, lens: lens?.0, focalLength: lens.map { $0.2 / $0.1 },
                                     focalLength35: lens?.2, fNumber: rng.pick(fNumbers), exposureTime: 1.0 / 500,
                                     iso: rng.pick(isos), hour: hour)
                if rng.unit() < 0.06 { record.exifState = .notOnDevice; record.exif = LAExif() }
                record.pixels.aesthetics = 0.35 + rng.unit() * 0.6
                record.pixels.source = .vision
                result.append(record)
                index += 1
            }
        }
        return result
    }

    static let slideSides: [LACalmSide] = [.left, .right, .top, .left, .right, .bottom]

    static func results() -> LAResults {
        let records = records()
        var results = LAResults()
        results.stats = LAStatsBuilder.build { body in records.forEach(body) }
        let candidates = records.sorted { ($0.pixels.aesthetics ?? 0) > ($1.pixels.aesthetics ?? 0) }
        results.favorites = LASuggestions.favorites(Array(candidates.prefix(600)), limit: 24)
        var slides: [LARecord] = []
        for (offset, record) in candidates.enumerated() where offset % 9 == 0 && slides.count < 40 {
            var copy = record
            let side = slideSides[slides.count % slideSides.count]
            let measure = LASlideMeasure(side: side, calmFraction: 0.45 + Double(slides.count % 3) * 0.08,
                                         tone: slides.count % 3 == 1 ? .dark : .light, subjectStrength: 0.8)
            copy.pixels.slide = measure
            copy.slideScore = NegativeSpace.slideScore(measure: measure, aesthetics: copy.pixels.aesthetics,
                                                       width: copy.stub.pixelWidth, height: copy.stub.pixelHeight, isUtility: false)
            slides.append(copy)
        }
        results.slides = LASuggestions.slides(slides, limit: 18)
        return results
    }

    static func sample(for screen: SampleScreen) -> LibraryAnalysisSample {
        let finishedAt = Date(timeIntervalSince1970: 1_796_083_200)
        var state = LARunState()
        state.total = 2400
        switch screen {
        case .libraryAnalysisEmpty:
            return LibraryAnalysisSample(state: LARunState(), progress: LAProgress(), results: LAResults())
        case .libraryAnalysisRunning:
            state.phase = .running
            state.lastUpdate = Date()
            let full = results()
            // Partial results: the newest years first, as a run would show them.
            var partial = full
            let records = Array(records().prefix(900))
            partial.stats = LAStatsBuilder.build { body in records.forEach(body) }
            partial.favorites = Array(full.favorites.prefix(8))
            partial.slides = Array(full.slides.prefix(5))
            return LibraryAnalysisSample(state: state, progress: LAProgress(analysed: 900, total: 2400, notOnDevice: 52, failed: 1,
                                                                           lastUpdate: Date()), results: partial)
        default:
            state.phase = .finished
            state.finishedAt = finishedAt
            state.lastUpdate = Date().addingTimeInterval(-3600)
            return LibraryAnalysisSample(state: state, progress: LAProgress(analysed: 2400, total: 2400, notOnDevice: 141, failed: 2,
                                                                           lastUpdate: Date().addingTimeInterval(-3600)),
                                         results: results(), mode: screen == .libraryAnalysisCameras ? .burstsOnce : .all)
        }
    }
}

/// Generated pictures: a sky with hills, and for slide backgrounds a calm side with the subject opposite.
struct LASampleImageSource: LAImageSource {
    var slides: [String: LASlideMeasure] = [:]

    @MainActor func image(_ id: String, side: CGFloat) async -> UIImage? {
        Self.render(id: id, slide: slides[id], side: min(side, 900))
    }

    static func render(id: String, slide: LASlideMeasure?, side: CGFloat) -> UIImage {
        var rng = LibraryAnalysisSampleData.Generator(seed: id.unicodeScalars.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1.value) })
        let size = CGSize(width: side, height: side * 0.66)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let cg = context.cgContext
            let hue = CGFloat(rng.unit())
            let top = UIColor(hue: 0.55 + hue * 0.1, saturation: 0.45, brightness: slide?.tone == .dark ? 0.95 : 0.55, alpha: 1)
            let bottom = UIColor(hue: 0.08 + hue * 0.05, saturation: 0.35, brightness: slide?.tone == .dark ? 0.85 : 0.3, alpha: 1)
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, bottom.cgColor] as CFArray,
                                      locations: [0, 1])
            if let gradient {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            // The subject: a dark shape on the far side from the calm area (centred lower for plain photos).
            let center: CGPoint
            switch slide?.side {
            case .left?: center = CGPoint(x: size.width * 0.78, y: size.height * 0.55)
            case .right?: center = CGPoint(x: size.width * 0.22, y: size.height * 0.55)
            case .top?: center = CGPoint(x: size.width * 0.5, y: size.height * 0.78)
            case .bottom?: center = CGPoint(x: size.width * 0.5, y: size.height * 0.25)
            default: center = CGPoint(x: size.width * (0.3 + rng.unit() * 0.4), y: size.height * 0.6)
            }
            let radius = size.height * 0.18
            cg.setFillColor(UIColor(white: 0.08, alpha: 0.9).cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius * 0.8, width: radius * 2, height: radius * 1.6))
            cg.setFillColor(UIColor(hue: hue, saturation: 0.6, brightness: 0.7, alpha: 1).cgColor)
            cg.fillEllipse(in: CGRect(x: center.x - radius * 0.25, y: center.y - radius * 1.1, width: radius * 0.5, height: radius * 0.5))
            if slide == nil {
                // Hills along the bottom for plain photos.
                cg.setFillColor(UIColor(hue: 0.3, saturation: 0.4, brightness: 0.3, alpha: 1).cgColor)
                cg.fill(CGRect(x: 0, y: size.height * 0.82, width: size.width, height: size.height * 0.18))
            }
        }
    }
}

@MainActor
enum LibraryAnalysisSamples {
    @ViewBuilder
    static func view(_ screen: SampleScreen) -> some View {
        let sample = LibraryAnalysisSampleData.sample(for: screen)
        let slides = Dictionary(sample.results.slides.compactMap { item in item.slide.map { (item.id, $0) } },
                                uniquingKeysWith: { a, _ in a })
        let model = LibraryAnalysisModel(runner: nil, images: LASampleImageSource(slides: slides), sample: sample)
        NavigationStack {
            switch screen {
            case .libraryAnalysisFavorites:
                LASuggestedFavoritesView(model: model)
            case .libraryAnalysisSlides:
                LASlideBackgroundsView(model: model)
            case .libraryAnalysisCameras:
                LibraryAnalysisView(model: model, scrollTarget: LibraryAnalysisView.camerasAnchor)
            default:
                LibraryAnalysisView(model: model)
            }
        }
    }
}
