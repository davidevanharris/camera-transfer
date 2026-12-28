import XCTest
import AVFoundation
import CoreGraphics
@testable import CameraTransfer

/// Stabilisation registers frames at 640 px instead of the video's own size (4K frames were read and compared at
/// full size before), and the camera moves it finds are the same within a small tolerance. Synthetic video only.
final class EditorStabilizerScaleTests: XCTestCase {

    func testRegistrationSizeIsSmallEvenAndNeverLarger() {
        XCTAssertEqual(EditorStabilizer.registrationSize(for: CGSize(width: 3840, height: 2160)), CGSize(width: 640, height: 360))
        XCTAssertEqual(EditorStabilizer.registrationSize(for: CGSize(width: 2160, height: 3840)), CGSize(width: 360, height: 640))
        XCTAssertEqual(EditorStabilizer.registrationSize(for: CGSize(width: 7680, height: 4320)), CGSize(width: 640, height: 360))
        XCTAssertEqual(EditorStabilizer.registrationSize(for: CGSize(width: 480, height: 270)), CGSize(width: 480, height: 270),
                       "a small video is read as it is")
        XCTAssertNil(EditorStabilizer.registrationSize(for: CGSize(width: 0, height: 100)))
        XCTAssertNil(EditorStabilizer.registrationSize(for: CGSize(width: CGFloat.nan, height: 100)))
        XCTAssertNil(EditorStabilizer.registrationSize(for: CGSize(width: CGFloat.infinity, height: 100)))
        let sliver = EditorStabilizer.registrationSize(for: CGSize(width: 100_000, height: 1))
        XCTAssertEqual(sliver?.width, 640)
        XCTAssertEqual(sliver?.height, 2)
    }

    /// A 4K clip whose picture moves 48 px to the right each frame: the reduced registration finds the same move as
    /// the full-size one, within 0.2 % of the frame width.
    func testFourKClipIsRegisteredSmallWithTheSameMoves() async throws {
        let folder = CullTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("pan.mov")
        let shift = 48
        try await ShiftingVideo.write(to: url, width: 3840, height: 2160, frames: 6, shift: shift)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let range = EditorTimeRange(start: .zero, duration: EditorTime(seconds: duration.seconds))

        let small = try await EditorStabilizer.frameMoves(asset, range: range)
        XCTAssertEqual(small.registeredAt, CGSize(width: 640, height: 360))
        let full = try await EditorStabilizer.frameMoves(asset, range: range, longEdge: nil)
        XCTAssertEqual(full.registeredAt, CGSize(width: 3840, height: 2160))

        XCTAssertGreaterThanOrEqual(small.moves.moves.count, 5)
        XCTAssertEqual(small.moves.moves.count, full.moves.moves.count)
        let expected = Double(shift) / 3840
        for (index, (a, b)) in zip(small.moves.moves, full.moves.moves).enumerated().dropFirst() {
            XCTAssertEqual(abs(a.x), expected, accuracy: 0.002, "frame \(index) reduced")
            XCTAssertEqual(a.x, b.x, accuracy: 0.002, "frame \(index): reduced and full size agree")
            XCTAssertEqual(a.y, b.y, accuracy: 0.002, "frame \(index)")
        }
    }
}

/// A short H.264 clip of a noise picture that moves `shift` px to the right each frame, 10 frames a second.
enum ShiftingVideo {
    static func write(to url: URL, width: Int, height: Int, frames: Int, shift: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        // Coarse noise (16 px blocks), so the picture has detail at the reduced size too.
        guard let tile = noiseTile(side: 256, seed: 5) else { throw CocoaError(.fileWriteUnknown) }
        for frame in 0..<frames {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 10_000_000) }
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let buffer = made else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            context?.interpolationQuality = .none
            context?.draw(tile, in: CGRect(x: frame * shift, y: 0, width: 4096, height: 4096), byTiling: true)
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
