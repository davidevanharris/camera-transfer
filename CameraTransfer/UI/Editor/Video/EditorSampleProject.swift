import SwiftUI
import AVFoundation
import UIKit

// Video editor: a made-up project for the screenshots workflow (`-SampleScreen video-editor`). Every
// picture and sound is generated here: gradients, moving shapes and a soft tone. Nothing is real footage.

enum EditorSampleProject {
    static func make(store: EditorProjectStore = .shared) async throws -> EditorProject {
        var project = EditorProject(title: "Lake Day")
        project.settings.renderWidth = 1280
        project.settings.renderHeight = 720
        project.settings.frameRate = .fps30
        project.settings.matchFirstClip = false
        project.settings.useProxies = false
        let folder = store.mediaFolder(project.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let colors: [(UIColor, UIColor)] = [
            (UIColor(red: 0.15, green: 0.45, blue: 0.7, alpha: 1), UIColor(red: 0.9, green: 0.75, blue: 0.4, alpha: 1)),
            (UIColor(red: 0.2, green: 0.55, blue: 0.4, alpha: 1), UIColor(red: 0.85, green: 0.9, blue: 0.6, alpha: 1)),
            (UIColor(red: 0.5, green: 0.25, blue: 0.5, alpha: 1), UIColor(red: 0.95, green: 0.55, blue: 0.35, alpha: 1))
        ]
        var photos: [EditorMediaRef] = []
        for (index, pair) in colors.enumerated() {
            let name = "Sample Photo \(index + 1).png"
            try gradient(size: CGSize(width: 1200, height: 800), top: pair.0, bottom: pair.1, index: index)
                .write(to: folder.appendingPathComponent(name))
            photos.append(.projectFile(name))
        }
        let videoName = "Sample Video.mov"
        try await video(at: folder.appendingPathComponent(videoName), seconds: 6)
        let music = "Sample Tone.wav"
        try tone(at: folder.appendingPathComponent(music), seconds: 30)

        let videoRef = EditorMediaRef.projectFile(videoName)
        let videoInfo = try await EditorMediaProbe.info(AVURLAsset(url: folder.appendingPathComponent(videoName)))
        project.analysis.media[videoRef.cacheKey] = videoInfo
        for ref in photos {
            var info = EditorMediaInfo(duration: EditorTime(seconds: 4), naturalWidth: 1200, naturalHeight: 800)
            info.isStill = true
            project.analysis.media[ref.cacheKey] = info
        }

        var opening = EditorClip.video(videoRef, range: EditorTimeRange(start: .zero, duration: EditorTime(seconds: 4)),
                                       mediaDuration: videoInfo.duration, name: "Boat Leaving", hasAudio: false)
        opening.transitionToNext = EditorTransition(kind: .crossDissolve, duration: EditorTime(seconds: 0.8))
        var photo = EditorClip.photo(photos[0], duration: EditorTime(seconds: 4), name: "Shoreline")
        photo.transform.keyframes = [EditorTransformKeyframe(time: .zero, scale: 1),
                                     EditorTransformKeyframe(time: EditorTime(seconds: 4), scale: 1.15, positionX: 0.03)]
        photo.transitionToNext = EditorTransition(kind: .fadeThroughBlack, duration: EditorTime(seconds: 0.6))
        var titleText = EditorTitle(text: "Lake Day", style: .centered)
        titleText.font = .rounded
        let title = EditorClip.titleClip(titleText, duration: EditorTime(seconds: 3))
        var slow = EditorClip.video(videoRef, range: EditorTimeRange(start: EditorTime(seconds: 2), duration: EditorTime(seconds: 2)),
                                    mediaDuration: videoInfo.duration, name: "Splash", hasAudio: false)
        slow.speed = 0.5
        slow.color.look = .warm
        var second = EditorClip.photo(photos[1], duration: EditorTime(seconds: 3), name: "Picnic")
        second.color.saturation = 1.2
        project.clips = [opening, photo, title, slow, second]

        var lower = EditorTitle(text: "Sam", style: .lowerThird)
        lower.subtitle = "Tahoe City"
        project.connect(EditorClip.titleClip(lower, duration: EditorTime(seconds: 3)), at: EditorTime(seconds: 0.5))
        var pip = EditorClip.photo(photos[2], duration: EditorTime(seconds: 3), name: "Picture in Picture")
        pip.transform.scale = 0.33
        pip.transform.positionX = 0.28
        pip.transform.positionY = -0.28
        pip.transform.fill = true
        project.connect(pip, at: EditorTime(seconds: 12))
        var tune = EditorAudioItem(role: .music, media: .projectFile(music), sourceRange: EditorTimeRange(start: .zero, duration: EditorTime(seconds: 16)),
                                   mediaDuration: EditorTime(seconds: 30), anchor: .absolute(.zero), duckUnderSpeech: true, name: "Sample Tone")
        tune.audio.volume = 0.5
        tune.audio.fadeOut = EditorTime(seconds: 2)
        project.addAudio(tune, at: .zero, anchored: false)
        project.addMarker(at: .zero, name: "Opening", kind: .chapter)
        project.addMarker(at: EditorTime(seconds: 6.5), name: "Check the color", kind: .toDo)
        project.captions.segments = [
            EditorCaption(anchor: project.anchor(at: EditorTime(seconds: 0.8), in: project.layout), duration: EditorTime(seconds: 2.2), text: "Here we go!"),
            EditorCaption(anchor: project.anchor(at: EditorTime(seconds: 9.5), in: project.layout), duration: EditorTime(seconds: 2), text: "Look at that splash.")
        ]
        project.captions.showInViewer = true
        try store.save(project)
        return project
    }

    private static func gradient(size: CGSize, top: UIColor, bottom: UIColor, index: Int) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            UIColor.white.withAlphaComponent(0.35).setFill()
            let radius = size.height * (0.12 + 0.05 * CGFloat(index))
            context.cgContext.fillEllipse(in: CGRect(x: size.width * 0.65, y: size.height * 0.2, width: radius * 2, height: radius * 2))
            UIColor.black.withAlphaComponent(0.25).setFill()
            context.cgContext.fill(CGRect(x: 0, y: size.height * 0.75, width: size.width, height: size.height * 0.25))
        }
        guard let data = image.pngData() else { throw EditorMediaError.unreadable("sample picture") }
        return data
    }

    private static func video(at url: URL, seconds: Int) async throws {
        try? FileManager.default.removeItem(at: url)
        let width = 640, height = 360, fps: Int32 = 15
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? EditorMediaError.unreadable("sample video") }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * Int(fps)) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer),
               let context = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
                let t = CGFloat(frame) / CGFloat(fps)
                context.setFillColor(UIColor(red: 0.1, green: 0.35, blue: 0.6, alpha: 1).cgColor)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.setFillColor(UIColor(red: 0.08, green: 0.25, blue: 0.4, alpha: 1).cgColor)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height / 3))
                context.setFillColor(UIColor.white.cgColor)
                let x = 40 + t * 80
                context.fill(CGRect(x: x, y: CGFloat(height) / 3 - 10, width: 90, height: 30))
                context.setFillColor(UIColor(red: 1, green: 0.85, blue: 0.4, alpha: 1).cgColor)
                context.fillEllipse(in: CGRect(x: 480, y: 230, width: 70, height: 70))
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: fps))
        }
        input.markAsFinished()
        await writer.finishWriting()
    }

    private static func tone(at url: URL, seconds: Double) throws {
        try? FileManager.default.removeItem(at: url)
        let rate = 44_100.0
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * rate)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = buffer.frameCapacity
        for index in 0..<Int(buffer.frameLength) {
            let t = Double(index) / rate
            let note = [220.0, 277.18, 329.63, 277.18][Int(t) % 4]
            channel[index] = Float(0.15 * sin(2 * .pi * note * t) * (0.6 + 0.4 * sin(2 * .pi * t)))
        }
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
    }
}

/// The editor with the sample project (screenshots only).
struct SampleVideoEditorHost: View {
    @State private var projectID: UUID?
    @State private var failure: String?

    /// `-SampleInteractive YES` only: the editor is presented over a base screen, so Close has
    /// somewhere to return to (and a test can see that it did).
    @State private var presented = false

    var body: some View {
        Group {
            if SampleMode.interactive {
                Text("Editor closed")
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                    .accessibilityIdentifier(presented ? "sample.editorOpen" : "sample.editorClosed")
                    .fullScreenCover(isPresented: Binding(get: { presented && projectID != nil }, set: { presented = $0 })) {
                        if let projectID { VideoEditorScreen(projectID: projectID, selectFirstClip: true) }
                    }
            } else if let projectID {
                VideoEditorScreen(projectID: projectID, selectFirstClip: true)
            } else {
                Text(failure ?? "Making the sample project…")
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
            }
        }
        .task {
            do {
                projectID = try await EditorSampleProject.make().id
                presented = SampleMode.interactive
            } catch {
                failure = "\(error)"
            }
        }
    }
}
