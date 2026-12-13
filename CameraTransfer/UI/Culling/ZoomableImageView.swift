import SwiftUI
import UIKit

/// How a zoom pane should frame its image.
struct ZoomCommand: Equatable {
    enum Kind: Equatable {
        case fit
        /// One image pixel per screen point, centred on a normalised point (the subject).
        case actualSize(centerX: Double, centerY: Double)
    }

    var kind: Kind
    /// Bump to re-apply the same command.
    var token: Int
}

enum ZoomSwipe {
    case left, right, up, down
}

/// Keeps several zoom panes at the same zoom and position (2-up focus comparison).
final class ZoomSyncGroup {
    private var members: [WeakScrollView] = []
    private var propagating = false

    private struct WeakScrollView {
        weak var view: UIScrollView?
    }

    func add(_ view: UIScrollView) {
        members.removeAll { $0.view == nil || $0.view === view }
        members.append(WeakScrollView(view: view))
    }

    func remove(_ view: UIScrollView) {
        members.removeAll { $0.view == nil || $0.view === view }
    }

    /// Copies `source`'s zoom scale and normalised visible centre to the other members.
    func propagate(from source: UIScrollView) {
        guard !propagating, source.contentSize.width > 0, source.contentSize.height > 0 else { return }
        propagating = true
        defer { propagating = false }
        let centre = ZoomableImageView.normalisedCentre(of: source)
        for member in members {
            guard let view = member.view, view !== source else { continue }
            let scale = min(view.maximumZoomScale, max(view.minimumZoomScale, source.zoomScale))
            view.setZoomScale(scale, animated: false)
            ZoomableImageView.centre(view, onNormalised: centre)
        }
    }
}

/// Pinch-zoomable image (UIScrollView) with commands, optional zoom sync and swipe gestures at fit size.
struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage?
    let command: ZoomCommand
    var sync: ZoomSyncGroup?
    var onSwipe: ((ZoomSwipe) -> Void)?
    var onDoubleTap: ((CGPoint) -> Void)?
    var onZoomChange: ((Bool) -> Void)?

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
        imageView.contentMode = .scaleToFill
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView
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
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if let sync, coordinator.sync !== sync {
            coordinator.sync?.remove(scrollView)
            sync.add(scrollView)
            coordinator.sync = sync
        } else if sync == nil, let old = coordinator.sync {
            old.remove(scrollView)
            coordinator.sync = nil
        }
        let imageChanged = coordinator.imageView?.image !== image
        if imageChanged {
            coordinator.setImage(image)
        }
        if imageChanged || command != coordinator.appliedCommand || scrollView.bounds.size != coordinator.lastBounds {
            coordinator.apply(command)
        }
    }

    static func dismantleUIView(_ scrollView: UIScrollView, coordinator: Coordinator) {
        coordinator.sync?.remove(scrollView)
    }

    // MARK: Geometry helpers

    static func normalisedCentre(of view: UIScrollView) -> CGPoint {
        let size = view.contentSize
        guard size.width > 0, size.height > 0 else { return CGPoint(x: 0.5, y: 0.5) }
        let x = (view.contentOffset.x + view.bounds.width / 2) / size.width
        let y = (view.contentOffset.y + view.bounds.height / 2) / size.height
        return CGPoint(x: min(1, max(0, x)), y: min(1, max(0, y)))
    }

    static func centre(_ view: UIScrollView, onNormalised point: CGPoint) {
        let size = view.contentSize
        var offset = CGPoint(x: point.x * size.width - view.bounds.width / 2,
                             y: point.y * size.height - view.bounds.height / 2)
        let maxX = max(-view.contentInset.left, size.width - view.bounds.width + view.contentInset.right)
        let maxY = max(-view.contentInset.top, size.height - view.bounds.height + view.contentInset.bottom)
        offset.x = min(maxX, max(-view.contentInset.left, offset.x))
        offset.y = min(maxY, max(-view.contentInset.top, offset.y))
        view.contentOffset = offset
    }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: ZoomableImageView?
        weak var imageView: UIImageView?
        weak var scrollView: UIScrollView?
        var sync: ZoomSyncGroup?
        var appliedCommand: ZoomCommand?
        var lastBounds: CGSize = .zero
        private var wasZoomedIn = false

        func setImage(_ image: UIImage?) {
            guard let imageView, let scrollView else { return }
            imageView.image = image
            let size = image.map { CGSize(width: $0.size.width * $0.scale, height: $0.size.height * $0.scale) } ?? CGSize(width: 1, height: 1)
            scrollView.zoomScale = 1
            imageView.frame = CGRect(origin: .zero, size: size)
            scrollView.contentSize = size
        }

        func apply(_ command: ZoomCommand) {
            guard let scrollView, let imageView else { return }
            let bounds = scrollView.bounds.size
            lastBounds = bounds
            appliedCommand = command
            guard bounds.width > 0, bounds.height > 0, imageView.bounds.width > 1 else { return }
            let fit = min(bounds.width / imageView.bounds.width, bounds.height / imageView.bounds.height)
            scrollView.minimumZoomScale = min(fit, 1)
            scrollView.maximumZoomScale = max(4, fit)
            switch command.kind {
            case .fit:
                scrollView.setZoomScale(scrollView.minimumZoomScale, animated: false)
                updateInsets()
            case .actualSize(let x, let y):
                scrollView.setZoomScale(1, animated: false)
                updateInsets()
                ZoomableImageView.centre(scrollView, onNormalised: CGPoint(x: x, y: y))
            }
            sync?.propagate(from: scrollView)
            reportZoom()
        }

        private func updateInsets() {
            guard let scrollView else { return }
            let content = scrollView.contentSize
            let bounds = scrollView.bounds.size
            let horizontal = max(0, (bounds.width - content.width) / 2)
            let vertical = max(0, (bounds.height - content.height) / 2)
            scrollView.contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        }

        private func reportZoom() {
            guard let scrollView else { return }
            let zoomed = scrollView.zoomScale > scrollView.minimumZoomScale * 1.05
            if zoomed != wasZoomedIn {
                wasZoomedIn = zoomed
                let callback = parent?.onZoomChange
                DispatchQueue.main.async { callback?(zoomed) }
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            updateInsets()
            if scrollView.isZooming || scrollView.isTracking || scrollView.isDecelerating {
                sync?.propagate(from: scrollView)
            }
            reportZoom()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if scrollView.isTracking || scrollView.isDragging || scrollView.isDecelerating || scrollView.isZooming {
                sync?.propagate(from: scrollView)
            }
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
