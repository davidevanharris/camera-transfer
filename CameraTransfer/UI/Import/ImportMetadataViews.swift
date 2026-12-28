import SwiftUI
import Photos
import CoreLocation

// Adjust Capture Time (spec 2.13) and Match Locations (spec 2.14). Both change metadata saved in
// Photos for the photos this app imported from the card, after a preview, and both offer Undo
// (UndoCenter). Neither touches the original files on the card. Offline: only photos on this
// iPhone are compared; no map, no place names.

/// Reads and changes capture time and location in Photos (Full library access only). Not tied to the
/// main actor: Photos runs the change blocks on its own queue.
enum ImportPhotosMetadata {
    static func assets(_ identifiers: [String]) -> [PHAsset] {
        guard !identifiers.isEmpty else { return [] }
        let result = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        return assets
    }

    /// Photos in Photos taken between `start` and `end` that are not among `excluding`, oldest first: only
    /// ones the iPhone may have taken (Fix Times' check), never another camera's, whose clock may be as wrong
    /// as this import's. With `needsLocation`, only photos the owner's own iPhone most likely took count
    /// (`TravelOwnPhone`): a photo received from someone else or from a shared album does not say where the
    /// owner was.
    static func otherPhotos(from start: Date, to end: Date, excluding: Set<String>, needsLocation: Bool) -> [PHAsset] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate <= %@",
                                        PHAssetMediaType.image.rawValue, start as NSDate, end as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in
            guard !excluding.contains(asset.localIdentifier), TravelPhotoLibrary.mayBePhonePhoto(asset) else { return }
            if needsLocation {
                guard asset.location != nil, let created = asset.creationDate,
                      TravelOwnPhone.isOwn(sourceType: asset.sourceType, created: created, added: TravelOwnPhone.addedDate(asset)) else { return }
            }
            assets.append(asset)
        }
        return assets
    }

    /// Sets capture times; returns the previous ones (for Undo).
    static func setDates(_ dates: [String: Date]) async throws -> [String: Date] {
        let assets = self.assets(Array(dates.keys))
        var previous: [String: Date] = [:]
        for asset in assets { if let date = asset.creationDate { previous[asset.localIdentifier] = date } }
        try await PHPhotoLibrary.shared().performChanges {
            for asset in assets {
                guard let date = dates[asset.localIdentifier] else { continue }
                PHAssetChangeRequest(for: asset).creationDate = date
            }
        }
        return previous
    }

    /// What Photos holds now for these photos; a photo that is gone has no entry.
    static func states(_ identifiers: [String]) -> [String: MetadataAssetState] {
        var result: [String: MetadataAssetState] = [:]
        for asset in assets(identifiers) {
            result[asset.localIdentifier] = MetadataAssetState(creationDate: asset.creationDate,
                                                               latitude: asset.location?.coordinate.latitude,
                                                               longitude: asset.location?.coordinate.longitude)
        }
        return result
    }

    /// Sets (or, with nil, removes) locations. A location is only ever added to a photo that has none
    /// right now (one added since the match, elsewhere, is never replaced). Returns the photos changed.
    @discardableResult
    static func setLocations(_ locations: [String: CLLocation?]) async throws -> Set<String> {
        let assets = self.assets(Array(locations.keys))
        let located = Set(assets.filter { $0.location != nil }.map(\.localIdentifier))
        let writes = locationsToWrite(locations, located: located)
        try await PHPhotoLibrary.shared().performChanges {
            for asset in assets {
                guard let location = writes[asset.localIdentifier] else { continue }
                PHAssetChangeRequest(for: asset).location = location
            }
        }
        return Set(writes.keys)
    }

    /// The writes to make: removals as asked; an added location only where the photo has none (`located`:
    /// photos that have one now).
    static func locationsToWrite(_ wanted: [String: CLLocation?], located: Set<String>) -> [String: CLLocation?] {
        wanted.filter { entry in entry.value == nil || !located.contains(entry.key) }
    }

    /// Undo right after a change: only photos that still hold what the change wrote (the History rule,
    /// `MetadataUndoPlanner`); a photo changed since keeps its newer value.
    static func undoPlan(_ change: MetadataChangeRecord) -> MetadataUndoPlanner.Plan {
        let ids = change.kind == .captureTime ? change.dateChanges.map(\.assetID) : change.locationChanges.map(\.assetID)
        return MetadataUndoPlanner.plan(for: change, current: states(ids))
    }
}

// MARK: - Adjust Capture Time

struct AdjustCaptureTimeView: View {
    @Bindable var model: ImporterModel
    let cardName: String
    let assetIdentifiers: [String]
    /// The import these photos came from: the change is recorded for its History entry (nil: not recorded).
    var sessionID: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var hours = 0
    @State private var minutes = 0
    @State private var detected: Int?
    @State private var newest: PHAsset?
    @State private var oldest: PHAsset?
    @State private var loaded = false
    @State private var applying = false
    @State private var errorText: String?
    @State private var enabling = false
    /// Bumped when the access step finished, so the screen reads the access level again.
    @State private var accessVersion = 0

    var body: some View {
        List {
            if !PhotoAccess.hasFullLibrary() {
                Section {
                    ForEach(FullLibraryGateWording.lines(feature: "Changing capture times", mode: PhotoAccess.mode(),
                                                         status: PhotoAccess.readWriteStatus(),
                                                         appName: AppIdentity.displayName), id: \.self) { line in
                        Text(line).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .id(accessVersion)
            } else if assetIdentifiers.isEmpty {
                Section {
                    Text("Only photos this app imported from \(NameInText.quoted(cardName)) can be adjusted, and none are known from this import.")
                        .font(.body)
                }
            } else {
                Section {
                    Text(CaptureTimeShift.title(card: cardName, detectedHours: detected))
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Choose how far to shift them.").font(.body)
                }
                Section(header: Text("Shift").sectionLabel()) {
                    Stepper(value: $hours, in: -23...23) {
                        LabeledContent("Hours", value: hours > 0 ? "+\(hours)" : "\(hours)")
                    }
                    Stepper(value: $minutes, in: -55...55, step: 5) {
                        LabeledContent("Minutes", value: minutes > 0 ? "+\(minutes)" : "\(minutes)")
                    }
                }
                Section {
                    if let newest { previewRow("Newest Photo", newest) }
                    if let oldest, oldest.localIdentifier != newest?.localIdentifier { previewRow("Oldest Photo", oldest) }
                } header: {
                    Text("Preview").sectionLabel()
                } footer: {
                    Text(CaptureTimeShift.footer(photos: assetIdentifiers.count, card: cardName))
                }
                if let errorText {
                    Section { Text(errorText).foregroundStyle(StatusStyle.red) }
                }
            }
        }
        .dsInlineTitle("Adjust Capture Time")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { slot }
        .task { await load() }
    }

    @ViewBuilder
    private var slot: some View {
        Group {
            if !PhotoAccess.hasFullLibrary() {
                if let action = FullLibraryGateWording.action(mode: PhotoAccess.mode(), status: PhotoAccess.readWriteStatus()) {
                    slotButton(accessTitle(action), enabled: !enabling) { performAccess(action) }
                }
            } else if !assetIdentifiers.isEmpty {
                slotButton(CaptureTimeShift.buttonLabel(photos: assetIdentifiers.count, hours: hours, minutes: minutes),
                           enabled: hours * 60 + minutes != 0 && !applying && loaded) { apply() }
            }
        }
    }


    private func accessTitle(_ action: LTAccessWording.Action) -> String {
        switch action {
        case .enable(let text), .openSettings(let text): return text
        }
    }

    /// The app's own "Full library (offline)" setting (or the iOS request); iOS Settings only when iOS
    /// access is what is missing.
    private func performAccess(_ action: LTAccessWording.Action) {
        switch action {
        case .enable:
            enabling = true
            Task {
                _ = await FullLibraryEnabler.enable(importer: model)
                enabling = false
                accessVersion += 1
                await load()
            }
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }

    private func slotButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(enabled ? Color.dsOnAccent : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 54)
                .padding(.horizontal, 20)
                .background(enabled ? Color.accentColor : Color.dsFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .padding(.horizontal, Spacing.screen)
        .padding(.vertical, Spacing.s)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private func previewRow(_ label: String, _ asset: PHAsset) -> some View {
        HStack(spacing: Spacing.m) {
            ImportAssetThumb(identifier: asset.localIdentifier)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(label).font(.body)
                if let date = asset.creationDate {
                    Text("Now: \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("After: \(shifted(date).formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func shifted(_ date: Date) -> Date {
        date.addingTimeInterval(TimeInterval(hours * 3600 + minutes * 60))
    }

    /// Reads Photos off the main thread (thousands of photos and a day either side of them).
    private func load() async {
        guard PhotoAccess.hasFullLibrary(), !assetIdentifiers.isEmpty else { loaded = true; return }
        let ids = assetIdentifiers
        let found = await Task.detached(priority: .userInitiated) { ImportPhotosMetadata.captureTimeLoad(ids) }.value
        newest = found.newest
        oldest = found.oldest
        detected = found.detected
        if let detected, hours == 0, minutes == 0 { hours = detected }
        loaded = true
    }

    private func apply() {
        guard !applying else { return }
        let shift = TimeInterval(hours * 3600 + minutes * 60)
        let (h, m, count) = (hours, minutes, assetIdentifiers.count)
        applying = true
        errorText = nil
        let (ids, session) = (assetIdentifiers, sessionID)
        Task {
            // Photos is read and the record written off the main thread (thousands of photos).
            let (target, record, stored) = await Task.detached(priority: .userInitiated) {
                let assets = ImportPhotosMetadata.assets(ids)
                var target: [String: Date] = [:]
                var changes: [MetadataChangeRecord.DateChange] = []
                for asset in assets {
                    guard let date = asset.creationDate else { continue }
                    target[asset.localIdentifier] = date.addingTimeInterval(shift)
                    changes.append(MetadataChangeRecord.DateChange(assetID: asset.localIdentifier, previous: date,
                                                                   applied: date.addingTimeInterval(shift)))
                }
                // What will change is kept before Photos is touched, so History can still undo it if the app stops.
                let record = MetadataChangeRecord(sessionID: session ?? "", kind: .captureTime, shiftMinutes: h * 60 + m,
                                                  dateChanges: changes)
                let stored = session != nil && !SampleMode.isActive && !changes.isEmpty
                if stored { MetadataChangeStore.shared.record(record) }
                return (target, record, stored)
            }.value
            do {
                _ = try await ImportPhotosMetadata.setDates(target)
                ImportLog.shared.append("Shifted the capture time of \(target.count) photos by \(Int(shift)) s (Photos metadata)")
                UndoCenter.shared.post(CaptureTimeShift.undoTitle(photos: count, hours: h, minutes: m)) {
                    Task.detached(priority: .userInitiated) {
                        // Only photos that still have the shifted time go back; one changed since is left alone.
                        let plan = MetadataUndoPlanner.plan(for: record, current: ImportPhotosMetadata.states(record.dateChanges.map(\.assetID)))
                        let accepted = (try? await ImportPhotosMetadata.setDates(plan.restoreDates)) != nil
                        if stored, accepted {
                            MetadataChangeStore.shared.markUndone(id: record.id, summary: "Undone with Undo right after the change.")
                        }
                        ImportLog.shared.append("Undid the capture time shift of \(accepted ? plan.restoreDates.count : 0) photos")
                    }
                }
                applying = false
                dismiss()
            } catch {
                if stored { MetadataChangeStore.shared.markUndone(id: record.id, summary: "Photos did not accept the change. Nothing was changed.") }
                applying = false
                errorText = PlainError.line("Photos did not accept the change, so nothing was changed. Try again.", detail: error.localizedDescription)
            }
        }
    }
}

// MARK: - Match Locations

struct MatchLocationsView: View {
    @Bindable var model: ImporterModel
    let cardName: String
    let assetIdentifiers: [String]
    /// The import these photos came from: the change is recorded for its History entry (nil: not recorded).
    var sessionID: String?
    var onAdjustCaptureTime: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var result: LocationMatchResult?
    @State private var withoutLocation = 0
    @State private var included: Set<Int> = []
    @State private var clockLooksWrong = false
    @State private var applying = false
    @State private var errorText: String?
    @State private var enabling = false
    /// Bumped when the access step finished, so the screen reads the access level again.
    @State private var accessVersion = 0

    private var selectedCount: Int {
        result?.groups.filter { included.contains($0.id) }.reduce(0) { $0 + $1.matches.count } ?? 0
    }

    var body: some View {
        List {
            if !PhotoAccess.hasFullLibrary() {
                Section {
                    ForEach(FullLibraryGateWording.lines(feature: "Matching locations", mode: PhotoAccess.mode(),
                                                         status: PhotoAccess.readWriteStatus(),
                                                         appName: AppIdentity.displayName), id: \.self) { line in
                        Text(line).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .id(accessVersion)
            } else if clockLooksWrong {
                Section {
                    StatusLabel(kind: .needsYou, text: "Adjust capture time first", font: .headline)
                    Text("Photos from \(NameInText.quoted(cardName)) look off by whole hours compared with this \(DeviceWords.word), so locations matched by time would be wrong.")
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if let result {
                Section {
                    Text(LocationMatcher.headline(matchable: result.groups.reduce(0) { $0 + $1.matches.count },
                                                  total: withoutLocation))
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Nothing changes until you tap the button.").font(.body)
                }
                ForEach(result.groups) { group in
                    groupSection(group)
                }
                if result.unmatched > 0 {
                    Section {
                        ImportFigureRow(label: "No match", value: ImportCountWording.photos(result.unmatched),
                                        footnote: "No iPhone photo within 30 min")
                    }
                    .listRowInsets(EdgeInsets())
                }
                Section {
                } footer: {
                    Text(LocationMatcher.footer)
                }
                if let errorText {
                    Section { Text(errorText).foregroundStyle(StatusStyle.red) }
                }
            } else if assetIdentifiers.isEmpty {
                Section {
                    Text("Only photos this app imported from \(NameInText.quoted(cardName)) can get a location, and none are known from this import.")
                        .font(.body)
                }
            } else {
                Section {
                    StatusLabel(kind: .preparing, text: "Comparing with photos on this \(DeviceWords.word)\u{2026}")
                }
            }
        }
        .navigationTitle("Match Locations")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { slot }
        .task { await load() }
    }

    private func groupSection(_ group: LocationMatchGroup) -> some View {
        Section {
            Toggle(isOn: Binding(get: { included.contains(group.id) },
                                 set: { on in if on { included.insert(group.id) } else { included.remove(group.id) } })) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text("\(group.start.formatted(date: .omitted, time: .shortened)) to \(group.end.formatted(date: .omitted, time: .shortened))")
                        .font(.body.weight(.semibold))
                    Text("\(ImportCountWording.photos(group.matches.count)) without a location")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ImportFigureRow(label: "iPhone Photos", value: group.phonePhotos.formatted())
            ImportFigureRow(label: "Time Difference", value: group.differenceText)
            ImportFigureRow(label: "Coordinates", value: group.coordinatesText,
                            footnote: LocationMatcher.spreadText(points: group.phonePhotos, metres: group.spreadMetres))
            ImportFigureRow(label: "Confidence", value: group.confidence.rawValue, footnote: group.confidenceReason)
        }
        .listRowInsets(EdgeInsets(top: 0, leading: Spacing.xs, bottom: 0, trailing: Spacing.xs))
    }

    @ViewBuilder
    private var slot: some View {
        Group {
            if !PhotoAccess.hasFullLibrary() {
                if let action = FullLibraryGateWording.action(mode: PhotoAccess.mode(), status: PhotoAccess.readWriteStatus()) {
                    slotButton(accessTitle(action), enabled: !enabling) { performAccess(action) }
                }
            } else if clockLooksWrong {
                slotButton("Adjust Capture Time", enabled: true) { onAdjustCaptureTime() }
            } else if result != nil {
                slotButton(LocationMatcher.buttonLabel(photos: selectedCount), enabled: selectedCount > 0 && !applying) { apply() }
            }
        }
    }


    private func accessTitle(_ action: LTAccessWording.Action) -> String {
        switch action {
        case .enable(let text), .openSettings(let text): return text
        }
    }

    /// The app's own "Full library (offline)" setting (or the iOS request); iOS Settings only when iOS
    /// access is what is missing.
    private func performAccess(_ action: LTAccessWording.Action) {
        switch action {
        case .enable:
            enabling = true
            Task {
                _ = await FullLibraryEnabler.enable(importer: model)
                enabling = false
                accessVersion += 1
                await load()
            }
        case .openSettings:
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
        }
    }

    private func slotButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(enabled ? Color.dsOnAccent : Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 54)
                .padding(.horizontal, 20)
                .background(enabled ? Color.accentColor : Color.dsFill, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .padding(.horizontal, Spacing.screen)
        .padding(.vertical, Spacing.s)
        .background(Color(uiColor: .systemGroupedBackground))
    }

    /// Reads Photos off the main thread.
    private func load() async {
        guard PhotoAccess.hasFullLibrary(), !assetIdentifiers.isEmpty else { return }
        let ids = assetIdentifiers
        let found = await Task.detached(priority: .userInitiated) { ImportPhotosMetadata.locationLoad(ids) }.value
        withoutLocation = found.withoutLocation
        clockLooksWrong = found.clockLooksWrong
        result = found.result
        if let matched = found.result { included = Set(matched.groups.filter(\.includedByDefault).map(\.id)) }
    }

    private func apply() {
        guard let result, !applying else { return }
        var locations: [String: CLLocation?] = [:]
        var changes: [MetadataChangeRecord.LocationChange] = []
        for group in result.groups where included.contains(group.id) {
            for match in group.matches {
                // Borrowed from a nearby iPhone photo: written with a radius, so Photos shows it as approximate.
                locations[match.photoID] = LocationMatcher.clLocation(for: match.point, in: group)
                changes.append(MetadataChangeRecord.LocationChange(assetID: match.photoID, latitude: match.point.latitude,
                                                                   longitude: match.point.longitude))
            }
        }
        applying = true
        errorText = nil
        let session = sessionID
        Task {
            // Kept before Photos is touched, so History can still undo it if the app stops mid-way. Written off
            // the main thread.
            let record = MetadataChangeRecord(sessionID: session ?? "", kind: .location, locationChanges: changes)
            let stored = session != nil && !SampleMode.isActive && !changes.isEmpty
            if stored { await Task.detached(priority: .userInitiated) { MetadataChangeStore.shared.record(record) }.value }
            do {
                // Only photos with no location now get one (one added elsewhere since is never replaced).
                let written = try await ImportPhotosMetadata.setLocations(locations)
                ImportLog.shared.append("Added a location to \(written.count) photos (Photos metadata)")
                UndoCenter.shared.post(LocationMatcher.undoTitle(photos: written.count)) {
                    Task.detached(priority: .userInitiated) {
                        // Clears only a location this change added and that is still there.
                        let plan = MetadataUndoPlanner.plan(for: record, current: ImportPhotosMetadata.states(record.locationChanges.map(\.assetID)))
                        var cleared: [String: CLLocation?] = [:]
                        for id in plan.clearLocations { cleared[id] = .some(nil) }
                        let accepted = (try? await ImportPhotosMetadata.setLocations(cleared)) != nil
                        if stored, accepted {
                            MetadataChangeStore.shared.markUndone(id: record.id, summary: "Undone with Undo right after the change.")
                        }
                        ImportLog.shared.append("Undid adding a location to \(accepted ? cleared.count : 0) photos")
                    }
                }
                applying = false
                dismiss()
            } catch {
                if stored { MetadataChangeStore.shared.markUndone(id: record.id, summary: "Photos did not accept the change. Nothing was changed.") }
                applying = false
                errorText = PlainError.line("Photos did not accept the change, so nothing was changed. Try again.", detail: error.localizedDescription)
            }
        }
    }
}

extension ImportPhotosMetadata {
    struct CaptureTimeLoad: @unchecked Sendable {
        var newest: PHAsset?
        var oldest: PHAsset?
        var detected: Int?
    }

    struct LocationLoad: @unchecked Sendable {
        var withoutLocation = 0
        var clockLooksWrong = false
        var result: LocationMatchResult?
    }

    /// Adjust Capture Time's preview: the oldest and newest photo, and a whole-hour offset other photos taken
    /// around them suggest.
    static func captureTimeLoad(_ assetIdentifiers: [String]) -> CaptureTimeLoad {
        var load = CaptureTimeLoad()
        let assets = self.assets(assetIdentifiers)
        let dated = assets.filter { $0.creationDate != nil }.sorted { $0.creationDate! < $1.creationDate! }
        load.newest = dated.last
        load.oldest = dated.first
        if let first = dated.first?.creationDate, let last = dated.last?.creationDate {
            let window: TimeInterval = 14 * 3600
            // Photos this app imported (earlier cards from the same camera) never stand for the phone's clock.
            let others = otherPhotos(from: first.addingTimeInterval(-window), to: last.addingTimeInterval(window),
                                     excluding: Set(assetIdentifiers).union(TravelPhotoLibrary.notPhoneSamples()), needsLocation: false)
            let phone = others.compactMap { $0.creationDate.map { LocationPoint(date: $0, latitude: 0, longitude: 0) } }
            let sample = stride(from: 0, to: dated.count, by: max(1, dated.count / 200)).map { dated[$0] }
            let pairs: [(camera: Date, phone: Date)] = sample.compactMap { asset in
                guard let date = asset.creationDate, let near = LocationMatcher.nearest(to: date, in: phone),
                      abs(near.date.timeIntervalSince(date)) <= window else { return nil }
                return (date, near.date)
            }
            load.detected = CaptureTimeShift.detectHours(pairs: pairs)
        }
        return load
    }

    /// Match Locations' preview.
    static func locationLoad(_ assetIdentifiers: [String]) -> LocationLoad {
        var load = LocationLoad()
        let assets = self.assets(assetIdentifiers)
        // Photos that already have a location are never overwritten and not counted.
        let photos = assets.filter { $0.location == nil && $0.mediaType == .image }
            .compactMap { asset in asset.creationDate.map { (id: asset.localIdentifier, date: $0) } }
        load.withoutLocation = photos.count
        guard let first = photos.map({ $0.date }).min(), let last = photos.map({ $0.date }).max() else {
            load.result = LocationMatchResult(groups: [], unmatched: 0)
            return load
        }
        // Capture time first: a whole-hour offset would put every photo in the wrong place. Photos this app
        // imported and locations only estimated (Fix Times, Match Locations) are never compared with.
        let notPhone = Set(assetIdentifiers).union(TravelPhotoLibrary.notPhoneSamples())
        let wide = otherPhotos(from: first.addingTimeInterval(-14 * 3600), to: last.addingTimeInterval(14 * 3600),
                                                    excluding: notPhone, needsLocation: false)
        let widePoints = wide.compactMap { $0.creationDate.map { LocationPoint(date: $0, latitude: 0, longitude: 0) } }
        let pairs: [(camera: Date, phone: Date)] = photos.prefix(200).compactMap { photo in
            guard let near = LocationMatcher.nearest(to: photo.date, in: widePoints),
                  abs(near.date.timeIntervalSince(photo.date)) <= 14 * 3600 else { return nil }
            return (photo.date, near.date)
        }
        if CaptureTimeShift.detectHours(pairs: pairs) != nil {
            load.clockLooksWrong = true
            return load
        }
        let phone = otherPhotos(from: first.addingTimeInterval(-LocationMatcher.window),
                                                     to: last.addingTimeInterval(LocationMatcher.window),
                                                     // A location another tool only estimated is not passed on.
                                                     excluding: notPhone,
                                                     needsLocation: true)
            .compactMap { asset -> LocationPoint? in
                guard let date = asset.creationDate, let location = asset.location else { return nil }
                return LocationPoint(date: date, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
            }
        load.result = LocationMatcher.match(photos: photos, phone: phone)
        return load
    }
}
