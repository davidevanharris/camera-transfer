import SwiftUI

/// Card Status (Import spec v2, 2.12): space, what is on the card, capture time and readability.
/// It makes no statement about formatting; that is Check Before Formatting.
struct CardStatusFacts: Equatable {
    var photos: Int
    var pairs: Int
    var videos: Int
    var files: Int
    /// Average size of a photo on this card (for "Room Left").
    var averagePhotoBytes: Int64?

    static func make(items: [ImportItem]) -> CardStatusFacts {
        let units = ImportPlanner.units(for: items, options: ImportOptions())
        let photoUnits = units.filter { !$0.isVideo }
        let bytes = photoUnits.reduce(Int64(0)) { $0 + $1.totalSize }
        return CardStatusFacts(photos: photoUnits.count, pairs: photoUnits.filter(\.isPair).count,
                               videos: units.count - photoUnits.count, files: items.count,
                               averagePhotoBytes: photoUnits.isEmpty ? nil : bytes / Int64(photoUnits.count))
    }

    /// "About 1,300 photos" of room, rounded down to two significant figures.
    static func roomLeft(free: Int64, averagePhotoBytes: Int64?) -> String? {
        guard let average = averagePhotoBytes, average > 0 else { return nil }
        let count = Int(free / average)
        guard count > 0 else { return "No room for another photo" }
        let magnitude = count >= 100 ? Int(pow(10, Double(String(count).count - 2))) : 1
        let rounded = (count / magnitude) * magnitude
        return "About \(ImportCountWording.photos(rounded))"
    }
}

struct CardStatusView: View {
    @Bindable var model: ImporterModel
    let source: ImportSource
    var onCheckBeforeFormatting: () -> Void
    @State private var free: Int64?

    var body: some View {
        let facts = CardStatusFacts.make(items: model.items)
        let capacity = model.cardVolumeInfo(for: source.id)?.totalCapacity
        List {
            Section {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(model.displayName(for: source.id) ?? source.displayName).font(.title2.weight(.bold))
                    Text([model.currentCameraModel, capacity.map(ImportFormat.bytes)].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let capacity, let free {
                Section(header: Text("Storage").sectionLabel()) {
                    ImportFigureRow(label: "Used", value: "\(ImportFormat.bytes(max(0, capacity - free))) of \(ImportFormat.bytes(capacity))")
                    if let room = CardStatusFacts.roomLeft(free: free, averagePhotoBytes: facts.averagePhotoBytes) {
                        ImportFigureRow(label: "Room Left", value: room)
                    }
                }
                .listRowInsets(EdgeInsets())
            }
            Section(header: Text("On This Card").sectionLabel()) {
                ImportFigureRow(label: "Photos", value: facts.photos.formatted(),
                                footnote: facts.pairs > 0 ? (facts.pairs == 1 ? "1 is a RAW + JPEG pair" : "\(facts.pairs.formatted()) are RAW + JPEG pairs") : nil)
                ImportFigureRow(label: "Videos", value: facts.videos.formatted())
                ImportFigureRow(label: "Files", value: facts.files.formatted())
            }
            .listRowInsets(EdgeInsets())
            Section(header: Text("Condition").sectionLabel()) {
                ImportFigureRow(label: "Readable", value: model.listFailure == nil ? "No errors" : "Couldn\u{2019}t read it",
                                footnote: model.listFailure)
                ImportFigureRow(label: "Capture Time", value: model.clockWarning == nil ? "Looks right" : "Check",
                                footnote: newestLine)
            }
            .listRowInsets(EdgeInsets())
            Section {
            } footer: {
                Text("Card Status does not say whether a card can be formatted. This app never formats your card.")
            }
        }
        .navigationTitle("Card Status")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button(action: onCheckBeforeFormatting) {
                Text("Check Before Formatting")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Color.dsOnAccent)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .padding(.horizontal, 20)
                    .background(Color.accentColor, in: Capsule())
                    .contentShape(Capsule())
                    // Plain style does not dim custom colors: look disabled when it is.
                    .opacity(model.canUseCardTools ? 1 : 0.45)
            }
            .buttonStyle(.plain)
                .padding(.horizontal, Spacing.screen)
                .padding(.vertical, Spacing.s)
                .background(Color(uiColor: .systemGroupedBackground))
                .disabled(!model.canUseCardTools)
        }
        .task { free = CardStatusView.freeSpace(source) }
    }

    /// "Newest photo: 14 Nov 2026, 7:12 AM" (the camera's clock, as written).
    private var newestLine: String? {
        guard let newest = model.items.compactMap(\.captureDate).max() else { return nil }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.timeZone = TimeZone(identifier: "UTC")
        return "Newest photo: \(formatter.string(from: newest))"
    }

    /// Free space on a card opened through Files (unknown for a card read directly).
    static func freeSpace(_ source: ImportSource) -> Int64? {
        guard let root = (source as? FolderImportSource)?.root else { return nil }
        let accessing = root.startAccessingSecurityScopedResource()
        defer { if accessing { root.stopAccessingSecurityScopedResource() } }
        let values = try? root.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        return values?.volumeAvailableCapacity.map(Int64.init)
    }
}
