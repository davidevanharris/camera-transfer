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
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text("Checked \(LTFormat.items(report.scanned))")
                            .font(.headline)
                        Text("\(checkedWhen(report.checkedAt)). Checked from the details Photos keeps (dates, file names, sizes, location present or not); no pictures were opened.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    Button("Check Again") { model.runLibraryCheck() }
                        .disabled(!full || model.isRunning)
                }

                let needed = LTHealthCategory.allCases.filter { $0.group == .actionNeeded && !model.checkItems($0).isEmpty }
                Section {
                    if needed.isEmpty {
                        Label("Nothing needs action", systemImage: "minus.circle.fill")
                    } else {
                        ForEach(needed) { row($0) }
                    }
                } header: {
                    Text("Action Needed").sectionLabel()
                }

                let suggestions = LTHealthCategory.allCases.filter { $0.group == .suggestions && !model.checkItems($0).isEmpty }
                if !suggestions.isEmpty || !model.similarGroups.isEmpty {
                    Section {
                        if !model.similarGroups.isEmpty {
                            NavigationLink {
                                SimilarPhotosView()
                            } label: {
                                let bytes = model.similarGroups.reduce(Int64(0)) { $0 + $1.totalBytes }
                                LTCheckRow(title: "\(LTFormat.count(model.similarGroups.count)) \(model.similarGroups.count == 1 ? "group" : "groups") of similar photos",
                                           subtitle: bytes > 0 ? "About \(LTFormat.bytes(bytes)) in similar photos" : "Similar Photos",
                                           symbol: "square.on.square")
                            }
                        }
                        ForEach(suggestions) { row($0) }
                    } header: {
                        Text("Suggestions").sectionLabel()
                    }
                }
            } else if model.job != .health {
                Section {
                    Text("Looks through your whole library for items not yet in Photos, possible date errors, possible RAW pairs, RAWs without a JPEG and videos without location data. It only reads; nothing is changed.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                LTInlinePrimary(model: model, title: "Check My Library", enabled: full && !model.isRunning) {
                    model.runLibraryCheck()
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

    private func row(_ category: LTHealthCategory) -> some View {
        NavigationLink {
            LibraryCheckListView(category: category)
        } label: {
            LTCheckRow(title: category.title(model.checkItems(category).count), subtitle: category.subtitle, symbol: category.symbol)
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

/// One finding: the evidence in one paragraph, the photos, what the action changes, and "Add 9 to Album".
/// "Not a Date Error" (More) takes the list off the report.
struct LibraryCheckListView: View {
    let category: LTHealthCategory
    private var model: LibraryToolsModel { .shared }
    @State private var shown = 200
    @State private var confirmDismiss = false
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 56

    var body: some View {
        let items = model.checkItems(category)
        let photoCount = items.reduce(0) { $0 + $1.assetIDs.count }
        let main: String? = category.albumTitle == nil || photoCount == 0 ? nil : "Add \(LTFormat.count(photoCount)) to Album"
        Form {
            Section {
                Text(category.explanation(items))
                    .fixedSize(horizontal: false, vertical: true)
            }
            LTProgressSection(model: model, jobs: [.album])
            LTInlinePrimary(model: model, title: main, enabled: !model.isRunning) { model.addCheckListToAlbum(category) }
            Section {
                ForEach(items.prefix(shown)) { item in
                    row(item)
                }
                LTShowMoreButton(shown: shown, total: items.count) { shown += 200 }
            } footer: {
                if let album = category.albumTitle {
                    Text("Adds them to the album \u{201C}\(album)\u{201D}. \(category.fixInPhotos)")
                } else {
                    Text(category.fixInPhotos)
                }
            }
        }
        .navigationTitle(category.screenTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if category == .badDates && !items.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    // One action: a plain button. Its confirmation is the dialog below; a menu would only add a
                    // step and could drop the dialog while it closes.
                    Button { confirmDismiss = true } label: {
                        Image(systemName: "eye.slash")
                    }
                    .accessibilityLabel("Not a Date Error")
                }
            }
        }
        .confirmationDialog("Not a date error?", isPresented: $confirmDismiss, titleVisibility: .visible) {
            Button("Not a Date Error") {
                model.dismissChecks(category)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These \(LTFormat.photos(items.count)) will not be listed again. Nothing in Photos changes.")
        }
        .safeAreaInset(edge: .bottom) {
            LTBottomBar(model: model, primaryTitle: main, primaryEnabled: !model.isRunning) {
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
