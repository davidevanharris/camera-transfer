import SwiftUI

// Video editor: the inspector. Shows the settings of what is selected (a clip, a connected item, a sound, a
// transition, a marker, a caption) or of the project when nothing is. On iPhone one section opens at a time
// from the tool row; on iPad the whole inspector sits on the right.

enum EditorInspectorFocus: String, Identifiable, CaseIterable {
    case all, trim, speed, sound, picture, color, compositing, title, transition, project, captions, markers

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "Inspector"
        case .trim: return "Precise Trim"
        case .speed: return "Speed"
        case .sound: return "Sound"
        case .picture: return "Picture"
        case .color: return "Color"
        case .compositing: return "Compositing"
        case .title: return "Title"
        case .transition: return "Transition"
        case .project: return "Project"
        case .captions: return "Captions"
        case .markers: return "Markers"
        }
    }
}

struct EditorInspector: View {
    @Bindable var model: VideoEditorModel
    var focus: EditorInspectorFocus = .all

    var body: some View {
        Form {
            switch model.selection {
            case .clip(let id):
                if let clip = model.project.clips.first(where: { $0.id == id }) {
                    EditorClipInspector(model: model, id: id, clip: clip, connected: nil, focus: focus)
                }
            case .connected(let id):
                if let item = model.project.connected.first(where: { $0.id == id }) {
                    EditorClipInspector(model: model, id: id, clip: item.clip, connected: item, focus: focus)
                }
            case .audio(let id):
                if let item = model.project.audio.first(where: { $0.id == id }) {
                    EditorAudioInspector(model: model, item: item)
                }
            case .transition(let id):
                if let clip = model.project.clips.first(where: { $0.id == id }) {
                    EditorTransitionSection(model: model, clip: clip)
                }
            case .marker(let id):
                if let marker = model.project.markers.first(where: { $0.id == id }) {
                    EditorMarkerSection(model: model, marker: marker)
                }
            case .caption(let id):
                if let caption = model.project.captions.segments.first(where: { $0.id == id }) {
                    EditorCaptionSection(model: model, caption: caption)
                }
            case .none:
                EditorProjectInspector(model: model, focus: focus)
            }
        }
        .scrollContentBackground(.hidden)
        .background(CullWorkspace.panel)
    }
}

// MARK: - Controls

/// A slider that changes the project live while dragged (one undo step) and in one step for VoiceOver.
struct EditorSlider: View {
    let model: VideoEditorModel
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var format: (Double) -> String = { String(format: "%.2f", $0) }
    let apply: (inout EditorProject, Double) -> Void
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value))
                    .monospaced()
                    .foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { min(range.upperBound, max(range.lowerBound, value)) }, set: { newValue in
                if editing {
                    model.live(title, ended: false) { apply(&$0, newValue) }
                } else {
                    model.edit(title) { apply(&$0, newValue) }
                }
            }), in: range, onEditingChanged: { isEditing in
                editing = isEditing
                if !isEditing { model.live(title, ended: true) { _ in } }
            })
            .accessibilityLabel(title)
            .accessibilityValue(format(value))
        }
    }
}

/// − and + buttons in frames and seconds.
struct EditorNudgeRow: View {
    let title: String
    let value: String
    let frame: EditorTime
    let nudge: (EditorTime) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack {
                Text(title)
                Spacer()
                Text(value).monospaced().foregroundStyle(.secondary)
            }
            HStack(spacing: Spacing.s) {
                nudgeButton("−1 s", "\(title) back one second", -EditorTime(seconds: 1))
                nudgeButton("−1 f", "\(title) back one frame", -frame)
                nudgeButton("+1 f", "\(title) forward one frame", frame)
                nudgeButton("+1 s", "\(title) forward one second", EditorTime(seconds: 1))
            }
        }
        .padding(.vertical, 2)
    }

    private func nudgeButton(_ label: String, _ spoken: String, _ delta: EditorTime) -> some View {
        Button(label) { nudge(delta) }
            .buttonStyle(.bordered)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(spoken)
    }
}

private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded())) %" }
private func seconds(_ value: Double) -> String { String(format: "%.1f s", value) }
private func signed(_ value: Double) -> String { String(format: "%+.2f", value) }

// MARK: - Clip

struct EditorClipInspector: View {
    let model: VideoEditorModel
    let id: UUID
    let clip: EditorClip
    let connected: EditorConnectedItem?
    let focus: EditorInspectorFocus

    private func shows(_ section: EditorInspectorFocus) -> Bool { focus == .all || focus == section }

    var body: some View {
        if focus == .all {
            Section {
                EditorNameField(title: "Name", value: clip.name, placeholder: clip.displayName, allowsEmpty: true) { name in
                    model.updateClip(id, name: "Rename Clip", rebuildAfter: false) { $0.name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
                }
                .id(id)
                LabeledContent("Kind", value: clip.kind.label)
                LabeledContent("Length", value: EditorTimeText.duration(clip.timelineDuration))
                if clip.kind == .video {
                    LabeledContent("From the original", value: "\(EditorTimeText.timecode(clip.sourceRange.start, rate: model.project.settings.frameRate)) – \(EditorTimeText.timecode(clip.sourceRange.end, rate: model.project.settings.frameRate))")
                }
                if !clip.note.isEmpty {
                    Text("“\(clip.note)”").font(.footnote).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Edits are a recipe kept in this app. The original \(clip.kind == .photo ? "photo" : "video") is never changed.")
            }
        }
        if shows(.trim), clip.kind != .title || connected == nil {
            trimSection
        }
        if shows(.title), clip.kind == .title, let title = clip.title {
            EditorTitleSections(model: model, id: id, title: title)
        }
        if shows(.speed), clip.kind == .video {
            speedSection
        }
        if shows(.sound), clip.kind == .video {
            EditorSoundSection(model: model, id: id, audio: clip.audio, duration: clip.timelineDuration, isClip: true, hasAudio: clip.hasAudio,
                               reversed: clip.reversed)
        }
        if shows(.compositing), let connected {
            EditorCompositingSection(model: model, item: connected)
        }
        if shows(.picture), clip.kind != .gap, clip.kind != .title || connected != nil {
            EditorPictureSection(model: model, id: id, clip: clip)
        }
        if shows(.color), clip.kind == .video || clip.kind == .photo || clip.kind == .freezeFrame {
            EditorColorSection(model: model, id: id, color: clip.color)
        }
        if shows(.transition), connected == nil, let index = model.project.clipIndex(id), index + 1 < model.project.clips.count {
            EditorTransitionSection(model: model, clip: clip)
        }
        if focus == .all {
            actionsSection
        }
    }

    private var rate: EditorFrameRate { model.project.settings.frameRate }

    private var trimSection: some View {
        Section(header: Text("Precise Trim").sectionLabel()) {
            if connected == nil {
                EditorNudgeRow(title: "Start", value: EditorTimeText.timecode(model.layout.start(of: id) ?? .zero, rate: rate), frame: model.frame) { delta in
                    model.nudgeTrim(id, start: true, by: delta)
                }
                EditorNudgeRow(title: "End", value: EditorTimeText.timecode(model.layout.range(of: id)?.end ?? .zero, rate: rate), frame: model.frame) { delta in
                    model.nudgeTrim(id, start: false, by: delta)
                }
                Button("Trim Start to Playhead (I)") { model.selection = .clip(id); model.trimStartToPlayhead() }
                Button("Trim End to Playhead (O)") { model.selection = .clip(id); model.trimEndToPlayhead() }
            } else {
                EditorNudgeRow(title: "Start", value: EditorTimeText.timecode(clip.sourceRange.start, rate: rate), frame: model.frame) { delta in
                    model.edit("Trim Start") { $0.trimConnectedStart(id, by: delta) }
                }
                EditorNudgeRow(title: "End", value: EditorTimeText.timecode(clip.timelineDuration, rate: rate), frame: model.frame) { delta in
                    model.edit("Trim End") { $0.trimConnectedEnd(id, by: delta) }
                }
            }
            if clip.kind == .video && connected == nil {
                EditorNudgeRow(title: "Slip", value: EditorTimeText.timecode(clip.sourceRange.start, rate: rate), frame: model.frame) { delta in
                    model.slip(id, by: delta)
                }
            }
        }
    }

    private var speedSection: some View {
        Section {
            EditorSlider(model: model, title: "Speed", value: log10(clip.speed), range: -1...1,
                         format: { EditorSpeedText.label(pow(10, $0)) }) { project, value in
                let speed = pow(10, value)
                let snapped = [0.25, 0.5, 1, 2, 4].first { abs($0 - speed) / $0 < 0.04 } ?? speed
                if let index = project.clipIndex(id) { project.setSpeed(project.clips[index].id, snapped) }
                else if let index = project.connected.firstIndex(where: { $0.id == id }) {
                    project.connected[index].clip.speed = min(10, max(0.1, snapped))
                }
            }
            // Large buttons (the 44 point frame was outside small ones, which took taps only about 30 points high),
            // wrapping to a second line when narrow.
            StoryChipFlow(spacing: Spacing.s) {
                ForEach([0.25, 0.5, 1, 2, 4], id: \.self) { preset in
                    Button(EditorSpeedText.label(preset)) {
                        model.updateClip(id, name: "Speed") { $0.speed = preset }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
            Toggle("Play Backwards", isOn: Binding(get: { clip.reversed }, set: { model.setReversed(id, $0) }))
            if connected == nil {
                Button("Freeze Frame at Playhead") { model.freezeFrame() }
            }
        } header: {
            Text("Speed").sectionLabel()
        } footer: {
            Text("0.1× to 10×. Sound keeps its pitch. Playing backwards uses a copy made in this app (picture only; the sound is muted). Very slow speeds repeat frames; there is no frame blending.")
        }
    }

    private var actionsSection: some View {
        Section {
            if connected == nil {
                Button("Split at Playhead (B)") { model.blade() }
                Button("Duplicate") { model.duplicateSelection() }
                if clip.kind == .video, clip.hasAudio, !clip.audio.detached {
                    Button("Detach Audio") { model.detachAudio(id) }
                }
                if clip.kind == .video {
                    Button("Mark Suggested Highlights") { model.findHighlights(id, keepOnly: false) }
                    Button("Keep Only Suggested Highlights") { model.findHighlights(id, keepOnly: true) }
                }
            }
            Button("Copy Attributes") { model.copyAttributes() }
            if model.copiedAttributes != nil, connected == nil {
                Menu("Paste Attributes") {
                    Button("All") { model.pasteAttributes(.all) }
                    Button("Color") { model.pasteAttributes(.color) }
                    Button("Picture") { model.pasteAttributes(.transform) }
                    Button("Sound") { model.pasteAttributes(.audio) }
                    Button("Speed") { model.pasteAttributes(.speed) }
                }
            }
            if connected == nil {
                Button("Replace with Gap") { model.deleteSelection(ripple: false) }
            }
            Button("Delete", role: .destructive) { model.deleteSelection() }
        } footer: {
            Text("Delete removes the clip from this edit only; the original stays.")
        }
    }
}

// MARK: - Sound

struct EditorSoundSection: View {
    let model: VideoEditorModel
    let id: UUID
    let audio: EditorClipAudio
    let duration: EditorTime
    let isClip: Bool
    var hasAudio = true
    var reversed = false

    private func apply(_ project: inout EditorProject, _ change: (inout EditorClipAudio) -> Void) {
        if let index = project.clipIndex(id) { change(&project.clips[index].audio) }
        else if let index = project.connected.firstIndex(where: { $0.id == id }) { change(&project.connected[index].clip.audio) }
        else if let index = project.audio.firstIndex(where: { $0.id == id }) { change(&project.audio[index].audio) }
    }

    var body: some View {
        Section {
            if !hasAudio {
                Text("This clip has no sound.").foregroundStyle(.secondary)
            } else if reversed {
                Text("The sound is muted while the clip plays backwards.").foregroundStyle(.secondary)
            } else if audio.detached {
                Text("The sound was detached and is its own item below the clip.").foregroundStyle(.secondary)
            } else {
                Toggle("Mute", isOn: Binding(get: { audio.muted }, set: { muted in
                    model.edit(muted ? "Mute" : "Unmute") { apply(&$0) { $0.muted = muted } }
                }))
                EditorSlider(model: model, title: audio.keyframes.isEmpty ? "Volume" : "Volume (keyframed)", value: audio.volume, range: 0...1,
                             format: percent) { project, value in
                    apply(&project) { audio in
                        if audio.keyframes.isEmpty { audio.volume = value } else {
                            let factor = audio.volume > 0.001 ? value / audio.volume : 1
                            audio.keyframes = audio.keyframes.map { EditorVolumeKeyframe(time: $0.time, gain: min(1, $0.gain * factor)) }
                            audio.volume = value
                        }
                    }
                }
                let limit = max(0, min(5, duration.seconds / 2))
                EditorSlider(model: model, title: "Fade In", value: audio.fadeIn.seconds, range: 0...max(0.1, limit), format: seconds) { project, value in
                    apply(&project) { $0.fadeIn = EditorTime(seconds: value) }
                }
                EditorSlider(model: model, title: "Fade Out", value: audio.fadeOut.seconds, range: 0...max(0.1, limit), format: seconds) { project, value in
                    apply(&project) { $0.fadeOut = EditorTime(seconds: value) }
                }
                Button("Add Volume Keyframe at Playhead") { model.setVolumeKeyframe(id) }
                ForEach(Array(audio.keyframes.enumerated()), id: \.offset) { index, key in
                    HStack {
                        Text(EditorTimeText.timecode(key.time, rate: model.project.settings.frameRate)).monospaced()
                        Slider(value: Binding(get: { key.gain }, set: { gain in
                            model.edit("Volume Keyframe") { apply(&$0) { if index < $0.keyframes.count { $0.keyframes[index].gain = gain } } }
                        }), in: 0...1)
                        .accessibilityLabel("Keyframe \(index + 1) volume")
                        .accessibilityValue(percent(key.gain))
                        Button(role: .destructive) {
                            model.edit("Delete Keyframe") { apply(&$0) { if index < $0.keyframes.count { $0.keyframes.remove(at: index) } } }
                        } label: {
                            Image(systemName: "minus.circle").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Delete Keyframe \(index + 1)")
                    }
                }
                if let gain = audio.normalizeGain {
                    LabeledContent("Loudness Gain", value: String(format: "%.1f dB", 20 * log10(max(gain, 0.0001))))
                }
            }
        } header: {
            Text("Sound").sectionLabel()
        } footer: {
            Text("Volume goes up to the level the sound was recorded at (100 %); it cannot be raised further here.")
        }
    }
}

struct EditorAudioInspector: View {
    let model: VideoEditorModel
    let item: EditorAudioItem

    var body: some View {
        Section {
            TextField("Name", text: Binding(get: { item.displayName }, set: { name in model.updateAudio(item.id, name: "Rename") { $0.name = name } }))
            LabeledContent("Kind", value: item.role.label)
            LabeledContent("Length", value: EditorTimeText.duration(item.timelineDuration))
            if item.role == .music || item.role == .sound {
                Toggle("Lower Under Speech", isOn: Binding(get: { item.duckUnderSpeech }, set: { on in
                    model.updateAudio(item.id, name: on ? "Duck Under Speech" : "Stop Ducking") { $0.duckUnderSpeech = on }
                }))
            }
        } footer: {
            Text(item.duckUnderSpeech
                 ? "Speech in the clips and every voice-over is found on this device by Apple's sound classifier; this sound goes down while someone speaks."
                 : "Recorded voice-overs and music copied from Files are kept inside this project.")
        }
        EditorSoundSection(model: model, id: item.id, audio: item.audio, duration: item.timelineDuration, isClip: false)
        Section {
            EditorNudgeRow(title: "Start", value: EditorTimeText.timecode(item.sourceRange.start, rate: model.project.settings.frameRate), frame: model.frame) { delta in
                model.edit("Trim Start") { $0.trimAudioStart(item.id, by: delta) }
            }
            EditorNudgeRow(title: "End", value: EditorTimeText.timecode(item.timelineDuration, rate: model.project.settings.frameRate), frame: model.frame) { delta in
                model.edit("Trim End") { $0.trimAudioEnd(item.id, by: delta) }
            }
            Button("Move to Playhead") { model.edit("Move") { $0.moveAudio(item.id, to: model.playhead) } }
            Button("Delete", role: .destructive) { model.deleteSelection() }
        }
    }
}

// MARK: - Picture

struct EditorPictureSection: View {
    let model: VideoEditorModel
    let id: UUID
    let clip: EditorClip

    private func apply(_ project: inout EditorProject, _ change: (inout EditorClip) -> Void) {
        if let index = project.clipIndex(id) { change(&project.clips[index]) }
        else if let index = project.connected.firstIndex(where: { $0.id == id }) { change(&project.connected[index].clip) }
    }

    var body: some View {
        let t = clip.transform
        Section {
            Picker("Frame", selection: Binding(get: { t.fill }, set: { fill in model.edit(fill ? "Fill" : "Fit") { apply(&$0) { $0.transform.fill = fill } } })) {
                Text("Fit").tag(false)
                Text("Fill").tag(true)
            }
            // All three named, wrapping to a second line when narrow (the vertical flip was an unnamed icon).
            StoryChipFlow(spacing: Spacing.s) {
                Button { model.edit("Rotate") { apply(&$0) { $0.transform.quarterTurns = ($0.transform.quarterTurns + 1) % 4 } } } label: {
                    ChipLabel(title: "Rotate 90°", symbol: "rotate.right")
                }
                .buttonStyle(.bordered)
                Button { model.edit("Flip") { apply(&$0) { $0.transform.flipHorizontal.toggle() } } } label: {
                    ChipLabel(title: "Flip Horizontal", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                }
                .buttonStyle(.bordered)
                Button { model.edit("Flip") { apply(&$0) { $0.transform.flipVertical.toggle() } } } label: {
                    ChipLabel(title: "Flip Vertical", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                }
                .buttonStyle(.bordered)
            }
            .frame(minHeight: 44)
            Menu("Crop to Shape") {
                Button("No Crop") { model.edit("Crop") { apply(&$0) { $0.transform.crop = .full } } }
                ForEach(EditorCropPreset.allCases) { preset in
                    Button(preset.label) {
                        let info = model.project.analysis.media[clip.media.cacheKey]
                        model.edit("Crop") { apply(&$0) { $0.transform.crop = preset.rect(for: info?.displaySize ?? model.project.settings.renderSize, turns: t.quarterTurns) } }
                    }
                }
            }
            EditorSlider(model: model, title: "Crop Left", value: t.crop.x, range: 0...0.45, format: percent) { project, value in
                apply(&project) { $0.transform.crop = EditorRect(x: value, y: $0.transform.crop.y, width: max(0.05, $0.transform.crop.x + $0.transform.crop.width - value), height: $0.transform.crop.height).clamped }
            }
            EditorSlider(model: model, title: "Crop Right", value: 1 - t.crop.x - t.crop.width, range: 0...0.45, format: percent) { project, value in
                apply(&project) { $0.transform.crop.width = max(0.05, 1 - value - $0.transform.crop.x); $0.transform.crop = $0.transform.crop.clamped }
            }
            EditorSlider(model: model, title: "Crop Top", value: t.crop.y, range: 0...0.45, format: percent) { project, value in
                apply(&project) { $0.transform.crop = EditorRect(x: $0.transform.crop.x, y: value, width: $0.transform.crop.width, height: max(0.05, $0.transform.crop.y + $0.transform.crop.height - value)).clamped }
            }
            EditorSlider(model: model, title: "Crop Bottom", value: 1 - t.crop.y - t.crop.height, range: 0...0.45, format: percent) { project, value in
                apply(&project) { $0.transform.crop.height = max(0.05, 1 - value - $0.transform.crop.y); $0.transform.crop = $0.transform.crop.clamped }
            }
        } header: {
            Text("Crop and Rotate").sectionLabel()
        }
        Section {
            if t.keyframes.isEmpty {
                EditorSlider(model: model, title: "Scale", value: t.scale, range: 0.1...3, format: percent) { project, value in apply(&project) { $0.transform.scale = value } }
                EditorSlider(model: model, title: "Position X", value: t.positionX, range: -1...1, format: signed) { project, value in apply(&project) { $0.transform.positionX = value } }
                EditorSlider(model: model, title: "Position Y", value: t.positionY, range: -1...1, format: signed) { project, value in apply(&project) { $0.transform.positionY = value } }
                EditorSlider(model: model, title: "Rotation", value: t.rotation, range: -180...180, format: { String(format: "%.0f°", $0) }) { project, value in
                    apply(&project) { $0.transform.rotation = value }
                }
            } else {
                Text("\(CountText.of(t.keyframes.count, "keyframe").capitalizedFirst). Move the playhead and adjust a keyframe's values below; the picture moves smoothly between them.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ForEach(Array(t.keyframes.enumerated()), id: \.offset) { index, key in
                    DisclosureGroup("Keyframe \(index + 1) at \(EditorTimeText.timecode(key.time, rate: model.project.settings.frameRate))") {
                        EditorSlider(model: model, title: "Scale", value: key.scale, range: 0.1...3, format: percent) { project, value in
                            apply(&project) { if index < $0.transform.keyframes.count { $0.transform.keyframes[index].scale = value } }
                        }
                        EditorSlider(model: model, title: "Position X", value: key.positionX, range: -1...1, format: signed) { project, value in
                            apply(&project) { if index < $0.transform.keyframes.count { $0.transform.keyframes[index].positionX = value } }
                        }
                        EditorSlider(model: model, title: "Position Y", value: key.positionY, range: -1...1, format: signed) { project, value in
                            apply(&project) { if index < $0.transform.keyframes.count { $0.transform.keyframes[index].positionY = value } }
                        }
                        EditorSlider(model: model, title: "Rotation", value: key.rotation, range: -180...180, format: { String(format: "%.0f°", $0) }) { project, value in
                            apply(&project) { if index < $0.transform.keyframes.count { $0.transform.keyframes[index].rotation = value } }
                        }
                        Button("Delete Keyframe", role: .destructive) {
                            model.edit("Delete Keyframe") { apply(&$0) { if index < $0.transform.keyframes.count { $0.transform.keyframes.remove(at: index) } } }
                        }
                    }
                }
            }
            Button("Add Keyframe at Playhead") { model.setTransformKeyframe(id) }
            Button("Ken Burns (Slow Zoom In)") { model.kenBurns(id) }
            if !t.keyframes.isEmpty {
                Button("Remove Keyframes", role: .destructive) { model.edit("Remove Keyframes") { apply(&$0) { $0.transform.keyframes = [] } } }
            }
            if !t.isIdentity {
                Button("Reset Picture") { model.edit("Reset Picture") { apply(&$0) { $0.transform = EditorTransform() } } }
            }
        } header: {
            Text("Position, Scale, Rotation").sectionLabel()
        }
        if clip.kind == .video {
            Section {
                if let stabilization = clip.stabilization {
                    Toggle("Stabilize", isOn: Binding(get: { stabilization.enabled }, set: { on in
                        model.edit(on ? "Stabilize" : "Stop Stabilizing") { apply(&$0) { $0.stabilization?.enabled = on } }
                    }))
                    EditorSlider(model: model, title: "Strength", value: stabilization.strength, range: 0...1, format: percent) { project, value in
                        apply(&project) { $0.stabilization?.strength = value }
                    }
                    Text(stabilization.summary).font(.footnote).foregroundStyle(.secondary)
                    Button("Analyze Again") { model.stabilize(id) }
                } else {
                    Button("Analyze and Stabilize") { model.stabilize(id) }
                }
            } header: {
                Text("Stabilization").sectionLabel()
            } footer: {
                Text("Measured on this device with Apple's Vision framework. It removes sideways and up-down shake only: rotation and rolling-shutter wobble stay, and the picture is enlarged a little to hide the edges.")
            }
        }
    }
}

enum EditorCropPreset: String, CaseIterable, Identifiable {
    case wide, portrait, square, fourFive

    var id: String { rawValue }

    var label: String {
        switch self {
        case .wide: return "16:9"
        case .portrait: return "9:16"
        case .square: return "Square"
        case .fourFive: return "4:5"
        }
    }

    var ratio: Double {
        switch self {
        case .wide: return 16.0 / 9
        case .portrait: return 9.0 / 16
        case .square: return 1
        case .fourFive: return 4.0 / 5
        }
    }

    /// A centred crop of this shape for a picture of `size` (after its own orientation and quarter turns).
    func rect(for size: CGSize, turns: Int) -> EditorRect {
        var w = Double(size.width), h = Double(size.height)
        if turns % 2 == 1 { swap(&w, &h) }
        guard w > 0, h > 0 else { return .full }
        let current = w / h
        if current > ratio {
            let width = ratio / current
            return EditorRect(x: (1 - width) / 2, y: 0, width: width, height: 1)
        }
        let height = current / ratio
        return EditorRect(x: 0, y: (1 - height) / 2, width: 1, height: height)
    }
}

// MARK: - Colour

struct EditorColorSection: View {
    let model: VideoEditorModel
    let id: UUID
    let color: EditorColor

    private func apply(_ project: inout EditorProject, _ change: (inout EditorColor) -> Void) {
        if let index = project.clipIndex(id) { change(&project.clips[index].color) }
        else if let index = project.connected.firstIndex(where: { $0.id == id }) { change(&project.connected[index].clip.color) }
    }

    var body: some View {
        Section {
            EditorSlider(model: model, title: "Exposure", value: color.exposure, range: -2...2, format: { String(format: "%+.1f EV", $0) }) { p, v in apply(&p) { $0.exposure = v } }
            EditorSlider(model: model, title: "Contrast", value: color.contrast, range: 0.5...1.5, format: percent) { p, v in apply(&p) { $0.contrast = v } }
            EditorSlider(model: model, title: "Saturation", value: color.saturation, range: 0...2, format: percent) { p, v in apply(&p) { $0.saturation = v } }
            EditorSlider(model: model, title: "Temperature", value: color.temperature, range: -1...1, format: signed) { p, v in apply(&p) { $0.temperature = v } }
            EditorSlider(model: model, title: "Tint", value: color.tint, range: -1...1, format: signed) { p, v in apply(&p) { $0.tint = v } }
        } header: {
            // Not "Color" again: the sheet itself is called Color.
            Text("Light and Color").sectionLabel()
        }
        Section {
            let names = ["Blacks", "Shadows", "Midtones", "Highlights", "Whites"]
            ForEach(0..<5, id: \.self) { index in
                EditorSlider(model: model, title: names[index], value: color.curve[index], range: 0...1, format: percent) { p, v in
                    apply(&p) { $0.curve[index] = v }
                }
            }
        } header: {
            Text("Curve").sectionLabel()
        } footer: {
            Text("Output level at five points from black to white.")
        }
        Section {
            Picker("Look", selection: Binding(get: { color.look }, set: { look in model.edit("Look") { apply(&$0) { $0.look = look } } })) {
                ForEach(EditorLook.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if color.look != .none {
                EditorSlider(model: model, title: "Look Amount", value: color.lookAmount, range: 0...1, format: percent) { p, v in apply(&p) { $0.lookAmount = v } }
            }
            if !color.isNeutral {
                Button("Reset Color") { model.edit("Reset Color") { apply(&$0) { $0 = EditorColor() } } }
            }
        } footer: {
            Text("Looks are built from Apple's Core Image filters on this device.")
        }
    }
}

// MARK: - Compositing

struct EditorCompositingSection: View {
    let model: VideoEditorModel
    let item: EditorConnectedItem

    var body: some View {
        let c = item.compositing
        Section {
            EditorSlider(model: model, title: "Opacity", value: c.opacity, range: 0...1, format: percent) { p, v in
                if let index = p.connected.firstIndex(where: { $0.id == item.id }) { p.connected[index].compositing.opacity = v }
            }
            Picker("Blend", selection: Binding(get: { c.blend }, set: { blend in model.updateConnected(item.id, name: "Blend") { $0.compositing.blend = blend } })) {
                ForEach(EditorBlendMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Menu("Picture in Picture") {
                ForEach(EditorPiPPreset.allCases) { preset in
                    Button(preset.label) {
                        model.updateConnected(item.id, name: "Picture in Picture") { item in
                            item.clip.transform.keyframes = []
                            item.clip.transform.scale = preset.scale
                            item.clip.transform.positionX = preset.position.x
                            item.clip.transform.positionY = preset.position.y
                        }
                    }
                }
            }
            EditorSlider(model: model, title: "Fade In", value: c.fadeIn.seconds, range: 0...3, format: seconds) { p, v in
                if let index = p.connected.firstIndex(where: { $0.id == item.id }) { p.connected[index].compositing.fadeIn = EditorTime(seconds: v) }
            }
            EditorSlider(model: model, title: "Fade Out", value: c.fadeOut.seconds, range: 0...3, format: seconds) { p, v in
                if let index = p.connected.firstIndex(where: { $0.id == item.id }) { p.connected[index].compositing.fadeOut = EditorTime(seconds: v) }
            }
            Stepper("Lane \(item.lane)", value: Binding(get: { item.lane }, set: { lane in
                model.edit("Move to Lane") { $0.moveConnected(item.id, to: $0.range(ofConnected: item, in: $0.layout).start, lane: lane) }
            }), in: 1...4)
        } header: {
            Text("Compositing").sectionLabel()
        }
        if item.clip.kind == .video || item.clip.kind == .photo {
            Section {
                Toggle("Remove a Color (Chroma Key)", isOn: Binding(get: { c.chromaKey != nil }, set: { on in
                    model.updateConnected(item.id, name: on ? "Chroma Key" : "No Chroma Key") { $0.compositing.chromaKey = on ? EditorChromaKey() : nil }
                }))
                if let key = c.chromaKey {
                    Picker("Color", selection: Binding(get: { key.hue > 180 ? 240.0 : 120.0 }, set: { hue in
                        model.updateConnected(item.id, name: "Key Color") { $0.compositing.chromaKey?.hue = hue }
                    })) {
                        Text("Green").tag(120.0)
                        Text("Blue").tag(240.0)
                    }
                    .pickerStyle(.segmented)
                    EditorSlider(model: model, title: "Tolerance", value: key.tolerance, range: 5...70, format: { String(format: "%.0f°", $0) }) { p, v in
                        if let index = p.connected.firstIndex(where: { $0.id == item.id }) { p.connected[index].compositing.chromaKey?.tolerance = v }
                    }
                    EditorSlider(model: model, title: "Softness", value: key.softness, range: 0...40, format: { String(format: "%.0f°", $0) }) { p, v in
                        if let index = p.connected.firstIndex(where: { $0.id == item.id }) { p.connected[index].compositing.chromaKey?.softness = v }
                    }
                }
            } footer: {
                Text("A simple colour key: evenly lit green or blue backgrounds work best. There is no spill removal, so green edges may remain.")
            }
        }
    }
}

enum EditorPiPPreset: String, CaseIterable, Identifiable {
    case full, topLeft, topRight, bottomLeft, bottomRight, center

    var id: String { rawValue }

    var label: String {
        switch self {
        case .full: return "Full Frame"
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .center: return "Small, Centered"
        }
    }

    var scale: Double { self == .full ? 1 : 0.33 }

    var position: (x: Double, y: Double) {
        let offset = 0.5 - 0.33 / 2 - 0.05
        switch self {
        case .full, .center: return (0, 0)
        case .topLeft: return (-offset, -offset)
        case .topRight: return (offset, -offset)
        case .bottomLeft: return (-offset, offset)
        case .bottomRight: return (offset, offset)
        }
    }
}

// MARK: - Titles

struct EditorTitleSections: View {
    let model: VideoEditorModel
    let id: UUID
    let title: EditorTitle

    private func apply(_ project: inout EditorProject, _ change: (inout EditorTitle) -> Void) {
        if let index = project.clipIndex(id), project.clips[index].title != nil {
            change(&project.clips[index].title!)
            project.clips[index].name = project.clips[index].title!.text.components(separatedBy: "\n").first ?? ""
        } else if let index = project.connected.firstIndex(where: { $0.id == id }), project.connected[index].clip.title != nil {
            change(&project.connected[index].clip.title!)
            project.connected[index].clip.name = project.connected[index].clip.title!.text.components(separatedBy: "\n").first ?? ""
        }
    }

    private func set(_ name: String, _ change: @escaping (inout EditorTitle) -> Void) {
        model.edit(name) { apply(&$0, change) }
    }

    var body: some View {
        Section {
            TextField("Text", text: Binding(get: { title.text }, set: { text in set("Title Text") { $0.text = text } }), axis: .vertical)
                .lineLimit(1...8)
            if title.style == .lowerThird || title.style == .upperThird {
                TextField("Second Line", text: Binding(get: { title.subtitle }, set: { text in set("Title Text") { $0.subtitle = text } }))
            }
            Picker("Style", selection: Binding(get: { title.style }, set: { style in set("Title Style") { $0.style = style } })) {
                ForEach(EditorTitleStyle.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        } header: {
            Text("Title").sectionLabel()
        }
        Section {
            Picker("Font", selection: Binding(get: { title.font }, set: { font in set("Font") { $0.font = font } })) {
                ForEach(EditorTitleFont.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("Bold", isOn: Binding(get: { title.bold }, set: { bold in set("Bold") { $0.bold = bold } }))
            EditorSlider(model: model, title: "Size", value: title.size, range: 0.02...0.2, format: percent) { p, v in apply(&p) { $0.size = v } }
            Picker("Color", selection: Binding(get: { title.color }, set: { color in set("Text Color") { $0.color = color } })) {
                ForEach(EditorRGBA.presets, id: \.0) { Text($0.0).tag($0.1) }
            }
            Picker("Background", selection: Binding(get: { title.background }, set: { background in set("Title Background") { $0.background = background } })) {
                ForEach(EditorTitleBackground.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Toggle("Keep in Title-Safe Area", isOn: Binding(get: { title.keepInSafeArea }, set: { on in set("Safe Area") { $0.keepInSafeArea = on } }))
        } header: {
            Text("Text Style").sectionLabel()
        }
        if title.style != .credits {
            Section {
                Picker("In", selection: Binding(get: { title.animationIn }, set: { a in set("Animation") { $0.animationIn = a } })) {
                    ForEach(EditorTitleAnimation.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Out", selection: Binding(get: { title.animationOut }, set: { a in set("Animation") { $0.animationOut = a } })) {
                    ForEach(EditorTitleAnimation.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                EditorSlider(model: model, title: "Animation Length", value: title.animationDuration.seconds, range: 0.1...2, format: seconds) { p, v in
                    apply(&p) { $0.animationDuration = EditorTime(seconds: v) }
                }
            } header: {
                Text("Animation").sectionLabel()
            } footer: {
                Text("With Reduce Motion on, choose Fade or None.")
            }
        }
    }
}

// MARK: - Transitions, markers, captions

struct EditorTransitionSection: View {
    let model: VideoEditorModel
    let clip: EditorClip

    var body: some View {
        Section {
            Picker("Transition to Next Clip", selection: Binding(get: { clip.transitionToNext?.kind }, set: { kind in
                model.updateClip(clip.id, name: kind == nil ? "Remove Transition" : "Transition") { clip in
                    if let kind {
                        clip.transitionToNext = EditorTransition(kind: kind, duration: clip.transitionToNext?.duration ?? EditorTime(seconds: 1))
                    } else {
                        clip.transitionToNext = nil
                    }
                }
            })) {
                Text("None").tag(EditorTransitionKind?.none)
                ForEach(EditorTransitionKind.allCases, id: \.self) { Text($0.label).tag(EditorTransitionKind?.some($0)) }
            }
            if let transition = clip.transitionToNext {
                EditorSlider(model: model, title: "Duration", value: transition.duration.seconds, range: 0.1...3, format: seconds) { p, v in
                    if let index = p.clipIndex(clip.id) { p.clips[index].transitionToNext?.duration = EditorTime(seconds: v) }
                }
            }
        } header: {
            Text("Transition").sectionLabel()
        } footer: {
            Text("A transition overlaps the two clips, so the edit gets shorter by its length. It is at most half as long as either clip.")
        }
    }
}

struct EditorMarkerSection: View {
    let model: VideoEditorModel
    let marker: EditorMarker

    var body: some View {
        Section {
            TextField("Name", text: Binding(get: { marker.name }, set: { name in
                model.edit("Rename Marker", rebuildAfter: false) { p in if let i = p.markers.firstIndex(where: { $0.id == marker.id }) { p.markers[i].name = name } }
            }))
            Picker("Kind", selection: Binding(get: { marker.kind }, set: { kind in
                model.edit("Marker Kind", rebuildAfter: false) { p in if let i = p.markers.firstIndex(where: { $0.id == marker.id }) { p.markers[i].kind = kind } }
            })) {
                ForEach(EditorMarkerKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if marker.kind == .toDo {
                Toggle("Done", isOn: Binding(get: { marker.done }, set: { done in
                    model.edit("To-Do", rebuildAfter: false) { p in if let i = p.markers.firstIndex(where: { $0.id == marker.id }) { p.markers[i].done = done } }
                }))
            }
            Button("Move to Playhead") { model.edit("Move Marker", rebuildAfter: false) { $0.moveMarker(marker.id, to: model.playhead) } }
            Button("Delete Marker", role: .destructive) { model.deleteSelection() }
        } header: {
            Text("Marker at \(EditorTimeText.timecode(model.project.time(of: marker.anchor), rate: model.project.settings.frameRate))").sectionLabel()
        }
    }
}

struct EditorCaptionSection: View {
    let model: VideoEditorModel
    let caption: EditorCaption

    private func change(_ name: String, _ apply: @escaping (inout EditorCaption) -> Void) {
        model.edit(name) { p in
            if let i = p.captions.segments.firstIndex(where: { $0.id == caption.id }) { apply(&p.captions.segments[i]) }
        }
    }

    var body: some View {
        let start = model.project.time(of: caption.anchor)
        Section {
            TextField("Caption", text: Binding(get: { caption.text }, set: { text in change("Caption Text") { $0.text = text } }), axis: .vertical)
            EditorNudgeRow(title: "Start", value: EditorTimeText.timecode(start, rate: model.project.settings.frameRate), frame: model.frame) { delta in
                change("Caption Timing") { $0.anchor.offset += delta }
            }
            EditorNudgeRow(title: "Length", value: EditorTimeText.duration(caption.duration), frame: model.frame) { delta in
                change("Caption Timing") { $0.duration = Swift.max(EditorTime(seconds: 0.2), $0.duration + delta) }
            }
            Button("Delete Caption", role: .destructive) { model.deleteSelection() }
        } header: {
            Text("Caption").sectionLabel()
        }
    }
}

// MARK: - Project

struct EditorProjectInspector: View {
    @Bindable var model: VideoEditorModel
    let focus: EditorInspectorFocus
    @State private var language = Locale.current.identifier
    @State private var languages: [EditorCaptioner.Language] = []
    @State private var versionName = ""
    @State private var versions: [EditorProjectVersion] = []

    private func shows(_ section: EditorInspectorFocus) -> Bool { focus == .all || focus == section || (focus != .captions && focus != .markers && section == .project) }

    /// The version files are read off the main thread.
    private func loadVersions() async {
        let store = model.store
        let id = model.project.id
        versions = await Task.detached(priority: .userInitiated) { store.versions(of: id) }.value
    }

    var body: some View {
        let settings = model.project.settings
        if shows(.project) {
            Section {
                EditorNameField(title: "Project Name", value: model.project.title, placeholder: "Project Name", allowsEmpty: false) { model.rename($0) }
                Picker("Shape", selection: Binding(get: { EditorProjectShape.from(settings) }, set: { shape in
                    model.edit("Project Shape") { project in
                        let size = shape.size(from: project.settings)
                        project.settings.renderWidth = Int(size.width)
                        project.settings.renderHeight = Int(size.height)
                    }
                })) {
                    ForEach(EditorProjectShape.allCases) { Text($0.label).tag($0) }
                }
                Picker("Resolution", selection: Binding(get: { max(settings.renderWidth, settings.renderHeight) }, set: { long in
                    model.edit("Resolution") { project in
                        let shape = EditorProjectShape.from(project.settings)
                        let size = shape.size(longSide: long)
                        project.settings.renderWidth = Int(size.width)
                        project.settings.renderHeight = Int(size.height)
                    }
                })) {
                    Text("720p").tag(1280)
                    Text("1080p").tag(1920)
                    Text("4K").tag(3840)
                    if ![1280, 1920, 3840].contains(max(settings.renderWidth, settings.renderHeight)) {
                        Text("\(settings.renderWidth) × \(settings.renderHeight)").tag(max(settings.renderWidth, settings.renderHeight))
                    }
                }
                Picker("Frame Rate", selection: Binding(get: { settings.frameRate }, set: { rate in model.edit("Frame Rate") { $0.settings.frameRate = rate } })) {
                    ForEach(EditorFrameRate.choices, id: \.self) { Text($0.label).tag($0) }
                }
                Picker("Range", selection: Binding(get: { settings.dynamicRange }, set: { range in model.edit("Dynamic Range") { $0.settings.dynamicRange = range } })) {
                    ForEach(EditorDynamicRange.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("Smoother Playback Copies", isOn: Binding(get: { settings.useProxies }, set: { model.setUseProxies($0) }))
            } header: {
                Text("Project").sectionLabel()
            } footer: {
                Text(settings.dynamicRange == .hdr
                     ? "HDR keeps the brightness range of HDR footage (HLG, 10-bit HEVC) when you export. The preview of footage played from a playback copy is SDR. Not checked on every device yet."
                     : "SDR: HDR footage is converted to standard range for the preview and the export.")
            }
            Section {
                EditorSlider(model: model, title: "Music Under Speech", value: model.project.ducking.duckedGain, range: 0.05...0.8, format: percent) { p, v in
                    p.ducking.duckedGain = v
                }
                Button("Normalize Loudness of All Clips") { model.normalizeLoudness() }
            } header: {
                Text("Sound").sectionLabel()
            } footer: {
                Text("Loudness is measured on this device (BS.1770, mono mix) and estimated, not certified.")
            }
        }
        if shows(.captions) {
            Section {
                if languages.isEmpty {
                    Text("No language is installed for on-device speech recognition, so captions can't be made here. Captions are never made on a server.")
                        .foregroundStyle(.secondary)
                } else {
                    Picker("Language", selection: $language) {
                        ForEach(languages) { Text($0.name).tag($0.identifier) }
                    }
                    Button(model.project.captions.segments.isEmpty ? "Make Captions" : "Make Captions Again") { model.makeCaptions(language: language) }
                }
                Toggle("Show in Viewer", isOn: Binding(get: { model.project.captions.showInViewer }, set: { on in model.edit("Captions") { $0.captions.showInViewer = on } }))
                Toggle("Burn Into Exported Video", isOn: Binding(get: { model.project.captions.burnIn }, set: { on in model.edit("Captions", rebuildAfter: false) { $0.captions.burnIn = on } }))
                Picker("Position", selection: Binding(get: { model.project.captions.placement }, set: { p in model.edit("Captions") { $0.captions.placement = p } })) {
                    ForEach(EditorCaptionPlacement.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                ForEach(model.project.sortedCaptions(), id: \.caption.id) { entry in
                    Button {
                        model.seek(to: entry.range.start)
                        model.select(.caption(entry.caption.id))
                    } label: {
                        VStack(alignment: .leading) {
                            Text(entry.caption.text).foregroundStyle(.primary)
                            Text(EditorTimeText.timecode(entry.range.start, rate: settings.frameRate)).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Captions").sectionLabel()
            } footer: {
                Text("Speech is recognized on this device only (on-device recognition is required; nothing is sent to a server). Check the words: names and quiet speech can be wrong.")
            }
            .task {
                languages = EditorCaptioner.installedLanguages()
                if let saved = model.project.captions.localeIdentifier, languages.contains(where: { $0.identifier == saved }) {
                    language = saved
                } else if !languages.contains(where: { $0.identifier == language }) {
                    let current = Locale.current.language.languageCode?.identifier ?? "en"
                    language = languages.first { $0.identifier.hasPrefix(current) }?.identifier ?? languages.first?.identifier ?? language
                }
            }
        }
        if shows(.markers) {
            Section(header: Text("Markers").sectionLabel()) {
                if model.project.markers.isEmpty {
                    Text("No markers. Press M or tap Add Marker to mark the playhead.").foregroundStyle(.secondary)
                }
                ForEach(model.project.sortedMarkers(), id: \.marker.id) { entry in
                    Button {
                        model.seek(to: entry.time)
                        model.select(.marker(entry.marker.id))
                    } label: {
                        Label("\(entry.marker.name.isEmpty ? entry.marker.kind.label : entry.marker.name) · \(EditorTimeText.timecode(entry.time, rate: settings.frameRate))",
                              systemImage: entry.marker.kind.symbol)
                    }
                }
                Button("Add Marker at Playhead (M)") { model.addMarker() }
            }
        }
        if focus == .all || focus == .project {
            Section {
                HStack {
                    TextField("Version name", text: $versionName)
                    Button("Save Version") {
                        model.saveVersion(versionName)
                        versionName = ""
                        Task { await loadVersions() }
                    }
                }
                ForEach(versions) { version in
                    Button {
                        model.restoreVersion(version)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(version.name)
                            Text("\(version.saved.formatted(date: .abbreviated, time: .shortened)) · \(EditorTimeText.duration(version.duration)) · \(CountText.of(version.clipCount, "clip"))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityHint("Restore Version. Undo goes back.")
                }
            } header: {
                Text("Versions").sectionLabel()
            } footer: {
                Text("Every change is saved as you go. A version is a copy of the whole edit you can go back to.")
            }
            .task { await loadVersions() }
        }
    }
}

enum EditorProjectShape: String, CaseIterable, Identifiable {
    case landscape, portrait, square, fourFive

    var id: String { rawValue }

    var label: String {
        switch self {
        case .landscape: return "Landscape 16:9"
        case .portrait: return "Portrait 9:16"
        case .square: return "Square 1:1"
        case .fourFive: return "Portrait 4:5"
        }
    }

    static func from(_ settings: EditorProjectSettings) -> EditorProjectShape {
        let ratio = Double(settings.renderWidth) / Double(max(1, settings.renderHeight))
        if abs(ratio - 1) < 0.02 { return .square }
        if abs(ratio - 0.8) < 0.02 { return .fourFive }
        return ratio > 1 ? .landscape : .portrait
    }

    /// The size in this shape made from the project's current size. A square's side is its short side, so
    /// Square and back gives the size it had (1920×1080 → 1080×1080 → 1920×1080, not 1080×608).
    func size(from settings: EditorProjectSettings) -> CGSize {
        let long = max(settings.renderWidth, settings.renderHeight)
        guard Self.from(settings) == .square else { return size(longSide: long) }
        return size(longSide: Int((Double(long) * 16 / 9 / 2).rounded()) * 2)
    }

    func size(longSide: Int) -> CGSize {
        let long = Double(longSide)
        func even(_ v: Double) -> Double { (v / 2).rounded() * 2 }
        switch self {
        case .landscape: return CGSize(width: long, height: even(long * 9 / 16))
        case .portrait: return CGSize(width: even(long * 9 / 16), height: long)
        case .square: return CGSize(width: even(long * 9 / 16), height: even(long * 9 / 16))
        case .fourFive: return CGSize(width: even(long * 0.8), height: long)
        }
    }
}

/// A name field that changes the project once, when editing ends (Return, or leaving the field), not on every
/// keystroke (each one was an undo step and a save). When the name can't be empty, clearing it puts it back.
struct EditorNameField: View {
    let title: String
    let value: String
    let placeholder: String
    let allowsEmpty: Bool
    let commit: (String) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(placeholder, text: $draft)
            .focused($focused)
            .accessibilityLabel(title)
            .onAppear { draft = value }
            .onSubmit(finish)
            .onChange(of: focused) { _, isFocused in if !isFocused { finish() } }
            .onChange(of: value) { _, newValue in if !focused { draft = newValue } }
            .onDisappear { if draft != value { finish() } }
    }

    private func finish() {
        if draft != value { commit(draft) }
        if !allowsEmpty, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = value }
    }
}
