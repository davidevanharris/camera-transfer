import XCTest
@testable import CameraTransfer

/// A stricter companion to `OfflineGuaranteeTests` (which stays as the owner wrote it), closing the gaps
/// the safety audit found (M6):
/// - every Swift file of every target folder is read (the app, the Live Activity extension, the shared
///   folder, and any new top-level folder), plus every bundled JSON file and Info.plist;
/// - comments are removed by a tokenizer that knows string literals, so `"http://…"` never hides the
///   rest of its line, and URLs built from pieces (`"ht" + "tps://"`) are put back together;
/// - network types are matched by name (`NWConnection.init(`, `let s: URLSession = .init(…)`, …);
/// - URL schemes other than http(s) are checked too (`ftp://`, `wss://`), and user info (`a@b`) is refused;
/// - PhotoKit `isNetworkAccessAllowed`, speech recognition, `openURL` / `UIApplication.open` / `Link`,
///   `contentsOf: URL(string:)`, geocoding and push are checked.
///
/// Every exception is in one of the lists below, each with the reason. An exception that no longer
/// matches anything fails the test, so the lists cannot go stale. Do not widen a rule to make it pass:
/// fix the code, or add an exact, commented entry.
final class OfflineGuaranteeExtraTests: XCTestCase {

    // MARK: - Allow-lists (every exception is here)

    /// Top-level folders that are not part of this app. Every other top-level folder with Swift files
    /// is scanned, so a new target folder is covered automatically.
    static let excludedTopLevelFolders: [String: String] = [
        "CameraTransferTests": "unit tests: they contain refused addresses on purpose",
        "weather-frog": "a separate app with its own project and workflows, not part of this bundle"
    ]

    /// URL-like text in Swift sources that is allowed although it is not a local camera address.
    /// Key: file name and the text the scanner reports (unknown parts shown as "…").
    static let allowedURLText: [(file: String, text: String, why: String)] = [
        // CameraHTTP.parseBaseURL adds a scheme to what the user typed and tests prefixes; the URL it
        // returns must pass NetworkPolicy.check (IP literal, local range) or it is refused.
        ("CameraClient.swift", "http://", "scheme prefix; result checked by NetworkPolicy"),
        ("CameraClient.swift", "https://", "scheme prefix; result checked by NetworkPolicy"),
        ("CameraClient.swift", "http://…", "\"http://\" + typed address; result checked by NetworkPolicy"),
        // XMP sidecars: RDF / XMP / Dublin Core / Lightroom namespace identifiers. They are names written
        // into the sidecar text; nothing is ever fetched from them.
        ("RatingsExport.swift", "http://", "XMP namespace identifier scheme (a name, never fetched)"),
        ("RatingsExport.swift", "www.w3.org/1999/02/22-rdf-syntax-ns#", "RDF namespace name"),
        ("RatingsExport.swift", "ns.adobe.com/xap/1.0/", "XMP namespace name"),
        ("RatingsExport.swift", "purl.org/dc/elements/1.1/", "Dublin Core namespace name"),
        ("RatingsExport.swift", "ns.adobe.com/lightroom/1.0/", "Lightroom namespace name")
    ]

    // Schemes with no host that may appear: see `ScannedSwiftFile.allowedEmptyHostSchemes`.

    /// URLs in bundled JSON, by file and key path (array levels left out).
    static let allowedJSONURLKeys: [(file: String, keyPath: String, why: String)] = [
        // Where each catalog fact comes from. Shown as text at most; never opened or fetched.
        ("CameraCatalog.json", "brands.sources.url", "provenance reference, never opened or fetched"),
        ("CameraCatalog.json", "brands.routes.source", "provenance reference, never opened or fetched"),
        ("CameraCatalog.json", "brands.models.source", "provenance reference, never opened or fetched"),
        ("CameraCatalog.json", "brands.routes.notes", "provenance reference, never opened or fetched"),
        // Firmware pages. The app never fetches them; CameraInfoViews offers one as a link that opens in
        // Safari when the user taps it (see `awaitingOwnerDecision`).
        ("FirmwareVersions.json", "products.pageURL", "maker's page, opened in Safari only on tap"),
        ("FirmwareVersions.json", "products.notesURL", "maker's page, opened in Safari only on tap"),
        ("FirmwareVersions.json", "products.userURL", "maker's page, opened in Safari only on tap"),
        ("FirmwareVersions.json", "products.hintNotesURL", "maker's page, opened in Safari only on tap"),
        ("FirmwareVersions.json", "products.downloadURL", "recorded for people; never fetched by the app"),
        // Camera guides: where each tip comes from. CameraGuideCards offers it as a link that opens in Safari
        // when the user taps it, https only (CameraGuideLink); the app never fetches it.
        ("CameraGuide-a7cr.json", "sources.url", "cited source, opened in Safari only on tap"),
        ("CameraGuide-gr-iv.json", "sources.url", "cited source, opened in Safari only on tap"),
        ("CameraGuide-om-3.json", "sources.url", "cited source, opened in Safari only on tap"),
        ("CameraGuide-om-5.json", "sources.url", "cited source, opened in Safari only on tap"),
        ("CameraGuide-osmo-action-6.json", "sources.url", "cited source, opened in Safari only on tap")
    ]

    /// Files allowed to use each network type, and why. Creating URLSessions is allowed only in the
    /// factory (`creationRule`).
    static let apiRules: [(name: String, pattern: String, allowedFiles: Set<String>, why: String)] = [
        ("URLSession", #"\bURLSession\b"#,
         ["NetworkPolicy.swift", "CameraClient.swift", "ResumableDownload.swift"],
         "the factory (LocalSession) and the two download delegates of its sessions"),
        ("NWConnection", #"\bNWConnection\b"#, ["FTPServer.swift", "DJIDatalink.swift"],
         "FTP server (peers checked) and the DJI datalink (NetworkPolicy.validate before connecting)"),
        ("NWListener", #"\bNWListener\b"#, ["FTPServer.swift"], "the Sony FTP receiver"),
        // NWPathMonitor only reads whether a network path exists (the share step says it is not offline).
        ("NWPathMonitor", #"\bNWPathMonitor\b"#, ["ShareFlow.swift"], "status read only"),
        ("Other Network.framework connections",
         #"\b(?:NWBrowser|NWConnectionGroup|NWMulticastGroup|NWEthernetChannel|NWProtocolQUIC)\b"#, [], ""),
        ("Web views and web sign-in",
         #"\b(?:WKWebView|SFSafariViewController|ASWebAuthenticationSession|SFAuthenticationSession)\b|\bimport\s+(?:WebKit|SafariServices|CFNetwork|AuthenticationServices)\b"#,
         [], ""),
        ("CFNetwork", #"\bCF(?:Stream|ReadStream|WriteStream|HTTP|Socket|Host|NetService|NetDiagnostic)\w*"#, [], ""),
        ("Socket tasks", #"\bURLSession(?:WebSocket|Stream)Task\b|\bwebSocketTask\b|\bstreamTask\b"#, [], ""),
        ("DNS and raw sockets", #"\b(?:getaddrinfo|gethostbyname\w*|DNSService\w+|socket\s*\(\s*(?:AF_INET|PF_INET))"#, [], ""),
        ("Remote data by URL string",
         #"\b(?:Data|String|NSData|NSString|NSDictionary|NSArray)\s*\(\s*contentsOf\s*:\s*URL\s*\(\s*string"#, [], ""),
        ("Online maps and geocoding", #"\b(?:CLGeocoder|MKMapSnapshotter|MKLocalSearch|MKDirections|MKMapView|import\s+MapKit)\b"#, [], ""),
        ("Push", #"\bregisterForRemoteNotifications\b|\bpushType\s*:\s*+(?!nil\b)"#, [], ""),
        ("Cloud and analytics", #"\b(?:CKContainer|NSUbiquitous\w*|ubiquityIdentityToken|import\s+(?:CloudKit|Firebase\w*|Sentry|MetricKit))\b"#,
         ["ResultsSyncICloudTransport.swift"], "owner-approved 2026-12-26: the optional results sync's documents in the owner's iCloud container")
    ]

    /// Creating a URLSession (any spelling) is allowed only in LocalSession's factory.
    static let creationRule = #"\bURLSession\s*(?:\.\s*init\s*)?\(|\bURLSession\s*\.\s*shared\b|\bURLSession[!?]?\s*=\s*\.\s*(?:init|shared)\b|\bURLSession\s*\.\s*init\b"#
    static let creationFiles: Set<String> = ["NetworkPolicy.swift"]

    /// `isNetworkAccessAllowed` set to something other than `false`: only these, each following the
    /// user's "Download from iCloud" setting (CullPreferences.allowICloudDownload / PhotoAccess).
    static let allowedNetworkAccessValues: [(file: String, value: String, why: String)] = [
        ("RawPairingExecutor.swift", "PhotoAccess.allowsICloudDownloads()", "the user's iCloud setting"),
        ("PhotoEditOriginal.swift", "PhotoAccess.allowsICloudDownloads()", "the user's iCloud setting (photo editor opening an original)"),
        ("CullPhotosSource.swift", "network", "PhotosImageRequest.request(network:); callers pass false or allowNetwork (CullPreferences.allowICloudDownload)"),
        ("BestOfDayVideoAnalysis.swift", "allowNetwork", "defaults to CullPreferences.allowICloudDownload()"),
        ("CullSharedAlbum.swift", "allowNetwork", "passed from the share flow's iCloud setting"),
        ("EditorMedia.swift", "allowNetwork", "defaults to CullPreferences.allowICloudDownload()")
    ]

    /// Opening a URL outside the app is allowed when the URL on that line is one of these.
    static let allowedOpenTargets = ["URL(string: UIApplication.openSettingsURLString)"]

    /// Hits the scanner found in existing code that are the owner's decision (not fixed here). Each is
    /// matched exactly; remove the entry when the code changes.
    static let awaitingOwnerDecision: [(file: String, line: String, why: String)] = [
        // The camera info screen opens the maker's firmware page (a URL from FirmwareVersions.json, https
        // only) in Safari when the user taps "Open … in Safari". The app itself fetches nothing.
        ("CameraInfoViews.swift", "Link(destination: url) {", "non-literal URL opened in Safari on tap"),
        // A camera guide's cited source (a URL from CameraGuide-*.json that passed CameraGuideLink: https, a
        // host, no user info) opens in Safari when the user taps it. The owner allowed these links.
        ("CameraGuideCards.swift", "Link(destination: url) {", "cited source opened in Safari on tap")
    ]

    // MARK: - Files

    static var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Top-level folders holding Swift files, minus the excluded ones.
    static func targetFolders() throws -> [URL] {
        let fm = FileManager.default
        let entries = try fm.contentsOfDirectory(at: repoRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        return entries.filter { url in
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                  excludedTopLevelFolders[url.lastPathComponent] == nil else { return false }
            return !files(in: url, extension: "swift").isEmpty
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func files(in folder: URL, extension ext: String) -> [URL] {
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator where url.pathExtension.lowercased() == ext {
            result.append(url)
        }
        return result.sorted { $0.path < $1.path }
    }

    private var sources: [ScannedSwiftFile] = []

    override func setUpWithError() throws {
        for folder in try Self.targetFolders() {
            for url in Self.files(in: folder, extension: "swift") {
                let text = try String(contentsOf: url, encoding: .utf8)
                sources.append(ScannedSwiftFile(name: url.lastPathComponent, text: text))
            }
        }
    }

    // MARK: - Coverage

    func testEveryTargetFolderIsScanned() throws {
        let scanned = Set(try Self.targetFolders().map(\.lastPathComponent))
        for required in ["CameraTransfer", "CameraTransferLiveActivity", "LiveActivityShared"] {
            XCTAssertTrue(scanned.contains(required), "\(required) must be scanned (\(Self.repoRoot.path))")
        }
        // Every source folder named in project.yml is scanned or explicitly excluded.
        let project = try String(contentsOf: Self.repoRoot.appendingPathComponent("project.yml"), encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #"^\s*-\s*path:\s*([^\s#]+)"#, options: [.anchorsMatchLines])
        let range = NSRange(project.startIndex..., in: project)
        let paths = regex.matches(in: project, range: range).compactMap { Range($0.range(at: 1), in: project).map { String(project[$0]) } }
        XCTAssertFalse(paths.isEmpty)
        for path in paths {
            let top = String(path.split(separator: "/").first ?? "")
            XCTAssertTrue(scanned.contains(top) || Self.excludedTopLevelFolders[top] != nil, "project.yml source \(path) is not scanned")
        }
        XCTAssertGreaterThan(sources.count, 300, "the sources must be readable from the test")
    }

    // MARK: - The tokenizer itself

    func testTokenizerKeepsCodeAfterURLLiteralsAndRemovesComments() {
        let file = ScannedSwiftFile(name: "T.swift", text: """
        let u = "http://192.168.0.1"; let s = URLSession(configuration: c) // URLSession in a comment
        /* block URLSession /* nested */ still comment */ let t = 1
        let raw = #"a "quoted" \\(not) http://example.com"#
        let i = "\\(NWConnection.init(host: h, port: p, using: .tcp)) x"
        """)
        XCTAssertTrue(file.code.contains("let s = URLSession(configuration: c)"))
        XCTAssertFalse(file.code.contains("in a comment"))
        XCTAssertFalse(file.code.contains("nested"))
        XCTAssertTrue(file.code.contains("let t = 1"))
        XCTAssertTrue(file.code.contains("NWConnection.init("), "code inside interpolations is scanned")
        XCTAssertEqual(file.literals.map(\.value), ["http://192.168.0.1", #"a "quoted" \(not) http://example.com"#, "\u{1} x"])
        XCTAssertEqual(file.codeLines.count, 4, "line breaks are kept")
    }

    func testURLChecksCatchTheAuditBypasses() {
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "http://192.168.0.1"), [])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "http://[::1]:8080/x"), [])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "http://192.168.0.1@example.com/x"), ["http://192.168.0.1@example.com"])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "wss://192.168.0.1/x"), ["wss://192.168.0.1"])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "ftp://10.0.0.1/x"), ["ftp://10.0.0.1"])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "https://example.com"), ["https://example.com"])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "www.example.org/a"), ["www.example.org/a"])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "photos-redirect://"), [])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "IMG_0001.JPG"), [])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "com.example.CameraTransfer"), [], "bundle identifiers are not hosts")
        let split = ScannedSwiftFile(name: "T.swift", text: #"let u = "ht" + "tps://" + "example.com/x""#)
        XCTAssertEqual(split.chainValues, ["https://example.com/x"])
        let built = ScannedSwiftFile(name: "T.swift", text: #"let u = "http" + ":" + "//" + host"#)
        XCTAssertEqual(built.chainValues, ["http://\u{1}"])
        XCTAssertEqual(ScannedSwiftFile.urlProblems(in: "http://\u{1}"), ["http://…"])
    }

    func testAPIRulesMatchEverySpelling() throws {
        let samples = [
            "let s: URLSession = .init(configuration: c)",
            "let s = URLSession.init(configuration: c)",
            "let s = URLSession(configuration: c)",
            "let s = URLSession.shared",
            "let s: URLSession = .shared"
        ]
        let creation = try NSRegularExpression(pattern: Self.creationRule)
        for sample in samples {
            XCTAssertNotNil(creation.firstMatch(in: sample, range: NSRange(sample.startIndex..., in: sample)), sample)
        }
        let nwRule = try XCTUnwrap(Self.apiRules.first(where: { $0.name == "NWConnection" }))
        let other = try NSRegularExpression(pattern: nwRule.pattern)
        let spelled = "let c = NWConnection.init(host: h, port: p, using: .tcp)"
        XCTAssertNotNil(other.firstMatch(in: spelled, range: NSRange(spelled.startIndex..., in: spelled)))
    }

    // MARK: - The app's code

    func testNoURLTextExceptLocalAddressesAndListedExceptions() {
        var problems: [String] = []
        var used = Set<String>()
        for file in sources {
            for value in file.literals.map(\.value) + file.chainValues {
                for problem in ScannedSwiftFile.urlProblems(in: value) {
                    if let entry = Self.allowedURLText.first(where: { $0.file == file.name && $0.text == problem }) {
                        used.insert(entry.file + "|" + entry.text)
                    } else {
                        problems.append("\(file.name): \(problem)")
                    }
                }
            }
        }
        XCTAssertEqual(problems, [], "URL text that is not a local camera address")
        let stale = Self.allowedURLText.filter { !used.contains($0.file + "|" + $0.text) }.map { "\($0.file): \($0.text)" }
        XCTAssertEqual(stale, [], "allow-list entries that no longer match anything: remove them")
    }

    func testNetworkTypesOnlyInReviewedFiles() throws {
        var problems: [String] = []
        for rule in Self.apiRules {
            let regex = try NSRegularExpression(pattern: rule.pattern)
            for file in sources where !rule.allowedFiles.contains(file.name) {
                for (index, line) in file.codeLines.enumerated()
                where regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    problems.append("\(file.name):\(index + 1): \(rule.name)")
                }
            }
        }
        let creation = try NSRegularExpression(pattern: Self.creationRule)
        for file in sources where !Self.creationFiles.contains(file.name) {
            for (index, line) in file.codeLines.enumerated()
            where creation.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                problems.append("\(file.name):\(index + 1): URLSession created outside LocalSession.make")
            }
        }
        XCTAssertEqual(problems, [])
    }

    func testPhotoKitNetworkAccessFollowsTheSetting() throws {
        let regex = try NSRegularExpression(pattern: #"\bisNetworkAccessAllowed\s*=\s*([^;\n]+)"#)
        var problems: [String] = []
        var used = Set<String>()
        for file in sources {
            for (index, line) in file.codeLines.enumerated() {
                for match in regex.matches(in: line, range: NSRange(line.startIndex..., in: line)) {
                    guard let range = Range(match.range(at: 1), in: line) else { continue }
                    let value = line[range].trimmingCharacters(in: .whitespaces)
                    if value == "false" { continue }
                    if let entry = Self.allowedNetworkAccessValues.first(where: { $0.file == file.name && $0.value == value }) {
                        used.insert(entry.file + "|" + entry.value)
                    } else {
                        problems.append("\(file.name):\(index + 1): isNetworkAccessAllowed = \(value)")
                    }
                }
            }
        }
        XCTAssertEqual(problems, [])
        let stale = Self.allowedNetworkAccessValues.filter { !used.contains($0.file + "|" + $0.value) }.map { "\($0.file): \($0.value)" }
        XCTAssertEqual(stale, [], "allow-list entries that no longer match anything: remove them")
    }

    func testSpeechRecognitionIsOnDeviceOnly() throws {
        let request = try NSRegularExpression(pattern: #"\bSF\w*RecognitionRequest\s*(?:\.\s*init\s*)?\("#)
        let onDevice = try NSRegularExpression(pattern: #"\brequiresOnDeviceRecognition\s*=\s*true\b"#)
        let offDevice = try NSRegularExpression(pattern: #"\brequiresOnDeviceRecognition\s*=\s*+(?!true\b|=)"#)
        var problems: [String] = []
        var requests = 0
        for file in sources {
            let lines = file.codeLines
            for (index, line) in lines.enumerated() {
                if offDevice.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    problems.append("\(file.name):\(index + 1): requiresOnDeviceRecognition not true")
                }
                guard request.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil else { continue }
                requests += 1
                let window = lines[index..<min(lines.count, index + 12)].joined(separator: "\n")
                if onDevice.firstMatch(in: window, range: NSRange(window.startIndex..., in: window)) == nil {
                    problems.append("\(file.name):\(index + 1): speech request without requiresOnDeviceRecognition = true")
                }
            }
        }
        XCTAssertEqual(problems, [])
        XCTAssertGreaterThan(requests, 0, "the speech requests must be found (scanner sanity)")
    }

    func testOpeningURLsOnlyForListedTargets() throws {
        let opener = try NSRegularExpression(pattern: #"\b(?:openURL|UIApplication\s*\.\s*shared\s*\.\s*open|Link)\s*\("#)
        let literalURL = try NSRegularExpression(pattern: #"URL\s*\(\s*string\s*:\s*\x{02}(\d+)\x{03}\s*\)"#)
        var problems: [String] = []
        var used = Set<String>()
        var openers = 0
        for file in sources {
            for (index, line) in file.codeLines.enumerated()
            where opener.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                openers += 1
                if Self.allowedOpenTargets.contains(where: { line.contains($0) }) { continue }
                // A literal URL on the same line with an allowed scheme and no problem.
                let literals = literalURL.matches(in: line, range: NSRange(line.startIndex..., in: line)).compactMap { match -> String? in
                    guard let range = Range(match.range(at: 1), in: line), let number = Int(line[range]),
                          number < file.literals.count else { return nil }
                    return file.literals[number].value
                }
                if !literals.isEmpty && literals.allSatisfy({ ScannedSwiftFile.urlProblems(in: $0).isEmpty && $0.contains("://") }) {
                    continue
                }
                let text = line.trimmingCharacters(in: .whitespaces)
                if let entry = Self.awaitingOwnerDecision.first(where: { $0.file == file.name && $0.line == text }) {
                    used.insert(entry.file + "|" + entry.line)
                    continue
                }
                problems.append("\(file.name):\(index + 1): \(text)")
            }
        }
        XCTAssertEqual(problems, [], "URLs opened outside the app must be literal and listed")
        let stale = Self.awaitingOwnerDecision.filter { !used.contains($0.file + "|" + $0.line) }.map { "\($0.file): \($0.line)" }
        XCTAssertEqual(stale, [], "owner-review entries that no longer match anything: remove them")
        XCTAssertGreaterThan(openers, 0, "the openers must be found (scanner sanity)")
    }

    // MARK: - Bundled data and plists

    func testBundledJSONHasNoUnlistedURLs() throws {
        var problems: [String] = []
        var used = Set<String>()
        var scannedFiles = 0
        for folder in try Self.targetFolders() {
            for url in Self.files(in: folder, extension: "json") {
                scannedFiles += 1
                let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url), options: [.fragmentsAllowed])
                for (keyPath, value) in Self.strings(in: object, path: []) where !ScannedSwiftFile.urlProblems(in: value).isEmpty {
                    let name = url.lastPathComponent
                    if let entry = Self.allowedJSONURLKeys.first(where: { $0.file == name && $0.keyPath == keyPath }) {
                        used.insert(entry.file + "|" + entry.keyPath)
                    } else {
                        problems.append("\(url.path.replacingOccurrences(of: Self.repoRoot.path + "/", with: "")) \(keyPath): \(value)")
                    }
                }
            }
        }
        XCTAssertGreaterThan(scannedFiles, 0)
        XCTAssertEqual(problems, [], "URLs in bundled JSON under keys that are not listed")
        let stale = Self.allowedJSONURLKeys.filter { !used.contains($0.file + "|" + $0.keyPath) }.map { "\($0.file): \($0.keyPath)" }
        XCTAssertEqual(stale, [], "allow-list entries that no longer match anything: remove them")
    }

    func testEveryInfoPlistAllowsOnlyLocalNetworking() throws {
        var checked = 0
        for folder in try Self.targetFolders() {
            for url in Self.files(in: folder, extension: "plist") where url.lastPathComponent == "Info.plist" {
                checked += 1
                let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
                guard let ats = plist["NSAppTransportSecurity"] as? [String: Any] else { continue }
                XCTAssertEqual(Set(ats.keys), ["NSAllowsLocalNetworking"], url.path)
                XCTAssertEqual(ats["NSAllowsLocalNetworking"] as? Bool, true, url.path)
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 2, "the app's and the extension's Info.plist")
    }

    static func strings(in object: Any, path: [String]) -> [(String, String)] {
        if let dictionary = object as? [String: Any] {
            return dictionary.flatMap { strings(in: $0.value, path: path + [$0.key]) }
        }
        if let array = object as? [Any] {
            return array.flatMap { strings(in: $0, path: path) }
        }
        if let string = object as? String {
            return [(path.joined(separator: "."), string)]
        }
        return []
    }
}

// MARK: - Tokenizer

/// A Swift file split into code (comments removed, each string literal replaced by
/// "\u{2}<index>\u{3}", line breaks kept) and its string literals (interpolations as "\u{1}").
struct ScannedSwiftFile {
    struct Literal: Equatable {
        let line: Int
        let value: String
    }

    let name: String
    let code: String
    let literals: [Literal]

    /// Schemes with no host that may appear: `photos-redirect://` opens Apple's Photos app.
    static let allowedEmptyHostSchemes: Set<String> = ["photos-redirect"]

    init(name: String, text: String) {
        var tokenizer = SwiftTokenizer(Array(text.unicodeScalars))
        code = tokenizer.scanCode(untilClosingParen: false)
        literals = tokenizer.literals
        self.name = name
    }

    var codeLines: [String] { code.components(separatedBy: "\n") }

    /// String concatenations (`"a" + b + "c"`) put back together; non-literal parts are "\u{1}".
    var chainValues: [String] {
        let operand = #"(?:\x{02}\d+\x{03}|[A-Za-z_][A-Za-z0-9_.]*(?:\(\))?)"#
        guard let regex = try? NSRegularExpression(pattern: operand + #"(?:\s*\+\s*"# + operand + ")+"),
              let literalRegex = try? NSRegularExpression(pattern: #"^\x{02}(\d+)\x{03}$"#) else { return [] }
        var values: [String] = []
        for match in regex.matches(in: code, range: NSRange(code.startIndex..., in: code)) {
            guard let range = Range(match.range, in: code) else { continue }
            let chain = String(code[range])
            guard chain.contains("\u{2}") else { continue }
            let parts = chain.components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            var value = ""
            for part in parts {
                if let literal = literalRegex.firstMatch(in: part, range: NSRange(part.startIndex..., in: part)),
                   let numberRange = Range(literal.range(at: 1), in: part), let number = Int(part[numberRange]),
                   number < literals.count {
                    value += literals[number].value
                } else {
                    value += "\u{1}"
                }
            }
            values.append(value)
        }
        return values
    }

    /// What is wrong with the URL-like text in `value` (empty when nothing): every "scheme://authority"
    /// that is not http(s) to a local IP literal (or an allowed empty-host scheme), any user info, and
    /// text that looks like a web host name. Unknown (computed) parts are shown as "…".
    static func urlProblems(in value: String) -> [String] {
        guard let urlRegex = try? NSRegularExpression(pattern: #"([A-Za-z][A-Za-z0-9+.\-]*)://([^/\s?#"]*)"#),
              let hostLike = try? NSRegularExpression(
                pattern: #"^(?:www\.)?[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.(?:com|org|net|io|dev|edu|gov)(?:[/:#?].*)?$"#)
        else { return ["scanner regex"] }
        var problems: [String] = []
        let matches = urlRegex.matches(in: value, range: NSRange(value.startIndex..., in: value))
        for match in matches {
            guard let schemeRange = Range(match.range(at: 1), in: value),
                  let authorityRange = Range(match.range(at: 2), in: value) else { continue }
            let scheme = value[schemeRange].lowercased()
            let authority = String(value[authorityRange])
            let shown = (scheme + "://" + authority).replacingOccurrences(of: "\u{1}", with: "…")
            if authority.contains("@") {
                problems.append(shown)
                continue
            }
            if authority.isEmpty && ScannedSwiftFile.allowedEmptyHostSchemes.contains(scheme) { continue }
            if (scheme == "http" || scheme == "https"), !authority.isEmpty, !authority.contains("\u{1}"),
               NetworkPolicy.check(host: hostWithoutPort(authority)) == nil {
                continue
            }
            problems.append(shown)
        }
        if matches.isEmpty, hostLike.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil {
            problems.append(value)
        }
        return problems
    }

    static func hostWithoutPort(_ authority: String) -> String {
        if authority.hasPrefix("["), let close = authority.firstIndex(of: "]") {
            return String(authority[...close])
        }
        if authority.filter({ $0 == ":" }).count == 1, let colon = authority.firstIndex(of: ":") {
            return String(authority[..<colon])
        }
        return authority
    }
}

private struct SwiftTokenizer {
    let s: [Unicode.Scalar]
    var i = 0
    var line = 1
    var literals: [ScannedSwiftFile.Literal] = []

    init(_ scalars: [Unicode.Scalar]) {
        s = scalars
    }

    func at(_ offset: Int, _ text: String) -> Bool {
        var k = offset
        for scalar in text.unicodeScalars {
            guard k < s.count, s[k] == scalar else { return false }
            k += 1
        }
        return true
    }

    /// Code until the end (or, inside an interpolation, until its closing parenthesis).
    mutating func scanCode(untilClosingParen: Bool) -> String {
        var out = String.UnicodeScalarView()
        var depth = 0
        while i < s.count {
            let c = s[i]
            if untilClosingParen {
                if c == "(" {
                    depth += 1
                } else if c == ")" {
                    if depth == 0 { i += 1; return String(out) }
                    depth -= 1
                }
            }
            if at(i, "//") {
                while i < s.count && s[i] != "\n" { i += 1 }
                continue
            }
            if at(i, "/*") {
                var nesting = 0
                while i < s.count {
                    if at(i, "/*") { nesting += 1; i += 2; continue }
                    if at(i, "*/") {
                        nesting -= 1
                        i += 2
                        if nesting == 0 { break }
                        continue
                    }
                    if s[i] == "\n" { out.append("\n"); line += 1 }
                    i += 1
                }
                continue
            }
            if c == "\"" || (c == "#" && startsRawString()) {
                let startLine = line
                let string = readString()
                literals.append(.init(line: startLine, value: string.value))
                out.append(contentsOf: "\u{2}\(literals.count - 1)\u{3}".unicodeScalars)
                if !string.interpolations.isEmpty {
                    out.append(contentsOf: " \u{4}\(string.interpolations)\u{4} ".unicodeScalars)
                }
                out.append(contentsOf: String(repeating: "\n", count: string.newlines).unicodeScalars)
                continue
            }
            if c == "\n" { line += 1 }
            out.append(c)
            i += 1
        }
        return String(out)
    }

    func startsRawString() -> Bool {
        var k = i
        while k < s.count && s[k] == "#" { k += 1 }
        return k > i && k < s.count && s[k] == "\""
    }

    /// At an opening delimiter (`"`, `"""`, `#"`, …). Returns the text, the code of its interpolations,
    /// and how many line breaks the literal's own text holds.
    mutating func readString() -> (value: String, interpolations: String, newlines: Int) {
        var hashes = 0
        while i < s.count && s[i] == "#" { hashes += 1; i += 1 }
        let multiline = at(i, "\"\"\"")
        i += multiline ? 3 : 1
        let closer = (multiline ? "\"\"\"" : "\"") + String(repeating: "#", count: hashes)
        let closerLength = closer.unicodeScalars.count
        let escape = "\\" + String(repeating: "#", count: hashes)
        let escapeLength = escape.unicodeScalars.count
        var value = String.UnicodeScalarView()
        var interpolations = ""
        var newlines = 0
        while i < s.count {
            if at(i, closer) {
                i += closerLength
                break
            }
            if at(i, escape) {
                let k = i + escapeLength
                if k < s.count && s[k] == "(" {
                    i = k + 1
                    // Line breaks inside the interpolation stay in its code.
                    interpolations += " " + scanCode(untilClosingParen: true) + " "
                    value.append("\u{1}")
                    continue
                }
                if k < s.count {
                    value.append(s[k])
                    if s[k] == "\n" { newlines += 1; line += 1 }
                }
                i = k + 1
                continue
            }
            if s[i] == "\n" {
                newlines += 1
                line += 1
                if !multiline { i += 1; break }  // unterminated: stop at the line end
            }
            value.append(s[i])
            i += 1
        }
        return (String(value), interpolations, newlines)
    }
}
