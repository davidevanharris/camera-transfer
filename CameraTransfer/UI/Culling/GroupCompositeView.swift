import SwiftUI
import UIKit
import CoreImage
import Observation

/// EXPERIMENTAL group composite for one burst: plan, preview (before / after), save as a new photo.
@MainActor
@Observable
final class GroupCompositeModel {
    enum State: Equatable {
        case working(String)
        case refused(String)
        case ready
        case saving
        case saved(String)
        case failed(String)
    }

    /// At most this many frames are aligned (the best-scored ones with faces), to keep it quick.
    static let maxFrames = 6

    private(set) var state: State = .working("Aligning frames…")
    private(set) var before: UIImage?
    private(set) var after: UIImage?
    private(set) var plan: GroupComposite.Plan?
    private(set) var notes: [String] = []

    @ObservationIgnored private let session: CullSessionModel
    @ObservationIgnored private let burstID: CullContentID
    @ObservationIgnored private var offsets: [CullContentID: (dx: Double, dy: Double)] = [:]

    init(session: CullSessionModel, burstID: CullContentID) {
        self.session = session
        self.burstID = burstID
    }

    func prepare() async {
        guard let burst = session.burst(burstID), let source = session.source else {
            state = .refused("The burst is no longer available.")
            return
        }
        let base = burst.bestID
        let withFaces = burst.frameIDs.filter { !(session.analyses[$0]?.faces ?? []).isEmpty }
        guard withFaces.contains(base) else {
            state = .refused(GroupComposite.Refusal.noFaces.message)
            return
        }
        let others = withFaces.filter { $0 != base }
            .sorted { (burst.ranks[$0]?.score ?? 0) > (burst.ranks[$1]?.score ?? 0) }
            .prefix(GroupCompositeModel.maxFrames - 1)
        guard !others.isEmpty else {
            state = .refused(GroupComposite.Refusal.notEnoughFrames.message)
            return
        }
        let size = session.config.workingSize
        var images: [CullContentID: CGImage] = [:]
        for id in [base] + others {
            guard let item = session.item(id),
                  let loaded = try? await source.image(for: item, maxPixelSize: size, purpose: .analysis) else { continue }
            images[id] = loaded.image
        }
        guard let baseImage = images[base] else {
            state = .refused("The best frame could not be read.")
            return
        }
        state = .working("Aligning \(others.count + 1) frames…")
        let pending = others.compactMap { id in images[id].map { (id, $0) } }
        let aligned = await Task.detached(priority: .userInitiated) { () -> [(CullContentID, Result<GroupCompositeAligner.Alignment, Error>)] in
            let context = CIContext(options: [.cacheIntermediates: false])
            return pending.map { id, image in
                (id, Result { try GroupCompositeAligner.align(base: baseImage, other: image, context: context) })
            }
        }.value
        var faces: [CullContentID: [CullFace]] = [base: session.analyses[base]?.faces ?? []]
        var notes: [String] = []
        for (id, result) in aligned {
            let name = session.item(id)?.name ?? id.rawValue
            switch result {
            case .success(let alignment):
                offsets[id] = (alignment.dx, alignment.dy)
                faces[id] = session.analyses[id]?.faces ?? []
            case .failure(let error):
                notes.append(PlainError.line("\(name) left out: it could not be read.", detail: error.localizedDescription))
            }
        }
        offsets[base] = (0, 0)
        self.notes = notes
        switch GroupComposite.plan(base: base, faces: faces, offsets: offsets, config: session.config) {
        case .failure(let refusal):
            state = .refused(refusal.message)
            return
        case .success(let plan):
            self.plan = plan
            before = UIImage(cgImage: baseImage)
            let planned = plan
            let frames = images
            let offsets = self.offsets
            let preview = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                try? GroupCompositeRenderer.render(plan: planned, images: frames, offsets: offsets,
                                                   context: CIContext(options: [.cacheIntermediates: false]))
            }.value
            guard let preview else {
                state = .failed(GroupCompositeError.renderFailed.localizedDescription)
                return
            }
            after = UIImage(cgImage: preview)
            state = .ready
        }
    }

    /// Renders at full resolution (up to about 24 MP) and adds the composite to Photos as a new photo.
    func save() async {
        guard let plan, let source = session.source, let baseItem = session.item(plan.base) else { return }
        state = .saving
        var images: [CullContentID: CGImage] = [:]
        let frames = [plan.base] + Array(Set(plan.replacements.map(\.sourceFrame))).sorted()
        for id in frames {
            guard let item = session.item(id) else { continue }
            let edge = max(item.shot?.pixelWidth ?? 0, item.shot?.pixelHeight ?? 0)
            guard let loaded = try? await source.image(for: item, maxPixelSize: GroupCompositeMath.saveDecodeEdge(pixelEdge: edge), purpose: .display) else {
                state = .failed("\(item.name) could not be read at full size.")
                return
            }
            images[id] = loaded.image
        }
        let offsets = self.offsets
        let frameImages = images
        let name = baseItem.name
        let date = baseItem.captureDate
        do {
            let data = try await Task.detached(priority: .userInitiated) { () throws -> Data in
                let image = try GroupCompositeRenderer.render(plan: plan, images: frameImages, offsets: offsets,
                                                              context: CIContext(options: [.cacheIntermediates: false]))
                return try GroupCompositeRenderer.jpeg(image, frames: plan.frameCount, captureDate: date)
            }.value
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Composite-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let url = folder.appendingPathComponent(LibraryStore.sanitize(GroupComposite.filename(base: name, frames: plan.frameCount), fallback: "Composite.jpg"))
            try data.write(to: url)
            let result = try await PhotoExporter.export([url])
            if result.added > 0 {
                session.appendLog("Saved \(url.lastPathComponent) to Photos (experimental composite)")
                state = .saved("Saved \"\(url.lastPathComponent)\" to Photos as a new photo. The original frames are unchanged.")
            } else {
                state = .failed(result.failures.first ?? "Photos did not accept the composite.")
            }
        } catch {
            state = .failed(PlainError.line("The composite was not saved. Your photos are unchanged; try again.", detail: error.localizedDescription))
        }
    }
}

/// The burst a composite sheet is open for.
struct GroupCompositeTarget: Identifiable, Equatable {
    let id: CullContentID
}

struct GroupCompositeView: View {
    @State private var model: GroupCompositeModel
    @State private var showAfter = true
    @Environment(\.dismiss) private var dismiss

    init(session: CullSessionModel, burstID: CullContentID) {
        _model = State(initialValue: GroupCompositeModel(session: session, burstID: burstID))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text("EXPERIMENTAL")
                    .font(.caption.weight(.heavy))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.2), in: Capsule())
                    .foregroundStyle(.orange)
                content
            }
            .padding()
            .navigationTitle("Group Composite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloseButton { dismiss() }
                }
            }
            .task { await model.prepare() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .working(let text):
            Spacer()
            ProgressView(text)
            Spacer()
        case .refused(let reason):
            Spacer()
            Label(reason, systemImage: "hand.raised")
                .multilineTextAlignment(.center)
            notesView
            Spacer()
        case .ready, .saving, .saved, .failed:
            Picker("Show", selection: $showAfter) {
                Text("Before").tag(false)
                Text("After").tag(true)
            }
            .pickerStyle(.segmented)
            if let image = showAfter ? model.after : model.before {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(showAfter ? "Composite preview" : "Best frame")
            }
            if let plan = model.plan {
                Text("\(CountText.of(plan.replacements.count, "face").capitalizedFirst) taken from \(plan.frameCount == 2 ? "the other frame" : "\(plan.frameCount - 1) other frames"). Saved as a new photo named \"Composite of \(plan.frameCount) frames\"; it gets no rating or Favorite.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            notesView
            switch model.state {
            case .saving:
                ProgressView("Rendering at full size…")
            case .saved(let text):
                Label(text, systemImage: "checkmark.circle").font(.footnote)
            case .failed(let text):
                Label(text, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            default:
                Button {
                    Task { await model.save() }
                } label: {
                    Text("Save as new photo").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color.dsOnAccent)
            }
        }
    }

    @ViewBuilder
    private var notesView: some View {
        ForEach(model.notes, id: \.self) { note in
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
    }
}
