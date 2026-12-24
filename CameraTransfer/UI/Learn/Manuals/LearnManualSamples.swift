import SwiftUI

/// Screenshot mode for the Manuals screens: a made-up manual (LearnSamples.makePDF, sample text only) put on
/// the OM-3's place and made searchable, in a temporary folder. Nothing real is read or kept.
@MainActor
enum LearnManualSamples {
    static func makeModel() -> LearnManualsModel {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LearnSampleManualShelf", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        let library = LearnManualLibrary(directory: directory)
        let pdfURL = FileManager.default.temporaryDirectory.appendingPathComponent("Sample OM-3 Manual.pdf")
        if (try? LearnSamples.makePDF().write(to: pdfURL)) != nil,
           let added = try? library.add(from: pdfURL, yourCameras: [], catalog: nil) {
            library.assign(added.manual.id, to: LearnManualShelf.camera(for: LearnManualShelf.entries[0]))
            library.rename(added.manual.id, to: "Sample Camera Manual")
            library.setBookmark(added.manual.id, page: 7, title: "Pro Capture")
            try? library.indexStore.build(added.manual.id, pdf: library.fileURL(of: added.manual))
        }
        try? FileManager.default.removeItem(at: pdfURL)
        return LearnManualsModel(library: library, isSample: true)
    }

    /// The Manuals screen, with "Look it up in the manual" prefilled.
    @ViewBuilder
    static func view(lookUp: String? = "Pro Capture") -> some View {
        NavigationStack {
            LearnManualsView(model: makeModel(), lookUpPhrase: lookUp)
        }
    }
}
