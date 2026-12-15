import SwiftUI

/// F6 Library Check: read-only findings over the whole library, grouped into Needs You and Worth a
/// Look. Each list can be added to an album (with Undo); the app never edits a photo.
struct LibraryCheckView: View {
    private var model: LibraryToolsModel { .shared }
    @State private var accessCheck = 0

    var body: some View {
        let _ = accessCheck
        let full = model.hasFullLibrary
        Form {
            if !full {
                Section { LTAccessCard(onChange: { accessCheck += 1 }) }
                    .listRowInsets(EdgeInsets())
            }
            LTProgressSection(model: model, jobs: [.health, .index])
            LTMessageSection(model: model)

            if let report = model.health, model.job != .health {
                Section {
                    HStack(alignment: .top, spacing: Spacing.m) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(Color.dsSuccess)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text("Checked \(LTFormat.items(report.scanned))")
                                .font(.headline)
                            Text("\(checkedWhen(report.checkedAt)), on this device only")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Button("Check Again") { model.runLibraryCheck() }
                        .disabled(!full || model.isRunning)
                }

                let needs = LTHealthCategory.allCases.filter { $0.group == .needsYou && report.count($0) > 0 }
                if needs.isEmpty {
                    Section {
                        Label("Nothing needs you", systemImage: "checkmark.circle")
                    } header: {
                        Text("Needs You")
                    }
                } else {
                    Section {
                        ForEach(needs) { row($0, report: report) }
                    } header: {
                        Text("Needs You")
                    }
                }

                let worth = LTHealthCategory.allCases.filter { $0.group == .worthALook && report.count($0) > 0 }
                if !worth.isEmpty || !model.similarGroups.isEmpty {
                    Section {
                        if !model.similarGroups.isEmpty {
                            NavigationLink {
                                SimilarPhotosView()
                            } label: {
                                LTCheckRow(title: "\(LTFormat.count(model.similarGroups.count)) \(model.similarGroups.count == 1 ? "group" : "groups") of similar photos",
                                           subtitle: model.similarSummary.bytes > 0 ? "Could free about \(LTFormat.bytes(model.similarSummary.bytes))" : "Similar Photos",
                                           symbol: "square.on.square")
                            }
                        }
                        ForEach(worth) { row($0, report: report) }
                    } header: {
                        Text("Worth a Look")
                    }
                }
            } else if model.job != .health {
                Section {
                    Text("Looks through your whole library for photos with a wrong date, RAW and JPEG pairs split in two, RAWs without a JPEG, videos without a location and photos kept only in this app. It only reads; nothing is changed.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .navigationTitle("Library Check")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            if full && !model.isRunning { model.runLibraryCheck() }
        }
        .safeAreaInset(edge: .bottom) {
            LTBottomBar(model: model, primaryTitle: model.health == nil ? "Check My Library" : nil,
                        primaryEnabled: full && !model.isRunning) {
                model.runLibraryCheck()
            }
        }
    }

    private func row(_ category: LTHealthCategory, report: LTHealthReport) -> some View {
        NavigationLink {
            LibraryCheckListView(category: category)
        } label: {
            LTCheckRow(title: category.title(report.count(category)), subtitle: category.subtitle, symbol: category.symbol)
        }
    }

    private func checkedWhen(_ date: Date?) -> String {
        guard let date else { return "Just now" }
        let time = date.formatted(date: .omitted, time: .shortened)
        return Calendar.current.isDateInToday(date) ? "Today at \(time)" : date.formatted(date: .abbreviated, time: .shortened)
    }
}

/// "9 photos with a wrong date" / "Camera clock was probably reset".
struct LTCheckRow: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            IconTile(symbol: symbol, tint: .accentColor, size: 34)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(title)
                    .font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minHeight: 56, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One finding: a sentence from the data, the photos, how to fix it in Photos, and "Add 9 to Album".
struct LibraryCheckListView: View {
    let category: LTHealthCategory
    private var model: LibraryToolsModel { .shared }
    @State private var shown = 200
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 56

    var body: some View {
        let items = model.health?.items(category) ?? []
        let photoCount = items.reduce(0) { $0 + $1.assetIDs.count }
        Form {
            Section {
                Text(category.explanation(items))
                    .fixedSize(horizontal: false, vertical: true)
            }
            LTProgressSection(model: model, jobs: [.album])
            Section {
                ForEach(items.prefix(shown)) { item in
                    row(item)
                }
                LTShowMoreButton(shown: shown, total: items.count) { shown += 200 }
            } footer: {
                Text(category.fixInPhotos)
            }
        }
        .navigationTitle(category.screenTitle)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            LTBottomBar(model: model,
                        primaryTitle: category.albumTitle == nil || photoCount == 0 ? nil : "Add \(LTFormat.count(photoCount)) to Album",
                        primaryEnabled: !model.isRunning) {
                model.addCheckListToAlbum(category)
            }
        }
    }

    private func row(_ item: LTHealthItem) -> some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            if item.assetIDs.isEmpty {
                Image(systemName: "iphone")
                    .font(.title2)
                    .foregroundStyle(.secondary)
                    .frame(width: side, height: side)
                    .accessibilityHidden(true)
            } else {
                HStack(spacing: Spacing.xs) {
                    ForEach(item.assetIDs, id: \.self) { id in
                        LTThumbnail(id: id, side: side)
                    }
                }
            }
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(item.detail)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if item.created != nil || category != .badDates {
                    Text(LTDates.text(item.created))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
