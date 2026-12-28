import SwiftUI

/// Library Tools: duplicates, health check, subject albums and favorites not yet in an album, for the whole Photos library. Opened from
/// Settings › Photos. Everything runs on the device; nothing is deleted.
struct LibraryToolsView: View {
    private var model: LibraryToolsModel { .shared }
    @AppStorage(SettingsKey.photoAccessMode) private var photoMode = PhotoAccessMode.addOnly.rawValue
    @Environment(\.scenePhase) private var scenePhase
    @State private var accessCheck = 0

    var body: some View {
        let _ = (photoMode, accessCheck)
        let full = model.hasFullLibrary
        Form {
            if !full {
                Section {
                    LTAccessCard(onChange: { accessCheck += 1 })
                }
                .listRowInsets(EdgeInsets())
            }

            LTProgressSection(model: model, jobs: [.index])
            LTMessageSection(model: model)

            // Works with limited access too (on the photos picked), so it is not disabled with the others.
            Section {
                NavigationLink {
                    LibraryAnalysisView()
                } label: {
                    LTToolRow(title: LibraryAnalysisWording.title, subtitle: LibraryAnalysisWording.toolSubtitle,
                              symbol: "chart.bar.xaxis")
                }
            }

            Section {
                NavigationLink {
                    SimilarPhotosView()
                } label: {
                    LTToolRow(title: "Similar Photos", subtitle: "Groups look-alikes for you to review. Nothing is deleted.",
                              symbol: "square.on.square", tint: .orange)
                }
                NavigationLink {
                    LibraryCheckView()
                } label: {
                    LTToolRow(title: "Library Check", subtitle: "Items not yet in Photos, possible date errors and more. Only reads.",
                              symbol: "checkmark.seal", tint: .green)
                }
                NavigationLink {
                    SubjectAlbumsView()
                } label: {
                    LTToolRow(title: "Subject Albums", subtitle: "Organize by subject: Birds, Plants & Fungi, Landscapes and more.",
                              symbol: "square.grid.2x2", tint: .indigo)
                }
                NavigationLink {
                    FavoritesNotInAlbumView()
                } label: {
                    LTToolRow(title: FavAlbumWording.toolTitle, subtitle: FavAlbumWording.toolSubtitle,
                              symbol: "heart.rectangle", tint: .pink)
                }
                NavigationLink {
                    TravelTimesHost(makeModel: { TravelTimesModel(library: TravelPhotoLibrary(), mode: .library) })
                } label: {
                    LTToolRow(title: TravelWording.title, subtitle: TravelWording.toolSubtitle,
                              symbol: "clock.badge.checkmark", tint: .teal)
                }
            } footer: {
                Text("These work on your Photos library. Analysis happens on this device. They can change album membership, and Fix Times and Add Locations changes dates and locations saved in Photos (all with Undo); they do not delete photos or change your original image files. Items only in iCloud are skipped, not downloaded.")
            }
            .disabled(!full)

            Section {
                LabeledContent("Items", value: model.manifest.complete ? LTFormat.count(model.manifest.total) : "Not read yet")
                if let updated = model.manifest.updated {
                    LabeledContent("Updated", value: updated.formatted(.relative(presentation: .named)))
                }
                Button(model.manifest.complete ? "Update Now" : "Read Library Now") { model.updateIndex() }
                    .disabled(!full || model.isRunning)
            } header: {
                Text("Library Index").sectionLabel()
            } footer: {
                Text("A small list of dates, sizes and file names kept on this device (no pictures), so later scans only read what changed. Each tool updates it first.")
            }
        }
        .navigationTitle("Library Tools")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.refreshManifest() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { accessCheck += 1 }
        }
    }
}
