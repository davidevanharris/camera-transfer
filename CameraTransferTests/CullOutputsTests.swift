import XCTest
@testable import CameraTransfer

/// Texture-normalised subject sharpness, focus peaking and moving rejects aside.
final class CullOutputsTests: XCTestCase {
    typealias S = CullTestSupport

    // MARK: Texture-normalised sharpness

    /// A textured patch of `patch` px (box-blurred by `blur`) in the middle of a flat "sky" of 256 px.
    private func scene(patch: Int, blur: Int) -> LumaImage {
        let texture = S.discs(size: 256, count: 200)
        let blurred = blur > 0 ? S.boxBlur(texture, radius: blur) : texture
        var image = LumaImage(width: 256, height: 256, fill: 0.6)
        let origin = (256 - patch) / 2
        for y in 0..<patch {
            for x in 0..<patch {
                image[origin + x, origin + y] = blurred[x, y]
            }
        }
        return image
    }

    func testSkyAroundTheSubjectDoesNotDiluteDetail() {
        let smallSharp = FocusMeasure.measure(scene(patch: 80, blur: 0))
        let bigSoft = FocusMeasure.measure(scene(patch: 200, blur: 1))
        // The plain gradient measure prefers the soft frame because more of it is textured ...
        XCTAssertLessThan(smallSharp.sharpness, bigSoft.sharpness)
        // ... the texture-normalised one does not.
        XCTAssertGreaterThan(smallSharp.detail, 1.5 * bigSoft.detail)
    }

    func testDetailOrdersBlurAndIgnoresSubjectSize() {
        let values = [0, 1, 2, 4].map { FocusMeasure.measure(scene(patch: 200, blur: $0)).detail }
        for index in 1..<values.count {
            XCTAssertLessThan(values[index], values[index - 1], "blur \(index)")
        }
        let small = FocusMeasure.measure(scene(patch: 80, blur: 0)).detail
        let big = FocusMeasure.measure(scene(patch: 200, blur: 0)).detail
        XCTAssertEqual(small / big, 1, accuracy: 0.5, "same focus, different amount of texture")
    }

    func testDetailIsZeroWithoutStructure() {
        let flatNoise = S.addNoise(LumaImage(width: 256, height: 256, fill: 0.5), sigma: 0.04)
        XCTAssertEqual(FocusMeasure.measure(flatNoise).detail, 0)
        XCTAssertEqual(FocusMeasure.measure(LumaImage(width: 256, height: 256, fill: 0.5)).detail, 0)
        // Exposure does not matter.
        let sharp = scene(patch: 160, blur: 0)
        XCTAssertEqual(FocusMeasure.measure(S.scaled(sharp, by: 0.4)).detail, FocusMeasure.measure(sharp).detail, accuracy: 1e-3)
    }

    // MARK: Focus peaking

    func testPeakingMarksEdgesNotFlatAreasOrNoise() {
        let board = S.checkerboard(size: 64, square: 8)
        let mask = FocusPeaking.mask(board)
        XCTAssertGreaterThan(mask.reduce(0) { $0 + Int($1) }, 0)
        for y in 1..<63 {
            for x in 1..<63 where mask[y * 64 + x] != 0 {
                let nearVertical = (x % 8 == 0) || (x % 8 == 7)
                let nearHorizontal = (y % 8 == 0) || (y % 8 == 7)
                XCTAssertTrue(nearVertical || nearHorizontal, "(\(x), \(y)) is not at an edge")
            }
        }
        let noise = S.addNoise(LumaImage(width: 64, height: 64, fill: 0.5), sigma: 0.03)
        XCTAssertEqual(FocusPeaking.mask(noise).reduce(0) { $0 + Int($1) }, 0)
        XCTAssertEqual(FocusPeaking.mask(LumaImage(width: 64, height: 64, fill: 0.5)).reduce(0) { $0 + Int($1) }, 0)
    }

    func testPeakingOverlayImage() throws {
        var mask = [UInt8](repeating: 0, count: 16)
        mask[5] = 1
        let image = try XCTUnwrap(FocusPeaking.overlayImage(mask: mask, width: 4, height: 4))
        XCTAssertEqual(image.width, 4)
        XCTAssertEqual(image.height, 4)
        XCTAssertNil(FocusPeaking.overlayImage(mask: mask, width: 3, height: 3))
    }

    func testPercentile() {
        let values = (1...100).map { Float($0) }
        XCTAssertEqual(FocusPeaking.percentile(values, 0.9), 90, accuracy: 0.2)
        XCTAssertEqual(FocusPeaking.percentile([0, 0, 0], 0.5), 0)
    }

    // MARK: _Rejected

    private func makeCard() throws -> (root: URL, items: [CullItem]) {
        let root = S.temporaryDirectory()
        let folder = root.appendingPathComponent("DCIM/100TEST", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["P1.JPG", "P1.ORF", "P1.xmp", "P2.JPG"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        func ref(_ name: String, _ role: CullFileRole) -> CullFileRef {
            CullFileRef(url: folder.appendingPathComponent(name), relativePath: "DCIM/100TEST/" + name, role: role,
                        size: 1, modified: Date(timeIntervalSince1970: 0), id: CullContentID(rawValue: name))
        }
        let p1 = CullItem(id: CullContentID(rawValue: "P1.JPG"), name: "P1", files: [ref("P1.JPG", .jpeg), ref("P1.ORF", .raw)], captureDate: nil)
        let p2 = CullItem(id: CullContentID(rawValue: "P2.JPG"), name: "P2", files: [ref("P2.JPG", .jpeg)], captureDate: nil)
        return (root, [p1, p2])
    }

    func testRejectPaths() {
        XCTAssertEqual(CullRejectMover.destination(relativePath: "DCIM/100TEST/P1.JPG"), "_Rejected/DCIM/100TEST/P1.JPG")
        XCTAssertTrue(CullRejectMover.isInsideRejected(relativePath: "_Rejected/DCIM/P1.JPG"))
        XCTAssertFalse(CullRejectMover.isInsideRejected(relativePath: "DCIM/_Rejected.JPG"))
        let root = URL(fileURLWithPath: "/card")
        XCTAssertEqual(CullRejectMover.restorePlan(relativePaths: ["../x", "DCIM/P1.JPG"], root: root).map(\.to.path), ["/card/DCIM/P1.JPG"])
    }

    func testMoveRejectsAsideAndBack() throws {
        let (root, items) = try makeCard()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let moves = CullRejectMover.plan(items: [items[0]], root: root) { fm.fileExists(atPath: $0.path) }
        XCTAssertEqual(moves.count, 3, "JPEG, RAW and the existing sidecar")
        let outcome = CullRejectMover.perform(moves, root: root)
        XCTAssertEqual(outcome.moved, 3)
        XCTAssertEqual(outcome.failures, [])
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("_Rejected/DCIM/100TEST/P1.ORF").path))
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("DCIM/100TEST/P1.JPG").path))
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("DCIM/100TEST/P2.JPG").path), "others untouched")

        // Culling and the importer no longer see them.
        let scanned = try CardScanner.scan(root: root).files.map(\.relativePath)
        XCTAssertEqual(scanned, ["DCIM/100TEST/P2.JPG"])

        // Never overwrite.
        try Data("y".utf8).write(to: root.appendingPathComponent("DCIM/100TEST/P1.JPG"))
        let back = CullRejectMover.perform(CullRejectMover.restorePlan(relativePaths: CullRejectMover.rejectedFiles(root: root), root: root), root: root)
        XCTAssertEqual(back.moved, 2)
        XCTAssertEqual(back.failures.count, 1)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("DCIM/100TEST/P1.JPG"), encoding: .utf8), "y")
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("DCIM/100TEST/P1.ORF").path))
    }

    func testMoveRefusesPathsOutsideTheRoot() {
        let root = URL(fileURLWithPath: "/card")
        let outcome = CullRejectMover.perform([CullRejectMover.Move(from: URL(fileURLWithPath: "/elsewhere/P1.JPG"),
                                                                    to: URL(fileURLWithPath: "/card/_Rejected/P1.JPG"))], root: root)
        XCTAssertEqual(outcome.moved, 0)
        XCTAssertEqual(outcome.failures.count, 1)
    }
}
