import SwiftUI
import AVFoundation
import UIKit

/// Clips to share from one video: a score strip along the video with the suggested clips, each clip's
/// reason, preview, handles to change it, and saving copies (one, all, or joined into one video).
struct ClipFinderPanel: View {
    let model: ClipFinderModel
    let player: AVPlayer?

    @Environment(\.openURL) private var openURL
    @State private var boundaryObserver: Any?
    @State private var previewing: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Clips to Share")
                .font(.headline)
            content
        }
        .dsCard()
        .onDisappear { stopPreview() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .idle:
            Text("Finds the best moments from the picture and the sound, on this device.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            Button { model.start() } label: { Label("Find Clips", systemImage: "sparkles") }
                .buttonStyle(.dsPrimary)
        case .analysing(let fraction, let step):
            ProgressRow(title: "Finding the best moments\u{2026}", detail: "\(step) \u{00B7} \(Int((fraction * 100).rounded()))%",
                        value: fraction, cancelTitle: "Stop", onCancel: { model.stop() })
            Text("You can keep using the app. The screen stays on until this is done.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        case .stopped:
            Text("Stopped. Nothing was saved.")
                .font(.subheadline)
            Button { model.restart() } label: { Label("Find Clips", systemImage: "sparkles") }
                .buttonStyle(.dsPrimary)
        case .failed(let message):
            Banner(kind: .error, title: "Could not look at this video", message: message, actionTitle: "Try Again") {
                model.restart()
            }
        case .ready:
            ready
        }
    }

    // MARK: Ready

    @ViewBuilder
    private var ready: some View {
        if let timeline = model.timeline {
            ClipScoreStrip(timeline: timeline,
                           duration: model.duration,
                           clips: model.visible.map { ClipStripItem(id: $0.id, number: number($0.id), range: model.range($0)) },
                           selected: model.selected,
                           onSelect: { id in model.select(id) },
                           onChange: { id, range in model.setRange(range, for: id) },
                           onSeek: { time in seek(time) })
        }
        let clips = model.visible
        if clips.isEmpty {
            Text("No clear highlight: the video is short or about the same all the way through. You can still choose a part yourself.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(clips.count == 1 ? "1 suggested clip. Tap a clip to change its start and end with the handles."
                                  : "\(clips.count) suggested clips. Tap a clip to change its start and end with the handles.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        ForEach(clips) { clip in
            row(clip)
        }
        if !model.rejected.isEmpty {
            Button("Show \(model.rejected.count == 1 ? "1 Hidden Suggestion" : "\(model.rejected.count) Hidden Suggestions")") {
                model.restoreRejected()
            }
            .buttonStyle(.dsSecondary)
        }
        Button { model.addOwnClip() } label: { Label("Choose a Part Yourself", systemImage: "plus") }
            .buttonStyle(.dsSecondary)
            .disabled(model.isSaving)
        if clips.count > 1 {
            Button {
                model.save(clips.map(\.id), asReel: false)
            } label: {
                Label("Save All Suggested Clips (\(clips.count))", systemImage: "square.and.arrow.down.on.square")
            }
            .buttonStyle(.dsPrimary)
            .disabled(model.isSaving)
            Button {
                model.save(clips.map(\.id), asReel: true)
            } label: {
                Label("Join into One Highlight Reel", systemImage: "film.stack")
            }
            .buttonStyle(.dsSecondary)
            .disabled(model.isSaving)
        }
        saveStatus
        Text("Copies go to Photos as new videos with the original's date and place, in the album \u{201C}\(ClipAlbum.title)\u{201D} when the app may use albums. The original is never changed. A copy that is not re-encoded starts on a keyframe, so it can begin up to 2 seconds earlier than shown.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func number(_ id: Int) -> Int {
        (model.visible.firstIndex { $0.id == id } ?? 0) + 1
    }

    private func row(_ clip: ClipSuggestion) -> some View {
        let range = model.range(clip)
        let isSelected = model.selected == clip.id
        let changed = model.edited[clip.id] != nil
        return VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(alignment: .firstTextBaseline) {
                Text("Clip \(number(clip.id))")
                    .font(.subheadline.weight(.semibold))
                Text("\(ClipCopyPlan.clock(range.start))\u{2013}\(ClipCopyPlan.clock(range.end)) (\(BestVideoText.seconds(range.duration)))")
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if changed {
                    Text("Changed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(clip.reason)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Spacing.s) { actions(clip, range: range, changed: changed) }
                VStack(alignment: .leading, spacing: Spacing.s) { actions(clip, range: range, changed: changed) }
            }
        }
        .padding(Spacing.m)
        .background(
            RoundedRectangle(cornerRadius: Radius.tile)
                .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.dsFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.tile)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 1.5)
        )
        .contentShape(Rectangle())
        .onTapGesture { model.select(clip.id) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func actions(_ clip: ClipSuggestion, range: VideoTimeRange, changed: Bool) -> some View {
        Button {
            model.select(clip.id)
            if previewing == clip.id { stopPreview() } else { preview(clip.id, range: range) }
        } label: {
            Label(previewing == clip.id ? "Stop" : "Preview", systemImage: previewing == clip.id ? "stop.fill" : "play.fill")
        }
        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
        .disabled(player == nil)
        Button {
            model.save([clip.id], asReel: false)
        } label: {
            Label("Save Clip as a Copy", systemImage: "square.and.arrow.down")
        }
        .buttonStyle(.ds(.primary, fullWidth: false, compact: true))
        .disabled(model.isSaving)
        if changed {
            Button("Undo Changes") { model.resetRange(for: clip.id) }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
        }
        Button("Not This One") {
            if previewing == clip.id { stopPreview() }
            model.reject(clip.id)
        }
        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
    }

    @ViewBuilder
    private var saveStatus: some View {
        switch model.saveState {
        case .idle:
            EmptyView()
        case .saving(let message):
            ProgressRow(title: message, value: nil, cancelTitle: "Stop",
                        onCancel: model.isStoppingSave ? nil : { model.cancelSave() })
        case .done(let message, let reencoded):
            let note = reencoded > 0 ? " Re-encoded as HEVC where the video could not be copied as it is." : ""
            Banner(kind: .success, title: "Saved", message: message + note, actionTitle: "Share\u{2026}", action: share,
                   onDismiss: { model.dismissSaveMessage() })
        case .failed(let message):
            Banner(kind: .error, title: "Not saved", message: message, onDismiss: { model.dismissSaveMessage() })
        case .needsPermission(let message):
            Banner(kind: .permission, title: "Photos access needed", message: message, actionTitle: "Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
        }
    }

    // MARK: Player

    private func seek(_ time: Double) {
        player?.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func preview(_ id: Int, range: VideoTimeRange) {
        guard let player else { return }
        stopPreview()
        previewing = id
        let end = CMTime(seconds: range.end, preferredTimescale: 600)
        boundaryObserver = player.addBoundaryTimeObserver(forTimes: [NSValue(time: end)], queue: .main) { [weak player] in
            player?.pause()
            Task { @MainActor in previewing = nil }
        }
        player.seek(to: CMTime(seconds: range.start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            // Stop (or another preview) while the seek was on its way: it doesn't start playing afterwards.
            Task { @MainActor in
                if finished && previewing == id { player.play() }
            }
        }
    }

    private func stopPreview() {
        if let observer = boundaryObserver { player?.removeTimeObserver(observer) }
        boundaryObserver = nil
        if previewing != nil { player?.pause() }
        previewing = nil
    }

    private func share() {
        let files = model.shareFiles.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { return }
        CullActivityPresenter.present(items: files, excluded: []) { _, _ in }
    }
}

// MARK: - Score strip

/// One clip on the strip.
struct ClipStripItem: Identifiable, Hashable {
    var id: Int
    var number: Int
    var range: VideoTimeRange
}

/// The video's score over time (bars), the suggested clips as numbered ranges, and two handles on the
/// selected clip. Tap a clip to select it (and jump there); tap elsewhere to jump the player.
struct ClipScoreStrip: View {
    let timeline: ClipTimeline
    let duration: Double
    let clips: [ClipStripItem]
    let selected: Int?
    var onSelect: (Int) -> Void
    var onChange: (Int, VideoTimeRange) -> Void
    var onSeek: (Double) -> Void

    private let height: CGFloat = 88

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: Radius.tile).fill(Color.dsFill)
                ForEach(clips) { clip in
                    let isSelected = clip.id == selected
                    Rectangle()
                        .fill(Color.accentColor.opacity(isSelected ? 0.3 : 0.15))
                        .frame(width: max(2, x(clip.range.end, width) - x(clip.range.start, width)), height: height)
                        .offset(x: x(clip.range.start, width))
                    Text("\(clip.number)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .offset(x: x(clip.range.start, width) + 4, y: 3)
                }
                bars(width: width)
                    .fill(Color.accentColor.opacity(0.8))
                if let selected, let clip = clips.first(where: { $0.id == selected }) {
                    handle(clip, at: x(clip.range.start, width), width: width, isStart: true)
                    handle(clip, at: x(clip.range.end, width), width: width, isStart: false)
                }
            }
            .frame(height: height)
            .contentShape(Rectangle())
            .coordinateSpace(.named("clipStrip"))
            .onTapGesture { location in
                let t = time(location.x, width)
                if let hit = clips.first(where: { t >= $0.range.start && t <= $0.range.end }) {
                    onSelect(hit.id)
                    onSeek(hit.range.start)
                } else {
                    onSeek(t)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Score along the video, with the suggested clips")
        .accessibilityValue(accessibilityValue)
        .accessibilityAdjustableAction { direction in
            guard let selected, let clip = clips.first(where: { $0.id == selected }) else { return }
            let step: Double = direction == .increment ? 1 : -1
            let length = clip.range.duration
            let start = min(max(0, clip.range.start + step), max(0, duration - length))
            onChange(selected, VideoTimeRange(start: start, end: start + length))
        }
    }

    private var accessibilityValue: String {
        guard !clips.isEmpty else { return "No clip suggested" }
        return clips.map { "clip \($0.number) from \(Int(saturating: $0.range.start)) to \(Int(saturating: $0.range.end)) seconds" }.joined(separator: ", ")
    }

    private func x(_ t: Double, _ width: CGFloat) -> CGFloat {
        duration > 0 ? CGFloat(min(1, max(0, t / duration))) * width : 0
    }

    private func time(_ x: CGFloat, _ width: CGFloat) -> Double {
        Double(min(1, max(0, x / width))) * duration
    }

    /// One bar per step (merged when there are more steps than points).
    private func bars(width: CGFloat) -> Path {
        Path { path in
            let count = timeline.score.count
            guard count > 0 else { return }
            let columns = max(1, min(count, Int(saturating: Double(width / 2))))
            let barWidth = width / CGFloat(columns)
            for column in 0..<columns {
                let lo = column * count / columns
                let hi = max(lo + 1, (column + 1) * count / columns)
                let slice = timeline.score[lo..<min(hi, count)]
                let value = slice.max() ?? 0
                let barHeight = max(1, CGFloat(value) * (height - 20))
                path.addRect(CGRect(x: CGFloat(column) * barWidth, y: height - barHeight,
                                    width: max(1, barWidth - 0.5), height: barHeight))
            }
        }
    }

    private func handle(_ clip: ClipStripItem, at position: CGFloat, width: CGFloat, isStart: Bool) -> some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(width: 6, height: height)
            .frame(width: HitTarget.minimum, height: height)
            .contentShape(Rectangle())
            .offset(x: position - HitTarget.minimum / 2)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("clipStrip"))
                    .onChanged { value in
                        let t = (time(value.location.x, width) * 10).rounded() / 10
                        if isStart {
                            onChange(clip.id, VideoTimeRange(start: min(t, clip.range.end - 1), end: clip.range.end))
                            onSeek(min(t, clip.range.end - 1))
                        } else {
                            onChange(clip.id, VideoTimeRange(start: clip.range.start, end: max(t, clip.range.start + 1)))
                            onSeek(max(t, clip.range.start + 1))
                        }
                    }
            )
            .accessibilityHidden(true)
    }
}
