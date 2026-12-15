import SwiftUI

/// Library Tools: duplicates, health check and subject albums for the whole Photos library. Opened from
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

            Section {
                NavigationLink {
                    SimilarPhotosView()
                } label: {
                    LTToolRow(title: "Similar Photos", subtitle: "Finds look-alikes and suggests a keeper. Never deletes.",
                              symbol: "square.on.square", tint: .orange)
                }
                NavigationLink {
                    LibraryCheckView()
                } label: {
                    LTToolRow(title: "Library Check", subtitle: "Finds wrong dates, split RAW and JPEG pairs and photos only in this app.",
                              symbol: "checkmark.seal", tint: .green)
                }
                NavigationLink {
                    SubjectAlbumsView()
                } label: {
                    LTToolRow(title: "Subject Albums", subtitle: "Proposes albums such as Birds, Plants & Fungi and Landscapes.",
                              symbol: "square.grid.2x2", tint: .indigo)
                }
            } footer: {
                Text("These work on your Photos library, on this device only. They can add photos to albums and never delete anything. Photos only in iCloud are skipped, never downloaded.")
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
                Text("Library Index")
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
