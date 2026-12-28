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
            // The same step and count as the card's own screen (DESIGN-RULES 9): "Importing 412 of 732 ·
            // step 1 of 2"; step 2 is adding to Photos.
            let block = importer.isImporting ? importer.runningBlock : nil
            // The object in the title ("Importing photos · 412 of 732"); the step and the card under it.
            let title = block.map { block in
                ["Importing photos", block.count].compactMap { $0 }.joined(separator: " \u{00B7} ")
            } ?? StatusWording.progress(verb: "Importing photos", done: progress.unitsDone, total: progress.unitsTotal)
            let stepTwo = block?.step == "Step 2 of 2"
            let from = name.map { "From \u{201C}\($0)\u{201D}" } ?? (progress.currentName.isEmpty ? nil : progress.currentName)
            add(stepTwo ? .addingToPhotos : .cardImport, title: title,
                detail: [block?.step, from].compactMap { $0 }.joined(separator: " \u{00B7} "),
                progress: block?.fraction ?? fraction, place: place)
        }

        // An import the person paused (kept until Resume or End Import…): the pill offers Resume.
        _ = importer.marksVersion
        if !importer.isImporting, let state = importer.pendingResume,
           importer.marks.mark(for: state.header.sessionID) == .paused {
            let left = state.remaining(includingFailed: false).count
            items.append(ActivityItem(kind: .cardImport, source: .model, instance: "",
                                      title: ActivityControls.pausedTitle(left: left),
                                      detail: "From \(importer.displayName(for: state.header.sourceID) ?? state.header.sourceName)",
                                      progress: nil, status: .paused, place: .importList, startedAt: now))
        }

        // Wi-Fi downloads, one per camera.
        for model in app.orderedBrowsers where model.isDownloading {
            add(.wifiDownload, instance: model.camera.rawValue,
                title: StatusWording.progress(verb: "Downloading photos", done: model.completedCount, total: model.totalCount),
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
                title: StatusWording.progress(verb: "Pairing RAW files", done: raw.progress?.done ?? 0, total: raw.progress?.total ?? 0),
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
