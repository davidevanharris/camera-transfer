import SwiftUI

/// F6: read-only checks of the whole library, each with a list to look through and "Add to Album".
struct HealthCheckView: View {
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
            Section {
                Button {
                    model.runHealthCheck()
                } label: {
                    Label(model.health == nil ? "Check My Library" : "Check Again", systemImage: "stethoscope")
                }
                .disabled(!full || model.isRunning)
            } footer: {
                Text("Read-only: nothing in Photos is changed. You can add each list to an album to look at it in Photos.")
            }

            LTProgressSection(model: model, jobs: [.health, .album])
            LTMessageSection(model: model)

            if let report = model.health {
                Section {
                    ForEach(LTHealthCategory.allCases) { category in
                        NavigationLink {
                            HealthListView(category: category)
                        } label: {
                            LabeledContent {
                                Text(LTFormat.count(report.count(category)))
                                    .monospacedDigit()
                            } label: {
                                Label(category.title, systemImage: category.symbol)
                            }
                        }
                        .disabled(report.count(category) == 0)
                    }
                } header: {
                    Text("Findings")
                } footer: {
                    Text(report.isClean ? "Nothing to fix among \(LTFormat.items(report.scanned))." : "Checked \(LTFormat.items(report.scanned)).")
                }
            }
        }
        .navigationTitle("Health Check")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One finding's list.
struct HealthListView: View {
    let category: LTHealthCategory
    private var model: LibraryToolsModel { .shared }
    @State private var shown = 200
    @State private var confirmAdd = false
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 56

    var body: some View {
        let items = model.health?.items(category) ?? []
        Form {
            Section {
                Text(category.explanation)
                    .fixedSize(horizontal: false, vertical: true)
                if let album = category.albumTitle, !items.isEmpty {
                    Button {
                        confirmAdd = true
                    } label: {
                        Label("Add to \u{201C}\(album)\u{201D}\u{2026}", systemImage: "rectangle.stack.badge.plus")
                    }
                    .disabled(model.isRunning)
                }
            }
            LTProgressSection(model: model, jobs: [.album])
            LTMessageSection(model: model)
            Section {
                ForEach(items.prefix(shown)) { item in
                    row(item)
                }
                LTShowMoreButton(shown: shown, total: items.count) { shown += 200 }
            } header: {
                Text(LTFormat.items(items.count))
            }
        }
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Add to \u{201C}\(category.albumTitle ?? "")\u{201D}?", isPresented: $confirmAdd, titleVisibility: .visible) {
            Button("Add \(LTFormat.items(items.reduce(0) { $0 + $1.assetIDs.count }))") { model.addHealthListToAlbum(category) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only adds to the album; nothing is changed or deleted. Items already in the album are not added again.")
        }
    }

    private func row(_ item: LTHealthItem) -> some View {
        HStack(alignment: .center, spacing: Spacing.m) {
            if item.assetIDs.isEmpty {
                Image(systemName: "doc")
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
                Text(LTDates.text(item.created))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
