import SwiftUI
import UIKit

// MARK: - Format badge

/// "RAW+J" / "RAW" on thumbnails, filmstrip cells, review images and compare panes, like the RAW badges
/// of Lightroom and Darkroom: a small capsule on a material background so it reads on any photo.
/// Nothing for a plain JPEG or HEIF (the info area says so).
struct CullFormatBadge: View {
    let format: CullFormat
    /// Smaller text for thumbnails below about 70 points.
    var compact = false

    var body: some View {
        if let badge = format.badge {
            Text(badge)
                .font((compact ? Font.caption2 : Font.caption).weight(.heavy))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, compact ? 4 : 6)
                .padding(.vertical, compact ? 1 : 2)
                .overPhotoBackground(Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                .foregroundStyle(.white)
                .accessibilityLabel(format.accessibilityLabel)
                .accessibilityAddTraits(.isStaticText)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Camera filter

/// Camera chips: "All cameras" and one chip per camera with its count. Multi-select; remembered per
/// source by the session.
struct CullCameraChips: View {
    let model: CullSessionModel

    var body: some View {
        let counts = model.cameraCounts
        let names = counts.map(\.name)
        let selection = model.cameraSelection
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All cameras", count: model.items.count, selected: selection.isAll) {
                    model.setCameraSelection(.all)
                }
                ForEach(counts) { camera in
                    chip(title: camera.name, count: camera.count, selected: !selection.isAll && selection.includes(camera.name)) {
                        model.setCameraSelection(selection.toggling(camera.name, available: names))
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cameras")
    }

    private func chip(title: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if selected { Image(systemName: "checkmark") }
                Text(title).lineLimit(1)
                Text("\(count)").monospacedDigit().foregroundStyle(selected ? Color.white.opacity(0.85) : .secondary)
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(selected ? Color.accentColor : Color(uiColor: .tertiarySystemFill), in: Capsule())
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count) photos")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Shown once for a source that mixes cameras, before any analysis: choose the cameras, then start.
struct CullCameraChooserCard: View {
    let model: CullSessionModel
    /// What happens to the other cameras' photos where it matters (cull and import).
    var leftOutNote: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("\(model.sourceTitle) has photos from \(model.cameraCounts.count) cameras", systemImage: "camera.on.rectangle")
                .font(.headline)
            Text("Choose the cameras to cull. Only their photos are analysed. " + (leftOutNote ?? "Photos from other cameras aren't changed.") + " The choice is remembered for this card or folder.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            CullCameraChips(model: model)
            Button {
                model.setCameraSelection(model.cameraSelection)
            } label: {
                Text("Analyse \(model.scopedItems.count) photos")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.vertical, 4)
    }
}

/// A compact camera menu for toolbars (iPhone review): "All cameras" or the chosen ones.
struct CullCameraMenu: View {
    let model: CullSessionModel

    var body: some View {
        let names = model.cameraCounts.map(\.name)
        if names.count > 1 {
            Menu {
                Button {
                    model.setCameraSelection(.all)
                } label: {
                    if model.cameraSelection.isAll { Label("All cameras", systemImage: "checkmark") } else { Text("All cameras") }
                }
                ForEach(model.cameraCounts) { camera in
                    Button {
                        model.setCameraSelection(model.cameraSelection.toggling(camera.name, available: names))
                    } label: {
                        let on = !model.cameraSelection.isAll && model.cameraSelection.includes(camera.name)
                        if on { Label("\(camera.name) (\(camera.count))", systemImage: "checkmark") } else { Text("\(camera.name) (\(camera.count))") }
                    }
                }
            } label: {
                Label(model.cameraSelection.label(available: names), systemImage: "camera")
            }
            .accessibilityLabel("Cameras: \(model.cameraSelection.label(available: names))")
        }
    }
}

// MARK: - Haptics

/// Small haptic cues for decisions (no-ops where the hardware has none).
@MainActor
/// Cull haptics: a distinct feel for Keep, Reject, Favorite and "burst done" (`CullHapticPattern`).
/// The system feedback generators play nothing when System Haptics is off in Settings.
enum CullHaptics {
    static func decided(_ decision: CullDecision) {
        switch decision {
        case .keep: play(.keep)
        case .reject: play(.reject)
        case .undecided: play(.unmark)
        }
    }

    static func favorite(on: Bool) {
        play(on ? .favorite : .unfavorite)
    }

    static func burstDone() {
        play(.burstDone)
    }

    static func undo() {
        play(.undo)
    }

    static func play(_ event: CullHapticEvent) {
        var delay = 0.0
        for pulse in CullHapticPattern.pulses(for: event) {
            delay += pulse.delay
            if delay == 0 {
                fire(pulse)
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { fire(pulse) }
            }
        }
    }

    private static func fire(_ pulse: CullHapticPulse) {
        let intensity = CGFloat(min(1, max(0, pulse.intensity)))
        switch pulse.style {
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: intensity)
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: intensity)
        case .heavy: UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: intensity)
        case .soft: UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: intensity)
        case .rigid: UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: intensity)
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }
}

// MARK: - Legend and shortcuts

/// What the marks on frames mean: filled = your decision, outlined = the app's suggestion.
struct CullMarkLegend: View {
    var body: some View {
        ForEach(CullFrameMark.legend, id: \.label) { mark in
            HStack(spacing: 10) {
                if let symbol = mark.symbol {
                    Image(systemName: symbol)
                        .font(.title3)
                        .foregroundStyle(CullStyle.tint(mark))
                        .frame(width: 28)
                }
                Text(mark.label)
            }
            .accessibilityElement(children: .combine)
        }
        HStack(spacing: 10) {
            Image(systemName: "circle.dashed").font(.title3).foregroundStyle(.secondary).frame(width: 28)
            Text("No mark: undecided and not analysed yet")
        }
        HStack(spacing: 10) {
            Image(systemName: "heart.fill").font(.title3).foregroundStyle(.pink).frame(width: 28)
            Text("Favorite (\".\" or the heart; also keeps the photo)")
        }
        .accessibilityElement(children: .combine)
    }
}

/// The review's keyboard shortcuts (iPad with a hardware keyboard), from `CullKeyMap`.
struct CullShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(CullKeyMap.help, id: \.keys) { entry in
                        HStack {
                            Text(entry.keys).font(.body.monospaced()).frame(minWidth: 120, alignment: .leading)
                            Text(label(entry))
                        }
                    }
                } footer: {
                    Text("← and → stay inside the current burst and stop at its first and last frame. Hold ⌘ to see the shortcuts iPadOS lists.")
                }
                Section("Marks") {
                    CullMarkLegend()
                }
            }
            .navigationTitle("Keyboard shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func label(_ entry: (keys: String, action: CullKeyAction)) -> String {
        switch entry.action {
        case .previousFrame: return "Previous / next frame in this burst"
        case .nextBurst: return "Previous / next burst"
        case .undo: return "Undo / redo"
        default: return entry.action.title
        }
    }
}
