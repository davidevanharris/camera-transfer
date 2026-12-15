import SwiftUI

/// What the screens' own models say is running, as activity items (the richest reports, so they
/// replace the background-task and keep-awake reports of the same work). Read-only: nothing here
/// changes the models. Recomputed whenever an observed value changes.
@MainActor
enum ActivityBridge {
    static func items(app: AppModel, now: Date = Date()) -> [ActivityItem] {
        var items: [ActivityItem] = []
        func add(_ kind: ActivityKind, instance: String = "", title: String, detail: String? = nil,
                 progress: Double? = nil, place: ActivityPlace) {
            items.append(ActivityItem(kind: kind, source: .model, instance: instance, title: title, detail: detail,
                                      progress: progress, status: .running, place: place, startedAt: now))
        }

        // Card, cable and folder imports.
        let importer = app.importer
        if importer.isImporting {
            let progress = importer.progress
            let place: ActivityPlace = importer.currentSourceID.map(ActivityPlace.importSource) ?? .importList
            let name = importer.sources.first { $0.id == importer.currentSourceID }?.name
            let fraction = progress.bytesTotal > 0
                ? Double(progress.bytesDone) / Double(progress.bytesTotal)
                : (progress.unitsTotal > 0 ? Double(progress.unitsDone) / Double(progress.unitsTotal) : nil)
            if progress.cardStageEnded && progress.unitsTotal > 0 && progress.deliveredUnits < progress.unitsTotal {
                // The card is read; what is left is adding the copies to Photos.
                add(.addingToPhotos,
                    title: StatusWording.progress(verb: "Adding to Photos", done: progress.deliveredUnits, total: progress.unitsTotal),
                    detail: name.map { "From \($0)" }, progress: fraction, place: place)
            } else {
                add(.cardImport,
                    title: StatusWording.progress(verb: "Importing", done: progress.unitsDone, total: progress.unitsTotal),
                    detail: name.map { "From \($0)" } ?? (progress.currentName.isEmpty ? nil : progress.currentName),
                    progress: fraction, place: place)
            }
        }

        // Wi-Fi downloads, one per camera.
        for model in app.orderedBrowsers where model.isDownloading {
            add(.wifiDownload, instance: model.camera.rawValue,
                title: StatusWording.progress(verb: "Downloading", done: model.completedCount, total: model.totalCount),
                detail: "From the \(model.camera.shortName) over Wi-Fi",
                progress: model.totalCount > 0 ? Double(model.completedCount) / Double(model.totalCount) : nil,
                place: .camera(model.camera))
        }

        // The Sony receiver while it is on.
        let ftp = app.ftpController
        if ftp.isRunning {
            add(.sonyReceiver, title: "Sony receiver on",
                detail: ftp.receivedCount > 0 ? "\(ftp.receivedCount) received" : "Waiting for the camera",
                place: .camera(.sony))
        }

        // RAW catch-up.
        let raw = app.rawPairingModel
        if raw.phase == .running {
            add(.rawPairing,
                title: StatusWording.progress(verb: "Pairing RAWs", done: raw.progress?.done ?? 0, total: raw.progress?.total ?? 0),
                detail: raw.progress?.currentName,
                progress: raw.progress.map { $0.total > 0 ? Double($0.done) / Double($0.total) : 0 },
                place: .onDevice)
        }
        return items
    }
}

/// Keeps `ActivityCenter` in step with the models (attach once, at the root).
struct ActivityBridgeModifier: ViewModifier {
    let app: AppModel
    var center: ActivityCenter = .shared

    func body(content: Content) -> some View {
        let items = ActivityBridge.items(app: app, now: .distantPast)
        content
            .onChange(of: items, initial: true) { _, newItems in
                center.sync(source: .model, items: newItems)
            }
    }
}

extension View {
    func activityBridge(app: AppModel) -> some View {
        modifier(ActivityBridgeModifier(app: app))
    }
}
