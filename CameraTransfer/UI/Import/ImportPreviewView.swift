import SwiftUI

/// Large preview of one item, loaded from the source (a big embedded preview, not the whole file).
struct ImportPreviewImage: View {
    let model: ImporterModel
    let item: ImportItem
    @State private var image: UIImage?
    @State private var loading = true

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if loading {
                ProgressView()
            } else {
                VStack(spacing: 8) {
                    Image(systemName: item.kind.systemImage).font(.largeTitle)
                    Text("No preview").font(.footnote)
                }
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: item.id) {
            loading = true
            image = model.thumbnails.cached(item, size: 360)
            if let large = await model.thumbnails.image(for: item, size: 2048, useDisk: false) {
                image = large
            }
            loading = false
        }
    }
}

/// Full-screen preview with swipe between items and tap to hide the controls.
struct ImportPreviewScreen: View {
    let model: ImporterModel
    @State var currentID: String
    @Environment(\.dismiss) private var dismiss
    @State private var showChrome = true
    @State private var showInfo = false
    @State private var dragOffset: CGFloat = 0
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var index: Int? { model.visible.firstIndex { $0.id == currentID } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let index, let item = model.visible[safe: index] {
                ImportPreviewImage(model: model, item: item)
                    .offset(x: dragOffset)
                    .gesture(DragGesture(minimumDistance: 20)
                        .onChanged { dragOffset = $0.translation.width }
                        .onEnded { value in
                            let threshold: CGFloat = 80
                            if value.translation.width < -threshold, let next = model.visible[safe: index + 1] {
                                currentID = next.id
                            } else if value.translation.width > threshold, index > 0, let previous = model.visible[safe: index - 1] {
                                currentID = previous.id
                            } else if value.translation.height > 150 {
                                dismiss()
                            }
                            withAnimation(.easeOut(duration: 0.15)) { dragOffset = 0 }
                        })
                    // VoiceOver: the photo is named, and paging and closing are actions (not only swipes);
                    // the controls stay on screen.
                    .accessibilityLabel(item.filename)
                    .accessibilityAction(named: "Next photo") {
                        if let next = model.visible[safe: index + 1] { currentID = next.id }
                    }
                    .accessibilityAction(named: "Previous photo") {
                        if index > 0, let previous = model.visible[safe: index - 1] { currentID = previous.id }
                    }
                    .accessibilityAction(.escape) { dismiss() }
                    .onTapGesture { if !voiceOver { withAnimation { showChrome.toggle() } } }
                if showChrome {
                    VStack {
                        HStack {
                            chromeButton("xmark", label: "Close") { dismiss() }
                            Spacer()
                            VStack(spacing: 2) {
                                Text(item.filename).font(.headline)
                                Text("\((index + 1).formatted()) of \(model.visible.count.formatted())").font(.caption).monospaced()
                            }
                            .padding(.horizontal, Spacing.l)
                            .padding(.vertical, Spacing.s)
                            .dsFloatingBar(cornerRadius: 22)
                            Spacer()
                            chromeButton("info", label: "Details") { showInfo = true }
                        }
                        .padding(.horizontal)
                        .environment(\.colorScheme, .dark)
                        Spacer()
                        HStack {
                            StatusPill(text: model.scanStatus(for: item.id).label,
                                       tone: model.importedReasons[item.id] == nil ? .neutral : .success)
                            Spacer()
                            Button {
                                model.isSelecting = true
                                model.toggle(item.id)
                            } label: {
                                Label(model.selection.contains(item.id) ? "Selected" : "Select",
                                      systemImage: model.selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                            }
                            .buttonStyle(.ds(model.selection.contains(item.id) ? .primary : .secondary, fullWidth: false, compact: true))
                        }
                        .padding(Spacing.s)
                        .dsFloatingBar(cornerRadius: 30)
                        .padding(.horizontal)
                        .environment(\.colorScheme, .dark)
                    }
                }
            }
        }
        .statusBarHidden(!showChrome)
        .animation(.easeOut(duration: 0.2), value: showChrome)
        .sheet(isPresented: $showInfo) {
            if let item = model.item(currentID) {
                NavigationStack {
                    ImportInspectorView(model: model, item: item)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { CloseButton { showInfo = false } }
                        }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func chromeButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.headline)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .dsFloatingBar(cornerRadius: 22)
        .accessibilityLabel(label)
    }
}


/// EXIF inspector shown before import.
struct ImportInspectorView: View {
    let model: ImporterModel
    let item: ImportItem
    @State private var metadata: ImportMetadata?
    @State private var loaded = false

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter
    }()

    var body: some View {
        List {
            Section(header: Text("File").sectionLabel()) {
                LabeledContent("Name", value: item.filename)
                LabeledContent("Folder", value: (item.relativePath as NSString).deletingLastPathComponent)
                LabeledContent("Size", value: ImportFormat.bytes(item.size))
                if let date = metadata?.captureDate ?? item.captureDate {
                    LabeledContent("Taken", value: ImportInspectorView.dateFormatter.string(from: date))
                } else if let modified = item.modified {
                    LabeledContent("File date", value: modified.formatted(date: .abbreviated, time: .standard))
                }
                if let dimensions = metadata?.dimensionsText {
                    LabeledContent("Dimensions", value: dimensions)
                }
                if let duration = metadata?.duration {
                    LabeledContent("Duration", value: Duration.seconds(duration).formatted(.time(pattern: .hourMinuteSecond)))
                }
                if let reason = model.importedReasons[item.id] {
                    LabeledContent("Status", value: reason.label)
                } else if model.fieldJPEGIDs.contains(item.id) {
                    LabeledContent("Status", value: "Its JPEG is in Photos (use RAW catch-up to pair)")
                }
            }
            Section(header: Text("Camera").sectionLabel()) {
                if !loaded {
                    ProgressView()
                } else if let metadata {
                    row("Camera", [metadata.cameraMake, metadata.cameraModel].compactMap { $0 }.joined(separator: " "))
                    row("Lens", metadata.lensModel)
                    row("Exposure", metadata.exposureText)
                    row("Aperture", metadata.apertureText)
                    row("ISO", metadata.iso.map(String.init))
                    row("Focal length", metadata.focalText)
                    LabeledContent("Location", value: metadata.hasGPS ? "Included" : "None")
                    if let camera = CameraModel.fromEXIF(make: metadata.cameraMake, model: metadata.cameraModel) {
                        LabeledContent("Filed under", value: camera.displayName)
                    } else {
                        LabeledContent("Filed under", value: "Other camera")
                    }
                } else {
                    Text("No details available.").foregroundStyle(.secondary)
                }
            }
            if item.kind != .video, let url = (model.currentSource as? FolderImportSource)?.fileURL(for: item) {
                ProvenanceFileSection(url: url)
            }
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: item.id) {
            loaded = false
            metadata = await model.currentSource?.metadata(for: item)
            loaded = true
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            LabeledContent(title, value: value)
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
