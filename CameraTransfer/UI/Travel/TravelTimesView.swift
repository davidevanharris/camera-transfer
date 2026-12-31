import SwiftUI
import UIKit

/// Fix Times and Add Locations from iPhone Photos. Reached from an import's Next Steps and its More menu
/// (that import's photos), and from Library Tools (a date range, or All Photos year by year).
struct TravelTimesView: View {
    @State private var model: TravelTimesModel
    private let checksAccess: Bool
    @Environment(\.openURL) private var openURL
    @State private var accessVersion = 0
    @State private var showAllUndecided = false
    @State private var showAllRuns = false
    private let autoPreview: Bool
    /// Screenshot mode only: once the preview is ready, scroll to it.
    private let scrollsToPreview: Bool
    private static let previewID = "travelPreview"

    init(model: TravelTimesModel, checksAccess: Bool = true, autoPreview: Bool = false, scrollsToPreview: Bool = false) {
        _model = State(initialValue: model)
        self.checksAccess = checksAccess
        self.autoPreview = autoPreview
        self.scrollsToPreview = scrollsToPreview
    }

    private var hasAccess: Bool { !checksAccess || PhotoAccess.hasFullLibrary() }

    var body: some View {
        ScrollViewReader { proxy in
        List {
            if !hasAccess {
                Section {
                    ForEach(FullLibraryGateWording.lines(feature: "Fixing times and adding locations", mode: PhotoAccess.mode(),
                                                         status: PhotoAccess.readWriteStatus(),
                                                         appName: AppIdentity.displayName), id: \.self) { line in
                        Text(line).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .id(accessVersion)
            } else {
                introSection
                if model.mode == .library { scopeSection }
                optionsSection
                clocksSection
                statusSection
                if model.phase == .preview, let plan = model.plan { previewSections(plan) }
                if !model.runs.isEmpty { runsSection }
            }
        }
        .navigationTitle(TravelWording.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { if hasAccess { slot } }
        .onDisappear { model.stopPreview() }
        .task {
            guard hasAccess else { return }
            if autoPreview, model.plan == nil { await model.preview() }
            if scrollsToPreview {
                try? await Task.sleep(nanoseconds: 600_000_000)
                proxy.scrollTo(Self.previewID, anchor: .top)
            }
        }
        }
    }

    // MARK: Sections

    private var introSection: some View {
        Section {
            Text(TravelWording.intro)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var scopeSection: some View {
        Section {
            Picker("Photos", selection: Binding(get: { model.libraryScope }, set: { model.libraryScope = $0; model.invalidate() })) {
                ForEach(TravelTimesModel.LibraryScope.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .disabled(model.isBusy)
            if model.libraryScope == .dates {
                DatePicker("From", selection: Binding(get: { model.start }, set: { model.start = $0; model.invalidate() }),
                           displayedComponents: .date)
                DatePicker("To", selection: Binding(get: { model.end }, set: { model.end = $0; model.invalidate() }),
                           in: model.start..., displayedComponents: .date)
            } else {
                if model.years.isEmpty {
                    Button("Count Photos by Year") { Task { await model.loadYears() } }
                        .frame(minHeight: HitTarget.minimum)
                        .disabled(model.isBusy)
                }
                ForEach(model.years) { year in
                    yearRow(year)
                }
            }
        } header: {
            Text("Which Photos").sectionLabel()
        } footer: {
            Text(model.libraryScope == .dates ? TravelWording.datesFooter : TravelWording.allPhotosFooter)
        }
    }

    private func yearRow(_ year: TravelYear) -> some View {
        Button {
            model.selectedYear = year.year
            model.invalidate()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(String(year.year)).readout(.figure).foregroundStyle(.primary)
                    Text(TravelWording.yearStatus(year, progress: model.progress))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if model.selectedYear == year.year {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                }
            }
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .disabled(model.isBusy)
        .accessibilityAddTraits(model.selectedYear == year.year ? .isSelected : [])
    }

    private var optionsSection: some View {
        Section {
            Toggle("Fix Times", isOn: Binding(get: { model.options.fixTimes }, set: { model.setFixTimes($0) }))
            Toggle("Add Approximate Locations", isOn: Binding(get: { model.options.addLocations }, set: { model.setAddLocations($0) }))
            if model.options.addLocations {
                Toggle("Add to \u{201C}\(TravelSettings.albumTitle)\u{201D} Album",
                       isOn: Binding(get: { model.useAlbum }, set: { model.setUseAlbum($0) }))
            }
        } footer: {
            Text(TravelWording.optionsFooter)
        }
        .disabled(model.isBusy)
    }

    private var clocksSection: some View {
        Section {
            ForEach(CameraModel.allCases) { camera in
                NavigationLink {
                    CameraClockEditor(camera: camera, model: model)
                } label: {
                    CameraClockRowLabel(name: camera.displayName, summary: TravelWording.clockSummary(model.clocks[camera.rawValue]))
                }
            }
        } header: {
            Text("Camera Clocks").sectionLabel()
        } footer: {
            Text(TravelWording.clocksFooter)
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        switch model.phase {
        case .working(let text):
            Section { StatusLabel(kind: .preparing, text: text) }
        case .writing(let done, let total):
            Section {
                StatusLabel(kind: .running, text: "Changing \(done.formatted()) of \(TravelFixPlanner.photos(total))\u{2026}",
                            progress: total > 0 ? Double(done) / Double(total) : nil)
            }
        default:
            EmptyView()
        }
        if let message = model.message {
            Section { Text(message).font(.body).fixedSize(horizontal: false, vertical: true) }
        }
        if let errorText = model.errorText {
            Section { Text(errorText).foregroundStyle(StatusStyle.red).fixedSize(horizontal: false, vertical: true) }
        }
    }

    @ViewBuilder
    private func previewSections(_ plan: TravelPlan) -> some View {
        Section {
            Text(TravelFixPlanner.summary(plan))
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text("Nothing changes until you tap the button.").font(.body)
            if !plan.unconfirmedCameras.isEmpty {
                StatusLabel(kind: .needsYou, text: TravelWording.unconfirmed(plan.unconfirmedCameras))
            }
        } header: {
            Text("Preview").sectionLabel()
        }
        .id(Self.previewID)
        if !plan.changedByHand.isEmpty {
            Section {
                StatusLabel(kind: .needsYou, text: TravelWording.changedByHand(plan.changedByHand.count))
                Toggle("Leave Their Dates as They Are", isOn: $model.leaveHandChangedDates)
                ForEach(Array(plan.changes.filter { plan.changedByHand.contains($0.id) }.prefix(5))) { change in changeRow(change) }
            } header: {
                Text("Date Changed by Hand (\(plan.changedByHand.count.formatted()))").sectionLabel()
            } footer: {
                Text(TravelWording.changedByHandFooter)
            }
        }
        let samples = Array(plan.changes.prefix(8))
        if !samples.isEmpty {
            Section {
                ForEach(samples) { change in changeRow(change) }
            } header: {
                Text("Examples").sectionLabel()
            } footer: {
                Text(TravelWording.previewFooter)
            }
        }
        if !plan.undecided.isEmpty {
            Section {
                ForEach(showAllUndecided ? plan.undecided : Array(plan.undecided.prefix(5))) { item in
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(item.reason.text).font(.body)
                        if item.stillChanged {
                            Text("Its time is still fixed; only the local time there is unknown.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if plan.undecided.count > 5 {
                    Button(showAllUndecided ? "Show Fewer" : "Show All \(plan.undecided.count.formatted())") {
                        showAllUndecided.toggle()
                    }
                    .frame(minHeight: HitTarget.minimum)
                }
            } header: {
                Text("Could Not Decide (\(plan.undecided.count.formatted()))").sectionLabel()
            }
        }
    }

    private func changeRow(_ change: TravelChange) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            ImportAssetThumb(identifier: change.id)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: Radius.thumbnail))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                if let shift = change.shift {
                    Text("Time \(TravelFixPlanner.shiftText(shift))").font(.body.weight(.semibold).monospaced())
                }
                if let local = change.localClock, let offset = change.localOffsetSeconds {
                    Text("Local time there: \(TravelWording.clockText(local)) (\(CameraHomeClock.utcLabel(offset))\(change.localOffsetApproximate ? ", estimated" : ""))")
                        .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
                if let location = change.location {
                    // Not a Label: in a list row its icon would move to the row's icon column, off the text.
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.xs) {
                        Image(systemName: "mappin.and.ellipse").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                        Text(TravelWording.approximate(location))
                    }
                    .font(.subheadline)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var runsSection: some View {
        Section {
            ForEach(showAllRuns ? model.runs : Array(model.runs.prefix(10))) { run in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(run.scopeTitle).font(.body.weight(.semibold))
                    Text(run.title).font(.subheadline).foregroundStyle(.secondary)
                    Text(TravelWording.runStatus(run)).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                    if run.state == .applied {
                        Button("Undo This Change") { Task { await model.undo(run) } }
                            .frame(minHeight: HitTarget.minimum)
                            .disabled(model.isBusy)
                    } else {
                        Button("Apply Again") { Task { await model.redo(run) } }
                            .frame(minHeight: HitTarget.minimum)
                            .disabled(model.isBusy)
                    }
                }
                .buttonStyle(.borderless)
            }
            if model.runs.count > 10 {
                Button(showAllRuns ? "Show Fewer" : "Show All \(model.runs.count.formatted())") {
                    showAllRuns.toggle()
                }
                .frame(minHeight: HitTarget.minimum)
            }
        } header: {
            Text("Past Changes").sectionLabel()
        } footer: {
            Text(TravelWording.runsFooter)
        }
    }

    // MARK: Bottom button

    @ViewBuilder
    private var slot: some View {
        if model.phase == .preview, let plan = model.plan {
            slotButton(plan.isEmpty ? (isYearMode ? "Mark \(model.selectedYear.map { String($0) } ?? "") Done" : "Nothing to Change")
                                    : TravelFixPlanner.buttonLabel(plan),
                       enabled: !plan.isEmpty || isYearMode) {
                Task { await model.apply() }
            }
        } else if !model.isBusy {
            slotButton(previewTitle, enabled: canPreview) { model.startPreview() }
        }
    }

    private var isYearMode: Bool { model.mode == .library && model.libraryScope == .allPhotos }

    private var previewTitle: String {
        if isYearMode, let year = model.selectedYear { return "Preview \(year)" }
        return "Preview Changes"
    }

    private var canPreview: Bool {
        guard model.options.fixTimes || model.options.addLocations else { return false }
        return !isYearMode || model.selectedYear != nil
    }

    private func slotButton(_ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        // The app's primary button: a dark label on amber (grey on graphite while it cannot be used).
        Button(action: action) {
            Text(title).font(.headline)
        }
        .buttonStyle(DSButtonStyle(kind: .primary, minHeight: 54))
        .disabled(!enabled)
        .padding(.horizontal, Spacing.screen)
        .padding(.vertical, Spacing.s)
        .background(Color.dsBackground)
        .overlay(alignment: .top) { Rectangle().fill(Color.dsSeparator).frame(height: 0.5) }
    }
}

// MARK: - One camera's clock

struct CameraClockEditor: View {
    let camera: CameraModel
    let model: TravelTimesModel
    @State private var draft: CameraHomeClock
    @State private var suggestion: CameraClockSuggestion?
    @State private var looking = false

    init(camera: CameraModel, model: TravelTimesModel) {
        self.camera = camera
        self.model = model
        _draft = State(initialValue: model.clocks[camera.rawValue]
                       ?? CameraHomeClock.make(cameraKey: camera.rawValue, zone: .current))
    }

    var body: some View {
        Form {
            Section {
                Text("\(camera.displayName)\u{2019}s clock is always set to:")
                    .font(.body)
                Text(TravelWording.clockSummary(draft, showState: false))
                    .readout(.figure)
                    .accessibilityAddTraits(.isHeader)
            } footer: {
                Text(TravelWording.editorFooter)
            }
            Section(header: Text("Time Zone").sectionLabel()) {
                Stepper(value: Binding(get: { draft.fixedOffsetSeconds / 900 },
                                       set: { draft.fixedOffsetSeconds = $0 * 900; draft.followsDaylightSaving = false; draft.confirmed = false }),
                        in: -48...56) {
                    LabeledContent("Offset") { Text(CameraHomeClock.utcLabel(draft.fixedOffsetSeconds)).readout() }
                }
                Button("Use This \(DeviceWords.word)\u{2019}s Time Zone") {
                    draft = CameraHomeClock.make(cameraKey: camera.rawValue, zone: .current)
                }
                .frame(minHeight: HitTarget.minimum)
                Toggle("Clock Changes for Daylight Saving", isOn: Binding(get: { draft.followsDaylightSaving },
                                                                       set: { draft.followsDaylightSaving = $0; draft.confirmed = false }))
                    .disabled(TimeZone(identifier: draft.zoneIdentifier)?.secondsFromGMT(for: Date()) != draft.fixedOffsetSeconds)
            }
            Section {
                Stepper(value: Binding(get: { Int(draft.driftSeconds) / 10 },
                                       set: { draft.driftSeconds = TimeInterval($0 * 10); draft.confirmed = false }),
                        in: -180...180) {
                    LabeledContent("Clock Is") { Text(TravelWording.drift(draft.driftSeconds)).readout() }
                }
            } header: {
                Text("Fast or Slow").sectionLabel()
            } footer: {
                Text("Only if the camera\u{2019}s clock runs ahead or behind. Most cameras are within a minute.")
            }
            Section {
                if let suggestion {
                    Text(TravelWording.suggestion(suggestion)).font(.body).fixedSize(horizontal: false, vertical: true)
                    Button("Use Suggestion") {
                        let zone = CameraClockSuggester.zone(forOffset: suggestion.offsetSeconds, at: Date())
                        draft = CameraHomeClock(cameraKey: camera.rawValue, zoneIdentifier: zone.identifier,
                                                fixedOffsetSeconds: suggestion.offsetSeconds, driftSeconds: suggestion.driftSeconds)
                    }
                    .frame(minHeight: HitTarget.minimum)
                } else if looking {
                    StatusLabel(kind: .preparing, text: "Comparing with iPhone photos\u{2026}")
                } else {
                    Button("Suggest from Photos") {
                        looking = true
                        Task {
                            suggestion = await model.suggestion(for: camera.rawValue)
                            looking = false
                        }
                    }
                    .frame(minHeight: HitTarget.minimum)
                }
            } footer: {
                Text("Compares this camera\u{2019}s photos with iPhone photos taken minutes apart, on this \(DeviceWords.word).")
            }
            Section {
                Button(draft.confirmed ? "Confirmed" : "This Is Right") {
                    draft.confirmed = true
                    model.setClock(draft)
                }
                .frame(minHeight: HitTarget.minimum)
                .disabled(draft.confirmed)
            } footer: {
                Text(TravelWording.confirmFooter(unsaved: !draft.confirmed && draft != model.clocks[camera.rawValue]))
            }
        }
        .navigationTitle("Camera Clock")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › Cameras › Camera Clocks: the same per-camera settings outside a run.
struct CameraClocksPage: View {
    /// Made once, when the page first shows (not on every redraw: it reads the stored runs).
    @State private var model: TravelTimesModel?
    @AppStorage(TravelSettings.autoStepKey) private var autoStep = true

    var body: some View {
        // Not a Group: an empty Group has no view for `onAppear` to hang on, so the model was never
        // made and the page stayed blank.
        ZStack {
            if let model { form(model) } else { Color.clear }
        }
        .onAppear {
            if model == nil { model = TravelTimesModel(library: TravelPhotoLibrary(), mode: .library) }
        }
        .navigationTitle("Camera Clocks")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func form(_ model: TravelTimesModel) -> some View {
        let anyConfirmed = model.clocks.values.contains(where: \.confirmed)
        return Form {
            Section {
                ForEach(CameraModel.allCases) { camera in
                    NavigationLink {
                        CameraClockEditor(camera: camera, model: model)
                    } label: {
                        CameraClockRowLabel(name: camera.displayName, summary: TravelWording.clockSummary(model.clocks[camera.rawValue]))
                    }
                }
            } header: {
                Text("Cameras").sectionLabel()
            } footer: {
                Text(TravelWording.clocksFooter)
            }
            Section {
                // Off and unavailable until a clock is confirmed: the step is not offered before then.
                Toggle("Offer After Each Import", isOn: Binding(get: { anyConfirmed && autoStep }, set: { autoStep = $0 }))
                    .disabled(!anyConfirmed)
            } footer: {
                Text(anyConfirmed
                     ? "After an import, \u{201C}\(TravelWording.title)\u{201D} is the first next step. It always shows a preview first."
                     : "Confirm a camera\u{2019}s clock above first. Then, after an import, \u{201C}\(TravelWording.title)\u{201D} is the first next step. It always shows a preview first.")
            }
        }
    }
}

/// A camera and its clock setting ("UTC+01:00, daylight saving") as a readout.
struct CameraClockRowLabel: View {
    let name: String
    let summary: String

    var body: some View {
        LabeledContent {
            Text(summary).readout().foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        } label: {
            Text(name)
        }
    }
}

// MARK: - Words

enum TravelWording {
    static let title = "Fix Times and Add Locations"
    static func changedByHand(_ n: Int) -> String {
        n == 1 ? "1 photo has a date that was changed since import, in Photos or another app. Fix Times would replace it."
            : "\(n.formatted()) photos have a date that was changed since import, in Photos or another app. Fix Times would replace those dates."
    }
    static let changedByHandFooter = "Turn on to keep the dates you set. Their locations are still added. A change by whole hours made before this app ever changed the photo cannot be told from a time zone, so it is not listed."
    static let toolSubtitle = "From iPhone photos: camera times in step, and approximate places. Preview first."
    static let intro = "Your cameras\u{2019} clocks stay on one time zone. Photos taken with this \(DeviceWords.word) show where you were and in which time zone, so camera photos can get the right time and an approximate location."
    static let datesFooter = "Photos taken between these dates."
    static let allPhotosFooter = "Goes through your whole library a year at a time. Each year shows a preview first; you can stop and continue later."
    static let optionsFooter = "Locations are added only to photos without one and are marked approximate. Times change only for cameras whose clock you confirmed. Changes go to the details saved in Photos, not to the image files."
    static let clocksFooter = "Set once per camera: the time zone its clock is on. Nothing changes for a camera until you confirm it."
    static let editorFooter = "If you never change the camera\u{2019}s time zone when you travel, this is the zone it was set to at home."
    static let previewFooter = "Times are set to the true moment, so camera photos sort next to iPhone photos. Photos shows them in the time zone it saved them with."
    static let runsFooter = "Undo puts back exactly what each change replaced, and only where nothing changed since. Apply Again does the same change again."

    static func clockSummary(_ clock: CameraHomeClock?, showState: Bool = true) -> String {
        guard let clock else { return "Not set" }
        var text = clock.offsetLabel()
        if clock.followsDaylightSaving { text += ", daylight saving" }
        if showState && !clock.confirmed { text += " (not confirmed)" }
        return text
    }

    static func unconfirmed(_ keys: Set<String>) -> String {
        let names = keys.sorted().map { CameraModel(rawValue: $0)?.displayName ?? $0 }
        return "Confirm the clock of \(names.joined(separator: ", ")) to change its photos."
    }

    static func approximate(_ location: TravelApproxLocation) -> String {
        let radius = location.radiusMetres < 1_000 ? "\(Int((location.radiusMetres / 100).rounded(.up)) * 100) m"
            : String(format: "%.1f km", location.radiusMetres / 1_000)
        return "Approximate location, within about \(radius)"
    }

    static func clockText(_ naive: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: naive)
    }

    /// Below the camera clock editor's This Is Right.
    static func confirmFooter(unsaved: Bool) -> String {
        unsaved ? "Not saved yet. Tap This Is Right to keep these settings; going back without it leaves the clock as it was."
            : "Times of this camera\u{2019}s photos change only once you confirm."
    }

    static func drift(_ seconds: TimeInterval) -> String {
        guard seconds != 0 else { return "On time" }
        let total = Int(abs(seconds))
        let text = total < 60 ? "\(total) s" : total % 60 == 0 ? "\(total / 60) min" : "\(total / 60) min \(total % 60) s"
        return seconds > 0 ? "\(text) fast" : "\(text) slow"
    }

    static func suggestion(_ s: CameraClockSuggestion) -> String {
        var text = "Suggested: \(CameraHomeClock.utcLabel(s.offsetSeconds))"
        if s.driftSeconds != 0 { text += ", \(drift(s.driftSeconds))" }
        return text + " (\(s.support) photos taken minutes apart agree)."
    }

    static func yearStatus(_ year: TravelYear, progress: TravelLibraryProgress) -> String {
        if progress.writtenYears[year.year] != nil { return "Done" }
        if progress.emptyYears.contains(year.year) { return "Checked, nothing to change" }
        return year.withoutLocation == 1 ? "1 item without a location" : "\(year.withoutLocation.formatted()) items without a location"
    }

    static func runStatus(_ run: TravelRun) -> String {
        var text = run.state == .undone ? "Undone" : "Applied \(run.appliedAt.formatted(date: .abbreviated, time: .shortened))"
        if run.locationCount > 0 {
            switch run.accuracyKept {
            case true?: text += " \u{00B7} Photos keeps the approximate radius"
            case false?:
                let inAlbum = run.items.contains(where: \.addedToAlbum)
                text += inAlbum ? " \u{00B7} Photos did not keep the radius; the album and this list mark them"
                    : " \u{00B7} Photos did not keep the radius; only this list marks them"
            case nil: break
            }
        }
        return text
    }
}
