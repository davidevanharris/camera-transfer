import XCTest
import CoreVideo
import CoreML
@testable import CameraTransfer

/// Pixel and tensor reads on buffers whose rows are padded (bytes per row larger than width × bytes per pixel),
/// odd sizes, and multi-arrays with padded strides. Meant to be run under the Address Sanitizer too: any read past
/// a row or a buffer is reported there. Synthetic buffers only.
final class PixelBufferBoundsTests: XCTestCase {
    private func buffer(width: Int, height: Int, format: OSType, fill: (UnsafeMutableRawPointer, Int, Int, Int) -> Void) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, nil, &made) == kCVReturnSuccess, let made else { return nil }
        CVPixelBufferLockBaseAddress(made, [])
        if let base = CVPixelBufferGetBaseAddress(made) {
            fill(base, CVPixelBufferGetBytesPerRow(made), width, height)
        }
        CVPixelBufferUnlockBaseAddress(made, [])
        return made
    }

    func testLabelsFromPaddedEightBitBuffersOfOddSizes() throws {
        for (width, height) in [(1, 1), (3, 7), (17, 5), (63, 2), (65, 3)] {
            let made = try XCTUnwrap(buffer(width: width, height: height, format: kCVPixelFormatType_OneComponent8) { base, rowBytes, w, h in
                for y in 0..<h {
                    let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
                    for x in 0..<w { row[x] = UInt8((x + y) % 3) }
                }
            })
            let labels = try XCTUnwrap(PixelBufferReader.labels(made))
            XCTAssertEqual(labels.values.count, width * height)
            XCTAssertEqual(labels.values.last, UInt8((width - 1 + height - 1) % 3))
            _ = VisionFrameAnalyzer.instanceCandidates(labels, instances: IndexSet([1, 2]))
        }
    }

    func testLabelsFromPaddedFloatBuffersWithOddValues() throws {
        let made = try XCTUnwrap(buffer(width: 13, height: 4, format: kCVPixelFormatType_OneComponent32Float) { base, rowBytes, w, h in
            let odd: [Float] = [.nan, .infinity, -.infinity, -4, 300, 1.4, 2]
            for y in 0..<h {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: Float.self)
                for x in 0..<w { row[x] = odd[(x + y) % odd.count] }
            }
        })
        let labels = try XCTUnwrap(PixelBufferReader.labels(made))
        XCTAssertEqual(labels.values.count, 52)
        XCTAssertEqual(Array(labels.values.prefix(7)), [0, 0, 0, 0, 255, 1, 2])
    }

    func testUnexpectedPixelFormatGivesNoLabels() throws {
        let made = try XCTUnwrap(buffer(width: 9, height: 9, format: kCVPixelFormatType_32BGRA) { _, _, _, _ in })
        XCTAssertNil(PixelBufferReader.labels(made))
    }

    func testNormalisedTensorFromAPaddedBGRABuffer() throws {
        let width = 7, height = 3
        let made = try XCTUnwrap(buffer(width: width, height: height, format: kCVPixelFormatType_32BGRA) { base, rowBytes, w, h in
            for y in 0..<h {
                let row = base.advanced(by: y * rowBytes).assumingMemoryBound(to: UInt8.self)
                for x in 0..<w {
                    row[x * 4] = 0; row[x * 4 + 1] = 0; row[x * 4 + 2] = 255; row[x * 4 + 3] = 255
                }
            }
        })
        let tensor = try XCTUnwrap(DetectorInputRenderer.normalisedTensor(made, mean: [0, 0, 0], std: [1, 1, 1]))
        let values = DetectorTensor(tensor)
        XCTAssertEqual(values.shape, [1, 3, height, width])
        XCTAssertEqual(values.values.count, 3 * width * height)
        XCTAssertEqual(values.values[width * height - 1], 1, accuracy: 1e-6, "red plane, last pixel")
        XCTAssertEqual(values.values[3 * width * height - 1], 0, accuracy: 1e-6, "blue plane, last pixel")
        XCTAssertNil(DetectorInputRenderer.normalisedTensor(made, mean: [0, 0], std: [1, 1, 1]))
        XCTAssertNil(DetectorInputRenderer.normalisedTensor(made, mean: [0, 0, 0], std: [1, 0, 1]))
    }

    func testTensorFromAMultiArrayWithPaddedStrides() throws {
        // Shape 2 × 3, each row padded to 8 values.
        let storage = UnsafeMutablePointer<Float>.allocate(capacity: 16)
        defer { storage.deallocate() }
        for index in 0..<16 { storage[index] = -1 }
        for row in 0..<2 { for column in 0..<3 { storage[row * 8 + column] = Float(row * 10 + column) } }
        let array = try MLMultiArray(dataPointer: storage, shape: [2, 3], dataType: .float32, strides: [8, 1])
        let tensor = DetectorTensor(array)
        XCTAssertEqual(tensor.shape, [2, 3])
        XCTAssertEqual(tensor.values, [0, 1, 2, 10, 11, 12])
    }
}
