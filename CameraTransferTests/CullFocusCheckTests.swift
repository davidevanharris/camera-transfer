import XCTest
import CoreGraphics
@testable import CameraTransfer

/// Focus Check verdicts and the movable box, and Compare 2's Linked Zoom modes.
final class CullFocusCheckTests: XCTestCase {
    private func inputs(_ relative: Double, rank: Int = 1, of count: Int = 14) -> CullFocusVerdict.Inputs {
        CullFocusVerdict.Inputs(subjectFound: true, relativeSharpness: relative, sharpnessRank: rank, burstSize: count)
    }

    func testSubjectVerdicts() {
        var sharp = CullFocusVerdict.subject(inputs(1))
        XCTAssertEqual(sharp.title, "Subject appears sharp")
        XCTAssertEqual(sharp.symbol, .sharp)
        XCTAssertEqual(sharp.evidence, "Appears sharpest of 14. No motion blur found.")
        XCTAssertEqual(sharp.source, "Checked on the JPEG at 100%.")
        XCTAssertEqual(CullFocusVerdict.subject(inputs(0.8, rank: 3)).title, "Subject appears slightly soft")
        XCTAssertEqual(CullFocusVerdict.subject(inputs(0.8, rank: 3)).evidence, "Appears 3rd sharpest of 14.")
        XCTAssertEqual(CullFocusVerdict.subject(inputs(0.5, rank: 9)).title, "Subject appears soft")
        var motion = inputs(0.95)
        motion.motionBlur = true
        XCTAssertEqual(CullFocusVerdict.subject(motion).title, "Motion blur found on the subject")
        var behind = inputs(0.6)
        behind.backgroundSharper = true
        XCTAssertEqual(CullFocusVerdict.subject(behind).title, "Focus appears to be behind the subject")
        var intended = inputs(1)
        intended.intendedBlur = true
        intended.motionBlur = true
        XCTAssertEqual(CullFocusVerdict.subject(intended).title, "Blur may be intended")
        var preview = inputs(1)
        preview.source = .preview
        sharp = CullFocusVerdict.subject(preview)
        XCTAssertTrue(sharp.source.contains("Less reliable"))
        XCTAssertEqual(CullFocusVerdict.subject(inputs(1, rank: 1, of: 1)).evidence, "No motion blur found.", "no rank for one photo")
    }

    func testEyeOnlyForConfirmedAnimals() {
        var person = inputs(1)
        person.eyeOpen = true
        XCTAssertEqual(CullFocusVerdict.subject(person).title, "Subject appears sharp")
        var animal = person
        animal.isAnimal = true
        XCTAssertEqual(CullFocusVerdict.subject(animal).title, "Eye appears sharp")
        // Nothing else names a body part.
        var cases: [CullFocusVerdict.Inputs] = [inputs(1), inputs(0.8), inputs(0.4)]
        var noSubject = inputs(1)
        noSubject.subjectFound = false
        cases.append(noSubject)
        for input in cases {
            let result = CullFocusVerdict.subject(input)
            let text = (result.title + " " + result.evidence).lowercased()
            for word in ["eye", "head", "face"] { XCTAssertFalse(text.contains(word), "\(text)") }
        }
    }

    func testNoSubjectChecksTheCentre() {
        var input = inputs(1)
        input.subjectFound = false
        let result = CullFocusVerdict.subject(input)
        XCTAssertEqual(result.title, "No subject found")
        XCTAssertEqual(result.symbol, .info)
        XCTAssertTrue(result.evidence.hasPrefix("Checked the centre instead. It appears sharp."))
    }

    func testAreaVerdictAndOrdinals() {
        XCTAssertEqual(CullFocusVerdict.area(ratio: 0.9, source: .raw).title, "This area appears sharp.")
        XCTAssertEqual(CullFocusVerdict.area(ratio: 0.5, source: .raw).title, "This area appears slightly soft.")
        XCTAssertEqual(CullFocusVerdict.area(ratio: 0.1, source: .raw).title, "This area appears soft.")
        XCTAssertEqual(CullFocusVerdict.area(ratio: 0.9, source: .raw).source, "Checked on the RAW at 100%.")
        XCTAssertEqual(["1st", "2nd", "3rd", "4th", "11th", "12th", "13th", "21st", "22nd", "103rd"],
                       [1, 2, 3, 4, 11, 12, 13, 21, 22, 103].map(CullFocusVerdict.ordinal))
        XCTAssertEqual(CullFocusVerdict.placeLabel(rank: 2), "2nd")
        XCTAssertNil(CullFocusVerdict.placeLabel(rank: 4))
    }

    func testBoxStaysInsideThePhoto() {
        let box = CullFocusVerdict.box(centre: (0.99, 0.01), pixels: 300, imageWidth: 3000, imageHeight: 2000)
        XCTAssertEqual(box.width, 0.1, accuracy: 1e-9)
        XCTAssertEqual(box.height, 0.15, accuracy: 1e-9)
        XCTAssertEqual(box.x, 0.9, accuracy: 1e-9)
        XCTAssertEqual(box.y, 0, accuracy: 1e-9)
        let centred = CullFocusVerdict.box(centre: (0.5, 0.5), pixels: 300, imageWidth: 3000, imageHeight: 2000)
        XCTAssertEqual(centred.midX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(centred.midY, 0.5, accuracy: 1e-9)
    }

    /// Left half: fine checkerboard (sharp). Right half: flat grey ramp (no detail).
    private func halfSharpImage() -> CGImage {
        let width = 800, height = 400
        var bytes = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                if x < width / 2 {
                    bytes[y * width + x] = ((x / 4 + y / 4) % 2 == 0) ? 40 : 215
                } else {
                    bytes[y * width + x] = UInt8(100 + (x - width / 2) / 8)
                }
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    func testMovedBoxComparesWithTheSharpestPart() throws {
        let image = halfSharpImage()
        let sharp = try XCTUnwrap(CullFocusArea.ratio(image: image, box: NormRect(x: 0.1, y: 0.3, width: 0.2, height: 0.4)))
        let flat = CullFocusArea.ratio(image: image, box: NormRect(x: 0.7, y: 0.3, width: 0.2, height: 0.4)) ?? 0
        XCTAssertGreaterThan(sharp, flat)
        XCTAssertGreaterThanOrEqual(sharp, 0.45, "the detailed half is close to the sharpest part")
        XCTAssertLessThan(flat, 0.45, "the plain half does not look sharp")
    }

    func testLinkedZoomModes() {
        XCTAssertEqual(CullLinkedZoom.available(subjectInBoth: true), [.samePosition, .followSubject, .off])
        XCTAssertEqual(CullLinkedZoom.available(subjectInBoth: false), [.samePosition, .off])
        XCTAssertEqual(CullLinkedZoom.capsule(.samePosition, scale: 2), "Linked Zoom \u{00B7} 200%")
        XCTAssertEqual(CullLinkedZoom.capsule(.followSubject, scale: nil), "Linked Zoom \u{00B7} Fit")
        XCTAssertEqual(CullLinkedZoom.capsule(.off, scale: 2), "Zoom Not Linked")
    }
}
