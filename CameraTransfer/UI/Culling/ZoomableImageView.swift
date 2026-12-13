import SwiftUI
import UIKit

enum ZoomSwipe {
    case left, right, up, down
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
            let scale = min(view.maximumZoomScale, max(view.minimumZoomScale, source.zoomScale))
            view.setZoomScale(scale, animated: false)
            ZoomableImageView.updateInsets(view)
            let target = ZoomMath.paneCentre(shared: centre, sharedAnchor: sourceAnchor, frameAnchor: member.anchor, headLock: headLock)
            view.contentOffset = ZoomMath.contentOffset(centre: target, scale: view.zoomScale, image: image, viewport: view.bounds.size)
        }
    }
}

/// Pinch-zoomable image (UIScrollView). Shows the zoom it is given (scale in points per image pixel,
/// nil = fit; centre in normalised image coordinates), re-applied whenever the image, `revision` or the
/// pane size changes, and reports the user's own pinches and pans when they end.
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

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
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
        context.coordinator.scrollView = scrollView

        for direction in [UISwipeGestureRecognizer.Direction.left, .right, .up, .down] {
            let swipe = UISwipeGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.swiped(_:)))
            swipe.direction = direction
            swipe.delegate = context.coordinator
            scrollView.addGestureRecognizer(swipe)
        }
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTapped(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        let coordinator = context.coordinator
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
        if coordinator.overlayView?.image !== overlay {
            coordinator.overlayView?.image = overlay
        }
        let imageChanged = coordinator.imageView?.image !== image
        if imageChanged {
            coordinator.setImage(image)
        }
        if imageChanged || revision != coordinator.appliedRevision || scrollView.bounds.size != coordinator.lastBounds {
            coordinator.apply(scale: scale, centre: centre, revision: revision)
        }
    }

    static func dismantleUIView(_ scrollView: UIScrollView, coordinator: Coordinator) {
        coordinator.sync?.remove(scrollView)
    }

    static let imageViewTag = 7_301

    /// Centres content smaller than the viewport.
    static func updateInsets(_ scrollView: UIScrollView) {
        let inset = ZoomMath.insets(content: scrollView.contentSize, viewport: scrollView.bounds.size)
        scrollView.contentInset = UIEdgeInsets(top: inset.vertical, left: inset.horizontal, bottom: inset.vertical, right: inset.horizontal)
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: ZoomableImageView?
        weak var imageView: UIImageView?
        weak var overlayView: UIImageView?
        weak var scrollView: UIScrollView?
        var sync: ZoomSyncGroup?
        var appliedRevision: Int?
        var lastBounds: CGSize = .zero

        /// Image size in pixels (the image view's unzoomed bounds).
        var imageSize: CGSize? {
            guard let imageView, imageView.image != nil, imageView.bounds.width > 1, imageView.bounds.height > 1 else { return nil }
            return imageView.bounds.size
        }

        func setImage(_ image: UIImage?) {
            guard let imageView, let scrollView else { return }
            imageView.image = image
            let size = image.map { CGSize(width: $0.size.width * $0.scale, height: $0.size.height * $0.scale) } ?? CGSize(width: 1, height: 1)
            scrollView.zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: size)
            overlayView?.frame = imageView.bounds
            scrollView.contentSize = size
        }

        func apply(scale: CGFloat?, centre: CGPoint, revision: Int) {
            guard let scrollView else { return }
            let bounds = scrollView.bounds.size
            lastBounds = bounds
            appliedRevision = revision
            guard bounds.width > 0, bounds.height > 0, let image = imageSize else { return }
            let range = ZoomMath.scaleRange(image: image, viewport: bounds)
            scrollView.minimumZoomScale = range.lowerBound
            scrollView.maximumZoomScale = range.upperBound
            scrollView.setZoomScale(ZoomMath.clampScale(scale, image: image, viewport: bounds), animated: false)
            ZoomableImageView.updateInsets(scrollView)
            scrollView.contentOffset = ZoomMath.contentOffset(centre: scale == nil ? CGPoint(x: 0.5, y: 0.5) : centre,
                                                              scale: scrollView.zoomScale, image: image, viewport: bounds)
        }

        /// Tells the review where the user left the zoom.
        private func report() {
            guard let scrollView, let image = imageSize else { return }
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

        @objc func swiped(_ recognizer: UISwipeGestureRecognizer) {
            switch recognizer.direction {
            case .left: parent?.onSwipe?(.left)
            case .right: parent?.onSwipe?(.right)
            case .up: parent?.onSwipe?(.up)
            case .down: parent?.onSwipe?(.down)
            default: break
            }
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

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer is UISwipeGestureRecognizer, let scrollView else { return true }
            // Swipes only at fit size; when zoomed in, a drag pans.
            return parent?.onSwipe != nil && scrollView.zoomScale <= scrollView.minimumZoomScale * 1.02
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
