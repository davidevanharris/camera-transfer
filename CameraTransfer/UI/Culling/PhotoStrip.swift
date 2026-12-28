import SwiftUI
import UIKit

/// Sizes of a `PhotoStrip`: the thumbnail height, and the narrow and wide widths that follow from it.
struct PhotoStripMetrics: Equatable {
    var height: CGFloat
    var narrowWidth: CGFloat
    var wideWidth: CGFloat
    var spacing: CGFloat = 2
    var currentGap: CGFloat = 5

    /// Photos' proportions: slices a bit over half as wide as they are tall, the current one square.
    init(height: CGFloat) {
        self.height = height
        narrowWidth = (height * 0.56).rounded()
        wideWidth = height
    }

    func geometry(count: Int) -> PhotoStripGeometry {
        PhotoStripGeometry(count: count, narrowWidth: Double(narrowWidth), wideWidth: Double(wideWidth),
                           spacing: Double(spacing), currentGap: Double(currentGap))
    }
}

/// What a strip cell is told about itself.
struct PhotoStripCell {
    /// Drawn width (the height is the strip's).
    let width: CGFloat
    /// The thumbnail at the centre: the photo shown.
    let isCurrent: Bool
    /// Narrow enough that only a small mark fits on it.
    let isNarrow: Bool
}

/// The thumbnail strip under the photo viewers (Burst Review, Full Screen, Quick Review, Best Photos and the
/// Library Tools review), working like the scrubber in Photos: the strip scrolls under the finger with normal
/// momentum, the thumbnail under the fixed centre is the current photo and the big photo changes to it as
/// each thumbnail crosses the centre, and the strip always comes to rest with a thumbnail centred. A tap on
/// a thumbnail (the cell's own button) or a swipe on the big photo changes the current photo, and the strip
/// slides to it. The maths is in `PhotoStripGeometry`; this view is a UIKit scroll view for the physics,
/// with the thumbnails drawn by SwiftUI.
///
/// VoiceOver reads the strip as one adjustable element (swipe up or down for the next or previous photo):
/// a burst of hundreds of thumbnails is never hundreds of elements.
struct PhotoStrip<ID: Hashable, Cell: View>: View {
    let ids: [ID]
    let current: ID?
    let metrics: PhotoStripMetrics
    /// Whether a change made elsewhere (a tap, a swipe on the photo) slides the strip; false with Reduce
    /// Motion and while scrubbing fast on the photo, so the strip jumps and keeps up.
    var animated = true
    /// The finger chose this photo by scrolling the strip (called once per thumbnail crossing the centre).
    let onScrollSelect: (ID) -> Void
    /// A finger is on the strip or it is still gliding (true), or it came to rest (false).
    var onScrollingChanged: (Bool) -> Void = { _ in }
    /// VoiceOver: what the strip is ("Frames"), and what the current photo is ("3 of 12, Kept").
    var accessibilityLabel: String = "Photos"
    var accessibilityValue: (ID) -> String = { _ in "" }
    /// VoiceOver's adjust (or anything else that is not a scroll) chose this photo.
    var onSelect: ((ID) -> Void)?
    @ViewBuilder let cell: (ID, PhotoStripCell) -> Cell

    var body: some View {
        ZStack {
            PhotoStripScroller(ids: ids, current: current, metrics: metrics, animated: animated,
                               onScrollSelect: onScrollSelect, onScrollingChanged: onScrollingChanged, cell: cell)
        }
        .frame(height: metrics.height)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(current.map(accessibilityValue) ?? "")
        .accessibilityAdjustableAction { direction in
            guard let current, let index = ids.firstIndex(of: current) else { return }
            let target: Int
            switch direction {
            case .increment: target = index + 1
            case .decrement: target = index - 1
            @unknown default: return
            }
            guard ids.indices.contains(target) else { return }
            (onSelect ?? onScrollSelect)(ids[target])
        }
    }
}

// MARK: - Scroll view

/// What the SwiftUI drawing reads: the scroll offset and the visible width, changed on every scroll step.
@Observable
@MainActor
final class PhotoStripScrollState {
    var offset: Double = 0
    var width: Double = 0
    var geometry = PhotoStripGeometry(count: 0, narrowWidth: 1, wideWidth: 1, spacing: 0, currentGap: 0)
}

/// The thumbnails at their places for the current offset: only those on screen are made.
private struct PhotoStripCells<ID: Hashable, Cell: View>: View {
    let ids: [ID]
    let state: PhotoStripScrollState
    let height: CGFloat
    let narrowLimit: CGFloat
    let cell: (ID, PhotoStripCell) -> Cell

    var body: some View {
        let geometry = state.geometry
        let width = state.width
        let cells = geometry.count == ids.count ? geometry.cells(atOffset: state.offset, visibleWidth: width) : []
        ZStack(alignment: .topLeading) {
            ForEach(cells, id: \.index) { placed in
                cell(ids[placed.index], PhotoStripCell(width: CGFloat(placed.width), isCurrent: placed.emphasis > 0.5,
                                                       isNarrow: CGFloat(placed.width) < narrowLimit))
                    .frame(width: CGFloat(placed.width), height: height)
                    // A new cell for each photo, so a thumbnail never shows the photo that had its place.
                    .id(ids[placed.index])
                    .position(x: width / 2 + placed.centerX, y: height / 2)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }
}

private struct PhotoStripScroller<ID: Hashable, Cell: View>: UIViewRepresentable {
    let ids: [ID]
    let current: ID?
    let metrics: PhotoStripMetrics
    let animated: Bool
    let onScrollSelect: (ID) -> Void
    let onScrollingChanged: (Bool) -> Void
    let cell: (ID, PhotoStripCell) -> Cell

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PhotoStripScrollView {
        let view = PhotoStripScrollView()
        view.delegate = context.coordinator
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.alwaysBounceHorizontal = true
        view.alwaysBounceVertical = false
        view.decelerationRate = .normal
        view.contentInsetAdjustmentBehavior = .never
        view.backgroundColor = .clear
        view.clipsToBounds = true
        view.scrollsToTop = false
        let coordinator = context.coordinator
        view.state = coordinator.state
        let hosting = UIHostingController(rootView: AnyView(EmptyView()))
        hosting.view.backgroundColor = .clear
        hosting.safeAreaRegions = []
        hosting.sizingOptions = []
        view.addSubview(hosting.view)
        view.hostedView = hosting.view
        coordinator.hosting = hosting
        coordinator.scrollView = view
        // A touch that stops a glide without dragging ends no drag: this sees it lift, so the strip still
        // comes to rest on a thumbnail.
        let lift = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.touchChanged(_:)))
        lift.minimumPressDuration = 0
        lift.cancelsTouchesInView = false
        lift.delaysTouchesBegan = false
        lift.delaysTouchesEnded = false
        lift.delegate = coordinator
        view.addGestureRecognizer(lift)
        return view
    }

    func updateUIView(_ view: PhotoStripScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        let geometry = metrics.geometry(count: ids.count)
        let framesChanged = ids != coordinator.ids
        coordinator.ids = ids
        if coordinator.state.geometry != geometry { coordinator.state.geometry = geometry }
        coordinator.hosting?.rootView = AnyView(PhotoStripCells(ids: ids, state: coordinator.state, height: metrics.height,
                                                                narrowLimit: metrics.wideWidth * 0.8, cell: cell))
        view.setNeedsLayout()
        let currentIndex = current.flatMap { ids.firstIndex(of: $0) }
        let action = PhotoStripSync.action(framesChanged: framesChanged, count: ids.count, currentIndex: currentIndex,
                                           shownIndex: coordinator.shownIndex, userScrolling: coordinator.userScrolling,
                                           animated: animated)
        switch action {
        case .none:
            break
        case .jump(let index):
            if framesChanged && coordinator.userScrolling { coordinator.finishScrolling(report: false) }
            coordinator.shownIndex = index
            coordinator.programmatic = false
            view.centre(index: index, animated: false)
        case .slide(let index):
            coordinator.shownIndex = index
            if view.centre(index: index, animated: true) { coordinator.programmatic = true }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: PhotoStripScroller?
        let state = PhotoStripScrollState()
        var hosting: UIHostingController<AnyView>?
        weak var scrollView: PhotoStripScrollView?
        var ids: [ID] = []
        /// The frame at the centre, as last reported or set.
        var shownIndex: Int?
        /// A finger is on the strip, or it is gliding after one.
        var userScrolling = false
        /// The strip is sliding to a frame chosen elsewhere: crossings are not reported back.
        var programmatic = false

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            (scrollView as? PhotoStripScrollView)?.placeHostedView()
            guard userScrolling, !programmatic else { return }
            report(offset: Double(scrollView.contentOffset.x))
        }

        private func report(offset: Double) {
            guard let index = state.geometry.index(atOffset: offset), index != shownIndex, ids.indices.contains(index) else { return }
            shownIndex = index
            parent?.onScrollSelect(ids[index])
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            programmatic = false
            (scrollView as? PhotoStripScrollView)?.slidingTo = nil
            if !userScrolling {
                userScrolling = true
                parent?.onScrollingChanged(true)
            }
        }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            // Comes to rest with a thumbnail centred, as in Photos.
            targetContentOffset.pointee.x = CGFloat(state.geometry.snappedOffset(Double(targetContentOffset.pointee.x)))
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { finishScrolling(report: true) }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            finishScrolling(report: true)
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            programmatic = false
            (scrollView as? PhotoStripScrollView)?.slidingTo = nil
            if userScrolling { finishScrolling(report: true) }
        }

        func finishScrolling(report shouldReport: Bool) {
            if shouldReport, let scrollView { report(offset: Double(scrollView.contentOffset.x)) }
            guard userScrolling else { return }
            userScrolling = false
            parent?.onScrollingChanged(false)
        }

        /// A finger lifted from a strip that stopped between thumbnails (it touched a glide to a stop):
        /// settle on the nearest one.
        @objc func touchChanged(_ recognizer: UILongPressGestureRecognizer) {
            guard recognizer.state == .ended || recognizer.state == .cancelled, let scrollView else { return }
            guard userScrolling, !scrollView.isDragging, !scrollView.isDecelerating else { return }
            let offset = Double(scrollView.contentOffset.x)
            let snapped = state.geometry.snappedOffset(offset)
            if abs(snapped - offset) > 0.5 {
                // Ends in scrollViewDidEndScrollingAnimation, which reports the frame and finishes.
                scrollView.setContentOffset(CGPoint(x: snapped, y: 0), animated: true)
            } else {
                finishScrolling(report: true)
            }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

/// The scroll view: content as wide as the frames' scrolling distance plus one screen, so offset 0 centres
/// the first frame and the largest offset the last. The SwiftUI drawing is one screen wide and moves with
/// the offset, so only the visible thumbnails exist.
final class PhotoStripScrollView: UIScrollView {
    weak var hostedView: UIView?
    var state: PhotoStripScrollState?
    /// A frame to centre once the strip has a width.
    private var pendingIndex: Int?
    /// Where a slide started by `centre` is going, until it ends or a finger takes the strip.
    var slidingTo: Double?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let state else { return }
        let size = CGSize(width: CGFloat(state.geometry.maxOffset) + bounds.width, height: bounds.height)
        if contentSize != size { contentSize = size }
        if let pending = pendingIndex, bounds.width > 0 {
            pendingIndex = nil
            contentOffset = CGPoint(x: CGFloat(state.geometry.offset(for: pending)), y: 0)
        }
        placeHostedView()
    }

    /// Keeps the drawing over the visible part and tells it the offset.
    func placeHostedView() {
        guard let state else { return }
        let frame = CGRect(x: contentOffset.x, y: 0, width: bounds.width, height: bounds.height)
        if hostedView?.frame != frame { hostedView?.frame = frame }
        let offset = Double(contentOffset.x)
        if state.offset != offset { state.offset = offset }
        if state.width != Double(bounds.width) { state.width = Double(bounds.width) }
    }

    /// Centres frame `index`. Returns true when a slide was started (it ends in
    /// `scrollViewDidEndScrollingAnimation`).
    @discardableResult
    func centre(index: Int, animated: Bool) -> Bool {
        guard let state else { return false }
        guard bounds.width > 0 else {
            pendingIndex = index
            setNeedsLayout()
            return false
        }
        // The frames may have just changed: the content must be wide enough before the offset is set.
        let size = CGSize(width: CGFloat(state.geometry.maxOffset) + bounds.width, height: bounds.height)
        if contentSize != size { contentSize = size }
        let target = CGPoint(x: CGFloat(state.geometry.offset(for: index)), y: 0)
        switch PhotoStripSync.move(target: Double(target.x), offset: Double(contentOffset.x), slidingTo: slidingTo,
                                   animated: animated) {
        case .none:
            return false
        case .stop:
            // Setting the offset without animation ends the slide to the other frame.
            slidingTo = nil
            setContentOffset(target, animated: false)
            return false
        case .go(let animated):
            slidingTo = animated ? Double(target.x) : nil
            setContentOffset(target, animated: animated)
            return animated
        }
    }
}
