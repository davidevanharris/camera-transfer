import XCTest
import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
@testable import CameraTransfer

/// Tiny synthetic media for the video editor tests (no real footage; the repository is public). Videos have
/// no sound (the simulator's AAC encoder is slow); sound comes from separate LPCM WAV files.
enum VideoEditorTestMedia {
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("video-editor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A video whose frames are filled by `color(frameIndex)` (BGRA bytes), or a moving pattern when `pan` is set.
    static func video(at url: URL, width: Int = 128, height: Int = 96, fps: Int32 = 10, seconds: Double,
                      transform: CGAffineTransform = .identity, pan: (dx: Int, dy: Int)? = nil,
                      color: @escaping (Int) -> (UInt8, UInt8, UInt8) = { _ in (0, 0, 255) }) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 1, AVVideoAverageBitRateKey: 2_000_000]
        ])
        input.expectsMediaDataInRealTime = false
        input.transform = transform
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        let frames = Int((seconds * Double(fps)).rounded())
        for index in 0..<frames {
            // The first frame of a process can wait several seconds while the Simulator's software encoder
            // starts (more under load); appending before the input is ready raises an exception, so wait by
            // the clock, and stop with the writer's error if it failed.
            let deadline = Date().addingTimeInterval(60)
            while !input.isReadyForMoreMediaData {
                if writer.status == .failed || writer.status == .cancelled {
                    throw writer.error ?? NSError(domain: "VideoEditorTestMedia", code: 1)
                }
                guard Date() < deadline else {
                    throw NSError(domain: "VideoEditorTestMedia", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "the writer was not ready for frame \(index) within 60 s"])
                }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            guard let buffer = pixelBuffer(width: width, height: height, index: index, pan: pan, color: color) else { continue }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(frames), timescale: fps))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    }

    private static func pixelBuffer(width: Int, height: Int, index: Int, pan: (dx: Int, dy: Int)?,
                                    color: (Int) -> (UInt8, UInt8, UInt8)) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &buffer) == kCVReturnSuccess,
              let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let (r, g, b) = color(index)
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * rowBytes + x * 4
                if let pan {
                    let px = x + pan.dx * index, py = y + pan.dy * index
                    var hash = UInt32(truncatingIfNeeded: (px / 6) &* 374_761_393) &+ UInt32(truncatingIfNeeded: (py / 6) &* 668_265_263)
                    hash = (hash ^ (hash >> 13)) &* 1_274_126_177
                    let value: UInt8 = (hash >> 16) & 1 == 0 ? 50 : 210
                    pixels[offset] = value
                    pixels[offset + 1] = value
                    pixels[offset + 2] = value
                } else {
                    pixels[offset] = b
                    pixels[offset + 1] = g
                    pixels[offset + 2] = r
                }
                pixels[offset + 3] = 255
            }
        }
        return buffer
    }

    /// A mono 16-bit WAV with a sine (no encoder involved).
    static func tone(at url: URL, seconds: Double, frequency: Double = 997, amplitude: Double = 0.5, sampleRate: Double = 48_000) throws {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false))
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        let frames = AVAudioFrameCount(seconds * sampleRate)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let channel = try XCTUnwrap(buffer.floatChannelData?[0])
        for index in 0..<Int(frames) {
            channel[index] = Float(amplitude * sin(2 * Double.pi * frequency * Double(index) / sampleRate))
        }
        try file.write(from: buffer)
    }

    /// A PNG filled with one colour.
    static func png(at url: URL, width: Int = 64, height: Int = 48, red: CGFloat, green: CGFloat, blue: CGFloat) throws {
        let context = CIContext()
        let image = CIImage(color: CIColor(red: red, green: green, blue: blue)).cropped(to: CGRect(x: 0, y: 0, width: width, height: height))
        let cg = try XCTUnwrap(context.createCGImage(image, from: image.extent))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }

    /// RGBA of a pixel (x from the left, y from the top) of a CGImage, 0...255.
    static func pixel(_ image: CGImage, x: Int, y: Int) -> (r: Int, g: Int, b: Int, a: Int) {
        var data = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        // The context must only write while the buffer pointer is valid.
        let drawn = data.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
            return true
        }
        guard drawn else { return (0, 0, 0, 0) }
        return (Int(data[0]), Int(data[1]), Int(data[2]), Int(data[3]))
    }

    /// RGBA of a Core Image pixel (Core Image coordinates: y from the bottom).
    static func pixel(_ image: CIImage, x: CGFloat, y: CGFloat, context: CIContext = CIContext()) -> (r: Int, g: Int, b: Int, a: Int) {
        var data = [UInt8](repeating: 0, count: 4)
        data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            context.render(image, toBitmap: base, rowBytes: 4, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBA8,
                           colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }
        return (Int(data[0]), Int(data[1]), Int(data[2]), Int(data[3]))
    }

    static func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, size: CGSize = CGSize(width: 100, height: 100)) -> CIImage {
        CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(origin: .zero, size: size))
    }
}
