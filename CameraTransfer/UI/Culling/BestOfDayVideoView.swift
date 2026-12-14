import SwiftUI
import AVKit
import AVFoundation
import UIKit

/// A suggested video: player, the interest curve with the suggested part(s), and saving the best part
/// as a NEW trimmed copy. The original stays as it is.
struct BestOfDayVideoDetail: View {
    let model: BestOfDayModel
    let id: CullContentID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var player: AVPlayer?
    @State private var loadError: String?
    @State private var adjusting = false
    @State private var range = VideoTimeRange(start: 0, end: 0)
    @State private var favorite = false
    @State private var confirmPlan: BestVideo.TrimPlan?
    @State private var planning = false

    private var video: BestVideoItem? { model.video(id) }
    private var summary: BestVideoSummary? { model.videoSummaries[id] }
    private var duration: Double { model.videoAnalyses[id]?.duration ?? video?.duration ?? 0 }
    private var suggestion: BestSuggestion? { model.shown.first { $0.id == id } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.l) {
                    playerView
                    if let suggestion {
                        Text(suggestion.reason)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let summary {
                        BestInterestScrubber(curve: summary.curve, duration: duration,
                                             highlights: adjusting ? [] : summary.facts.highlights,
                                             range: $range, adjustable: adjusting) { time in
                            player?.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
                        }
                        trimCard(summary)
                    }
                    status
                }
                .padding(Spacing.l)
            }
            .navigationTitle(video?.name ?? "Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    BestHeartButton(model: model, id: id, size: 36)
                }
            }
            .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirmPlan != nil }, set: { if !$0 { confirmPlan = nil } }),
                                titleVisibility: .visible) {
                if let plan = confirmPlan {
                    Button(plan.pieces.count == 1 ? "Save Copy" : "Save \(plan.pieces.count) Copies") {
                        let chosen = plan
                        let asFavorite = favorite
                        Task { await model.trim(id, plan: chosen, favorite: asFavorite) }
                        adjusting = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(confirmMessage)
            }
        }
        .task {
            if let best = summary?.facts.best { range = best } else { range = VideoTimeRange(start: 0, end: duration) }
            guard let video, player == nil else { return }
            do {
                let asset = try await BestVideoLibrary.asset(for: video, allowNetwork: false)
                player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                if let best = summary?.facts.best {
                    _ = await player?.seek(to: CMTime(seconds: best.start, preferredTimescale: 600))
                }
            } catch {
                loadError = error.localizedDescription
            }
        }
        .onDisappear { player?.pause() }
    }

    @ViewBuilder
    private var playerView: some View {
        if let player {
            VideoPlayer(player: player)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: Radius.field))
        } else if let loadError {
            Banner(kind: .warning, message: loadError)
        } else {
            Color.secondary.opacity(0.12)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay { ProgressView() }
                .clipShape(RoundedRectangle(cornerRadius: Radius.field))
        }
    }

    // MARK: Trim card

    @ViewBuilder
    private func trimCard(_ summary: BestVideoSummary) -> some View {
        let highlights = summary.facts.highlights
        VStack(alignment: .leading, spacing: Spacing.m) {
            if highlights.isEmpty && !adjusting {
                Text("This clip is short or good all the way through, so there is no part to cut out. You can still choose a part yourself.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !adjusting {
                Text(recommendation(highlights))
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Drag the handles to choose the part, then save it as a new video.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(clock(range.start)) to \(clock(range.end)) (\(BestVideoText.seconds(range.duration)))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Text("The original stays as it is. Copies are not re-encoded where possible, so a copy can only start on a keyframe: it may begin up to a second or two earlier than shown, never later.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if video?.isPhotosAsset == true {
                Toggle("Mark the Copy as a Favorite", isOn: $favorite)
            }
            if adjusting {
                Button {
                    planAndConfirm([range])
                } label: {
                    Label("Save This Part", systemImage: "scissors")
                }
                .buttonStyle(.dsPrimary)
                .disabled(range.duration < 1 || isWorking)
                Button("Cancel") {
                    adjusting = false
                    if let best = summary.facts.best { range = best }
                }
                .buttonStyle(.dsSecondary)
            } else {
                if !highlights.isEmpty {
                    Button {
                        planAndConfirm(highlights)
                    } label: {
                        Label("Trim Automatically", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.dsPrimary)
                    .disabled(isWorking)
                }
                Button {
                    adjusting = true
                } label: {
                    Label("Adjust\u{2026}", systemImage: "slider.horizontal.below.rectangle")
                }
                .buttonStyle(DSButtonStyle(kind: highlights.isEmpty ? .primary : .secondary))
                .disabled(isWorking)
            }
        }
        .dsCard()
        .overlay {
            if planning { ProgressView() }
        }
    }

    private func recommendation(_ highlights: [VideoTimeRange]) -> String {
        if highlights.count == 1, let only = highlights.first {
            return "Recommended: save a trimmed copy of the best \(BestVideoText.seconds(only.duration))."
        }
        let lengths = highlights.map { BestVideoText.duration($0.duration) }.joined(separator: ", ")
        return "Recommended: save trimmed copies of the \(highlights.count) best parts (\(lengths))."
    }

    private var isWorking: Bool { model.trimStates[id] == .working || planning }

    private func planAndConfirm(_ ranges: [VideoTimeRange]) {
        planning = true
        Task {
            confirmPlan = await model.makePlan(id, ranges: ranges)
            planning = false
        }
    }

    private var confirmTitle: String {
        let count = confirmPlan?.pieces.count ?? 1
        return count == 1 ? "Save a Trimmed Copy?" : "Save \(count) Trimmed Copies?"
    }

    private var confirmMessage: String {
        guard let plan = confirmPlan else { return "" }
        let size = plan.estimatedBytes > 0 ? " About \(ByteCountFormatter.string(fromByteCount: plan.estimatedBytes, countStyle: .file))." : ""
        let widened = plan.pieces.map(\.widenedBy).max() ?? 0
        let widenText = widened >= 0.05 ? String(format: " It starts %.1f s earlier, on a keyframe.", widened) : ""
        let place = video?.isPhotosAsset == true ? "It is added to Photos next to the original, in the same albums." : "It is saved in the app's Best Parts folder."
        let parts = plan.pieces.map { "\(clock($0.range.start))–\(clock($0.range.end))" }.joined(separator: ", ")
        return "\(parts).\(widenText)\(size) \(place) The original stays as it is."
    }

    // MARK: Status

    @ViewBuilder
    private var status: some View {
        switch model.trimStates[id] {
        case .working?:
            ProgressRow(title: "Saving the trimmed copy\u{2026}", value: nil)
        case .done(let results)?:
            Banner(kind: .success, title: results.count == 1 ? "Trimmed copy saved" : "\(results.count) trimmed copies saved",
                   message: results.map { $0.destination + ($0.reencoded ? " (re-encoded: this video could not be copied as is)" : "") }.joined(separator: "\n") + "\nThe original stays as it is.")
        case .failed(let message)?:
            if message == BestTrimError.noPhotosPermission.errorDescription {
                Banner(kind: .permission, title: "Photos access needed", message: message, actionTitle: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else {
                Banner(kind: .error, title: "Not saved", message: message + " The original is unchanged.")
            }
        case nil:
            EmptyView()
        }
    }

    private func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Scrubber

/// The interest curve over the clip's length, the suggested parts highlighted, and (when adjustable) a
/// part with two handles. Tap to jump the player there.
struct BestInterestScrubber: View {
    let curve: [Double]
    let duration: Double
    let highlights: [VideoTimeRange]
    @Binding var range: VideoTimeRange
    var adjustable: Bool
    var onSeek: (Double) -> Void

    private let height: CGFloat = 88

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: Radius.tile).fill(Color.dsFill)
                ForEach(Array((adjustable ? [range] : highlights).enumerated()), id: \.offset) { _, part in
                    Rectangle()
                        .fill(Color.accentColor.opacity(0.25))
                        .frame(width: max(2, x(part.end, width) - x(part.start, width)), height: height)
                        .offset(x: x(part.start, width))
                }
                curvePath(width: width)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                if adjustable {
                    handle(at: x(range.start, width), width: width, isStart: true)
                    handle(at: x(range.end, width), width: width, isStart: false)
                }
            }
            .frame(height: height)
            .contentShape(Rectangle())
            .coordinateSpace(.named("scrubber"))
            .onTapGesture { location in onSeek(time(location.x, width)) }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Interest over the clip")
        .accessibilityValue(accessibilityValue)
        .accessibilityAdjustableAction { direction in
            guard adjustable else { return }
            let step: Double = direction == .increment ? 1 : -1
            let length = range.duration
            let start = min(max(0, range.start + step), max(0, duration - length))
            range = VideoTimeRange(start: start, end: start + length)
        }
    }

    private var accessibilityValue: String {
        let parts = adjustable ? [range] : highlights
        guard !parts.isEmpty else { return "No part suggested" }
        return parts.map { "from \(Int($0.start)) to \(Int($0.end)) seconds" }.joined(separator: ", ")
    }

    private func x(_ time: Double, _ width: CGFloat) -> CGFloat {
        duration > 0 ? CGFloat(min(1, max(0, time / duration))) * width : 0
    }

    private func time(_ x: CGFloat, _ width: CGFloat) -> Double {
        Double(min(1, max(0, x / width))) * duration
    }

    private func curvePath(width: CGFloat) -> Path {
        Path { path in
            guard curve.count > 1 else { return }
            let maxValue = max(0.001, curve.max() ?? 1)
            for (index, value) in curve.enumerated() {
                let point = CGPoint(x: CGFloat(index) / CGFloat(curve.count - 1) * width,
                                    y: height - 6 - CGFloat(value / maxValue) * (height - 12))
                if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
        }
    }

    private func handle(at position: CGFloat, width: CGFloat, isStart: Bool) -> some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(width: 6, height: height)
            .frame(width: HitTarget.minimum, height: height)
            .contentShape(Rectangle())
            .offset(x: position - HitTarget.minimum / 2)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("scrubber"))
                    .onChanged { value in
                        let t = time(value.location.x, width)
                        let rounded = (t * 4).rounded() / 4
                        if isStart {
                            range = VideoTimeRange(start: min(rounded, range.end - 1), end: range.end)
                        } else {
                            range = VideoTimeRange(start: range.start, end: max(rounded, range.start + 1))
                        }
                    }
                    .onEnded { _ in onSeek(isStart ? range.start : range.end) }
            )
            .accessibilityHidden(true)
    }
}
