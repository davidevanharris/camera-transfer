import SwiftUI
import UIKit
import CoreGraphics

// Debug screen only (inert unless the app is launched with `-SampleScreen camera-subject-box`): the camera's own
// subject box (cyan) and eye box (red), read by `CameraSubjectBoxReader` from a synthetic OM SYSTEM file and drawn
// on a generated picture. The picture has a dot where the synthetic eye box is, so a box that lands on the dot in
// both the upright and the turned picture shows the reading and the orientation handling agree.

@MainActor
enum CameraSubjectBoxSamples {
    struct Sample: Identifiable {
        let id: String
        let title: String
        let image: UIImage
        let box: CameraSubjectBox?
    }

    /// Stored-frame values of the synthetic file: subject area and an eye box inside it (640 × 480 frame).
    static let values = [640, 480, 200, 150, 220, 120, 340, 190, 16, 12, 257]

    static func samples() -> [Sample] {
        [(1, "Upright (orientation 1)"), (6, "Turned (orientation 6)")].map { orientation, title in
            var fixture = CameraSubjectBoxFixture()
            fixture.values = values
            fixture.orientation = orientation
            let box = CameraSubjectBoxReader.read(data: fixture.data())
            return Sample(id: title, title: title, image: picture(orientation: orientation), box: box)
        }
    }

    /// A 640 × 480 stored picture (a "bird" over a gradient, a dark dot at the eye box), shown with `orientation`.
    static func picture(orientation: Int) -> UIImage {
        let width = 640, height = 480
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height),
                                               format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let stored = renderer.image { context in
            let cg = context.cgContext
            let colours = [UIColor(red: 0.55, green: 0.65, blue: 0.75, alpha: 1).cgColor,
                           UIColor(red: 0.25, green: 0.32, blue: 0.30, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: height), options: [])
            }
            cg.setFillColor(UIColor(red: 0.45, green: 0.30, blue: 0.22, alpha: 1).cgColor)
            cg.fillEllipse(in: CGRect(x: 200, y: 150, width: 220, height: 120))
            cg.setFillColor(UIColor(white: 0.05, alpha: 1).cgColor)
            cg.fillEllipse(in: CGRect(x: 342, y: 190, width: 12, height: 12))
        }
        guard let cg = stored.cgImage else { return stored }
        let mapped: UIImage.Orientation
        switch orientation {
        case 3: mapped = .down
        case 6: mapped = .right
        case 8: mapped = .left
        default: mapped = .up
        }
        return UIImage(cgImage: cg, scale: 1, orientation: mapped)
    }

    static func view() -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(samples()) { sample in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(sample.title).font(.headline)
                            Image(uiImage: sample.image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .overlay { CameraSubjectBoxOverlay(box: sample.box) }
                            Text(caption(sample.box)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Camera subject box")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    static func caption(_ box: CameraSubjectBox?) -> String {
        guard let box else { return "No camera box read." }
        let prior = box.prior == nil ? "not used" : "used as a prior"
        return "Status \(box.status) (\(box.kind.rawValue)), \(prior). Cyan: subject. Red: eye. Dashed: where Cull would look for the eye."
    }
}

/// Draws a camera subject box over a picture shown at its own aspect ratio (place it as the picture's overlay).
struct CameraSubjectBoxOverlay: View {
    let box: CameraSubjectBox?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                if let subject = box?.subject {
                    outline(subject, in: size).stroke(Color.cyan, lineWidth: 2)
                }
                if let detail = box?.detail {
                    outline(detail, in: size).stroke(Color.red, lineWidth: 2)
                }
                if let eye = box?.prior?.eyeRegion {
                    outline(eye, in: size).stroke(Color.red.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func outline(_ r: NormRect, in size: CGSize) -> Path {
        Path(CGRect(x: r.x * size.width, y: r.y * size.height, width: r.width * size.width, height: r.height * size.height))
    }
}
