import SwiftUI

/// Synthetic library for the sample screens (`-SampleScreen travel-times`, `travel-times-preview`): an
/// invented trip in open ocean (no real place, no real date), a camera whose clock stays on UTC, and
/// iPhone photos in UTC+7. Nothing is read from or written to Photos.
final class TravelSampleLibrary: TravelLibraryProviding, @unchecked Sendable {
    static let base = Date(timeIntervalSince1970: 1_773_100_800)  // a fixed synthetic instant

    static func phoneSamples() -> [PhoneSample] {
        (0..<40).map { i in
            let instant = base.addingTimeInterval(TimeInterval(i) * 1_200)
            return PhoneSample(id: "sample-phone-\(i)", instant: instant, latitude: -30.0 + Double(i) * 0.001,
                               longitude: 100.0 + Double(i) * 0.001, offsetSeconds: 7 * 3600, source: .exifOffset)
        }
    }

    static let clocks: [String: CameraHomeClock] = [
        CameraModel.sony.rawValue: CameraHomeClock(cameraKey: CameraModel.sony.rawValue, zoneIdentifier: "UTC",
                                                   fixedOffsetSeconds: 0, confirmed: true)
    ]

    func timeline(from start: Date, to end: Date, progress: @escaping @Sendable (String) -> Void) async -> TravelTimeline {
        TravelTimeline(samples: Self.phoneSamples())
    }

    func items(_ scope: TravelScope) async -> [TravelItem] {
        var items: [TravelItem] = (0..<36).map { i in
            let instant = Self.base.addingTimeInterval(TimeInterval(i) * 1_300 + 120)
            // Camera clock on UTC; imported with the iPhone on UTC+7, so Photos holds a date 7 h early.
            return TravelItem(id: "sample-sony-\(i)", cameraKey: CameraModel.sony.rawValue, cameraClock: instant, isPhone: false,
                              currentDate: instant.addingTimeInterval(-7 * 3600), hasLocation: false)
        }
        items.append(TravelItem(id: "sample-late", cameraKey: CameraModel.sony.rawValue,
                                cameraClock: Self.base.addingTimeInterval(30 * 3600), currentDate: Self.base, hasLocation: false))
        items.append(TravelItem(id: "sample-ricoh", cameraKey: CameraModel.ricoh.rawValue, cameraClock: Self.base,
                                currentDate: Self.base, hasLocation: false))
        return items
    }

    func years() async -> [TravelYear] {
        [TravelYear(year: 2026, withoutLocation: 38), TravelYear(year: 2025, withoutLocation: 1_204), TravelYear(year: 2024, withoutLocation: 0)]
    }

    func suggestion(cameraKey: String) async -> CameraClockSuggestion? {
        CameraClockSuggestion(offsetSeconds: 0, driftSeconds: 0, support: 24)
    }

    func apply(_ plan: TravelPlan, scopeTitle: String, sessionID: String?, useAlbum: Bool,
               progress: @escaping @Sendable (Int) -> Void) async throws -> TravelRun {
        let run = TravelRun(scopeTitle: scopeTitle, items: plan.changes.map {
            TravelItemRecord(assetID: $0.id, previousDate: $0.newDate == nil ? nil : $0.previousDate, appliedDate: $0.newDate,
                             latitude: $0.location?.latitude, longitude: $0.location?.longitude,
                             radiusMetres: $0.location?.radiusMetres, addedToAlbum: useAlbum && $0.location != nil)
        }, accuracyKept: nil)
        progress(plan.changes.count)
        return run
    }

    func undo(_ run: TravelRun) async -> String { "Undid the change on \(TravelFixPlanner.photos(run.items.count))." }
    func redo(_ run: TravelRun) async -> String { "Applied the change again to \(TravelFixPlanner.photos(run.items.count))." }
}

@MainActor
enum TravelTimesSamples {
    static func model() -> TravelTimesModel {
        TravelTimesModel(library: TravelSampleLibrary(), mode: .library,
                         defaults: UserDefaults(suiteName: "travel-samples") ?? .standard,
                         clocks: TravelSampleLibrary.clocks, now: TravelSampleLibrary.base)
    }

    /// `scrolled`: the preview's examples in view (travel-times-examples).
    static func view(preview: Bool, scrolled: Bool = false) -> some View {
        NavigationStack {
            TravelTimesView(model: model(), checksAccess: false, autoPreview: preview || scrolled, scrollsToPreview: scrolled)
        }
    }

    /// One camera's clock page (camera-clock), for a camera whose clock is confirmed on UTC.
    static func clockEditor() -> some View {
        NavigationStack {
            CameraClockEditor(camera: .sony, model: model())
        }
    }
}
