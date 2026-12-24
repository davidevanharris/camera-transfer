import SwiftUI
import Photos
import UIKit

// MARK: - The day list

/// Best Photos > Apple Photos > Days: tick several days, then one button runs them one at a time. Finished
/// days keep a checkmark and open their saved picks; the running day opens its live results. Sections for
/// the setup Form; presentations (the Forget question, the pushed screens) hang on the Form, not on rows.
struct BestDaysListSection: View {
    let runner: BestDaysRunner
    /// Open a day: its live results while running, else its saved picks.
    var onOpen: (BestDayKey) -> Void
    var onForget: () -> Void

    var body: some View {
        Section {
            let days = runner.days
            if days.isEmpty {
                if runner.isCounting {
                    HStack(spacing: Spacing.s) {
                        ProgressView()
                        Text("Counting photos\u{2026}").foregroundStyle(.secondary)
                    }
                } else {
                    Text(BestDaysWording.noDays).foregroundStyle(.secondary)
                }
            }
            ForEach(days, id: \.self) { day in
                row(day)
            }
            Button(BestDaysWording.showEarlier) { runner.showEarlierDays() }
                .frame(minHeight: HitTarget.minimum)
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text(BestDaysWording.sectionTitle).sectionLabel()
                Spacer()
                if !runner.selection.isEmpty {
                    Button(BestDaysWording.clear) { runner.clearSelection() }
                        .font(.subheadline.weight(.semibold))
                        .textCase(nil)
                } else if !runner.selectableDays.isEmpty {
                    Button(BestDaysWording.selectAll) { runner.selectAll() }
                        .font(.subheadline.weight(.semibold))
                        .textCase(nil)
                }
            }
        }
        Section {
            Button {
                runner.runSelected()
            } label: {
                Label(BestDaysWording.findButton(runner.runnableSelection), systemImage: "sparkles")
                    .frame(minHeight: HitTarget.minimum)
            }
            .disabled(runner.runnableSelection.isEmpty)
            if runner.isActive {
                Button(BestDaysWording.stop, role: .destructive) { runner.stop() }
                    .frame(minHeight: HitTarget.minimum)
            } else if !runner.queue.leftToDo.isEmpty {
                Button(BestDaysWording.resumeButton(runner.queue.leftToDo.count)) { runner.resume() }
                    .frame(minHeight: HitTarget.minimum)
            }
            if !runner.records.isEmpty {
                Button(BestDaysWording.forget, role: .destructive) { onForget() }
                    .frame(minHeight: HitTarget.minimum)
            }
        } footer: {
            Text(BestDaysWording.footer)
        }
    }

    @ViewBuilder
    private func row(_ day: BestDayKey) -> some View {
        let state = runner.state(of: day)
        let selected = runner.selection.contains(day)
        let name = BestDaysWording.dayName(day)
        let detail = state == .running ? runner.runningDetail
            : BestDaysWording.detail(state, record: runner.records[day], count: runner.counts[day])
        BestDayRow(name: name, state: state, detail: detail, selected: selected,
                   fraction: state == .running ? runner.runningFraction : nil,
                   onTap: {
                       switch state {
                       case .running, .done: onOpen(day)
                       case .notRun, .stopped, .failed: runner.toggle(day)
                       case .waiting: break
                       }
                   },
                   onRetry: { runner.retry(day) })
            .swipeActions(edge: .trailing) {
                switch state {
                case .waiting, .stopped, .failed:
                    Button(BestDaysWording.remove, role: .destructive) { runner.remove(day) }
                case .notRun, .running, .done:
                    EmptyView()
                }
            }
            .accessibilityAction(named: Text(BestDaysWording.remove)) {
                if case .waiting = state { runner.remove(day) }
            }
    }
}

/// One day: a tick circle (days that can run), a clock (waiting) or a spinner (running); the day and what
/// is happening; a checkmark when done, or Retry.
struct BestDayRow: View {
    let name: String
    let state: BestDayRowState
    let detail: String?
    let selected: Bool
    var fraction: Double?
    var onTap: () -> Void
    var onRetry: () -> Void

    var body: some View {
        HStack(spacing: Spacing.m) {
            Button(action: onTap) {
                HStack(spacing: Spacing.m) {
                    leading
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .foregroundStyle(.primary)
                        if let detail {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(detailColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let fraction {
                            ProgressView(value: fraction)
                                .padding(.top, 2)
                        }
                    }
                    Spacer(minLength: Spacing.s)
                    trailing
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(state == .waiting)
            .accessibilityLabel(BestDaysWording.accessibility(day: name, detail: detail, selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
            switch state {
            case .stopped, .failed:
                Button(BestDaysWording.retry, action: onRetry)
                    .buttonStyle(.borderless)
            default:
                EmptyView()
            }
        }
        .frame(minHeight: HitTarget.minimum)
    }

    @ViewBuilder
    private var leading: some View {
        switch state {
        case .waiting:
            Image(systemName: "clock").foregroundStyle(.secondary).accessibilityHidden(true)
        case .running:
            ProgressView().accessibilityHidden(true)
        case .done:
            Image(systemName: "photo.on.rectangle").foregroundStyle(.secondary).accessibilityHidden(true)
        case .notRun, .stopped, .failed:
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch state {
        case .done(.upToDate):
            Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.green)
                .accessibilityHidden(true)
            chevron
        case .done:
            Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.orange)
                .accessibilityHidden(true)
            chevron
        case .running:
            chevron
        case .notRun, .waiting, .stopped, .failed:
            EmptyView()
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
    }

    private var detailColor: Color {
        switch state {
        case .done(.newPhotos), .done(.analysisChanged), .stopped: return .orange
        case .failed: return .red
        default: return .secondary
        }
    }
}

// MARK: - Opening a day

/// What a day opens: the live results while it runs (the same screen as a single day), otherwise its saved
/// picks. When the running day finishes while it is open, the saved picks take its place.
struct BestDayDestination: View {
    let runner: BestDaysRunner
    let day: BestDayKey

    var body: some View {
        if runner.queue.running == day {
            BestOfDayResultsView(model: runner.model)
        } else if let record = runner.records[day] {
            BestDaySavedView(runner: runner, record: record)
        } else {
            ContentUnavailableView(BestDaysWording.dayName(day), systemImage: "calendar",
                                   description: Text(BestDaysWording.detail(runner.state(of: day), record: nil, count: runner.counts[day]) ?? ""))
        }
    }
}

/// A finished day's saved picks, shown at once from the saved list (nothing is analysed again). Hearts
/// set Favorites in Apple Photos. Run Again queues the day; its picks are replaced when the new run finishes.
struct BestDaySavedView: View {
    let runner: BestDaysRunner
    let record: BestDayRecord

    @State private var present: [BestDayRecord.Asset] = []
    @State private var favorites: Set<String> = []
    @State private var loaded = false
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    private var state: BestDayRowState { runner.state(of: record.day) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text(BestDaysWording.savedHeader(record))
                    .font(.subheadline)
                switch state {
                case .done(.newPhotos(let added)):
                    Label(BestDaysWording.newPhotos(added), systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.orange)
                case .done(.analysisChanged):
                    Label(BestDaysWording.analysisChanged, systemImage: "exclamationmark.circle")
                        .font(.footnote).foregroundStyle(.orange)
                case .waiting, .running:
                    Label(BestDaysWording.waiting, systemImage: "clock").font(.footnote).foregroundStyle(.secondary)
                default:
                    EmptyView()
                }
                if loaded, let missing = BestPhotosRunWording.missing(record.assets.count - present.count) {
                    Text(missing).font(.footnote).foregroundStyle(.secondary)
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: Spacing.xs)], spacing: Spacing.xs) {
                    ForEach(present) { asset in
                        BestDaySavedTile(identifier: asset.identifier, isVideo: asset.isVideo,
                                         favorite: favorites.contains(asset.identifier)) {
                            toggleFavorite(asset.identifier)
                        }
                    }
                }
                if loaded && present.isEmpty {
                    Text(BestDaysWording.picks(0)).foregroundStyle(.secondary)
                }
            }
            .padding(Spacing.m)
        }
        .navigationTitle(BestDaysWording.dayName(record.day))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(BestDaysWording.runAgain) {
                    runner.runAgain(record.day)
                    dismiss()
                }
                .disabled(state == .waiting || state == .running)
            }
        }
        .task(id: record.picks) { await load() }
    }

    /// Which saved picks are still in the library, and which are Favorites now.
    private func load() async {
        let assets = record.assets
        guard !SampleMode.isActive else {
            present = assets
            loaded = true
            return
        }
        let found = await Task.detached(priority: .userInitiated) { () -> (Set<String>, Set<String>) in
            let info = CullPhotosUserState.fetch(assets.map(\.identifier))
            return (Set(info.keys), Set(info.filter { $0.value.favorite }.map(\.key)))
        }.value
        present = assets.filter { found.0.contains($0.identifier) }
        favorites = found.1
        loaded = true
    }

    private func toggleFavorite(_ identifier: String) {
        let value = !favorites.contains(identifier)
        if value { favorites.insert(identifier) } else { favorites.remove(identifier) }
        CullHeartFeedback.tapped(on: value)
        guard !SampleMode.isActive else { return }
        Task {
            do {
                try await CullPhotosUserState.setFavorite(value, identifiers: [identifier])
                message = nil
            } catch {
                if value { favorites.remove(identifier) } else { favorites.insert(identifier) }
                message = PlainError.line("The Favorite wasn't changed in Photos; try again.", detail: error.localizedDescription)
            }
        }
    }
}

/// One saved pick: a square thumbnail from Photos (never downloaded from iCloud here) and a heart.
struct BestDaySavedTile: View {
    let identifier: String
    let isVideo: Bool
    let favorite: Bool
    var onHeart: () -> Void

    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else if SampleMode.isActive {
                    Image(systemName: isVideo ? "video" : "photo").foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .overlay(alignment: .topLeading) {
                if isVideo {
                    Image(systemName: "video.fill").font(.caption).foregroundStyle(.white)
                        .padding(Spacing.xs).shadow(radius: 2).accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                Button(action: onHeart) {
                    Image(systemName: favorite ? "heart.fill" : "heart")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(favorite ? .pink : .white)
                        .shadow(radius: 2)
                        .frame(width: HitTarget.minimum, height: HitTarget.minimum)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(favorite ? "Remove from Favorites" : "Favorite")
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .task(id: identifier) {
                guard !SampleMode.isActive, image == nil else { return }
                guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else { return }
                let result = await PhotosImageRequest.request(asset, targetSize: CGSize(width: 360, height: 360),
                                                              deliveryMode: .opportunisticSingle, network: false)
                if let cg = result.image, !Task.isCancelled { image = UIImage(cgImage: cg) }
            }
    }
}
