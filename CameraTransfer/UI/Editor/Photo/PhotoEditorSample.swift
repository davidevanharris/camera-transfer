import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Screenshot mode only (`-SampleScreen photo-editor…`): the editor on a generated landscape (sky
/// gradient, sun, hills, water; no real photo), in the state each scene shows.
struct PhotoEditorSampleHost: View {
    let scene: String
    @State private var url: URL?
    /// `-SampleInteractive YES` only: Close was tapped (the host has nothing to return to).
    @State private var closed = false

    var body: some View {
        Group {
            if closed {
                Text("Editor closed")
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                    .accessibilityIdentifier("sample.editorClosed")
            } else if let url {
                PhotoEditorView(source: .file(url), sampleSetup: { model in setUp(model) },
                                onClose: { if SampleMode.interactive { closed = true } })
            } else {
                Color.black.ignoresSafeArea()
            }
        }
        .task {
            url = PhotoEditorSampleHost.writeSampleImage()
        }
    }

    /// `-SampleEditorAction close|save` (screenshot mode only): asks to close, or opens the save sheet.
    static var action: String? {
        if SampleMode.screen == .photoEditorSaveInfo { return "save" }
        return SampleMode.isActive ? UserDefaults.standard.string(forKey: "SampleEditorAction") : nil
    }

    /// The "i" topic shown open in screenshot mode (the 10-bit one on the Save-sheet sample).
    static var openInfoTopic: EditHelpTopic? {
        SampleMode.screen == .photoEditorSaveInfo ? .tenBit : nil
    }

    private func setUp(_ model: PhotoEditorModel) {
        model.resetAll()
        model.set(.exposure, 0.3)
        model.set(.contrast, 18)
        model.set(.vibrance, 22)
        model.set(.temperature, 8)
        switch scene {
        case "photo-editor-masks":
            model.select(.local)
            model.addMaskedGroup(.radial)
            model.set(.exposure, 0.6)
            model.set(.shadows, 30)
            model.select(.local)
        case "photo-editor-crop":
            model.select(.geometry)
            model.setAspect(.r4x5)
            model.setGeometryLive { $0.straighten = 2.5 }
            model.commit("Straighten")
        default:
            model.select(.light)
            model.selectedParam[.light] = .contrast
        }
    }

    /// A generated 3000 x 2000 landscape written as a JPEG in the temporary folder.
    static func writeSampleImage() -> URL? {
        let width = 3000, height = 2000
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let w = CGFloat(width), h = CGFloat(height)
        func colour(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: 1) }
        // Sky.
        if let sky = CGGradient(colorsSpace: space, colors: [colour(0.98, 0.72, 0.45), colour(0.45, 0.62, 0.86), colour(0.18, 0.32, 0.6)] as CFArray,
                                locations: [0, 0.45, 1]) {
            ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: h * 0.45), end: CGPoint(x: 0, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        // Sun.
        if let sun = CGGradient(colorsSpace: space, colors: [colour(1, 0.95, 0.8), CGColor(red: 1, green: 0.8, blue: 0.5, alpha: 0)] as CFArray, locations: [0, 1]) {
            ctx.drawRadialGradient(sun, startCenter: CGPoint(x: w * 0.68, y: h * 0.62), startRadius: 0,
                                   endCenter: CGPoint(x: w * 0.68, y: h * 0.62), endRadius: h * 0.22, options: [])
        }
        // Hills.
        for (i, shade) in [(0, 0.32), (1, 0.22), (2, 0.14)] {
            let base = h * (0.5 - CGFloat(i) * 0.08)
            ctx.setFillColor(colour(0.12 + CGFloat(shade) * 0.3, 0.2 + CGFloat(shade), 0.15 + CGFloat(shade) * 0.4))
            ctx.beginPath()
            ctx.move(to: CGPoint(x: 0, y: 0))
            for step in 0...60 {
                let x = w * CGFloat(step) / 60
                let phase: CGFloat = CGFloat(step) / 60 * CGFloat.pi * CGFloat(2 + i) + CGFloat(i)
                let y: CGFloat = base + sin(phase) * h * 0.06
                ctx.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.addLine(to: CGPoint(x: w, y: 0))
            ctx.closePath()
            ctx.fillPath()
        }
        // Water.
        if let water = CGGradient(colorsSpace: space, colors: [colour(0.2, 0.35, 0.5), colour(0.08, 0.15, 0.25)] as CFArray, locations: [0, 1]) {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: w, height: h * 0.22))
            ctx.drawLinearGradient(water, start: CGPoint(x: 0, y: h * 0.22), end: .zero, options: [])
            ctx.restoreGState()
        }
        guard let image = ctx.makeImage() else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Sample Landscape.jpg")
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? url : nil
    }
}
