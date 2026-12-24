import SwiftUI

/// One camera's firmware from the bundled data: the version this device saw, whether an update is
/// listed, how old the data is, and the maker's official page as a link the user taps (it opens in
/// Safari). The app fetches nothing.
struct FirmwareSection: View {
    let camera: CameraModel

    var body: some View {
        if let catalog = CameraCatalog.shared, let firmware = FirmwareCatalog.shared,
           let entry = catalog.model(for: camera) {
            let summary = FirmwareSummary.make(modelID: entry.model.id,
                                               sighting: FirmwareSightingStore.shared.sighting(forCatalogModelID: entry.model.id),
                                               catalog: catalog, firmware: firmware)
            Section {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(summary.line)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                    if let freshness = summary.freshness {
                        Text(freshness)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let tested = summary.testedNote {
                        Text(tested)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, Spacing.xxs)
                .accessibilityElement(children: .combine)
                if let text = summary.officialURL, let url = URL(string: text), url.scheme == "https" {
                    Link(destination: url) {
                        Label("Open \(summary.siteName ?? "the Maker\u{2019}s Site") in Safari", systemImage: "safari")
                    }
                }
            } header: {
                Text(entry.model.name).sectionLabel()
            } footer: {
                if summary.advice == nil {
                    Text("The version shows up here once you import a photo from this camera or connect it over Wi-Fi.")
                }
            }
        } else {
            Section(camera.shortName) {
                Text("The app has no firmware data for this camera.")
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Settings › Cameras › Firmware: every camera of the app.
struct FirmwarePage: View {
    var body: some View {
        Form {
            Section {
                Text("Compared with the firmware list that came with this version of the app. The app never checks online; the links open the maker\u{2019}s page in Safari.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(CameraModel.displayOrder) { camera in
                FirmwareSection(camera: camera)
            }
            if let generated = FirmwareCatalog.shared?.generated {
                Section {
                    LabeledContent("Firmware list from", value: generated)
                }
            }
        }
        .navigationTitle("Firmware")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Settings › Cameras › Supported Cameras: what works today per model, from the camera catalog.
struct SupportedCamerasPage: View {
    @State private var query = ""

    var body: some View {
        if let catalog = CameraCatalog.shared {
            List {
                Section {
                    Text("Every camera can be imported from its card with a card reader. The list shows which other ways work in this app today, and which are known but not built yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(catalog.brands) { brand in
                    let models = brand.models.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || brand.name.localizedCaseInsensitiveContains(query) }
                    if !models.isEmpty {
                        Section(brand.name) {
                            ForEach(models) { model in
                                NavigationLink {
                                    SupportedCameraDetail(brand: brand, model: model)
                                } label: {
                                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                                        Text(model.name)
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text(SupportedCameraWording.summary(brand: brand, model: model))
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }
                    }
                }
                Section {
                    LabeledContent("Camera list checked", value: catalog.checked)
                }
            }
            .searchable(text: $query, prompt: "Camera")
            .navigationTitle("Supported Cameras")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            EmptyStateView(symbol: "camera", title: "No camera list", message: "The camera list could not be read.")
        }
    }
}

struct SupportedCameraDetail: View {
    let brand: CatalogBrand
    let model: CatalogModel

    var body: some View {
        List {
            Section(header: Text("Ways to Import").sectionLabel()) {
                ForEach(Array(SupportedCameraWording.routes(brand: brand, model: model).enumerated()), id: \.offset) { _, route in
                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(route.title)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(route.status)
                            .font(.footnote)
                            .foregroundStyle(route.works ? StatusTone.success.color : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            Section(header: Text("Files").sectionLabel()) {
                if !brand.files.raw.isEmpty { LabeledContent("RAW", value: brand.files.raw.map { $0.uppercased() }.joined(separator: ", ")) }
                if !brand.files.photo.isEmpty { LabeledContent("Photos", value: brand.files.photo.map { $0.uppercased() }.joined(separator: ", ")) }
                if !brand.files.video.isEmpty { LabeledContent("Videos", value: brand.files.video.map { $0.uppercased() }.joined(separator: ", ")) }
                Text(brand.files.pairing.rule == "same-stem"
                     ? "RAW and JPEG of one shot share a name, so they import as one Photos item."
                     : "RAW and JPEG are imported separately.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let tested = model.testedFirmware {
                Section(header: Text("Tested").sectionLabel()) {
                    Text("Tested with firmware \(tested.version).")
                }
            }
        }
        .navigationTitle(model.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Plain words for the catalog's routes.
enum SupportedCameraWording {
    struct Route: Equatable {
        var title: String
        var status: String
        var works: Bool
    }

    static func routes(brand: CatalogBrand, model: CatalogModel) -> [Route] {
        let applicable = brand.routes.filter { $0.models == nil || $0.models?.contains(model.id) == true }
        var result: [Route] = []
        var seen: Set<String> = []
        // Working routes first.
        for route in applicable.sorted(by: { order($0.status) < order($1.status) }) {
            let key = route.route.rawValue + "|" + route.status.rawValue
            if seen.contains(key) { continue }
            seen.insert(key)
            let title = route.route.label.prefix(1).uppercased() + route.route.label.dropFirst()
            result.append(Route(title: title, status: route.status.label, works: route.status == .supportedInApp))
        }
        return result
    }

    /// "Works in this app: card reader, USB, Wi-Fi"
    static func summary(brand: CatalogBrand, model: CatalogModel) -> String {
        let working = routes(brand: brand, model: model).filter(\.works).map { inSentence($0.title) }
        if working.isEmpty { return "Card reader" }
        return "Works in this app: " + working.joined(separator: ", ")
    }

    /// A title inside a sentence: "Card reader" becomes "card reader"; "USB" and "Wi-Fi" keep their capitals.
    static func inSentence(_ title: String) -> String {
        let rest = title.dropFirst()
        guard rest == rest.lowercased() else { return title }
        return title.prefix(1).lowercased() + rest
    }

    private static func order(_ status: CatalogRouteStatus) -> Int {
        switch status {
        case .supportedInApp: return 0
        case .protocolDocumented: return 1
        case .communityReverseEngineered: return 2
        case .unknown: return 3
        }
    }
}
