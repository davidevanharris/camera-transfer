import SwiftUI
import UIKit

/// Reviews one burst: large image with zoom (one tap to 100% on the subject), 2-up compare with synced
/// zoom, filmstrip with badges, big keep / reject / clear buttons, swipes and iPad keyboard shortcuts.
struct BurstReviewView: View {
    let model: CullSessionModel
    let burstID: CullContentID

    @State private var current: CullContentID?
    @State private var compareWith: CullContentID?
    @State private var compareMode = false
    @State private var detailZoom = false
    @State private var zoomToken = 0
    @State private var zoomCenter = CGPoint(x: 0.5, y: 0.5)
    @State private var showDetails = false
    @State private var sync = ZoomSyncGroup()
    @State private var currentImage: CullDisplayImage?
    @State private var compareImage: CullDisplayImage?
    @State private var loadedBurst: CullContentID?

    private var burst: CullBurstState? { model.burst(burstID) }

    var body: some View {
        Group {
            if let burst {
                GeometryReader { geometry in
                    let wide = geometry.size.width >= 700
                    VStack(spacing: 0) {
                        imageArea(burst: burst, wide: wide)
                        controlBar(burst: burst)
                        filmstrip(burst: burst, thumbSize: wide ? 84 : 60)
                        decisionBar(burst: burst, wide: wide)
                    }
                }
                .background(shortcuts(burst: burst))
                .onAppear { resetIfNeeded(burst) }
                .onChange(of: burstID) { _, _ in
                    if let burst = self.burst { resetIfNeeded(burst) }
                }
                .navigationTitle(title(burst))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar(burst: burst) }
            } else {
                ContentUnavailableView("Burst not found", systemImage: "photo.stack",
                                       description: Text("It may have been regrouped. Pick a burst from the list."))
            }
        }
        .task(id: current) { await loadCurrent() }
        .task(id: compareMode ? compareWith : nil) { await loadCompare() }
    }

    private func title(_ burst: CullBurstState) -> String {
        let time = model.item(burst.id)?.captureDate.map { $0.formatted(date: .omitted, time: .standard) } ?? ""
        return burst.count == 1 ? "Single \(time)" : "\(burst.count) frames \(time)"
    }

    // MARK: Image area

    @ViewBuilder
    private func imageArea(burst: CullBurstState, wide: Bool) -> some View {
        if compareMode, let compareWith {
            let layout = wide ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
            layout {
                pane(id: current, image: currentImage, burst: burst, label: "Current")
                pane(id: compareWith, image: compareImage, burst: burst, label: "Compare")
            }
        } else {
            pane(id: current, image: currentImage, burst: burst, label: nil)
        }
    }

    private func pane(id: CullContentID?, image: CullDisplayImage?, burst: CullBurstState, label: String?) -> some View {
        ZStack(alignment: .topLeading) {
            ZoomableImageView(image: image?.image,
                              command: ZoomCommand(kind: detailZoom ? .actualSize(centerX: zoomCenter.x, centerY: zoomCenter.y) : .fit,
                                                   token: zoomToken),
                              sync: compareMode ? sync : nil,
                              onSwipe: { handleSwipe($0, burst: burst) },
                              onDoubleTap: { point in toggleDetail(at: point) },
                              onZoomChange: nil)
            if image == nil {
                ProgressView().tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let id {
                paneBadge(id: id, burst: burst, label: label, image: image)
                    .padding(6)
            }
        }
        .overlay(
            Rectangle()
                .strokeBorder(CullStyle.color(id.map { model.decision($0) } ?? .undecided), lineWidth: 4)
        )
        .clipped()
    }

    private func paneBadge(id: CullContentID, burst: CullBurstState, label: String?, image: CullDisplayImage?) -> some View {
        let rank = burst.ranks[id]
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if let label { Text(label).bold() }
                Text(model.item(id)?.name ?? "")
                if let rank {
                    Image(systemName: CullStyle.symbol(rank.suggestion)).foregroundStyle(CullStyle.tint(rank.suggestion))
                    Text(rank.suggestion.label)
                    if rank.suggestion != .pending && rank.suggestion != .failed {
                        Text("· sharpness #\(rank.sharpnessRank) (\(Int((rank.relativeSharpness * 100).rounded()))%)")
                    }
                }
            }
            if let note = image?.note {
                Text(note).foregroundStyle(.orange)
            } else if image?.lowConfidence == true || model.analyses[id]?.lowConfidence == true {
                Text("Judged from a small preview: lower confidence").foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(.white)
    }

    // MARK: Controls

    private func controlBar(burst: CullBurstState) -> some View {
        HStack(spacing: 14) {
            Button {
                toggleDetail(at: nil)
            } label: {
                Label(detailZoom ? "Fit" : "100% on subject", systemImage: detailZoom ? "arrow.down.right.and.arrow.up.left" : "plus.magnifyingglass")
            }
            Button {
                toggleCompare(burst: burst)
            } label: {
                Label(compareMode ? "Single" : "Compare", systemImage: compareMode ? "rectangle" : "rectangle.split.2x1")
            }
            .disabled(burst.count < 2 && !compareMode)
            if compareMode {
                Menu {
                    ForEach(burst.frameIDs, id: \.self) { id in
                        Button(model.item(id)?.name ?? id.rawValue) { compareWith = id }
                    }
                } label: {
                    Label("With", systemImage: "chevron.up.chevron.down")
                }
                Button {
                    if let current, let other = compareWith {
                        self.current = other
                        compareWith = current
                    }
                } label: {
                    Label("Swap", systemImage: "arrow.left.arrow.right")
                }
            }
            Spacer()
            Button {
                showDetails = true
            } label: {
                Label("Details", systemImage: "info.circle")
            }
            .popover(isPresented: $showDetails) {
                if let current {
                    CullFrameDetailsView(model: model, id: current, rank: burst.ranks[current])
                        .presentationCompactAdaptation(.sheet)
                }
            }
        }
        .labelStyle(.titleAndIcon)
        .font(.subheadline)
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    private func filmstrip(burst: CullBurstState, thumbSize: CGFloat) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(burst.frameIDs, id: \.self) { id in
                        filmstripCell(id: id, burst: burst, size: thumbSize)
                            .id(id)
                            .onTapGesture { current = id }
                            .contextMenu {
                                Button("Compare with current") {
                                    compareWith = id
                                    compareMode = true
                                }
                                Button("Keep") { decide(.keep, id: id, burst: burst, advance: false) }
                                Button("Reject") { decide(.reject, id: id, burst: burst, advance: false) }
                                Button("Clear") { decide(.undecided, id: id, burst: burst, advance: false) }
                            }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .frame(height: thumbSize + 14)
            .onChange(of: current) { _, id in
                if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private func filmstripCell(id: CullContentID, burst: CullBurstState, size: CGFloat) -> some View {
        let rank = burst.ranks[id]
        let decision = model.decision(id)
        return CullThumbnail(model: model, id: id, size: size)
            .overlay(alignment: .topTrailing) {
                if let rank {
                    Image(systemName: CullStyle.symbol(rank.suggestion))
                        .font(.caption2.bold())
                        .foregroundStyle(CullStyle.tint(rank.suggestion))
                        .padding(3)
                        .background(.black.opacity(0.6), in: Circle())
                        .padding(2)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let rank, rank.suggestion != .pending, rank.suggestion != .failed {
                    Text("#\(rank.sharpnessRank)")
                        .font(.caption2.monospacedDigit().bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .background(.black.opacity(0.6))
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if decision != .undecided {
                    Image(systemName: decision == .keep ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(.white, CullStyle.color(decision))
                        .padding(2)
                }
            }
            .overlay(
                Rectangle().strokeBorder(id == current ? Color.accentColor : CullStyle.color(decision),
                                         lineWidth: id == current ? 3 : 2)
            )
            .opacity(decision == .reject ? 0.55 : 1)
            .accessibilityLabel("\(model.item(id)?.name ?? ""), \(rank?.suggestion.label ?? ""), \(decision.rawValue)")
    }

    private func decisionBar(burst: CullBurstState, wide: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                bigButton("Reject", symbol: "xmark", color: .red, shortcut: "X") {
                    if let current { decide(.reject, id: current, burst: burst, advance: true) }
                }
                bigButton("Clear", symbol: "arrow.uturn.backward", color: .gray, shortcut: "U") {
                    if let current { decide(.undecided, id: current, burst: burst, advance: false) }
                }
                bigButton("Keep", symbol: "checkmark", color: .green, shortcut: "P") {
                    if let current { decide(.keep, id: current, burst: burst, advance: true) }
                }
            }
            HStack(spacing: 10) {
                Button {
                    model.acceptSuggestions(burst)
                    goToNextBurst()
                } label: {
                    Label("Accept suggestions", systemImage: "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }
                .disabled(!burst.isReady)
                Button {
                    model.rejectAllButPicks(burst)
                    goToNextBurst()
                } label: {
                    Label("Reject all but picks", systemImage: "star.square.on.square")
                        .frame(maxWidth: .infinity)
                }
                .disabled(!burst.isReady || burst.count < 2)
                Button {
                    goToNextBurst()
                } label: {
                    Label("Next", systemImage: "forward.end")
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline)
            if !burst.isReady {
                Text("Still analysing this burst; suggestions may change.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private func bigButton(_ title: String, symbol: String, color: Color, shortcut: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.title2.bold())
                Text("\(title) (\(shortcut))").font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 54)
        }
        .buttonStyle(.borderedProminent)
        .tint(color)
    }

    @ToolbarContentBuilder
    private func toolbar(burst: CullBurstState) -> some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button {
                if let id = model.adjacentBurst(to: burst.id, offset: -1) { model.selectedBurstID = id }
            } label: {
                Image(systemName: "chevron.up")
            }
            .accessibilityLabel("Previous burst")
            Button {
                if let id = model.adjacentBurst(to: burst.id, offset: 1) { model.selectedBurstID = id }
            } label: {
                Image(systemName: "chevron.down")
            }
            .accessibilityLabel("Next burst")
        }
    }

    /// Hardware keyboard (iPad): P keep, X reject, U clear, ←/→ frames, ↑/↓ bursts, space 100%, Return/Tab next burst.
    private func shortcuts(burst: CullBurstState) -> some View {
        ZStack {
            shortcutButton("p") { if let current { decide(.keep, id: current, burst: burst, advance: true) } }
            shortcutButton("x") { if let current { decide(.reject, id: current, burst: burst, advance: true) } }
            shortcutButton("u") { if let current { decide(.undecided, id: current, burst: burst, advance: false) } }
            shortcutButton(.leftArrow) { step(-1, burst: burst) }
            shortcutButton(.rightArrow) { step(1, burst: burst) }
            shortcutButton(.upArrow) { if let id = model.adjacentBurst(to: burst.id, offset: -1) { model.selectedBurstID = id } }
            shortcutButton(.downArrow) { if let id = model.adjacentBurst(to: burst.id, offset: 1) { model.selectedBurstID = id } }
            shortcutButton(.space) { toggleDetail(at: nil) }
            shortcutButton(.return) { goToNextBurst() }
            shortcutButton(.tab) { goToNextBurst() }
            shortcutButton("c") { toggleCompare(burst: burst) }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func shortcutButton(_ key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button("", action: action)
            .keyboardShortcut(key, modifiers: [])
    }

    // MARK: Behaviour

    private func resetIfNeeded(_ burst: CullBurstState) {
        guard loadedBurst != burst.id else { return }
        loadedBurst = burst.id
        current = burst.bestID
        compareWith = defaultCompare(for: burst.bestID, burst: burst)
        if burst.count < 2 { compareMode = false }
        if detailZoom { recentre() }
    }

    private func defaultCompare(for id: CullContentID, burst: CullBurstState) -> CullContentID? {
        let picks = burst.picks
        if let best = picks.first, best != id { return best }
        if picks.count > 1 { return picks[1] }
        let ordered = burst.frameIDs.sorted { (burst.ranks[$0]?.score ?? -10) > (burst.ranks[$1]?.score ?? -10) }
        return ordered.first { $0 != id }
    }

    private func toggleCompare(burst: CullBurstState) {
        guard burst.count > 1 || compareMode else { return }
        compareMode.toggle()
        if compareMode, let current, compareWith == nil || compareWith == current {
            compareWith = defaultCompare(for: current, burst: burst)
        }
        zoomToken += 1
    }

    /// Toggles 100% (one image pixel per point) centred on `point`, or on the detected subject.
    private func toggleDetail(at point: CGPoint?) {
        detailZoom.toggle()
        if detailZoom {
            if let point {
                zoomCenter = point
                zoomToken += 1
            } else {
                recentre()
            }
        } else {
            zoomToken += 1
        }
    }

    private func recentre() {
        if let current, let box = model.analyses[current]?.subjectBox {
            zoomCenter = CGPoint(x: box.midX, y: box.midY)
        } else {
            zoomCenter = CGPoint(x: 0.5, y: 0.5)
        }
        zoomToken += 1
    }

    private func step(_ offset: Int, burst: CullBurstState) {
        guard let current, let index = burst.frameIDs.firstIndex(of: current) else {
            self.current = burst.frameIDs.first
            return
        }
        let target = index + offset
        if burst.frameIDs.indices.contains(target) {
            self.current = burst.frameIDs[target]
        }
    }

    private func handleSwipe(_ swipe: ZoomSwipe, burst: CullBurstState) {
        switch swipe {
        case .left: step(1, burst: burst)
        case .right: step(-1, burst: burst)
        case .up: if let current { decide(.keep, id: current, burst: burst, advance: true) }
        case .down: if let current { decide(.reject, id: current, burst: burst, advance: true) }
        }
    }

    /// Records a decision; with `advance`, moves to the next undecided frame, and to the next burst that
    /// needs review once this burst is fully decided.
    private func decide(_ decision: CullDecision, id: CullContentID, burst: CullBurstState, advance: Bool) {
        let hadUndecided = burst.frameIDs.contains { model.decision($0) == .undecided }
        model.setDecision(decision, for: id)
        guard advance else { return }
        let undecided = burst.frameIDs.filter { model.decision($0) == .undecided }
        if undecided.isEmpty {
            if hadUndecided { goToNextBurst() }
            return
        }
        if let index = burst.frameIDs.firstIndex(of: id) {
            let after = burst.frameIDs[(index + 1)...].first { model.decision($0) == .undecided }
            current = after ?? undecided.first
        }
    }

    private func goToNextBurst() {
        if let next = model.nextBurstNeedingReview(after: burstID) ?? model.adjacentBurst(to: burstID, offset: 1) {
            model.selectedBurstID = next
        }
    }

    // MARK: Loading

    private func loadCurrent() async {
        guard let current, let item = model.item(current), let source = model.source else {
            currentImage = nil
            return
        }
        if let cached = model.images.cachedDisplay(current) {
            currentImage = cached
        } else {
            currentImage = nil
            currentImage = await model.images.display(for: item, source: source)
        }
        if detailZoom { recentre() }
        // Prefetch the next frame.
        if let burst, let index = burst.frameIDs.firstIndex(of: current), index + 1 < burst.frameIDs.count,
           let next = model.item(burst.frameIDs[index + 1]) {
            _ = await model.images.display(for: next, source: source)
        }
    }

    private func loadCompare() async {
        guard compareMode, let compareWith, let item = model.item(compareWith), let source = model.source else {
            compareImage = nil
            return
        }
        if let cached = model.images.cachedDisplay(compareWith) {
            compareImage = cached
        } else {
            compareImage = nil
            compareImage = await model.images.display(for: item, source: source)
        }
        zoomToken += 1
    }
}

/// The measured values behind a suggestion, so the user can judge and tune.
struct CullFrameDetailsView: View {
    let model: CullSessionModel
    let id: CullContentID
    let rank: FrameRank?

    var body: some View {
        NavigationStack {
            List {
                if let item = model.item(id) {
                    Section("Shot") {
                        row("Name", item.name)
                        if !item.files.isEmpty {
                            row("Files", item.fileNames.joined(separator: ", "))
                        }
                        if let date = item.captureDate {
                            row("Captured", date.formatted(.dateTime.year().month().day().hour().minute().second().secondFraction(.fractional(2))))
                        }
                        row("Camera", item.cameraKey)
                        row("Decision", model.decision(id).rawValue)
                    }
                }
                if let rank {
                    Section("Suggestion") {
                        row("Suggestion", rank.suggestion.label)
                        row("Score in burst", String(format: "%.3f", rank.score))
                        row("Sharpness vs best", "\(Int((rank.relativeSharpness * 100).rounded()))%")
                        row("Sharpness rank", "#\(rank.sharpnessRank)")
                        ForEach(rank.reasons, id: \.self) { reason in
                            Label(reason, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
                        }
                    }
                }
                if let a = model.analyses[id] {
                    Section("Focus measures") {
                        row("Subject sharpness", String(format: "%.4f", a.subjectSharpness))
                        row("Whole-frame sharpness", String(format: "%.4f", a.frameSharpness))
                        if let ratio = a.subjectToBackground {
                            row("Subject / background", String(format: "%.2f", ratio))
                        }
                        row("Motion anisotropy", String(format: "%.3f", a.motionAnisotropy))
                        row("Noise σ", String(format: "%.4f", a.noiseSigma))
                    }
                    Section("Subject and exposure") {
                        row("Found by", a.subjectMethod.label)
                        row("Subject area", String(format: "%.1f%% of frame", a.subjectArea * 100))
                        row("Cut off by edge", a.subjectTouchesEdge ? "yes" : "no")
                        row("Clipped highlights", String(format: "%.1f%%", a.clippedHighlights * 100))
                        row("Clipped shadows", String(format: "%.1f%%", a.clippedShadows * 100))
                        row("Mean brightness", String(format: "%.2f", a.meanLuma))
                        if a.faceCount > 0 {
                            row("Faces", "\(a.faceCount)" + (a.faceQuality.map { String(format: ", capture quality %.2f", $0) } ?? ""))
                        }
                        if let aesthetics = a.aesthetics {
                            row("Aesthetics (Apple)", String(format: "%.2f", aesthetics) + (a.isUtility == true ? " (utility image)" : ""))
                        }
                        row("Analysed at", "\(a.workingLongEdge) px" + (a.lowConfidence ? " (small preview)" : ""))
                    }
                } else if let failure = model.failures[id] {
                    Section("Not analysed") { Text(failure) }
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
        }
        .frame(minWidth: 320, minHeight: 480)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
        .font(.callout)
    }
}
