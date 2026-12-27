import XCTest
import Network
@testable import CameraTransfer

final class NetworkPolicyTests: XCTestCase {
    func testAllowedHosts() {
        for host in ["127.0.0.1", "10.0.0.5", "172.16.0.1", "172.31.255.254", "192.168.0.1", "192.168.0.10",
                     "169.254.1.2", "::1", "fe80::1", "fe80::1%en0", "[::1]", "::ffff:192.168.0.1"] {
            XCTAssertNil(NetworkPolicy.check(host: host), host)
        }
    }

    func testRefusedHosts() {
        XCTAssertEqual(NetworkPolicy.check(host: "8.8.8.8"), .publicAddress("8.8.8.8"))
        for host in ["172.32.0.1", "172.15.0.1", "11.0.0.1", "192.169.0.1", "1.1.1.1", "2001:db8::1", "::ffff:8.8.8.8"] {
            XCTAssertEqual(NetworkPolicy.check(host: host), .publicAddress(host), host)
        }
        for host in ["localhost", "camera.local", "example.com", "192.168.0", "010.0.0.1", "192.168.0.256", "0x7f.0.0.1"] {
            XCTAssertEqual(NetworkPolicy.check(host: host), .notAnIPAddress(host), host)
        }
        XCTAssertEqual(NetworkPolicy.check(host: ""), .missingHost)
    }

    func testValidateURLThrowsBeforeConnecting() throws {
        XCTAssertNoThrow(try NetworkPolicy.validate(url: XCTUnwrap(URL(string: "http://192.168.0.1/v1/props"))))
        XCTAssertThrowsError(try NetworkPolicy.validate(url: XCTUnwrap(URL(string: "https://example.com/x"))))
        XCTAssertThrowsError(try NetworkPolicy.validate(url: XCTUnwrap(URL(string: "ftp://192.168.0.1/x"))))
        let before = NetworkPolicyLog.shared.lines.count
        XCTAssertThrowsError(try NetworkPolicy.validate(host: "8.8.4.4"))
        XCTAssertGreaterThan(NetworkPolicyLog.shared.lines.count, before, "refusals are logged")
    }

    func testCameraHTTPRefusesPublicHostsWithoutSending() async throws {
        let http = CameraHTTP(baseURL: try XCTUnwrap(URL(string: "http://93.184.216.34")))
        do {
            _ = try await http.get(try http.url(path: "/x"))
            XCTFail("expected the policy to refuse")
        } catch let violation as NetworkPolicy.Violation {
            XCTAssertEqual(violation, .publicAddress("93.184.216.34"))
        }
    }

    func testDJINetworkingGoesThroughTheGate() async throws {
        let defaultHost = try XCTUnwrap(URL(string: DJIPaths.defaultBaseURL)?.host)
        XCTAssertNil(NetworkPolicy.check(host: defaultHost), "the DJI camera address is local")
        XCTAssertThrowsError(try DJIUDPChannel(host: "8.8.8.8", port: 9004, log: { _ in }))
        XCTAssertThrowsError(try DJIUDPChannel(host: "camera.example", port: 9004, log: { _ in }))
        let poked = await DJIUDPChannel.tcpPoke(host: "1.1.1.1", port: 7001, payload: [0], log: { _ in })
        XCTAssertFalse(poked, "refused before connecting")

        let http = CameraHTTP(baseURL: try XCTUnwrap(URL(string: "http://93.184.216.34")))
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("offline-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("x.mp4")
        do {
            try await http.downloadResumable(from: try http.url(path: "/x"), to: destination, expectedSize: nil, progress: { _ in })
            XCTFail("expected the policy to refuse")
        } catch let violation as NetworkPolicy.Violation {
            XCTAssertEqual(violation, .publicAddress("93.184.216.34"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.deletingLastPathComponent().path),
                       "nothing created before the refusal")
        do {
            _ = try await http.head(try http.url(path: "/x"))
            XCTFail("expected the policy to refuse")
        } catch is NetworkPolicy.Violation {}
    }

    func testInboundPeers() {
        XCTAssertTrue(NetworkPolicy.isAllowedPeer(.hostPort(host: "192.168.0.20", port: 21)))
        XCTAssertTrue(NetworkPolicy.isAllowedPeer(.hostPort(host: "172.20.10.2", port: 21)))
        XCTAssertFalse(NetworkPolicy.isAllowedPeer(.hostPort(host: "8.8.8.8", port: 21)))
    }

    func testSessionConfiguration() {
        let config = LocalSession.configuration()
        XCTAssertFalse(config.allowsCellularAccess)
        XCTAssertFalse(config.waitsForConnectivity)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertNil(config.urlCache)
        XCTAssertNil(config.urlCredentialStorage)
    }
}

/// "The app cannot talk to the internet" as a property CI checks on every push: scans the app's own
/// Swift sources and Info.plist.
final class OfflineSourceScanTests: XCTestCase {
    private var appDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer", isDirectory: true)
    }

    private func sources() throws -> [(name: String, lines: [String])] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: appDirectory, includingPropertiesForKeys: nil))
        var result: [(String, [String])] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            result.append((url.lastPathComponent, text.components(separatedBy: "\n")))
        }
        return result
    }

    /// Reviewed exceptions: strings that look like URLs but are not connections.
    private let allowedURLHosts: Set<String> = []
    /// Documentation links may appear in comments only.
    private let commentOnlyHosts: Set<String> = ["developer.apple.com"]

    func testSourcesAreAvailable() throws {
        let files = try sources()
        XCTAssertGreaterThan(files.count, 20, "the app sources must be readable from the test (\(appDirectory.path))")
    }

    func testNoURLLiteralsExceptLocalIPAddresses() throws {
        let regex = try NSRegularExpression(pattern: #"https?://([A-Za-z0-9\.\-\[\]:%]*)"#)
        var problems: [String] = []
        for (name, lines) in try sources() {
            for (index, line) in lines.enumerated() {
                let range = NSRange(line.startIndex..., in: line)
                for match in regex.matches(in: line, range: range) {
                    guard let hostRange = Range(match.range(at: 1), in: line) else { continue }
                    var host = String(line[hostRange])
                    if host.isEmpty { continue }  // a bare "http://" prefix
                    // Strip a port.
                    if !host.hasPrefix("["), host.filter({ $0 == ":" }).count == 1, let colon = host.firstIndex(of: ":") {
                        host = String(host[..<colon])
                    }
                    if NetworkPolicy.check(host: host) == nil || allowedURLHosts.contains(host) { continue }
                    let isComment = line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                    if isComment && commentOnlyHosts.contains(host) { continue }
                    problems.append("\(name):\(index + 1): \(host)")
                }
            }
        }
        XCTAssertEqual(problems, [], "URL literals with non-local hosts")
    }

    func testNoForbiddenAPIs() throws {
        let forbidden = [
            "URLSession.shared", "WKWebView", "SFSafariViewController", "import WebKit", "import SafariServices",
            "import CloudKit", "CKContainer", "NSUbiquitous", "ubiquityIdentityToken", "forUbiquityContainerIdentifier",
            "import Firebase", "Crashlytics", "import Sentry", "import Amplitude", "import Mixpanel", "import AppCenter",
            "import MetricKit", "ASWebAuthenticationSession", "openURL(URL(string: \"http"
        ]
        // Owner-approved exception (2026-12-26): the optional results sync keeps its own small documents in
        // the owner's iCloud container. Only this one file may use these two calls; nothing else may.
        let approved: [String: Set<String>] = [
            "ubiquityIdentityToken": ["ResultsSyncICloudTransport.swift"],
            "forUbiquityContainerIdentifier": ["ResultsSyncICloudTransport.swift"]
        ]
        var problems: [String] = []
        for (name, lines) in try sources() {
            for (index, line) in lines.enumerated() {
                for token in forbidden where line.contains(token) && !(approved[token]?.contains(name) ?? false) {
                    problems.append("\(name):\(index + 1): \(token)")
                }
            }
        }
        XCTAssertEqual(problems, [])
    }

    func testURLSessionsAndConnectionsOnlyThroughTheGate() throws {
        // URLSession creation only in the factory; raw connections only in reviewed local-network code:
        // the FTP server (checks peers and active-mode targets with NetworkPolicy) and the DJI datalink
        // (UDP 9004 + TCP poke 7001 to the camera at 192.168.2.1; NetworkPolicy.validate(host:) and
        // LocalSession.localParameters before connecting). Listeners only in the FTP server.
        let rules: [(token: String, allowedFiles: Set<String>)] = [
            ("URLSession(", ["NetworkPolicy.swift"]),
            ("URLSession.init", ["NetworkPolicy.swift"]),
            ("NWConnection(", ["FTPServer.swift", "DJIDatalink.swift"]),
            ("NWListener(", ["FTPServer.swift"]),
            ("CFStreamCreatePairWithSocket", []),
            ("socket(AF_INET", []),
            ("NWBrowser(", []),
            ("URLSessionWebSocketTask", [])
        ]
        var problems: [String] = []
        for (name, lines) in try sources() {
            for (index, line) in lines.enumerated() {
                let code = line.components(separatedBy: "//").first ?? line
                for rule in rules where code.contains(rule.token) && !rule.allowedFiles.contains(name) {
                    problems.append("\(name):\(index + 1): \(rule.token)")
                }
            }
        }
        XCTAssertEqual(problems, [])
    }

    func testAppTransportSecurityAllowsOnlyLocalNetworking() throws {
        let url = appDirectory.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let ats = try XCTUnwrap(plist["NSAppTransportSecurity"] as? [String: Any])
        XCTAssertEqual(Set(ats.keys), ["NSAllowsLocalNetworking"])
        XCTAssertEqual(ats["NSAllowsLocalNetworking"] as? Bool, true)
    }
}
