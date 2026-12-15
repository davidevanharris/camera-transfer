import XCTest
import Photos
import CoreLocation
import CryptoKit
import Darwin
@testable import CameraTransfer

/// Shared helpers of the QA deep tests (tools/qa-deep, workflow qa-deep.yml). The heavy tests run only
/// when the workflow sets QA_DEEP=1 (TEST_RUNNER_QA_DEEP); in the normal suite they are skipped.
/// Results print as `QA|<area>|<name>|key=value|...` lines that tools/qa-deep/summarize.py collects.
enum QA {
    static var enabled: Bool { ProcessInfo.processInfo.environment["QA_DEEP"] == "1" }

    static func requireDeep() throws {
        try XCTSkipUnless(enabled, "QA deep test: runs in the qa-deep workflow (QA_DEEP=1)")
    }

    /// Seconds of fuzzing per target (QA_FUZZ_SECONDS, default 20 in the workflow).
    static var fuzzSeconds: Double {
        Double(ProcessInfo.processInfo.environment["QA_FUZZ_SECONDS"] ?? "") ?? 20
    }

    static func emit(_ area: String, _ name: String, _ values: [(String, Any)]) {
        let parts = values.map { "\($0.0)=\($0.1)" }
        print((["QA", area, name] + parts).joined(separator: "|"))
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Physical footprint of this process in MB (what iOS counts against the app's memory limit).
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer -> kern_return_t in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { reboundPointer in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), reboundPointer, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    static func time<T>(_ body: () throws -> T) rethrows -> (T, Double) {
        let start = Date()
        let value = try body()
        return (value, Date().timeIntervalSince(start))
    }

    static func temporaryFolder(_ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qa-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Ratio of times divided by the ratio of sizes: about 1 for linear work, about 2 when doubling the
    /// size quadruples the time. Above 1.6 is flagged as superlinear.
    static func growth(sizes: [Double], seconds: [Double]) -> Double {
        guard sizes.count >= 2, let firstTime = seconds.first, let lastTime = seconds.last, firstTime > 0.0005,
              let firstSize = sizes.first, let lastSize = sizes.last, lastSize > firstSize else { return 1 }
        return log(lastTime / firstTime) / log(lastSize / firstSize)
    }
}

/// Fixed-seed generator (same as the deep fuzz tests), so failures reproduce.
struct QARandom: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The synthetic Photos library of the QA tests: 2,000 generated items in the simulator's library.
enum QALibrary {
    static let base = Date(timeIntervalSince1970: 1_767_225_600.25)   // 2026-01-01 00:00:00.25 UTC
    static let target = 2_000

    struct Seeded {
        var plain = 0, pairs = 0, videos = 0, favourites = 0, edited = 0, duplicates = 0, lookAlikes = 0, located = 0
        var seconds = 0.0
        var alreadyThere = false
        /// Photos refused something while seeding (the stage and the error), printed by the tests.
        var errors: [String] = []
    }

    final class IDs: @unchecked Sendable {
        var values: [String] = []
    }

    static var authorized: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized }

    static func count() -> Int {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        return PHAsset.fetchAssets(with: options).count
    }

    static func imageIDs(limit: Int = .max, location: Bool? = nil, favourite: Bool? = nil) -> [String] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var ids: [String] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, stop in
            if let location, (asset.location != nil) != location { return }
            if let favourite, asset.isFavorite != favourite { return }
            ids.append(asset.localIdentifier)
            if ids.count >= limit { stop.pointee = true }
        }
        return ids
    }

    /// Primary file names of every asset (uppercased), for the "nothing imported twice" checks.
    static func primaryNames() -> [String: Int] {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        var names: [String: Int] = [:]
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            let resources = PHAssetResource.assetResources(for: asset)
            let primary = resources.first { $0.type == .photo || $0.type == .video } ?? resources.first
            names[primary?.originalFilename.uppercased() ?? "?", default: 0] += 1
        }
        return names
    }

    private static func create(_ batch: [(data: Data, name: String, date: Date, raw: Data?, favourite: Bool, location: CLLocation?)]) async throws -> [String] {
        let ids = IDs()
        var rawFiles: [String: URL] = [:]
        let rawFolder = FileManager.default.temporaryDirectory.appendingPathComponent("qa-seed-raw-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rawFolder) }
        for item in batch {
            guard let raw = item.raw else { continue }
            try FileManager.default.createDirectory(at: rawFolder, withIntermediateDirectories: true)
            let url = rawFolder.appendingPathComponent((item.name as NSString).deletingPathExtension + ".DNG")
            try raw.write(to: url)
            rawFiles[item.name] = url
        }
        let rawFilesForChange = rawFiles
        try await PHPhotoLibrary.shared().performChanges {
            let rawFiles = rawFilesForChange
            for item in batch {
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = item.name
                request.addResource(with: .photo, data: item.data, options: options)
                if item.raw != nil, let rawURL = rawFiles[item.name] {
                    // From a file, as the importer adds RAWs (Photos refuses the DNG given as data: 3300).
                    let rawOptions = PHAssetResourceCreationOptions()
                    rawOptions.originalFilename = (item.name as NSString).deletingPathExtension + ".DNG"
                    request.addResource(with: .alternatePhoto, fileURL: rawURL, options: rawOptions)
                }
                request.creationDate = item.date
                request.isFavorite = item.favourite
                if let location = item.location { request.location = location }
                if let id = request.placeholderForCreatedAsset?.localIdentifier { ids.values.append(id) }
            }
        }
        return ids.values
    }

    /// Seeds the library once per simulator (QAS_ file names): plain JPEGs (some favourites, some with a
    /// location), RAW+JPEG pairs, videos, exact duplicates, look-alikes and edited items.
    static func seedIfNeeded() async throws -> Seeded {
        var seeded = Seeded()
        // Once per simulator (each workflow run starts with a new one); never seeded twice.
        if UserDefaults.standard.bool(forKey: "QALibrarySeeded") {
            seeded.alreadyThere = true
            return seeded
        }
        let start = Date()
        typealias Item = (data: Data, name: String, date: Date, raw: Data?, favourite: Bool, location: CLLocation?)
        var plainIDs: [String] = []
        /// Adds a batch; if Photos refuses it, adds its items one by one (and records why).
        func add(_ stage: String, _ batch: [Item]) async -> [String] {
            guard !batch.isEmpty else { return [] }
            do {
                return try await create(batch)
            } catch {
                seeded.errors.append("\(stage) batch of \(batch.count): \(error)")
                var ids: [String] = []
                var failedInARow = 0
                for item in batch where failedInARow < 3 {
                    do {
                        ids += try await create([item])
                        failedInARow = 0
                    } catch {
                        failedInARow += 1
                        if seeded.errors.count < 30 { seeded.errors.append("\(stage) \(item.name): \(error)") }
                    }
                }
                return ids
            }
        }
        var batch: [Item] = []
        let plainCount = 1_620
        for index in 0..<plainCount {
            // Shots 40 s apart, in runs of a day; a fraction of a second on purpose (exact time restore).
            let date = base.addingTimeInterval(Double(index / 200) * 86_400 + Double(index % 200) * 40)
            let favourite = index % 16 == 0
            let location: CLLocation? = index % 5 == 0 ? CLLocation(latitude: 45 + Double(index) * 0.0001, longitude: 7) : nil
            batch.append((DeepTestMedia.jpeg(index: index, date: date, width: 160, height: 120), String(format: "QAS_%05d.JPG", index),
                          date, nil, favourite, location))
            if batch.count >= 60 || index == plainCount - 1 {
                let created = await add("plain", batch)
                plainIDs += created
                if created.count == batch.count {
                    seeded.plain += batch.count
                    seeded.favourites += batch.filter(\.favourite).count
                    seeded.located += batch.filter { $0.location != nil }.count
                }
                batch.removeAll()
            }
        }
        // RAW+JPEG pairs (the RAW as the alternate resource, as the importer adds them).
        for index in 0..<200 {
            let date = base.addingTimeInterval(20 * 86_400 + Double(index) * 30)
            batch.append((DeepTestMedia.jpeg(index: 5_000 + index, date: date, width: 160, height: 120), String(format: "QAP_%05d.JPG", index),
                          date, DeepTestMedia.dng(index: 5_000 + index, date: date), false, nil))
            if batch.count >= 40 {
                seeded.pairs += await add("pairs", batch).count
                batch.removeAll()
            }
        }
        seeded.pairs += await add("pairs", batch).count
        batch.removeAll()
        // Exact duplicates (same bytes, same time) and look-alikes (same picture, other size, 2 s later).
        for index in 0..<60 {
            let date = base.addingTimeInterval(Double(index / 200) * 86_400 + Double(index % 200) * 40)
            batch.append((DeepTestMedia.jpeg(index: index, date: date, width: 160, height: 120), String(format: "QAD_%05d.JPG", index),
                          date, nil, false, nil))
        }
        seeded.duplicates = await add("duplicates", batch).count
        batch.removeAll()
        for index in 60..<120 {
            let date = base.addingTimeInterval(Double(index / 200) * 86_400 + Double(index % 200) * 40 + 2)
            batch.append((DeepTestMedia.jpeg(index: index, date: date, width: 150, height: 112), String(format: "QAL_%05d.JPG", index),
                          date, nil, false, nil))
        }
        seeded.lookAlikes = await add("lookAlikes", batch).count
        batch.removeAll()
        // Videos.
        if let folder = try? QA.temporaryFolder("seed-videos") {
            defer { try? FileManager.default.removeItem(at: folder) }
            for index in 0..<40 {
                let url = folder.appendingPathComponent(String(format: "QAV_%05d.MOV", index))
                let date = base.addingTimeInterval(30 * 86_400 + Double(index) * 90)
                guard await DeepTestMedia.writeMovie(to: url, index: index, date: date) else {
                    if seeded.errors.count < 30 { seeded.errors.append("video \(index): could not be written") }
                    continue
                }
                do {
                    try await PHPhotoLibrary.shared().performChanges {
                        let request = PHAssetCreationRequest.forAsset()
                        let options = PHAssetResourceCreationOptions()
                        options.originalFilename = url.lastPathComponent
                        request.addResource(with: .video, fileURL: url, options: options)
                        request.creationDate = date
                    }
                    seeded.videos += 1
                } catch {
                    if seeded.errors.count < 30 { seeded.errors.append("video \(index): \(error)") }
                    do {
                        try await PHPhotoLibrary.shared().performChanges {
                            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)?.creationDate = date
                        }
                        seeded.videos += 1
                    } catch {
                        if seeded.errors.count < 30 { seeded.errors.append("video \(index) (second way): \(error)") }
                    }
                }
            }
        }
        // Edited items: a rendered version and adjustment data, the original kept.
        for id in plainIDs.prefix(20) {
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { continue }
            do {
                if try await edit(asset) { seeded.edited += 1 }
            } catch {
                if seeded.errors.count < 30 { seeded.errors.append("edit: \(error)") }
            }
        }
        seeded.seconds = Date().timeIntervalSince(start)
        UserDefaults.standard.set(true, forKey: "QALibrarySeeded")
        for error in seeded.errors { print("QA|photos|seedError|\(error.replacingOccurrences(of: "\n", with: " ").prefix(400))") }
        return seeded
    }

    /// Edits one asset the way a photo editor saves to the original: rendered JPEG plus adjustment data.
    static func edit(_ asset: PHAsset) async throws -> Bool {
        let input: PHContentEditingInput? = await withCheckedContinuation { continuation in
            let options = PHContentEditingInputRequestOptions()
            options.isNetworkAccessAllowed = false
            asset.requestContentEditingInput(with: options) { input, _ in continuation.resume(returning: input) }
        }
        guard let input else { return false }
        let output = PHContentEditingOutput(contentEditingInput: input)
        output.adjustmentData = PHAdjustmentData(formatIdentifier: "com.example.qa-deep", formatVersion: "1", data: Data("qa".utf8))
        let rendered = DeepTestMedia.jpeg(index: 7_777, date: asset.creationDate ?? base, width: 160, height: 120)
        try rendered.write(to: output.renderedContentURL)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for: asset).contentEditingOutput = output
        }
        return true
    }

    /// SHA-256 of an asset resource's bytes (the original when `original` is true, else the current one).
    static func resourceHash(_ asset: PHAsset, original: Bool) async -> String? {
        let resources = PHAssetResource.assetResources(for: asset)
        let wanted: [PHAssetResourceType] = original ? [.photo] : [.fullSizePhoto, .photo]
        guard let resource = wanted.lazy.compactMap({ type in resources.first { $0.type == type } }).first else { return nil }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = false
        final class Collector: @unchecked Sendable { var data = Data() }
        let collector = Collector()
        let ok: Bool = await withCheckedContinuation { continuation in
            PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { chunk in
                collector.data.append(chunk)
            }, completionHandler: { error in
                continuation.resume(returning: error == nil)
            })
        }
        return ok ? QA.sha256(collector.data) : nil
    }
}
