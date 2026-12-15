import SwiftUI
import UIKit

// Video editor: the timeline. The playhead stays in the middle and the timeline moves under it (drag to
// scrub, pinch to zoom). Lanes from top: ruler, connected lanes (highest first), the storyline, sound lanes.
// Selected items show yellow trim handles (44 pt touch areas); a long press picks an item up to move it.
// A pointer or a hovering Apple Pencil skims (shows the frame under it) without moving the playhead.

struct EditorTimelineView: View {
    @Bindable var model: VideoEditorModel
    @State private var scrubBase: EditorTime?
    @State private var pinchBase: Double?
    @State private var skimOrigin: EditorTime?
    @State private var drag: ItemDrag?

    struct ItemDrag: Equatable {
        var id: UUID
        var kind: Kind
        var translation: CGSize
        enum Kind { case clip, connected, audio }
    }

    private let rulerHeight: CGFloat = 26

    var body: some View {
        GeometryReader { proxy in
            let metrics = Metrics(model: model, size: proxy.size, rulerHeight: rulerHeight)
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.select(.none) }
                ruler(metrics)
                ForEach(lanesContent(metrics), id: \.id) { entry in entry.view }
                rangeBand(metrics)
                playheadLine(metrics)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .clipped()
            .coordinateSpace(name: "timeline")
            .gesture(scrubGesture(metrics))
            .simultaneousGesture(pinchGesture)
            .onContinuousHover(coordinateSpace: .local) { phase in skim(phase, metrics) }
        }
        .background(CullWorkspace.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline")
    }

    // MARK: Geometry

    struct Metrics {
        let width: CGFloat
        let center: CGFloat
        let pps: Double
        let playhead: EditorTime
        let connectedLanes: Int
        let audioLanes: Int
        let laneHeight: CGFloat
        let storyHeight: CGFloat
        let audioHeight: CGFloat
        let storyTop: CGFloat
        let rulerHeight: CGFloat

        @MainActor
        init(model: VideoEditorModel, size: CGSize, rulerHeight: CGFloat) {
            width = size.width
            center = size.width / 2
            pps = model.zoom.pointsPerSecond
            playhead = model.playhead
            self.rulerHeight = rulerHeight
            connectedLanes = min(4, model.project.connected.map(\.lane).max() ?? 0)
            audioLanes = min(4, model.project.audio.map(\.lane).max() ?? 0)
            let available = max(120, size.height - rulerHeight - 8)
            let story = min(72, max(48, available * 0.4))
            let rest = max(0, available - story)
            let lanes = CGFloat(connectedLanes + audioLanes)
            let each = lanes > 0 ? min(40, max(22, rest / lanes)) : 0
            storyHeight = story
            laneHeight = each
            audioHeight = each
            storyTop = rulerHeight + 4 + CGFloat(connectedLanes) * (each + 2)
        }

        func x(_ time: EditorTime) -> CGFloat { center + CGFloat((time - playhead).seconds * pps) }
        func time(_ x: CGFloat) -> EditorTime { playhead + EditorTime(seconds: Double(x - center) / pps) }

        func connectedTop(_ lane: Int) -> CGFloat {
            let shown = min(max(1, lane), max(1, connectedLanes))
            return rulerHeight + 4 + CGFloat(connectedLanes - shown) * (laneHeight + 2)
        }

        func audioTop(_ lane: Int) -> CGFloat {
            let shown = min(max(1, lane), max(1, audioLanes))
            return storyTop + storyHeight + 4 + CGFloat(shown - 1) * (audioHeight + 2)
        }

        /// The on-screen part of [x0, x1], or nil when off screen.
        func visible(_ x0: CGFloat, _ x1: CGFloat) -> (CGFloat, CGFloat)? {
            let a = max(x0, -60), b = min(x1, width + 60)
            return b > a ? (a, b) : nil
        }
    }

    // MARK: Gestures

    private func scrubGesture(_ metrics: Metrics) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("timeline"))
            .onChanged { value in
                if scrubBase == nil {
                    scrubBase = model.playhead
                    if model.isPlaying { model.pause() }
                }
                guard let base = scrubBase else { return }
                model.seek(to: base - EditorTime(seconds: Double(value.translation.width) / metrics.pps))
            }
            .onEnded { _ in scrubBase = nil }
    }

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchBase == nil { pinchBase = model.zoom.pointsPerSecond }
                guard let base = pinchBase else { return }
                model.zoom = EditorTimelineZoom(pointsPerSecond: min(EditorTimelineZoom.maximum, max(EditorTimelineZoom.minimum, base * value.magnification)))
            }
            .onEnded { _ in pinchBase = nil }
    }

    private func skim(_ phase: HoverPhase, _ metrics: Metrics) {
        guard !model.isPlaying, !model.isInGesture, scrubBase == nil else { return }
        switch phase {
        case .active(let location):
            if skimOrigin == nil { skimOrigin = model.playhead }
            guard let origin = skimOrigin else { return }
            let offset = EditorTime(seconds: Double(location.x - metrics.center) / metrics.pps)
            model.seek(to: origin + offset)
        case .ended:
            if let origin = skimOrigin { model.seek(to: origin) }
            skimOrigin = nil
        }
    }

    // MARK: Ruler, playhead, range

    @ViewBuilder
    private func ruler(_ metrics: Metrics) -> some View {
        let step = Self.tickStep(pps: metrics.pps)
        let first = (metrics.time(0).seconds / step).rounded(.down) * step
        let count = Int(Double(metrics.width) / metrics.pps / step) + 2
        ZStack(alignment: .topLeading) {
            ForEach(0..<max(0, count), id: \.self) { index in
                let seconds = first + Double(index) * step
                if seconds >= 0 {
                    let x = metrics.x(EditorTime(seconds: seconds))
                    VStack(alignment: .leading, spacing: 1) {
                        Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1, height: 8)
                        Text(EditorTimeText.clock(EditorTime(seconds: seconds)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }
                    .offset(x: x)
                }
            }
            ForEach(model.project.sortedMarkers(), id: \.marker.id) { entry in
                let x = metrics.x(entry.time)
                if x > -20, x < metrics.width + 20 {
                    Button {
                        model.seek(to: entry.time)
                        model.select(.marker(entry.marker.id))
                    } label: {
                        Image(systemName: entry.marker.kind.symbol)
                            .font(.caption)
                            .foregroundStyle(entry.marker.kind == .toDo && !entry.marker.done ? Color.orange : Color.white)
                            .frame(width: 30, height: metrics.rulerHeight)
                    }
                    .offset(x: x - 15)
                    .accessibilityLabel("\(entry.marker.kind.label) at \(EditorTimeText.spoken(entry.time))\(entry.marker.name.isEmpty ? "" : ": " + entry.marker.name)")
                }
            }
        }
        .frame(width: metrics.width, height: metrics.rulerHeight, alignment: .topLeading)
        .accessibilityElement(children: .contain)
    }

    static func tickStep(pps: Double) -> Double {
        for step in [0.1, 0.5, 1, 2, 5, 10, 30, 60, 120, 300, 600] where step * pps >= 70 { return step }
        return 1200
    }

    private func playheadLine(_ metrics: Metrics) -> some View {
        ZStack(alignment: .top) {
            Rectangle().fill(Color.white).frame(width: 2)
            Image(systemName: "arrowtriangle.down.fill")
                .font(.caption)
                .foregroundStyle(.white)
                .offset(y: -2)
        }
        .frame(width: 14)
        .offset(x: metrics.center - 7)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Playhead")
        .accessibilityValue(EditorTimeText.spoken(model.playhead))
        .accessibilityHint("Swipe up or down to move one second.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: model.seek(to: model.playhead + EditorTime(seconds: 1))
            case .decrement: model.seek(to: model.playhead - EditorTime(seconds: 1))
            @unknown default: break
            }
        }
    }

    @ViewBuilder
    private func rangeBand(_ metrics: Metrics) -> some View {
        if let range = model.range, let span = metrics.visible(metrics.x(range.start), metrics.x(range.end)) {
            let a = span.0, b = span.1
            Rectangle()
                .fill(Color(uiColor: .systemYellow).opacity(0.16))
                .overlay(alignment: .top) { Rectangle().fill(Color(uiColor: .systemYellow)).frame(height: 3) }
                .frame(width: b - a)
                .offset(x: a)
                .allowsHitTesting(false)
                .accessibilityLabel("Range from \(EditorTimeText.spoken(range.start)) to \(EditorTimeText.spoken(range.end))")
        }
    }

    // MARK: Items

    struct Entry {
        let id: String
        let view: AnyView
    }

    private func lanesContent(_ metrics: Metrics) -> [Entry] {
        var entries: [Entry] = []
        let layout = model.layout
        let project = model.project
        for (index, clip) in project.clips.enumerated() {
            let range = layout.range(at: index)
            let x0 = metrics.x(range.start), x1 = metrics.x(range.end)
            guard let visible = metrics.visible(x0, x1) else { continue }
            let selected = model.selection == .clip(clip.id)
            let offset = drag?.id == clip.id ? drag?.translation.width ?? 0 : 0
            entries.append(Entry(id: "c-\(clip.id)", view: AnyView(
                EditorTimelineBlock(model: model, title: clip.displayName, symbol: clip.kind.symbol, style: .storyline(clip.kind),
                                    media: clip.media, clip: clip, x0: x0, x1: x1, visible: visible, pps: metrics.pps,
                                    height: metrics.storyHeight, selected: selected,
                                    accessibility: storylineAccessibility(index: index, clip: clip, range: range),
                                    trim: { start, delta, phase in trimClip(clip.id, start: start, delta: delta, phase: phase) },
                                    tap: { model.select(.clip(clip.id)) },
                                    move: { phase, translation in moveStoryline(clip.id, phase: phase, translation: translation, metrics: metrics) },
                                    actions: storylineActions(clip.id))
                    .offset(x: offset, y: metrics.storyTop)
                    .zIndex(drag?.id == clip.id ? 5 : 1)
            )))
            if let transition = clip.transitionToNext, index + 1 < project.clips.count {
                let mid = metrics.x(layout.starts[index + 1] + EditorTime(ticks: layout.overlaps[index].ticks / 2))
                entries.append(Entry(id: "t-\(clip.id)", view: AnyView(
                    Button {
                        model.select(.transition(clip.id))
                    } label: {
                        Image(systemName: "rectangle.portrait.lefthalf.inset.filled")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(model.selection == .transition(clip.id) ? Color.black : Color.white)
                            .frame(width: 26, height: 26)
                            .background(model.selection == .transition(clip.id) ? Color(uiColor: .systemYellow) : Color.black.opacity(0.7), in: Circle())
                            .frame(width: 44, height: 44)
                    }
                    .offset(x: mid - 22, y: metrics.storyTop + metrics.storyHeight / 2 - 22)
                    .zIndex(3)
                    .accessibilityLabel("\(transition.kind.label), \(EditorTimeText.duration(transition.duration))")
                )))
            }
        }
        for item in project.connected where item.lane <= 4 {
            let range = project.range(ofConnected: item, in: layout)
            let x0 = metrics.x(range.start), x1 = metrics.x(range.end)
            guard let visible = metrics.visible(x0, x1) else { continue }
            let translation = drag?.id == item.id ? drag?.translation ?? .zero : .zero
            entries.append(Entry(id: "v-\(item.id)", view: AnyView(
                EditorTimelineBlock(model: model, title: item.clip.displayName, symbol: item.clip.kind.symbol, style: .connected(item.clip.kind),
                                    media: item.clip.media, clip: item.clip, x0: x0, x1: x1, visible: visible, pps: metrics.pps,
                                    height: metrics.laneHeight, selected: model.selection == .connected(item.id),
                                    accessibility: ("\(item.clip.kind == .title ? "Title" : "Connected clip"): \(item.clip.displayName)",
                                                    "Lane \(item.lane), \(EditorTimeText.spoken(range.duration)), starts at \(EditorTimeText.spoken(range.start))"),
                                    trim: { start, delta, phase in trimConnected(item.id, start: start, delta: delta, phase: phase) },
                                    tap: { model.select(.connected(item.id)) },
                                    move: { phase, translation in moveItem(item.id, kind: .connected, phase: phase, translation: translation, metrics: metrics) },
                                    actions: itemActions(item.id))
                    .offset(x: translation.width, y: metrics.connectedTop(item.lane) + translation.height)
                    .zIndex(drag?.id == item.id ? 5 : 2)
            )))
        }
        for item in project.audio where item.lane <= 4 {
            let range = project.range(ofAudio: item, in: layout)
            let x0 = metrics.x(range.start), x1 = metrics.x(range.end)
            guard let visible = metrics.visible(x0, x1) else { continue }
            let translation = drag?.id == item.id ? drag?.translation ?? .zero : .zero
            var asClip = EditorClip.video(item.media, range: item.sourceRange, mediaDuration: item.mediaDuration, name: item.displayName)
            asClip.speed = item.speed
            entries.append(Entry(id: "a-\(item.id)", view: AnyView(
                EditorTimelineBlock(model: model, title: item.displayName, symbol: item.role.symbol, style: .audio(item.role),
                                    media: item.media, clip: asClip, x0: x0, x1: x1, visible: visible, pps: metrics.pps,
                                    height: metrics.audioHeight, selected: model.selection == .audio(item.id),
                                    accessibility: ("\(item.role.label): \(item.displayName)",
                                                    "\(EditorTimeText.spoken(range.duration)), starts at \(EditorTimeText.spoken(range.start))\(item.duckUnderSpeech ? ", lowers under speech" : "")"),
                                    trim: { start, delta, phase in trimAudio(item.id, start: start, delta: delta, phase: phase) },
                                    tap: { model.select(.audio(item.id)) },
                                    move: { phase, translation in moveItem(item.id, kind: .audio, phase: phase, translation: translation, metrics: metrics) },
                                    actions: itemActions(item.id))
                    .offset(x: translation.width, y: metrics.audioTop(item.lane) + translation.height)
                    .zIndex(drag?.id == item.id ? 5 : 2)
            )))
        }
        return entries
    }

    // MARK: Trimming and moving

    private func trimClip(_ id: UUID, start: Bool, delta: EditorTime, phase: EditorDragPhase) {
        switch phase {
        case .began: model.beginGesture(start ? "Trim Start" : "Trim End")
        case .changed: model.dragTrim(clipID: id, start: start, delta: delta)
        case .ended: model.endGesture()
        }
    }

    private func trimConnected(_ id: UUID, start: Bool, delta: EditorTime, phase: EditorDragPhase) {
        switch phase {
        case .began: model.beginGesture("Trim")
        case .changed: model.updateGesture { project in
            if start { project.trimConnectedStart(id, by: delta) } else { project.trimConnectedEnd(id, by: delta) }
        }
        case .ended: model.endGesture()
        }
    }

    private func trimAudio(_ id: UUID, start: Bool, delta: EditorTime, phase: EditorDragPhase) {
        switch phase {
        case .began: model.beginGesture("Trim")
        case .changed: model.updateGesture { project in
            if start { project.trimAudioStart(id, by: delta) } else { project.trimAudioEnd(id, by: delta) }
        }
        case .ended: model.endGesture()
        }
    }

    private func moveStoryline(_ id: UUID, phase: EditorDragPhase, translation: CGSize, metrics: Metrics) {
        switch phase {
        case .began:
            drag = ItemDrag(id: id, kind: .clip, translation: .zero)
            EditorHaptics.light()
        case .changed:
            drag?.translation = CGSize(width: translation.width, height: 0)
        case .ended:
            defer { drag = nil }
            guard let range = model.layout.range(of: id) else { return }
            let dropX = metrics.x(range.start + EditorTime(ticks: range.duration.ticks / 2)) + translation.width
            let layout = model.layout
            var target = 0
            for (index, clip) in model.project.clips.enumerated() where clip.id != id {
                let mid = metrics.x(layout.starts[index] + EditorTime(ticks: layout.durations[index].ticks / 2))
                if mid < dropX { target = index + 1 }
            }
            if let from = model.project.clipIndex(id), target != from, target != from + 1 {
                model.moveClip(id, to: target)
            }
        }
    }

    private func moveItem(_ id: UUID, kind: ItemDrag.Kind, phase: EditorDragPhase, translation: CGSize, metrics: Metrics) {
        switch phase {
        case .began:
            drag = ItemDrag(id: id, kind: kind, translation: .zero)
            EditorHaptics.light()
        case .changed:
            drag?.translation = translation
        case .ended:
            defer { drag = nil }
            let project = model.project
            let delta = EditorTime(seconds: Double(translation.width) / metrics.pps)
            if kind == .connected, let item = project.connected.first(where: { $0.id == id }) {
                let range = project.range(ofConnected: item, in: model.layout)
                let start = model.snapped(range.start + delta, points: model.snapPoints(excluding: [id]))
                let laneShift = Int((-translation.height / (metrics.laneHeight + 2)).rounded())
                model.edit("Move") { $0.moveConnected(id, to: start, lane: max(1, item.lane + laneShift)) }
            } else if kind == .audio, let item = project.audio.first(where: { $0.id == id }) {
                let range = project.range(ofAudio: item, in: model.layout)
                let start = model.snapped(range.start + delta, points: model.snapPoints(excluding: [id]))
                let laneShift = Int((translation.height / (metrics.audioHeight + 2)).rounded())
                model.edit("Move") { $0.moveAudio(id, to: start, lane: max(1, item.lane + laneShift)) }
            }
        }
    }

    // MARK: Accessibility

    private func storylineAccessibility(index: Int, clip: EditorClip, range: EditorTimeRange) -> (String, String) {
        var value = "\(EditorTimeText.spoken(range.duration)), starts at \(EditorTimeText.spoken(range.start))"
        if clip.kind == .video, abs(clip.speed - 1) > 0.001 { value += ", speed \(EditorSpeedText.label(clip.speed))" }
        if clip.reversed { value += ", backwards" }
        if clip.transitionToNext != nil { value += ", transition after" }
        return ("Clip \(index + 1) of \(model.project.clips.count): \(clip.displayName), \(clip.kind.label)", value)
    }

    private func storylineActions(_ id: UUID) -> [(String, () -> Void)] {
        let second = EditorTime(seconds: 1)
        return [
            ("Move Earlier", { model.moveEarlier(id) }),
            ("Move Later", { model.moveLater(id) }),
            ("Trim Start by 1 Second", { model.nudgeTrim(id, start: true, by: second) }),
            ("Extend Start by 1 Second", { model.nudgeTrim(id, start: true, by: -second) }),
            ("Trim End by 1 Second", { model.nudgeTrim(id, start: false, by: -second) }),
            ("Extend End by 1 Second", { model.nudgeTrim(id, start: false, by: second) }),
            ("Split at Playhead", { model.blade() }),
            ("Delete", {
                model.selection = .clip(id)
                model.deleteSelection()
            })
        ]
    }

    private func itemActions(_ id: UUID) -> [(String, () -> Void)] {
        [("Delete", {
            if model.project.connected.contains(where: { $0.id == id }) { model.selection = .connected(id) } else { model.selection = .audio(id) }
            model.deleteSelection()
        })]
    }
}

enum EditorDragPhase { case began, changed, ended }

enum EditorSpeedText {
    static func label(_ speed: Double) -> String {
        speed == speed.rounded() ? String(format: "%.0f×", speed) : String(format: "%.2g×", speed)
    }
}

/// One item on the timeline: a coloured block with thumbnails or a waveform, its name, and (when selected)
/// yellow trim handles.
struct EditorTimelineBlock: View {
    enum Style {
        case storyline(EditorClipKind)
        case connected(EditorClipKind)
        case audio(EditorAudioRole)
    }

    let model: VideoEditorModel
    let title: String
    let symbol: String
    let style: Style
    let media: EditorMediaRef
    let clip: EditorClip
    let x0: CGFloat
    let x1: CGFloat
    let visible: (CGFloat, CGFloat)
    let pps: Double
    let height: CGFloat
    let selected: Bool
    let accessibility: (String, String)
    let trim: (Bool, EditorTime, EditorDragPhase) -> Void
    let tap: () -> Void
    let move: (EditorDragPhase, CGSize) -> Void
    let actions: [(String, () -> Void)]

    @State private var trimming: Bool? = nil
    @State private var moving = false

    private var fill: Color {
        switch style {
        case .storyline(let kind), .connected(let kind):
            switch kind {
            case .title: return Color(red: 0.42, green: 0.3, blue: 0.62)
            case .gap: return Color.white.opacity(0.06)
            case .photo: return Color(red: 0.22, green: 0.33, blue: 0.48)
            default: return Color(red: 0.2, green: 0.3, blue: 0.42)
            }
        case .audio(let role):
            return role == .music ? Color(red: 0.12, green: 0.38, blue: 0.34) : Color(red: 0.16, green: 0.36, blue: 0.22)
        }
    }

    private var showsWaveform: Bool {
        if case .audio = style { return true }
        return clip.kind == .video && clip.playsOwnAudio && height >= 48
    }

    private var showsFilmstrip: Bool {
        switch style {
        case .audio: return false
        case .storyline(let kind), .connected(let kind): return kind == .video || kind == .photo || kind == .freezeFrame
        }
    }

    var body: some View {
        let width = visible.1 - visible.0
        let localStart = EditorTime(seconds: Double(visible.0 - x0) / pps)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill)
            VStack(spacing: 0) {
                if showsFilmstrip {
                    EditorFilmstrip(model: model, media: media, clip: clip, localStart: localStart, width: width, pps: pps,
                                    height: showsWaveform ? height * 0.62 : height)
                }
                if showsWaveform {
                    EditorWaveformStrip(model: model, media: media, clip: clip, localStart: localStart, width: width, pps: pps)
                        .frame(height: showsFilmstrip ? height * 0.38 : height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            HStack(spacing: 3) {
                Image(systemName: symbol)
                Text(title).lineLimit(1)
                if clip.kind == .video, abs(clip.speed - 1) > 0.001 {
                    Text(EditorSpeedText.label(clip.speed)).monospacedDigit()
                }
                if clip.reversed { Image(systemName: "arrow.uturn.backward") }
                if clip.stabilization?.enabled == true { Image(systemName: "hand.raised.slash") }
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
            .padding(3)
            .offset(x: max(0, -(visible.0)))
            .frame(maxWidth: max(0, width), alignment: .leading)
            .clipped()
        }
        .frame(width: max(2, width), height: height)
        .overlay {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(selected ? Color(uiColor: .systemYellow) : Color.black.opacity(0.6), lineWidth: selected ? 3 : 1)
        }
        .opacity(moving ? 0.6 : 1)
        .overlay(alignment: .leading) {
            if selected, abs(visible.0 - x0) < 1 { handle(start: true) }
        }
        .overlay(alignment: .trailing) {
            if selected, abs(visible.1 - x1) < 1 { handle(start: false) }
        }
        .offset(x: visible.0)
        .onTapGesture(perform: tap)
        .gesture(LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")))
            .onChanged { value in
                if case .second(true, let dragValue) = value {
                    if !moving {
                        moving = true
                        move(.began, .zero)
                    }
                    if let dragValue { move(.changed, dragValue.translation) }
                }
            }
            .onEnded { value in
                if case .second(true, let dragValue) = value { move(.ended, dragValue?.translation ?? .zero) }
                moving = false
            })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibility.0)
        .accessibilityValue(accessibility.1)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { tap() }
        .modifier(EditorAccessibilityActions(actions: actions))
    }

    private func handle(start: Bool) -> some View {
        ZStack {
            Color.clear.frame(width: 44, height: max(44, height))
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(uiColor: .systemYellow))
                .frame(width: 12, height: height)
                .overlay {
                    Capsule().fill(Color.black.opacity(0.6)).frame(width: 2, height: height * 0.4)
                }
        }
        .contentShape(Rectangle())
        .offset(x: start ? -16 : 16)
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
            .onChanged { value in
                if trimming == nil {
                    trimming = start
                    trim(start, .zero, .began)
                }
                trim(start, EditorTime(seconds: Double(value.translation.width) / pps), .changed)
            }
            .onEnded { _ in
                trimming = nil
                trim(start, .zero, .ended)
            })
        .accessibilityHidden(true)
    }
}

struct EditorAccessibilityActions: ViewModifier {
    let actions: [(String, () -> Void)]

    func body(content: Content) -> some View {
        actions.reduce(AnyView(content)) { view, action in
            AnyView(view.accessibilityAction(named: Text(action.0), action.1))
        }
    }
}

/// Thumbnails along the visible part of a clip.
struct EditorFilmstrip: View {
    let model: VideoEditorModel
    let media: EditorMediaRef
    let clip: EditorClip
    let localStart: EditorTime
    let width: CGFloat
    let pps: Double
    let height: CGFloat

    var body: some View {
        let thumbWidth = max(24, height * 16 / 9)
        let count = max(1, Int((width / thumbWidth).rounded(.up)))
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                let local = localStart + EditorTime(seconds: Double(CGFloat(index) * thumbWidth) / pps)
                let source = clip.kind == .photo ? EditorTime.zero
                    : EditorThumbnailCache.quantise(clip.sourceTime(atLocal: local), step: max(0.25, Double(thumbWidth) / pps / 2))
                EditorThumbnailImage(resolver: model.resolver, media: media, time: source, height: height)
                    .frame(width: thumbWidth, height: height)
                    .clipped()
            }
        }
        .frame(width: max(1, width), height: height, alignment: .leading)
        .clipped()
        .allowsHitTesting(false)
    }
}

struct EditorThumbnailImage: View {
    let resolver: EditorMediaResolving
    let media: EditorMediaRef
    let time: EditorTime
    let height: CGFloat
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Color.white.opacity(0.04)
            }
        }
        .task(id: "\(media.cacheKey)|\(time.ticks)|\(Int(height))") {
            image = await EditorThumbnailCache.shared.thumbnail(for: media, at: time, height: height, resolver: resolver)
        }
    }
}

/// The sound of the visible part of an item, as bars.
struct EditorWaveformStrip: View {
    let model: VideoEditorModel
    let media: EditorMediaRef
    let clip: EditorClip
    let localStart: EditorTime
    let width: CGFloat
    let pps: Double
    @State private var waveform: EditorWaveform?

    var body: some View {
        Canvas { context, size in
            guard let waveform else { return }
            let duration = EditorTime(seconds: Double(width) / pps)
            let a = clip.sourceTime(atLocal: localStart), b = clip.sourceTime(atLocal: localStart + duration)
            let range = EditorTimeRange(start: Swift.min(a, b), end: Swift.max(a, b))
            let count = max(1, Int(size.width / 3))
            var bars = waveform.bars(for: range, count: count)
            if clip.reversed { bars.reverse() }
            let gain = clip.audio.muted ? 0.15 : max(0.15, clip.audio.volume)
            var path = Path()
            for (index, value) in bars.enumerated() {
                let h = max(1, CGFloat(value) * CGFloat(gain) * size.height)
                path.addRect(CGRect(x: CGFloat(index) * 3, y: (size.height - h) / 2, width: 2, height: h))
            }
            context.fill(path, with: .color(.white.opacity(0.7)))
        }
        .allowsHitTesting(false)
        .task(id: media.cacheKey) {
            waveform = await EditorWaveformCache.shared.waveform(for: media, resolver: model.resolver)
        }
    }
}
