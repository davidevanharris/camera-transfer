import CryptoKit
import XCTest
@testable import CameraTransfer

final class ProvenanceCBORTests: XCTestCase {
    private func hex(_ text: String) -> [UInt8] {
        var bytes: [UInt8] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(index, offsetBy: 2)
            bytes.append(UInt8(text[index..<next], radix: 16)!)
            index = next
        }
        return bytes
    }

    private func decode(_ text: String) throws -> CBORValue {
        try CBORDecoder.decode(hex(text))
    }

    /// RFC 8949 Appendix A examples.
    func testSpecificationExamples() throws {
        XCTAssertEqual(try decode("00"), .unsigned(0))
        XCTAssertEqual(try decode("17"), .unsigned(23))
        XCTAssertEqual(try decode("1818"), .unsigned(24))
        XCTAssertEqual(try decode("1a000f4240"), .unsigned(1_000_000))
        XCTAssertEqual(try decode("1bffffffffffffffff"), .unsigned(UInt64.max))
        XCTAssertEqual(try decode("20").int, -1)
        XCTAssertEqual(try decode("3903e7").int, -1000)
        XCTAssertEqual(try decode("4401020304"), .bytes(Data([1, 2, 3, 4])))
        XCTAssertEqual(try decode("6449455446"), .text("IETF"))
        XCTAssertEqual(try decode("62c3bc"), .text("\u{00fc}"))
        XCTAssertEqual(try decode("8301820203820405"), .array([.unsigned(1), .array([.unsigned(2), .unsigned(3)]), .array([.unsigned(4), .unsigned(5)])]))
        let map = try decode("a26161016162820203")
        XCTAssertEqual(map["a"], .unsigned(1))
        XCTAssertEqual(map["b"]?.array?.count, 2)
        XCTAssertEqual(try decode("a201020304")[intKey: 3], .unsigned(4))
        XCTAssertEqual(try decode("f4"), .bool(false))
        XCTAssertEqual(try decode("f6"), .null)
        XCTAssertEqual(try decode("f7"), .undefined)
        XCTAssertEqual(try decode("f93c00"), .float(1.0))
        XCTAssertEqual(try decode("f97c00"), .float(.infinity))
        XCTAssertEqual(try decode("f90001"), .float(5.960464477539063e-8))
        XCTAssertEqual(try decode("fa47c35000"), .float(100_000.0))
        XCTAssertEqual(try decode("fb3ff199999999999a"), .float(1.1))
        XCTAssertEqual(try decode("c11a514b67b0"), .tagged(1, .unsigned(1_363_896_240)))
        XCTAssertEqual(try decode("d24101").untagged, .bytes(Data([1])))
    }

    func testIndefiniteLengths() throws {
        XCTAssertEqual(try decode("5f42010243030405ff"), .bytes(Data([1, 2, 3, 4, 5])))
        XCTAssertEqual(try decode("7f657374726561646d696e67ff"), .text("streaming"))
        XCTAssertEqual(try decode("9fff"), .array([]))
        XCTAssertEqual(try decode("9f018202039f0405ffff"),
                       .array([.unsigned(1), .array([.unsigned(2), .unsigned(3)]), .array([.unsigned(4), .unsigned(5)])]))
        let map = try decode("bf61610161629f0203ffff")
        XCTAssertEqual(map["a"], .unsigned(1))
        XCTAssertEqual(map["b"], .array([.unsigned(2), .unsigned(3)]))
    }

    func testMalformedInputIsRejected() {
        XCTAssertThrowsError(try decode("18")) { XCTAssertEqual($0 as? CBORError, .truncated) }
        // A byte string claiming 4 GB: refused before allocating.
        XCTAssertThrowsError(try decode("5affffffff00")) { XCTAssertEqual($0 as? CBORError, .truncated) }
        XCTAssertThrowsError(try decode("9bffffffffffffffff")) { XCTAssertEqual($0 as? CBORError, .truncated) }
        XCTAssertThrowsError(try decode("0001")) { XCTAssertEqual($0 as? CBORError, .trailingBytes) }
        XCTAssertThrowsError(try decode("62c328"))  // invalid UTF-8
        XCTAssertThrowsError(try decode("ff"))
        XCTAssertThrowsError(try decode("1c"))
        let deep = [UInt8](repeating: 0x81, count: 200) + [0x00]
        XCTAssertThrowsError(try CBORDecoder.decode(deep)) { XCTAssertEqual($0 as? CBORError, .tooDeep) }
    }

    func testEncoderRoundTrips() throws {
        for text in ["00", "17", "1818", "1903e8", "1a000f4240", "1b000000e8d4a51000", "20", "3903e7", "4401020304",
                     "6449455446", "8301820203820405", "a26161016162820203", "c11a514b67b0", "f5", "f6"] {
            let value = try decode(text)
            XCTAssertEqual([UInt8](CBOREncoder.encode(value)), hex(text), text)
        }
        XCTAssertEqual(CBORValue.integer(-7), .negative(6))
        XCTAssertEqual(CBORValue.integer(33), .unsigned(33))
        let double = CBORValue.float(1.5)
        XCTAssertEqual(try CBORDecoder.decode(CBOREncoder.encode(double)), double)
    }

    // MARK: DER

    func testCertificateFields() throws {
        let key = P256.Signing.PrivateKey()
        let der = C2PATestFactory.certificate(for: key, commonName: "Example Signer", organization: "Example Org", issuerName: "Example Root")
        let certificate = try ProvenanceCertificate.parse(der)
        XCTAssertEqual(certificate.subject.commonName, "Example Signer")
        XCTAssertEqual(certificate.subject.organization, "Example Org")
        XCTAssertEqual(certificate.issuer.displayName, "Example Root, Example Org")
        XCTAssertEqual(certificate.notBefore, ProvenanceDER.parseTime("260101000000Z", generalized: false))
        XCTAssertEqual(certificate.notAfter, ProvenanceDER.parseTime("361231235959Z", generalized: false))
        XCTAssertEqual(certificate.publicKeyAlgorithm, "1.2.840.10045.2.1")
        XCTAssertEqual(certificate.subjectPublicKeyInfo, key.publicKey.derRepresentation)
        XCTAssertEqual(certificate.serialHex, "0123")
        XCTAssertEqual(C2PAValidator.systemSubjectSummary(certificate), "Example Signer", "Security.framework reads the same certificate")
        XCTAssertThrowsError(try ProvenanceCertificate.parse(Data([0x30, 0x03, 0x02, 0x01, 0x01])))
    }

    func testTimes() {
        let utc = ProvenanceDER.parseTime("261201103000Z", generalized: false)
        let generalized = ProvenanceDER.parseTime("20261201103000.123Z", generalized: true)
        XCTAssertNotNil(utc)
        XCTAssertEqual(utc, generalized)
        XCTAssertEqual(ProvenanceDER.parseTime("990101000000Z", generalized: false).map(C2PATestFactory.formatDate), "1999-01-01T00:00:00Z")
        XCTAssertNil(ProvenanceDER.parseTime("2026120110Z", generalized: true))
        XCTAssertNil(ProvenanceDER.parseTime("20261201103000", generalized: true))
    }

    func testTimeStampTokenGenTime() {
        let token = C2PATestFactory.timeStampToken(genTime: "20261201103000Z")
        XCTAssertEqual(ProvenanceTimeStamp.statedTime(token).map(C2PATestFactory.formatDate), "2026-12-01T10:30:00Z")
        XCTAssertNil(ProvenanceTimeStamp.statedTime(Data([0x30, 0x00])))
        XCTAssertNil(ProvenanceTimeStamp.statedTime(Data([0x30, 0x80, 0x00, 0x00])))
    }

    func testOIDs() throws {
        let bytes = C2PATestFactory.oid("1.2.840.113549.1.9.16.1.4")
        let node = try ProvenanceDER.node(in: bytes, at: 0, limit: bytes.count)
        XCTAssertEqual(ProvenanceDER.oidString(bytes, node), "1.2.840.113549.1.9.16.1.4")
    }
}
