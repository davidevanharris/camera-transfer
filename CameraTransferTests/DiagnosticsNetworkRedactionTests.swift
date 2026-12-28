import XCTest
@testable import CameraTransfer

/// The shared diagnostics file holds no IP addresses, host names or network names (synthetic samples only).
final class DiagnosticsNetworkRedactionTests: XCTestCase {
    private func redacted(_ text: String) -> String { DiagnosticsRedactor.redact(text) }

    func testIPv4AddressesAreRemoved() {
        let out = redacted("Camera connected from 192.168.0.10. Data from 10.5.5.9:8080, gateway 172.20.10.1; peer 169.254.3.7")
        for secret in ["192.168", "10.5.5.9", "8080", "172.20", "169.254"] {
            XCTAssertFalse(out.contains(secret), "\(secret) in \(out)")
        }
        XCTAssertTrue(out.hasPrefix("Camera connected from <IP address>."), out)
    }

    func testIPv6AddressesAreRemoved() {
        let samples = ["fe80::1c2b:3a4d:5e6f:7a8b%en0", "2001:db8:85a3:0:0:8a2e:370:7334", "[::1]:2121", "::ffff:192.168.0.20",
                       "2001:db8::42"]
        for sample in samples {
            let out = redacted("Listening on \(sample) now")
            XCTAssertTrue(out.contains("<IP address>"), "\(sample) → \(out)")
            for piece in ["fe80", "2001", "db8", "ffff", "192.168", "7334"] {
                XCTAssertFalse(out.contains(piece), "\(piece) in \(out)")
            }
        }
    }

    func testHostAndNetworkNamesAreRemoved() {
        let out = redacted("""
        Resolved Studio-Mac-mini.local and nas.home.arpa; printer.lan; node7.tail0a1b2c.ts.net
        host: kitchen-router, hostname=build-box-01, router: fritz.box
        Joined DIRECT-Ab12:ILCE-7CM2 then cams.example.org
        """)
        for secret in ["Studio-Mac", "nas.home", "printer", "node7", "tail0a1b2c", "kitchen-router", "build-box-01",
                       "fritz", "Ab12", "ILCE-7CM2", "cams.example"] {
            XCTAssertFalse(out.contains(secret), "\(secret) in \(out)")
        }
    }

    func testOrdinaryLinesAreLeftAlone() {
        for line in ["Imported 12 of 40 at 2026-12-26T09:12:00Z, 62 MB/s, iOS 26.2, iPhone17,1",
                     "Bluetooth A4:C1:38:9F:22:10 battery 80%",
                     "CameraTransfer.FTPServer queue, Info.plist read, clip …0042.MOV",
                     "Exposure 1/250 s at f/2.8, version 3.1"] {
            let out = redacted(line)
            XCTAssertFalse(out.contains("<IP address>") || out.contains("<host>"), "\(line) → \(out)")
        }
    }

    func testTheExportRemovesAddresses() {
        let facts = DiagnosticsDeviceFacts(modelIdentifier: "iPhone17,1", osVersion: "26.2", appVersion: "2.8 (431)",
                                           freeDiskBytes: nil, physicalMemoryBytes: 8_000_000_000, availableMemoryMB: nil,
                                           thermal: "nominal", lowPower: false)
        let text = DiagnosticsExport.text(facts: facts, sharedAt: Date(timeIntervalSince1970: 1_790_000_000), endings: [],
                                          importLog: ["2026-12-26T09:00:00Z  Receiver: camera at 192.168.0.31 on Studio-Mac.local"],
                                          cullLog: [], context: RedactionContext())
        XCTAssertFalse(text.contains("192.168.0.31"))
        XCTAssertFalse(text.contains("Studio-Mac"))
    }
}
