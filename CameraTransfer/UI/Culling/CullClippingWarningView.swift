import SwiftUI
import UIKit

extension SettingsKey {
    /// Review: blinking markers on clipped highlights and blocked shadows (off by default).
    static let cullShowClipping = "cullShowClipping"
}

/// The clipping warning for the photo on screen in Burst Review: computed only for that photo, only
/// while the warning is on, off the main thread on a small copy (`ClippingWarning`). The markers blink by
/// way of an animated `UIImage` (the overlay view plays it, so the review is not redrawn twice a
/// second); with Reduce Motion they stay steady.
@MainActor
@Observable
final class CullClippingWarningModel {
    /// Title and symbol of the toolbar button.
    static let title = "Clipping Warning"
    static let symbol = "sun.max.trianglebadge.exclamationmark"
    /// One blink: markers on, then faint, this long in all.
    static let blinkPeriod: TimeInterval = 1.0

    private(set) var shownID: CullContentID?
    private(set) var overlayImage: UIImage?
    private(set) var subjectClipped = false

    /// What the warning was last computed from, so the same photo is not measured twice.
    @ObservationIgnored private var computedKey: Key?

    struct Key: Equatable {
        let enabled: Bool
        let id: CullContentID?
        let image: ObjectIdentifier?
        let subjectBox: NormRect?
        let reduceMotion: Bool
    }

    /// The overlay for a pane: only the photo being shown gets one.
    func overlay(for id: CullContentID) -> UIImage? {
        id == shownID ? overlayImage : nil
    }

    func showsBadge(for id: CullContentID) -> Bool {
        id == shownID && subjectClipped
    }

    /// Recomputes for the photo on screen, or clears everything when the warning is off or there is no image.
    func refresh(_ key: Key, image: UIImage?) async {
        guard key != computedKey else { return }
        guard key.enabled, let id = key.id, let source = image?.cgImage else {
            clear()
            computedKey = key.enabled ? nil : key
            return
        }
        if shownID != id { clear() }
        let box = key.subjectBox
        let result: ClippingWarning.Result?
        do {
            result = try await CullBlockingWork.run(.interactive) {
                ClippingWarning.analyse(source, subjectBox: box)
            }
        } catch {
            return // Cancelled: the photo changed, the next refresh owns the warning.
        }
        if Task.isCancelled { return }
        shownID = id
        subjectClipped = result?.subjectClipped ?? false
        overlayImage = result?.overlay.map { Self.markers($0, steady: key.reduceMotion) }
        computedKey = key
    }

    func clear() {
        shownID = nil
        overlayImage = nil
        subjectClipped = false
    }

    /// Steady markers, or markers that pulse between full and faint.
    static func markers(_ overlay: CGImage, steady: Bool) -> UIImage {
        let on = UIImage(cgImage: overlay)
        guard !steady else { return on }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let size = CGSize(width: overlay.width, height: overlay.height)
        let faint = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            on.draw(in: CGRect(origin: .zero, size: size), blendMode: .normal, alpha: 0.15)
        }
        return UIImage.animatedImage(with: [on, faint], duration: blinkPeriod) ?? on
    }
}

/// Keeps the warning in step with the photo on screen. Attach once to the review.
private struct CullClippingWarningUpdater: ViewModifier {
    let model: CullClippingWarningModel
    let enabled: Bool
    let id: CullContentID?
    let image: UIImage?
    let analysis: FrameAnalysis?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let key = CullClippingWarningModel.Key(enabled: enabled,
                                               id: id,
                                               image: image.map { ObjectIdentifier($0) },
                                               subjectBox: ClippingWarning.subjectBox(from: analysis),
                                               reduceMotion: reduceMotion)
        content.task(id: key) {
            await model.refresh(key, image: image)
        }
    }
}

extension View {
    /// Computes the clipping warning for `id` while `enabled` (see `CullClippingWarningModel`).
    func cullClippingWarning(_ model: CullClippingWarningModel, enabled: Bool, id: CullContentID?,
                             image: UIImage?, analysis: FrameAnalysis?) -> some View {
        modifier(CullClippingWarningUpdater(model: model, enabled: enabled, id: id, image: image, analysis: analysis))
    }
}

/// "Highlights clipped on the subject", over the photo.
struct CullClippingBadge: View {
    var body: some View {
        Label(ClippingWarning.subjectBadgeText, systemImage: "exclamationmark.triangle.fill")
            .font(.caption.weight(.semibold))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overPhotoBackground(Capsule())
            .foregroundStyle(.white)
            .symbolRenderingMode(.multicolor)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(ClippingWarning.subjectBadgeText)
            .allowsHitTesting(false)
    }
}
