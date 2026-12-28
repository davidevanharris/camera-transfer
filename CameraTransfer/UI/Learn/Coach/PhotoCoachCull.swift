import SwiftUI

/// Photo Coach in Cull's viewers: one small button over the photo ("How to Make This Better") that opens a
/// sheet with the photo's details and the coach card below them. A sheet, so advice never covers the photo
/// while you decide. Files are read for their settings (header only, off the main thread); a Photos item, or
/// a file whose header can't be read, uses the settings Cull already stored for it. Nothing is shown for an
/// id that is not a photo of the session (a video in Best Photos).
struct PhotoCoachCullButton: View {
    let session: CullSessionModel
    let id: CullContentID
    /// Frames in the photo's burst, when it is in one.
    var burstLength: Int? = nil
    @State private var showing = false

    var body: some View {
        if session.item(id) != nil {
            button
        }
    }

    private var button: some View {
        Button {
            showing = true
        } label: {
            Label(PhotoCoachWording.cardTitle, systemImage: "wand.and.stars")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .frame(minHeight: HitTarget.minimum)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .accessibilityHint("Shows what worked in this photo and what to try next time")
        .sheet(isPresented: $showing) {
            PhotoCoachCullSheet(session: session, id: id, burstLength: burstLength)
        }
    }
}

/// The photo's details, then the coach card.
struct PhotoCoachCullSheet: View {
    let session: CullSessionModel
    let id: CullContentID
    var burstLength: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var shot: LearnShot?
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(session.item(id)?.name ?? "")
                            .font(.headline)
                        if let line = PhotoCoachCullSheet.settingsLine(shot) {
                            Text(line)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if loaded {
                        PhotoCoachSlot(photoID: id.rawValue, shot: shot, analysis: session.analyses[id],
                                       burstLength: burstLength, decision: session.decision(id))
                    } else {
                        ProgressView()
                    }
                }
                .padding(Spacing.screen)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(PhotoCoachWording.cardTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: id) {
            loaded = false
            let item = session.item(id)
            shot = await Task.detached(priority: .userInitiated) { PhotoCoachCullSheet.readShot(item) }.value
            loaded = true
        }
    }

    /// The photo's settings from its file's header; when there is no file (a Photos item) or the header
    /// can't be read, the settings Cull stored for it. nil when neither is known.
    nonisolated static func readShot(_ item: CullItem?) -> LearnShot? {
        guard let item else { return nil }
        if let file = item.primaryFile {
            let format = LearnFileFormat.from(extensions: item.files.map { $0.url.pathExtension })
            if let shot = LearnExifReader.shot(fileAt: file.url, ref: nil, format: format) { return shot }
        }
        return storedShot(item)
    }

    /// The settings Cull stored for the item (shutter, aperture, ISO, focal length) and its camera name.
    nonisolated static func storedShot(_ item: CullItem) -> LearnShot? {
        guard let info = item.shot else { return nil }
        let name = item.cameraName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let camera = name.isEmpty ? LearnCamera.unknown
            : LearnCamera(key: "|\(name.uppercased())", name: name, family: LearnCamera.family(make: name, model: name))
        var shot = LearnShot(camera: camera)
        shot.exposureTime = info.exposureTime
        shot.fNumber = info.fNumber
        shot.iso = info.iso
        shot.focalLength = info.focalLength
        shot.format = LearnFileFormat.from(extensions: item.files.isEmpty ? item.photosExtensions
                                                                           : item.files.map { $0.url.pathExtension })
        let known = [info.exposureTime, info.fNumber, info.focalLength].contains { $0 != nil } || info.iso != nil
        return known ? shot : nil
    }

    /// "OM-3 · 1/500 s · f/5.6 · ISO 800 · 300 mm".
    static func settingsLine(_ shot: LearnShot?) -> String? {
        guard let shot else { return nil }
        var parts: [String] = []
        if shot.camera != LearnCamera.unknown { parts.append(shot.camera.name) }
        if let time = shot.exposureTime, time.isFinite, time > 0 {
            parts.append(time >= 1 ? String(format: "%.1f s", time) : "1/\(Int(saturating: (1 / time).rounded())) s")
        }
        if let f = shot.fNumber, f.isFinite, f > 0 { parts.append(String(format: "f/%.1f", f)) }
        if let iso = shot.iso, iso > 0 { parts.append("ISO \(iso)") }
        if let focal = shot.focalLength, focal.isFinite, focal > 0 { parts.append("\(Int(saturating: focal.rounded())) mm") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
