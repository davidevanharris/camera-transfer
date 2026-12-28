import XCTest
@testable import CameraTransfer

/// The privacy manifest ships in the app and declares exactly the required-reason APIs the app uses.
final class PrivacyManifestTests: XCTestCase {
    private static let repoRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func manifest(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func reasons(_ plist: [String: Any]) throws -> [String: Set<String>] {
        let types = try XCTUnwrap(plist["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        var result: [String: Set<String>] = [:]
        for entry in types {
            let type = try XCTUnwrap(entry["NSPrivacyAccessedAPIType"] as? String)
            result[type] = Set(try XCTUnwrap(entry["NSPrivacyAccessedAPITypeReasons"] as? [String]))
        }
        return result
    }

    func testTheAppBundleHasTheManifest() throws {
        let url = try XCTUnwrap(Bundle(for: FTPServer.self).url(forResource: "PrivacyInfo", withExtension: "xcprivacy"),
                                "PrivacyInfo.xcprivacy is not in the app bundle")
        let plist = try manifest(url)
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual((plist["NSPrivacyTrackingDomains"] as? [Any])?.count, 0)
        XCTAssertEqual((plist["NSPrivacyCollectedDataTypes"] as? [Any])?.count, 0, "nothing is collected by the developer")
        XCTAssertEqual(try reasons(plist), [
            "NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"],
            "NSPrivacyAccessedAPICategoryFileTimestamp": ["C617.1", "3B52.1"],
            "NSPrivacyAccessedAPICategoryDiskSpace": ["E174.1", "85F4.1", "7D9E.1"],
            "NSPrivacyAccessedAPICategorySystemBootTime": ["35F9.1", "3D61.1"]
        ])
    }

    func testTheWatchAppHasItsOwnManifest() throws {
        let plist = try manifest(Self.repoRoot.appendingPathComponent("CameraTransferWatch/PrivacyInfo.xcprivacy"))
        XCTAssertEqual(plist["NSPrivacyTracking"] as? Bool, false)
        XCTAssertEqual(try reasons(plist), ["NSPrivacyAccessedAPICategoryUserDefaults": ["CA92.1"]])
    }

    /// The app uses no API of the active-keyboards category, so it is not declared; this fails if one appears.
    func testUndeclaredCategoriesAreReallyUnused() throws {
        let app = Self.repoRoot.appendingPathComponent("CameraTransfer")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        var hits: [String] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            if text.contains("activeInputModes") { hits.append(url.lastPathComponent) }
        }
        XCTAssertEqual(hits, [])
    }
}
