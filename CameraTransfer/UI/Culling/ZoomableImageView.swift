import SwiftUI
import UIKit

enum ZoomSwipe {
    case left, right, up, down
}

/// A horizontal drag that scrubs through a burst (`ZoomableImageView.onScrub`): `dx` is the drag so far in
/// points, `width` the photo's width.
enum ZoomScrub {
    case began
    case changed(dx: CGFloat, width: CGFloat)
    case ended
}

/// Keeps several zoom panes at the same zoom and position while the user pinches or pans one of them
/// (compare view). With head-lock, each pane keeps the same offset from its own frame's eye / head anchor.
final class ZoomSyncGroup {
    private var members: [Member] = []
    private var propagating = false

    private struct Member {
        weak var view: UIScrollView?
        var anchor: CGPoint?
    }

    var headLock = false
    /// Full-screen compare: the other panes show the same part of their own image (same zoom relative
    /// to fit), even when the images differ in pixel size. Off: the same scale in points per pixel.
    var matchesRegion = false

    func add(_ view: UIScrollView, anchor: CGPoint?) {
        members.removeAll { $0.view == nil || $0.view === view }
        members.append(Member(view: view, anchor: anchor))
    }

    func setAnchor(_ anchor: CGPoint?, for view: UIScrollView) {
        if let index = members.firstIndex(where: { $0.view === view }) {
            members[index].anchor = anchor
        }
    }

    func remove(_ view: UIScrollView) {
        members.removeAll { $0.view == nil || $0.view === view }
    }

    /// Copies `source`'s zoom scale and visible centre (in normalised image coordinates) to the others.
    func propagate(from source: UIScrollView, imageSize: (UIScrollView) -> CGSize?) {
        guard !propagating, let sourceImage = imageSize(source) else { return }
        propagating = true
        defer { propagating = false }
        let sourceAnchor = members.first { $0.view === source }?.anchor
        let centre = ZoomMath.centre(offset: source.contentOffset, scale: source.zoomScale, image: sourceImage, viewport: source.bounds.size)
        for member in members {
            guard let view = member.view, view !== source, let image = imageSize(view) else { continue }
            let wanted = matchesRegion
                ? ZoomMath.linkedScale(source.zoomScale, sourceImage: sourceImage, sourceViewport: source.bounds.size,
                                       targetImage: image, targetViewport: view.bounds.size)
                : source.zoomScale
            let scale = min(view.maximumZoomScale, max(view.minimumZoomScale, wanted))
            view.setZoomScale(scale, animated: false)
            ZoomableImageView.updateInsets(view)
            let target = ZoomMath.paneCentre(shared: centre, sharedAnchor: sourceAnchor, frameAnchor: member.anchor, headLock: headLock)
            view.contentOffset = ZoomMath.contentOffset(centre: target, scale: view.zoomScale, image: image, viewport: view.bounds.size)
        }
    }
}

/// What a button asks the photo to play, so buttons and swipes look the same.
struct CullSwipeRequest: Equatable {
    enum Kind: Equatable { case keep, reject, favorite }
    let id = UUID()
    let kind: Kind
    /// The frame on screen when the button was pressed (Keep and Reject), and when.
    var frameID: CullContentID? = nil
    var made = Date()
}

/// Pinch-zoomable image (UIScrollView) inside a container that also shows the neighbouring frames, so
/// swipes are interactive: the photo follows the finger, pages to the previous / next frame, or flies
/// up (keep) / down (reject) with a badge that shows the outcome before release (`CullSwipeGesture`).
/// Shows the zoom it is given (scale in points per image pixel, nil = fit; centre in normalised image
/// coordinates), re-applied whenever the image, `revision` or the pane size changes, and reports the
/// user's own pinches and pans when they end.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage?
    var overlay: UIImage?
    let scale: CGFloat?
    let centre: CGPoint
    let revision: Int
    var anchor: CGPoint?
    var sync: ZoomSyncGroup?
    var onSwipe: ((ZoomSwipe) -> Void)?
    var onDoubleTap: ((CGPoint) -> Void)?
    /// One tap (after the double-tap window has passed), at a normalised image point.
    var onSingleTap: ((CGPoint) -> Void)? = nil
    var onUserZoom: ((CGFloat?, CGPoint) -> Void)?
    /// The neighbouring frames' images (already decoded), shown while paging.
    /// With `neighboursAreReduced` they are about 2048 px copies, swapped for the full image (`image`) once
    /// the frame becomes current.
    var previousImage: UIImage? = nil
    var nextImage: UIImage? = nil
    var neighboursAreReduced = false
    /// Shown as the current frame, at Fit, while `image` is not decoded yet (a reduced copy). Zoom is not
    /// applied to it and nothing is reported from it.
    var placeholder: UIImage? = nil
    var canGoPrevious = true
    var canGoNext = true
    /// Where Keep / Reject moves to when that is not simply the next frame (the next undecided one):
    /// the image shown as the decided photo flies off. Used only when `usesImageAfterDecision` is set.
    var imageAfterDecision: UIImage? = nil
    var usesImageAfterDecision = false
    /// Set by a button: plays the same animation as the swipe (keep / reject then calls `onSwipe`).
    var request: CullSwipeRequest? = nil
    /// Off where a vertical swipe does not keep or reject (the Best Photos viewer): no Keep / Reject badge
    /// or fly-off; a swipe down is reported as `.down` after the photo springs back, a swipe up does nothing.
    var allowsDecisionSwipes = true
    /// Which frame the review shows (its content id). With it, the picture a swipe brought in is kept only
    /// while the review is on that frame or the one it left (`CullStaleImageRule`): moving to any other frame
    /// or burst shows that frame at once, never the previous burst's photo.
    var frameKey: String? = nil
    /// Burst scrubbing (one photo): a horizontal drag is reported as it moves, and the review swaps the frame
    /// at once, instead of the photo sliding to the next frame. Vertical drags still keep / reject.
    var onScrub: ((ZoomScrub) -> Void)? = nil
    /// Press and hold (true when it starts, false when the finger lifts), e.g. to play a burst.
    var onHold: ((Bool) -> Void)? = nil
    /// The image is a preview standing in for the frame's full image (fewer pixels): it may be zoomed this
    /// many times further, so the review's zoom shows the same part of the photo on it.
    var zoomLimitFactor: CGFloat = 1
    /// The image is a preview of the frame `frameKey`: when the same frame's full image replaces it, it
    /// cross-fades quickly (off with Reduce Motion): no flash, no jump.
    var imageIsPreview = false
    /// Burst Review: the region a species or kind guess belongs to, outlined over the photo (thin corner brackets
    /// and a small name) at every zoom; nil draws nothing.
    var regionBox: SpeciesRegionBox? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> ZoomContainerView {
        let container = ZoomContainerView()
        container.backgroundColor = .black
        container.clipsToBounds = true
        let scrollView = container.scrollView
        scrollView.delegate = context.coordinator
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bouncesZoom = true
        scrollView.decelerationRate = .fast
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.backgroundColor = .black
        let imageView = UIImageView()
        imageView.tag = ZoomableImageView.imageViewTag
        imageView.contentMode = .scaleToFill
        scrollView.addSubview(imageView)
        let overlayView = UIImageView()
        overlayView.contentMode = .scaleToFill
        overlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlayView.isUserInteractionEnabled = false
        imageView.addSubview(overlayView)
        context.coordinator.imageView = imageView
        context.coordinator.overlayView = overlayView
        let regionView = SpeciesRegionView()
        scrollView.addSubview(regionView)
        context.coordinator.regionView = regionView
        context.coordinator.scrollView = scrollView
        context.coordinator.container = container
        container.onResize = { [weak coordinator = context.coordinator] in coordinator?.refit() }

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned(_:)))
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        scrollView.addGestureRecognizer(pan)
        context.coordinator.pan = pan
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTapped(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)
        return container
    }

    func updateUIView(_ container: ZoomContainerView, context: Context) {
        let coordinator = context.coordinator
        let scrollView = container.scrollView
        coordinator.parent = self
        if let sync, coordinator.sync !== sync {
            coordinator.sync?.remove(scrollView)
            sync.add(scrollView, anchor: anchor)
            coordinator.sync = sync
        } else if sync == nil, let old = coordinator.sync {
            old.remove(scrollView)
            coordinator.sync = nil
        }
        coordinator.sync?.setAnchor(anchor, for: scrollView)
        if onHold != nil { coordinator.installHold() }
        coordinator.hold?.isEnabled = onHold != nil
        if coordinator.overlayView?.image !== overlay {
            coordinator.overlayView?.image = overlay
        }
        if coordinator.regionView?.box != regionBox {
            coordinator.regionView?.box = regionBox
            coordinator.layoutRegion()
        }
        container.previousView.image = previousImage
        container.nextView.image = nextImage
        // After a swipe the photo already shows the incoming frame; the old image the view is still
        // given until the review catches up is ignored (no flash back).
        var incoming = image
        var incomingIsReduced = false
        if image == nil, let placeholder {
            incoming = placeholder
            incomingIsReduced = true
        }
        if let stale = coordinator.staleImage {
            switch CullStaleImageRule.decide(frame: frameKey, givenIsStale: image === stale, givenMissing: image == nil,
                                             state: &coordinator.staleState) {
            case .keepShown:
                incoming = coordinator.imageView?.image
                incomingIsReduced = coordinator.showingReduced
            case .showGiven:
                coordinator.staleImage = nil
            }
        }
        // The same picture can change role: a reduced copy shown as a stand-in (Fit, no zoom) becomes the
        // pane's real image (zoom applies), as in Compare with three or four panes.
        let imageChanged = coordinator.imageView?.image !== incoming
            || (incoming != nil && coordinator.showingReduced != incomingIsReduced)
        if imageChanged {
            // The sharp image of the frame already shown as a preview: a short cross-fade.
            if let frameKey, frameKey == coordinator.shownFrameKey, coordinator.shownIsPreview,
               incoming != nil, incoming === image, !imageIsPreview, !UIAccessibility.isReduceMotionEnabled {
                let fade = CATransition()
                fade.type = .fade
                fade.duration = 0.15
                scrollView.layer.add(fade, forKey: "sharpen")
            }
            coordinator.setImage(incoming, reduced: incomingIsReduced)
        }
        if incoming != nil {
            coordinator.shownFrameKey = frameKey
            coordinator.shownIsPreview = imageIsPreview || incomingIsReduced || incoming !== image
        }
        if imageChanged || revision != coordinator.appliedRevision || scrollView.bounds.size != coordinator.lastBounds {
            coordinator.apply(scale: coordinator.showingReduced ? nil : scale, centre: centre, revision: revision)
        }
        if let request, request.id != coordinator.lastRequestID {
            coordinator.lastRequestID = request.id
            coordinator.play(request)
        }
    }

    static func dismantleUIView(_ container: ZoomContainerView, coordinator: Coordinator) {
        // A fly-off still running ends here; its decision is passed on after this update, not during it.
        coordinator.isDismantled = true
        coordinator.finishAnimation()
        coordinator.sync?.remove(container.scrollView)
    }

    static let imageViewTag = 7_301

    /// Centres content smaller than the viewport.
    static func updateInsets(_ scrollView: UIScrollView) {
        let inset = ZoomMath.insets(content: scrollView.contentSize, viewport: scrollView.bounds.size)
        scrollView.contentInset = UIEdgeInsets(top: inset.vertical, left: inset.horizontal, bottom: inset.vertical, right: inset.horizontal)
    }

    /// The scroll view, the neighbouring frames beside it, and the decision badge.
    final class ZoomContainerView: UIView {
        let scrollView = UIScrollView()
        let previousView = UIImageView()
        let nextView = UIImageView()
        let badge = UIImageView()
        static let gap: CGFloat = 16
        /// The view changed size (the phone turned, a rail opened beside it): the photo is fitted again.
        var onResize: (() -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            for view in [previousView, nextView] {
                view.contentMode = .scaleAspectFit
                view.backgroundColor = .black
                view.isUserInteractionEnabled = false
                view.isAccessibilityElement = false
                addSubview(view)
            }
            addSubview(scrollView)
            badge.contentMode = .scaleAspectFit
            badge.alpha = 0
            badge.isUserInteractionEnabled = false
            badge.isAccessibilityElement = false
            addSubview(badge)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Frames are set only when the size changes; drags move the views with transforms.
            let size = bounds.size
            let resized = scrollView.bounds.size != size
            if resized || scrollView.center != CGPoint(x: size.width / 2, y: size.height / 2) {
                scrollView.bounds = CGRect(origin: scrollView.bounds.origin, size: size)
                scrollView.center = CGPoint(x: size.width / 2, y: size.height / 2)
            }
            previousView.bounds = CGRect(origin: .zero, size: size)
            previousView.center = CGPoint(x: -size.width / 2 - ZoomContainerView.gap, y: size.height / 2)
            nextView.bounds = CGRect(origin: .zero, size: size)
            nextView.center = CGPoint(x: size.width * 1.5 + ZoomContainerView.gap, y: size.height / 2)
            let side = min(96, min(size.width, size.height) * 0.3)
            badge.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            badge.center = CGPoint(x: size.width / 2, y: size.height / 2)
            // SwiftUI may have updated the view before this layout gave it its new size: without this the photo
            // kept the zoom worked out for the old size (zoomed in after turning the phone to landscape).
            if resized, size.width > 0, size.height > 0 { onResize?() }
        }

        func setOffset(_ offset: CGPoint) {
            let transform = CGAffineTransform(translationX: offset.x, y: offset.y)
            scrollView.transform = transform
            previousView.transform = transform
            nextView.transform = transform
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: ZoomableImageView?
        weak var imageView: UIImageView?
        weak var overlayView: UIImageView?
        weak var regionView: SpeciesRegionView?
        weak var scrollView: UIScrollView?
        weak var container: ZoomContainerView?
        weak var pan: UIPanGestureRecognizer?
        var sync: ZoomSyncGroup?
        var appliedRevision: Int?
        var lastBounds: CGSize = .zero
        /// The image the review still passes in after a swipe already showed the next one.
        var staleImage: UIImage?
        /// Which frames the swipe that set `staleImage` left and brought in.
        var staleState = CullStaleImageRule.State()
        var lastRequestID: UUID?
        /// The photo shows a reduced copy (stand-in): its pixel size is not the frame's, so zoom is not
        /// applied or reported until the full image arrives.
        var showingReduced = false
        /// The view is being taken down: a swipe that finishes now is passed on later (see `deliver`).
        var isDismantled = false
        /// `play` runs inside SwiftUI's update: a swipe that finishes now is passed on later (see `deliver`).
        private var playingFromUpdate = false
        /// Press and hold (made only for views that use it).
        weak var hold: UILongPressGestureRecognizer?
        /// The frame and kind of picture on screen (see `frameKey`).
        var shownFrameKey: String?
        var shownIsPreview = false
        /// A horizontal drag is scrubbing (see `onScrub`).
        private var scrubbing = false
        private var memoryWarning: NSObjectProtocol?
        private var background: NSObjectProtocol?
        private var axis = CullSwipeAxis.undecided
        private var pastThreshold = false
        private var animator: UIViewPropertyAnimator?
        private let impact = UIImpactFeedbackGenerator(style: .medium)
        private let lightImpact = UIImpactFeedbackGenerator(style: .light)

        /// Image size in pixels (the image view's unzoomed bounds).
        var imageSize: CGSize? {
            guard let imageView, imageView.image != nil, imageView.bounds.width > 1, imageView.bounds.height > 1 else { return nil }
            return imageView.bounds.size
        }

        private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
        /// Compare panes move together through the sync group: no interactive transforms there.
        private var interactive: Bool { parent?.onSwipe != nil && sync == nil }

        override init() {
            super.init()
            // Memory warning: the neighbour pictures and the overlay go (the frame on screen stays). The
            // review passes them again only when it has them.
            memoryWarning = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                                   object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseNeighbours() }
            }
            // Leaving the app: the same (two neighbours can be 150 MB of decoded pixels, and iOS allows a
            // suspended app far less). The review passes them again when the app is in front.
            background = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.releaseNeighbours() }
            }
        }

        deinit {
            if let memoryWarning { NotificationCenter.default.removeObserver(memoryWarning) }
            if let background { NotificationCenter.default.removeObserver(background) }
        }

        func releaseNeighbours() {
            container?.previousView.image = nil
            container?.nextView.image = nil
            overlayView?.image = nil
        }

        func setImage(_ image: UIImage?, reduced: Bool = false) {
            guard let imageView, let scrollView else { return }
            showingReduced = reduced && image != nil
            imageView.image = image
            let size = image.map { CGSize(width: $0.size.width * $0.scale, height: $0.size.height * $0.scale) } ?? CGSize(width: 1, height: 1)
            scrollView.zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: size)
            overlayView?.frame = imageView.bounds
            scrollView.contentSize = size
            layoutRegion()
        }

        /// Places the region box for the zoom now shown (its lines stay thin at any zoom).
        func layoutRegion() {
            guard let regionView, let scrollView else { return }
            guard let image = imageSize, let box = regionView.box else {
                regionView.isHidden = true
                return
            }
            regionView.isHidden = false
            scrollView.bringSubviewToFront(regionView)
            regionView.place(SpeciesRegionGeometry.contentRect(box.rect, imagePixels: image, zoomScale: scrollView.zoomScale))
        }

        func apply(scale: CGFloat?, centre: CGPoint, revision: Int) {
            guard let scrollView else { return }
            let bounds = scrollView.bounds.size
            lastBounds = bounds
            appliedRevision = revision
            guard bounds.width > 0, bounds.height > 0, let image = imageSize else { return }
            let range = ZoomMath.scaleRange(image: image, viewport: bounds)
            let upper = range.upperBound * max(1, parent?.zoomLimitFactor ?? 1)
            scrollView.minimumZoomScale = range.lowerBound
            scrollView.maximumZoomScale = upper
            scrollView.setZoomScale(scale.map { min(upper, max(range.lowerBound, $0)) } ?? range.lowerBound, animated: false)
            ZoomableImageView.updateInsets(scrollView)
            scrollView.contentOffset = ZoomMath.contentOffset(centre: scale == nil ? CGPoint(x: 0.5, y: 0.5) : centre,
                                                              scale: scrollView.zoomScale, image: image, viewport: bounds)
            layoutRegion()
        }

        /// After a size change the zoom is worked out again for the new size: fitted when the photo was fitted,
        /// else the same scale around the same point.
        func refit() {
            guard let scrollView, scrollView.bounds.size != lastBounds, let image = imageSize else { return }
            let old = lastBounds
            let zoomed = old.width > 0 && scrollView.zoomScale > scrollView.minimumZoomScale * 1.02
            let centre = zoomed ? ZoomMath.centre(offset: scrollView.contentOffset, scale: scrollView.zoomScale,
                                                  image: image, viewport: old)
                                : CGPoint(x: 0.5, y: 0.5)
            apply(scale: zoomed ? scrollView.zoomScale : nil, centre: centre, revision: appliedRevision ?? 0)
        }

        /// Tells the review where the user left the zoom.
        private func report() {
            guard !showingReduced, let scrollView, let image = imageSize else { return }
            let zoomed = scrollView.zoomScale > scrollView.minimumZoomScale * 1.02
            let centre = ZoomMath.centre(offset: scrollView.contentOffset, scale: scrollView.zoomScale, image: image, viewport: scrollView.bounds.size)
            let scale: CGFloat? = zoomed ? scrollView.zoomScale : nil
            let callback = parent?.onUserZoom
            DispatchQueue.main.async { callback?(scale, centre) }
        }

        private func propagate(_ scrollView: UIScrollView) {
            sync?.propagate(from: scrollView) { view in
                guard let imageView = view.viewWithTag(ZoomableImageView.imageViewTag),
                      imageView.bounds.width > 1, imageView.bounds.height > 1 else { return nil }
                return imageView.bounds.size
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            ZoomableImageView.updateInsets(scrollView)
            layoutRegion()
            if scrollView.isZooming || scrollView.isTracking || scrollView.isDecelerating {
                propagate(scrollView)
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating || scrollView.isZooming {
                propagate(scrollView)
            }
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            report()
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate { report() }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            report()
        }

        // MARK: Swipes

        private var isZoomed: Bool {
            guard let scrollView else { return false }
            return scrollView.zoomScale > scrollView.minimumZoomScale * 1.02
        }

        /// Ends a running animation at once (its completion runs), so a new swipe is never blocked.
        func finishAnimation() {
            guard let animator, animator.state == .active else { return }
            animator.stopAnimation(false)
            animator.finishAnimation(at: .end)
        }

        @objc func panned(_ recognizer: UIPanGestureRecognizer) {
            guard let container, let parent else { return }
            let size = container.bounds.size
            let translation = recognizer.translation(in: container)
            switch recognizer.state {
            case .began:
                finishAnimation()
                axis = isZoomed ? .horizontal : .undecided
                pastThreshold = false
                impact.prepare()
                container.badge.alpha = 0
            case .changed:
                // A second finger came down to pinch: the pinch zooms, the drag stops (springs back).
                if isPinching {
                    recognizer.isEnabled = false
                    recognizer.isEnabled = true
                    return
                }
                if axis == .undecided { axis = CullSwipeGesture.lockAxis(translation) }
                // Scrubbing: the photo stays put and the review swaps frames under the finger.
                if axis == .horizontal, interactive, let onScrub = parent.onScrub {
                    if !scrubbing {
                        scrubbing = true
                        container.setOffset(.zero)
                        container.badge.alpha = 0
                        onScrub(.began)
                    }
                    onScrub(.changed(dx: translation.x, width: size.width))
                    return
                }
                guard interactive else { return }
                let offset = CullSwipeGesture.displayOffset(translation, axis: axis, size: size,
                                                            canGoPrevious: parent.canGoPrevious, canGoNext: parent.canGoNext)
                // The photo follows the finger with Reduce Motion on as well: it is moved by the person,
                // like scrolling. Reduce Motion only replaces the movement the app adds by itself.
                container.setOffset(offset)
                if parent.allowsDecisionSwipes { updateBadge(translation: translation, size: size) }
            case .ended, .cancelled, .failed:
                if scrubbing {
                    scrubbing = false
                    parent.onScrub?(.ended)
                    return
                }
                let velocity = recognizer.state == .ended ? recognizer.velocity(in: container) : .zero
                let outcome = recognizer.state == .ended
                    ? CullSwipeGesture.outcome(translation: translation, velocity: velocity, size: size, axis: axis,
                                               canGoPrevious: parent.canGoPrevious, canGoNext: parent.canGoNext)
                    : .none
                complete(outcome, velocity: velocity)
            default:
                break
            }
        }

        private func updateBadge(translation: CGPoint, size: CGSize) {
            guard let container else { return }
            let progress = CullSwipeGesture.decisionProgress(translation, axis: axis, size: size)
            guard axis == .vertical, progress > 0 else {
                container.badge.alpha = 0
                return
            }
            let keep = translation.y < 0
            let symbol = keep ? "checkmark.circle.fill" : "xmark.circle.fill"
            let configuration = UIImage.SymbolConfiguration(pointSize: 72, weight: .semibold)
                .applying(UIImage.SymbolConfiguration(paletteColors: [.white, keep ? .systemGreen : .systemRed]))
            container.badge.image = UIImage(systemName: symbol, withConfiguration: configuration)
            let shown = min(1, progress)
            container.badge.alpha = shown
            let badgeScale = 0.6 + 0.4 * shown + (progress >= 1 ? 0.1 : 0)
            container.badge.transform = CGAffineTransform(scaleX: badgeScale, y: badgeScale)
            let past = progress >= 1
            if past != pastThreshold {
                pastThreshold = past
                if past { impact.impactOccurred() } else { lightImpact.impactOccurred(intensity: 0.5) }
            }
        }

        /// `initialVelocity` is relative to the distance still to travel (1 = that distance in a second),
        /// so a slide carries on at the speed the finger left it instead of restarting from rest.
        private func animate(duration: TimeInterval = 0.26, initialVelocity: CGVector = .zero, _ animations: @escaping () -> Void,
                             completion: @escaping () -> Void = {}) {
            let timing = UISpringTimingParameters(dampingRatio: 0.92, initialVelocity: initialVelocity)
            let animator = UIViewPropertyAnimator(duration: duration, timingParameters: timing)
            animator.addAnimations(animations)
            animator.isInterruptible = true
            animator.addCompletion { _ in completion() }
            self.animator = animator
            animator.startAnimation()
        }

        /// Plays the outcome of a released drag (or of a button) and tells the review.
        private func complete(_ proposed: CullSwipeOutcome, velocity: CGPoint) {
            guard let container, let parent else { return }
            let size = container.bounds.size
            let outcome: CullSwipeOutcome
            switch CullSwipeDecisions.result(proposed, allowsDecisions: parent.allowsDecisionSwipes) {
            case .play(let played):
                outcome = played
            case .report(let swipe):
                // No decision here: the photo springs back and the view is told (a swipe down closes it).
                let callback = parent.onSwipe
                animate({
                    container.setOffset(.zero)
                    container.badge.alpha = 0
                    container.badge.transform = .identity
                })
                deliver(callback, swipe)
                return
            }
            let swipe: ZoomSwipe?
            switch outcome {
            case .none: swipe = nil
            case .next: swipe = .left
            case .previous: swipe = .right
            case .keep: swipe = .up
            case .reject: swipe = .down
            }
            guard let swipe else {
                animate({
                    container.setOffset(.zero)
                    container.badge.alpha = 0
                    container.badge.transform = .identity
                })
                return
            }
            guard interactive, container.window != nil else {
                deliver(parent.onSwipe, swipe)
                return
            }
            let neighbour = outcome == .next ? parent.nextImage : (outcome == .previous ? parent.previousImage : nil)
            let afterDecision = parent.usesImageAfterDecision ? parent.imageAfterDecision : parent.nextImage
            let callback = parent.onSwipe
            let paging = outcome == .next || outcome == .previous
            if (reduceMotion && !paging) || (paging && neighbour == nil) {
                // Quick cross-fade: no neighbour image to slide in, or Reduce Motion and a Keep / Reject
                // fly-off (a movement the app adds). Paging carries on the finger's own slide, so it
                // stays, as it does in Photos.
                animate(duration: 0.12, {
                    container.scrollView.alpha = 0
                    container.setOffset(.zero)
                    container.badge.alpha = 0
                }, completion: { [weak self] in
                    self?.showIncoming(neighbour ?? (outcome == .keep || outcome == .reject ? afterDecision : nil),
                                       reduced: parent.neighboursAreReduced)
                    self?.deliver(callback, swipe)
                    self?.animate(duration: 0.14, { container.scrollView.alpha = 1 })
                })
                return
            }
            switch outcome {
            case .next, .previous:
                let target = CGPoint(x: (outcome == .next ? -1 : 1) * (size.width + ZoomContainerView.gap), y: 0)
                // Carry the finger's speed into the slide (capped, so a hard flick does not overshoot).
                let remaining = target.x - container.scrollView.transform.tx
                let relative = abs(remaining) > 1 ? min(5, max(0, velocity.x / remaining)) : 0
                animate(duration: 0.3, initialVelocity: CGVector(dx: relative, dy: 0), { container.setOffset(target) }, completion: { [weak self] in
                    self?.showIncoming(neighbour, reduced: parent.neighboursAreReduced)
                    container.setOffset(.zero)
                    self?.deliver(callback, swipe)
                })
            case .keep, .reject:
                let direction: CGFloat = outcome == .keep ? -1 : 1
                animate(duration: 0.24, {
                    container.setOffset(CGPoint(x: 0, y: direction * size.height * 1.1))
                    container.scrollView.alpha = 0
                    container.badge.alpha = 0
                }, completion: { [weak self] in
                    container.setOffset(.zero)
                    container.badge.transform = .identity
                    container.scrollView.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
                    self?.showIncoming(afterDecision, reduced: parent.neighboursAreReduced)
                    self?.deliver(callback, swipe)
                    self?.animate(duration: 0.22, {
                        container.scrollView.alpha = 1
                        container.scrollView.transform = .identity
                    })
                })
            case .none:
                break
            }
        }

        /// Tells the view a swipe (or a button's fly-off) finished. The callback was taken from the view as
        /// it was when the gesture ended, so it names the frame that was on screen then. From a view being
        /// taken down (another burst, the screen closing), or from a button press played during the view's
        /// update (`play`), it runs on the next turn of the main loop, in the order the swipes finished: never
        /// inside SwiftUI's update.
        private func deliver(_ callback: ((ZoomSwipe) -> Void)?, _ swipe: ZoomSwipe) {
            guard let callback else { return }
            if isDismantled || playingFromUpdate {
                DispatchQueue.main.async { callback(swipe) }
            } else {
                callback(swipe)
            }
        }

        /// Shows the incoming frame's image at once, at the review's persistent zoom and position.
        private func showIncoming(_ image: UIImage?, reduced: Bool) {
            guard let image, let parent else { return }
            let stale = imageView?.image
            staleImage = stale
            staleState = CullStaleImageRule.State(leftFrame: parent.frameKey)
            setImage(image, reduced: reduced)
            // A reduced copy has fewer pixels than the frame: it is shown at Fit until the full image
            // replaces it (then the shared zoom is applied to that).
            apply(scale: reduced ? nil : parent.scale, centre: parent.centre, revision: appliedRevision ?? parent.revision)
            // If the review does not move on after all, its own image comes back shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, let stale, self.staleImage === stale, let current = self.parent?.image, current === stale else { return }
                self.staleImage = nil
                self.setImage(current)
                if let parent = self.parent { self.apply(scale: parent.scale, centre: parent.centre, revision: parent.revision) }
            }
        }

        /// A button press: the same fly-off as the swipe for Keep and Reject, a heart pop for Favorite.
        /// Called from `updateUIView`: ending a fly-off still running (a second press during it) runs its
        /// completion now, so its decision is passed on after this update, not during it.
        func play(_ request: CullSwipeRequest) {
            guard let container else { return }
            playingFromUpdate = true
            defer { playingFromUpdate = false }
            switch request.kind {
            case .keep, .reject:
                finishAnimation()
                complete(request.kind == .keep ? .keep : .reject, velocity: .zero)
            case .favorite:
                let configuration = UIImage.SymbolConfiguration(pointSize: 72, weight: .semibold)
                    .applying(UIImage.SymbolConfiguration(paletteColors: [.systemPink]))
                container.badge.image = UIImage(systemName: "heart.fill", withConfiguration: configuration)
                container.badge.alpha = 1
                container.badge.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
                if reduceMotion {
                    animate(duration: 0.4, { container.badge.alpha = 0 })
                    return
                }
                animate(duration: 0.18, { container.badge.transform = CGAffineTransform(scaleX: 1.15, y: 1.15) }, completion: { [weak self] in
                    self?.animate(duration: 0.25, {
                        container.badge.alpha = 0
                        container.badge.transform = .identity
                    })
                })
            }
        }

        /// Adds press and hold to the photo once; taps wait for it to fail (it fails as soon as the finger lifts).
        func installHold() {
            guard hold == nil, let scrollView else { return }
            let recognizer = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
            recognizer.minimumPressDuration = 0.35
            recognizer.allowableMovement = 10
            recognizer.delegate = self
            scrollView.addGestureRecognizer(recognizer)
            for case let tap as UITapGestureRecognizer in scrollView.gestureRecognizers ?? [] {
                tap.require(toFail: recognizer)
            }
            hold = recognizer
        }

        @objc func held(_ recognizer: UILongPressGestureRecognizer) {
            switch recognizer.state {
            case .began: parent?.onHold?(true)
            case .ended, .cancelled, .failed: parent?.onHold?(false)
            default: break
            }
        }

        private var isHolding: Bool {
            guard let state = hold?.state else { return false }
            return state == .began || state == .changed
        }

        @objc func doubleTapped(_ recognizer: UITapGestureRecognizer) {
            guard let imageView else { return }
            let point = recognizer.location(in: imageView)
            let size = imageView.bounds.size
            guard size.width > 0, size.height > 0 else { return }
            parent?.onDoubleTap?(CGPoint(x: point.x / size.width, y: point.y / size.height))
        }

        @objc func singleTapped(_ recognizer: UITapGestureRecognizer) {
            guard let onSingleTap = parent?.onSingleTap, let imageView else { return }
            let point = recognizer.location(in: imageView)
            let size = imageView.bounds.size
            guard size.width > 0, size.height > 0 else { return }
            onSingleTap(CGPoint(x: point.x / size.width, y: point.y / size.height))
        }

        /// The scroll view's pinch is under way.
        private var isPinching: Bool {
            guard let state = scrollView?.pinchGestureRecognizer?.state else { return false }
            return state == .began || state == .changed
        }

        /// The navigation controller this photo is shown in, if any.
        private var navigationController: UINavigationController? {
            var responder: UIResponder? = container
            while let next = responder?.next {
                if let navigation = next as? UINavigationController { return navigation }
                responder = next
            }
            return nil
        }

        /// A drag that would take the screen back: the navigation controller's back swipe and, from iOS 26,
        /// its going back by dragging anywhere. (UIKit's recognizers for both are edge-pan subclasses, so the
        /// class alone does not say a drag started at the edge.)
        private func isBackSwipe(_ recognizer: UIGestureRecognizer) -> Bool {
            if recognizer is UIScreenEdgePanGestureRecognizer { return true }
            guard let navigation = navigationController else { return false }
            if recognizer === navigation.interactivePopGestureRecognizer { return true }
            if #available(iOS 26.0, *) { return recognizer === navigation.interactiveContentPopGestureRecognizer }
            return false
        }

        /// Whether the drag began at the leading edge of the screen, where it is the back swipe.
        private func beganAtBackSwipeEdge(_ pan: UIPanGestureRecognizer) -> Bool {
            guard let window = container?.window else { return false }
            let start = pan.location(in: window).x - pan.translation(in: window).x
            return CullSwipeGesture.isBackSwipeTouch(x: start, windowWidth: window.bounds.width,
                                                     rightToLeft: window.effectiveUserInterfaceLayoutDirection == .rightToLeft)
        }

        /// Every back swipe waits for the paging drag to fail, so a drag on the photo pages or scrubs (as in
        /// Photos) and never leaves the screen; a drag that began at the leading edge makes the paging drag
        /// fail (`gestureRecognizerShouldBegin`), so the back swipe still works there. The paging drag used to wait for the back swipe instead,
        /// meant for the edge only; on iOS 26 that recognizer also starts away from the edge, so a drag to the
        /// right in the middle of the photo sometimes went back to the burst list.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer === pan && isBackSwipe(otherGestureRecognizer)
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer, pan === self.pan, let scrollView else { return true }
            guard parent?.onSwipe != nil else { return false }
            guard !isPinching, !isHolding, !beganAtBackSwipeEdge(pan) else { return false }
            guard isZoomed else { return true }
            // Zoomed in: the drag pans the image; it pages only at the image's edge, and never decides.
            let velocity = pan.velocity(in: scrollView)
            guard abs(velocity.x) > abs(velocity.y) else { return false }
            let minX = -scrollView.contentInset.left
            let maxX = scrollView.contentSize.width + scrollView.contentInset.right - scrollView.bounds.width
            return CullSwipeGesture.pagesWhileZoomed(dragX: velocity.x,
                                                     atLeftEdge: scrollView.contentOffset.x <= minX + 1,
                                                     atRightEdge: scrollView.contentOffset.x >= maxX - 1)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            // The paging drag and the scroll view's own pan do not run together (no double movement).
            if gestureRecognizer === pan, otherGestureRecognizer === scrollView?.panGestureRecognizer { return !isZoomed }
            // Nor with a pinch (the photo would page while it zooms), nor with the back swipe (a drag from
            // the left edge would page to the previous frame and leave the screen at once).
            if gestureRecognizer === pan,
               otherGestureRecognizer === scrollView?.pinchGestureRecognizer || isBackSwipe(otherGestureRecognizer) {
                return false
            }
            return true
        }
    }
}

/// The region box over the photo: four corner brackets and a small name, drawn in the scroll view's content
/// (not in the zoomed image view, so the lines and the name keep their size at any zoom). Never takes touches.
final class SpeciesRegionView: UIView {
    var box: SpeciesRegionBox? {
        didSet { label.text = box.map { " \($0.label) " } }
    }
    private let brackets = CAShapeLayer()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        brackets.strokeColor = UIColor.white.withAlphaComponent(0.95).cgColor
        brackets.fillColor = UIColor.clear.cgColor
        brackets.lineWidth = 2
        brackets.lineCap = .round
        brackets.shadowColor = UIColor.black.cgColor
        brackets.shadowOpacity = 0.7
        brackets.shadowRadius = 1.5
        brackets.shadowOffset = .zero
        layer.addSublayer(brackets)
        label.font = UIFont.preferredFont(forTextStyle: .caption2).withSize(min(15, UIFont.preferredFont(forTextStyle: .caption2).pointSize))
        label.adjustsFontForContentSizeCategory = false
        label.textColor = .white
        label.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        label.layer.cornerRadius = 4
        label.layer.masksToBounds = true
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    /// `rect` in the scroll view's content coordinates.
    func place(_ rect: CGRect) {
        guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else {
            isHidden = true
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = rect
        brackets.frame = bounds
        let arm = max(8, min(28, min(rect.width, rect.height) * 0.22))
        let path = UIBezierPath()
        let w = rect.width, h = rect.height
        for (corner, dx, dy) in [(CGPoint(x: 0, y: 0), 1.0, 1.0), (CGPoint(x: w, y: 0), -1.0, 1.0),
                                 (CGPoint(x: 0, y: h), 1.0, -1.0), (CGPoint(x: w, y: h), -1.0, -1.0)] {
            path.move(to: CGPoint(x: corner.x + arm * dx, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + arm * dy))
        }
        brackets.path = path.cgPath
        var size = label.sizeThatFits(CGSize(width: 240, height: 40))
        size.width = min(size.width, max(60, w + 120))
        // Above the box while that is still on the photo, else just inside its top.
        let origin = SpeciesRegionGeometry.labelOrigin(box: rect, labelSize: size)
        label.frame = CGRect(origin: CGPoint(x: origin.x - rect.minX, y: origin.y - rect.minY), size: size)
        CATransaction.commit()
    }

    // The label may sit just above the box, outside its bounds.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }
}
