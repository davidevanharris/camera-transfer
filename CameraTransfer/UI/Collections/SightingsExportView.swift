import SwiftUI
import Photos

/// Export Sightings… from the Wildlife Log: choose eBird Record Format or iNaturalist CSV, optionally include the
/// photos' own location, then hand the file to the share sheet or Files. Nothing is uploaded by the app.
struct SightingsExportView: View {
    let model: WildlifeLogModel
    /// The entries the log shows now (its kind filter applied).
    let entries: [WildlifeEntry]

    @Environment(\.dismiss) private var dismiss
    @State private var format: SightingsFormat = .eBird
    @State private var includeLocation = false
    @State private var locationName = ""
    @State private var coordinates: [String: SightingCoordinate] = [:]
    @State private var file: URL?

    var body: some View {
        let rows = SightingsExport.rows(entries, notes: model.notes, format: format, includeLocation: includeLocation,
                                        coordinates: coordinates)
        let tally = SightingsExport.tally(entries, notes: model.notes, rows: rows, format: format)
        NavigationStack {
            Form {
                Section {
                    Picker("Format", selection: $format) {
                        ForEach(SightingsFormat.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Format").sectionLabel()
                } footer: {
                    Text(format == .eBird
                         ? "One row per species per day, as eBird's Record Format upload expects. eBird takes birds only."
                         : "One row per species per day, with the header row iNaturalist's CSV import expects.")
                }
                if format == .eBird {
                    Section {
                        TextField(SightingsExport.defaultLocationName, text: $locationName)
                    } header: {
                        Text("Location Name").sectionLabel()
                    } footer: {
                        Text("eBird needs a name for the location. You choose the place on eBird's map when you upload.")
                    }
                }
                Section {
                    Toggle("Include photo location", isOn: $includeLocation)
                        .frame(minHeight: HitTarget.minimum)
                } footer: {
                    Text(includeLocation
                         ? "Adds latitude and longitude from each photo's own location, when it has one. \(tally.located) of \(tally.rows) rows have one."
                         : "Off: the file has no location. The log keeps none.")
                }
                Section {
                    Text(SightingsExportWording.summary(tally, format: format))
                        .font(.subheadline)
                    if let file, tally.rows > 0 {
                        ShareLink(item: file) {
                            Label("Share or Save File\u{2026}", systemImage: "square.and.arrow.up")
                                .frame(minHeight: HitTarget.minimum)
                        }
                    }
                } footer: {
                    Text("Only species you named are exported, with the number from How Many in each entry. Entries not counted go to eBird as X (present). The app does not upload anything.")
                }
            }
            .navigationTitle("Export Sightings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task(id: includeLocation) {
                if includeLocation, coordinates.isEmpty { coordinates = await model.sightingCoordinates(for: entries) }
                writeFile()
            }
            .onChange(of: format) { _, _ in writeFile() }
            .onChange(of: locationName) { _, _ in writeFile() }
        }
    }

    /// Writes the file to this app's temporary folder for the share sheet.
    private func writeFile() {
        let rows = SightingsExport.rows(entries, notes: model.notes, format: format, includeLocation: includeLocation,
                                        coordinates: coordinates)
        let options = SightingsExport.Options(format: format, includeLocation: includeLocation, locationName: locationName)
        let text = SightingsExport.csv(rows, options: options)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Sightings", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(SightingsExport.fileName(rows, format: format))
        do {
            try SightingsExport.data(text, format: format).write(to: url, options: .atomic)
            file = url
        } catch {
            file = nil
        }
    }
}

enum SightingsExportWording {
    /// "4 rows in the file. 1 entry left out: eBird takes birds only. 2 entries have no species named by you."
    static func summary(_ tally: SightingsExport.Tally, format: SightingsFormat) -> String {
        var parts = [tally.rows == 0 ? "Nothing to export yet: name the species in an entry first."
                     : (tally.rows == 1 ? "1 row in the file." : "\(tally.rows) rows in the file.")]
        if tally.otherKinds > 0 {
            parts.append(tally.otherKinds == 1 ? "1 entry left out: eBird takes birds only."
                                               : "\(tally.otherKinds) entries left out: eBird takes birds only.")
        }
        if tally.unnamed > 0 {
            parts.append(tally.unnamed == 1 ? "1 entry has no species named by you." : "\(tally.unnamed) entries have no species named by you.")
        }
        if format == .iNaturalist, tally.ownWords > 0 {
            parts.append((tally.ownWords == 1 ? "1 name has" : "\(tally.ownWords) names have")
                         + " no scientific name. iNaturalist turns down the whole file if a name matches no single species there.")
        }
        return parts.joined(separator: " ")
    }
}

extension WildlifeLogModel {
    /// Photo locations per burst id, read from Photos only for bursts of entries with a named species.
    func sightingCoordinates(for entries: [WildlifeEntry]) async -> [String: SightingCoordinate] {
        var assetToBurst: [String: String] = [:]
        for entry in entries where notes[entry.id]?.namedSpecies != nil {
            for burst in entry.bursts {
                // A Photos frame's id is "P|" and the asset's identifier (as the log's thumbnails read it).
                if burst.bestFrame.hasPrefix("P|") {
                    assetToBurst[String(burst.bestFrame.dropFirst(2))] = burst.id
                }
            }
        }
        guard !assetToBurst.isEmpty else { return [:] }
        let map = assetToBurst
        return await Task.detached(priority: .userInitiated) {
            var result: [String: SightingCoordinate] = [:]
            let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(map.keys), options: nil)
            assets.enumerateObjects { asset, _, _ in
                guard let burst = map[asset.localIdentifier], let location = asset.location,
                      let coordinate = SightingCoordinate(latitude: location.coordinate.latitude,
                                                          longitude: location.coordinate.longitude) else { return }
                result[burst] = coordinate
            }
            return result
        }.value
    }
}
