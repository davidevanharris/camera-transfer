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
                .monospaced()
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
                Text(count.formatted()).monospaced().foregroundStyle(selected ? Color.dsOnAccent.opacity(0.85) : .secondary)
            }
            .font(.subheadline)
            .padding(.horizontal, 12)
            // A 34-point capsule inside a 44-point hit target.
            .frame(minHeight: 34)
            .background(selected ? Color.accentColor : Color(uiColor: .tertiarySystemFill), in: Capsule())
            .foregroundStyle(selected ? Color.dsOnAccent : Color.primary)
            .frame(minHeight: HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(CullCameraWording.chipAccessibilityLabel(title: title, count: count))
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
            Label(CullCameraWording.headline(photos: model.items.count, cameras: model.cameraCounts.count), systemImage: "camera.on.rectangle")
                .font(.headline)
            Text("Choose the cameras to cull. Only their photos are analyzed. " + (leftOutNote ?? "Photos from other cameras aren't changed.") + " The choice is remembered for this card or folder.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            CullCameraChips(model: model)
            Button {
                model.setCameraSelection(model.cameraSelection)
            } label: {
                Text(CullCameraWording.analyzeTitle(photos: model.scopedItems.count))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.dsOnAccent)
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
            let label = model.cameraSelection.label(available: names)
            // Rebuilt only when what it shows changes (the counts change while a card is read).
            StableMenu(key: menuKey(label: label)) {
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
                        let row = CullCameraWording.cameraRow(name: camera.name, count: camera.count)
                        if on { Label(row, systemImage: "checkmark") } else { Text(row) }
                    }
                }
            } label: {
                Label(label, systemImage: "camera")
            }
            .equatable()
            .accessibilityLabel("Cameras: \(label)")
        }
    }
}

extension CullCameraMenu {
    /// What the menu shows: its label, All, and each camera with its count and tick.
    fileprivate func menuKey(label: String) -> [String] {
        var key: [String] = [label, model.cameraSelection.isAll ? "all" : "some"]
        for camera in model.cameraCounts {
            let on = model.cameraSelection.includes(camera.name)
            key.append("\(camera.name)|\(camera.count)|\(on)")
        }
        return key
    }
}

// MARK: - Haptics

/// Small haptic cues for decisions (no-ops where the hardware has none).
@MainActor
/// Cull haptics: the design spec's five kinds (`CullHapticPattern`). The system feedback generators
/// play nothing when System Haptics is off in Settings.
enum CullHaptics {
    static func decided(_ decision: CullDecision) {
        play(CullHapticPattern.pulse(for: decision))
    }

    static func favorite(on: Bool) {
        play(.decision)
    }

    static func burstDone() {
        play(.success)
    }

    static func undo() {
        play(.undo)
    }

    static func play(_ event: CullHapticEvent) {
        play(CullHapticPattern.pulse(for: event))
    }

    private static func play(_ pulse: CullHapticPulse) {
        switch pulse.style {
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium: UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .rigid: UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .selection: UISelectionFeedbackGenerator().selectionChanged()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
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
            Text("No mark: undecided and not analyzed yet")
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
                Section(header: Text("Marks").sectionLabel()) {
                    CullMarkLegend()
                }
            }
            .navigationTitle("Keyboard Shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { CloseButton { dismiss() } }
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
