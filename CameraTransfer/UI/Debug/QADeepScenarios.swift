#if DEBUG
import Foundation
import Photos
import CoreLocation
import AVFoundation
import UIKit
import CryptoKit

// QA deep tests (Debug builds only, launch argument `-DeepTest qa-<name>`): kill-and-relaunch
// scenarios for the flows added on 2026-12-15 and the Last Look delete confirmation. Driven by
// tools/qa-deep/interrupt.sh and CameraTransferUITests/QASmokeUITests.swift. Generated media only;
// every Photos change here is made to synthetic assets the tests created. Nothing is deleted from
// Photos except by `qa-lastlook`, and only its own four assets, and only through iOS's confirmation.
//
// Each scenario writes `Results/qa-phase-<name>.txt` ("working" once the change under test has
// started, so the shell can end the app inside it) and, when it finishes, the usual
// `result-<label>.json`. A second launch with `-QAVerify YES` checks what the first one left behind.

@MainActor
enum QADeepScenarios {
    static func run(_ name: String, update: @escaping (String) -> Void) async -> [String: Any] {
        PhotoAccess.setMode(.fullLibrary)
        let verify = DeepTest.value("QAVerify") == "YES"
        var result: [String: Any] = ["scenario": name, "verify": verify,
                                     "photosAccess": DeepPhotos.authorization]
        let started = Date()
        switch name {
        case "qa-index": result.merge(await index(verify: verify, update: update)) { $1 }
        case "qa-albumadd": result.merge(await albumAdd(verify: verify, update: update)) { $1 }
        case "qa-timeshift": result.merge(await timeShift(verify: verify, update: update)) { $1 }
        case "qa-location": result.merge(await location(verify: verify, update: update)) { $1 }
        case "qa-export": result.merge(await export(verify: verify, update: update)) { $1 }
        case "qa-lastlook": result.merge(await lastLook(update: update)) { $1 }
        default: result["error"] = "unknown QA scenario \(name)"
        }
        result["qaSeconds"] = Date().timeIntervalSince(started)
        return result
    }

    // MARK: Helpers

    static func phase(_ name: String, _ text: String) {
        try? FileManager.default.createDirectory(at: DeepTest.resultsRoot, withIntermediateDirectories: true)
        let url = DeepTest.resultsRoot.appendingPathComponent("qa-phase-\(name).txt")
        try? Data((text + "\n").utf8).write(to: url, options: .atomic)
        DeepTest.log("qa \(name) phase \(text)")
    }

    static func stateURL(_ name: String) -> URL {
        DeepTest.resultsRoot.appendingPathComponent("qa-state-\(name).json")
    }

    static func saveState(_ name: String, _ object: [String: Any]) {
        try? FileManager.default.createDirectory(at: DeepTest.resultsRoot, withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) {
            try? data.write(to: stateURL(name), options: .atomic)
        }
    }

    static func loadState(_ name: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: stateURL(name)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Image assets in the library (oldest first), at most `limit`.
    static func imageAssets(limit: Int, needsLocation: Bool? = nil) -> [PHAsset] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, stop in
            if let needsLocation, (asset.location != nil) != needsLocation { return }
            assets.append(asset)
            if assets.count >= limit { stop.pointee = true }
        }
        return assets
    }

    static func check(_ checks: inout [[String: Any]], _ name: String, _ ok: Bool, _ detail: String) {
        checks.append(["name": name, "ok": ok, "detail": detail])
        DeepTest.log("qa check \(ok ? "ok" : "FAILED") \(name): \(detail)")
    }

    // MARK: Library Tools indexing, ended while it runs

    static func index(verify: Bool, update: @escaping (String) -> Void) async -> [String: Any] {
        let store = LTIndexStore.shared
        let expected = PHAsset.fetchAssets(with: LTPhotoKit.fetchOptions()).count
        let before = store.manifest()
        var checks: [[String: Any]] = []
        var info: [String: Any] = ["expectedItems": expected, "manifestAtLaunch": ["total": before.total, "complete": before.complete,
                                                                                    "lastMonthDone": before.lastMonthDone ?? "-"]]
        if !verify {
            // Start from nothing, so the run is long enough to be ended inside.
            try? FileManager.default.removeItem(at: store.directory)
        }
        update("QA index \(verify ? "resume" : "first pass") of \(expected) items")
        phase("qa-index", "working")
        let started = Date()
        let outcome: (total: Int, complete: Bool, error: String?) = await Task.detached(priority: .userInitiated) { () -> (total: Int, complete: Bool, error: String?) in
            let control = LTRunControl(report: { _ in })
            do {
                let manifest = try LTIndexer.update(store: store, control: control)
                return (manifest.total, manifest.complete, nil)
            } catch {
                return (0, false, String(describing: error))
            }
        }.value
        info["indexSeconds"] = Date().timeIntervalSince(started)
        info["indexedItems"] = outcome.total
        info["error"] = outcome.error ?? ""
        check(&checks, "index finishes", outcome.error == nil && outcome.complete, "complete \(outcome.complete), error \(outcome.error ?? "none")")
        check(&checks, "index holds every item exactly once", outcome.total == expected, "\(outcome.total) indexed, \(expected) in Photos")
        if verify {
            check(&checks, "an interrupted first pass resumes (not restarted from nothing)",
                  before.total > 0 || before.lastMonthDone != nil || before.undatedDone,
                  "at launch: \(before.total) items, last month done \(before.lastMonthDone ?? "none")")
        }
        phase("qa-index", "done")
        info["checks"] = checks
        return info
    }

    // MARK: Similar Photos / Subject Albums album add, ended while it runs

    static let killAlbum = "QA Interrupted Album"

    static func albumAdd(verify: Bool, update: @escaping (String) -> Void) async -> [String: Any] {
        let assets = imageAssets(limit: 1_500)
        let ids = assets.map(\.localIdentifier)
        let countBefore = DeepPhotos.count()
        var checks: [[String: Any]] = []
        var info: [String: Any] = ["photos": ids.count, "assetsAtLaunch": countBefore]
        if let state = loadState("qa-albumadd"), let baseline = state["assets"] as? Int {
            info["assetsAtFirstLaunch"] = baseline
            check(&checks, "no asset deleted or added by the album change", countBefore == baseline, "\(countBefore) now, \(baseline) before")
        } else {
            saveState("qa-albumadd", ["assets": countBefore])
        }
        let inAlbumAtLaunch = DeepPhotos.albumAssetIDs(title: killAlbum)?.count ?? 0
        info["inAlbumAtLaunch"] = inAlbumAtLaunch
        update("QA album add: \(ids.count) photos, \(inAlbumAtLaunch) in the album already")
        phase("qa-albumadd", "working")
        do {
            let result = try await LTAlbumAdder.add(ids, toAlbumTitled: killAlbum, writer: LTLiveAlbumWriter(), chunkSize: 25)
            info["added"] = result.added
            info["alreadyThere"] = result.alreadyThere
            info["createdAlbum"] = result.createdAlbum
            check(&checks, "added + already there = every photo", result.added + result.alreadyThere == ids.count,
                  "\(result.added) + \(result.alreadyThere) of \(ids.count)")
            if verify {
                check(&checks, "the rerun adds only what the ended run had not", result.alreadyThere == inAlbumAtLaunch,
                      "\(result.alreadyThere) already there, \(inAlbumAtLaunch) in the album at launch")
            }
        } catch {
            check(&checks, "album add finishes", false, String(describing: error))
        }
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var sameTitle = 0
        albums.enumerateObjects { album, _, _ in if album.localizedTitle == killAlbum { sameTitle += 1 } }
        info["albumsWithTitle"] = sameTitle
        check(&checks, "exactly one album with the title (no second album after the relaunch)", sameTitle == 1, "\(sameTitle) albums")
        let inAlbum = DeepPhotos.albumAssetIDs(title: killAlbum)?.count ?? 0
        info["inAlbum"] = inAlbum
        check(&checks, "album holds every photo once", inAlbum == ids.count, "\(inAlbum) of \(ids.count)")
        check(&checks, "library count unchanged", DeepPhotos.count() == countBefore, "\(DeepPhotos.count()) vs \(countBefore)")
        phase("qa-albumadd", "done")
        info["checks"] = checks
        return info
    }

    // MARK: Adjust Capture Time, ended inside the Photos change

    static let shiftSeconds: TimeInterval = 3 * 3600 + 7 * 60

    static func timeShift(verify: Bool, update: @escaping (String) -> Void) async -> [String: Any] {
        var checks: [[String: Any]] = []
        var info: [String: Any] = [:]
        if !verify {
            let assets = imageAssets(limit: 600)
            var original: [String: Double] = [:]
            for asset in assets { if let date = asset.creationDate { original[asset.localIdentifier] = date.timeIntervalSince1970 } }
            saveState("qa-timeshift", ["original": original, "assets": DeepPhotos.count()])
            var target: [String: Date] = [:]
            for (id, seconds) in original { target[id] = Date(timeIntervalSince1970: seconds + shiftSeconds) }
            info["photos"] = target.count
            update("QA capture time shift of \(target.count) photos")
            phase("qa-timeshift", "working")
            do {
                _ = try await ImportPhotosMetadata.setDates(target)
                info["applied"] = true
            } catch {
                info["applied"] = false
                info["error"] = String(describing: error)
            }
            phase("qa-timeshift", "done")
            return info
        }
        guard let state = loadState("qa-timeshift"), let original = state["original"] as? [String: Double] else {
            check(&checks, "state from the first launch", false, "missing")
            info["checks"] = checks
            return info
        }
        let assets = ImportPhotosMetadata.assets(Array(original.keys))
        var unchanged = 0, shifted = 0, other: [String] = []
        for asset in assets {
            guard let was = original[asset.localIdentifier], let now = asset.creationDate?.timeIntervalSince1970 else { continue }
            let delta = now - was
            if abs(delta) < 0.001 { unchanged += 1 } else if abs(delta - shiftSeconds) < 0.001 { shifted += 1 } else { other.append(String(format: "%.3f", delta)) }
        }
        info["unchanged"] = unchanged
        info["shifted"] = shifted
        info["otherDeltas"] = Array(other.prefix(10))
        check(&checks, "all or nothing: the change was committed for every photo or for none", (unchanged == 0 || shifted == 0) && other.isEmpty,
              "\(shifted) shifted, \(unchanged) unchanged, \(other.count) other")
        check(&checks, "no photo lost", assets.count == original.count, "\(assets.count) of \(original.count) still in Photos")
        // Undo (what the Undo banner runs): restore the previous times exactly.
        var previous: [String: Date] = [:]
        for (id, seconds) in original { previous[id] = Date(timeIntervalSince1970: seconds) }
        do {
            _ = try await ImportPhotosMetadata.setDates(previous)
        } catch {
            check(&checks, "undo accepted by Photos", false, String(describing: error))
        }
        var notRestored: [String] = []
        for asset in ImportPhotosMetadata.assets(Array(original.keys)) {
            guard let was = original[asset.localIdentifier], let now = asset.creationDate?.timeIntervalSince1970 else { continue }
            if abs(now - was) >= 0.001 { notRestored.append(String(format: "%.3f", now - was)) }
        }
        check(&checks, "times restored exactly after Undo", notRestored.isEmpty, "\(notRestored.count) differ, e.g. \(notRestored.prefix(3))")
        if let baseline = state["assets"] as? Int {
            check(&checks, "library count unchanged", DeepPhotos.count() == baseline, "\(DeepPhotos.count()) vs \(baseline)")
        }
        info["checks"] = checks
        return info
    }

    // MARK: Match Locations, ended inside the Photos change

    static func location(verify: Bool, update: @escaping (String) -> Void) async -> [String: Any] {
        var checks: [[String: Any]] = []
        var info: [String: Any] = [:]
        if !verify {
            let without = imageAssets(limit: 400, needsLocation: false)
            let with = imageAssets(limit: 100, needsLocation: true)
            var withLocations: [String: [Double]] = [:]
            for asset in with { if let l = asset.location { withLocations[asset.localIdentifier] = [l.coordinate.latitude, l.coordinate.longitude] } }
            saveState("qa-location", ["targets": without.map(\.localIdentifier), "had": withLocations, "assets": DeepPhotos.count()])
            var locations: [String: CLLocation?] = [:]
            for (index, asset) in without.enumerated() {
                locations[asset.localIdentifier] = CLLocation(latitude: 10 + Double(index) * 0.0001, longitude: 20)
            }
            info["photos"] = locations.count
            update("QA location add to \(locations.count) photos")
            phase("qa-location", "working")
            do {
                try await ImportPhotosMetadata.setLocations(locations)
                info["applied"] = true
            } catch {
                info["applied"] = false
                info["error"] = String(describing: error)
            }
            phase("qa-location", "done")
            return info
        }
        guard let state = loadState("qa-location"), let targets = state["targets"] as? [String],
              let had = state["had"] as? [String: [Double]] else {
            check(&checks, "state from the first launch", false, "missing")
            info["checks"] = checks
            return info
        }
        let assets = ImportPhotosMetadata.assets(targets)
        let located = assets.filter { $0.location != nil }.count
        info["targets"] = targets.count
        info["locatedAfterKill"] = located
        check(&checks, "all or nothing after the app ended inside the change", located == 0 || located == targets.count,
              "\(located) of \(targets.count) have a location")
        // Undo: remove the locations that were added (they had none).
        var cleared: [String: CLLocation?] = [:]
        for id in targets { cleared[id] = .some(nil) }
        do { try await ImportPhotosMetadata.setLocations(cleared) } catch {
            check(&checks, "undo accepted by Photos", false, String(describing: error))
        }
        let left = ImportPhotosMetadata.assets(targets).filter { $0.location != nil }.count
        check(&checks, "no location left behind after Undo", left == 0, "\(left) still have one")
        var changed = 0
        for asset in ImportPhotosMetadata.assets(Array(had.keys)) {
            guard let was = had[asset.localIdentifier], was.count == 2, let now = asset.location else { changed += 1; continue }
            if abs(now.coordinate.latitude - was[0]) > 1e-9 || abs(now.coordinate.longitude - was[1]) > 1e-9 { changed += 1 }
        }
        check(&checks, "photos that had a location are untouched", changed == 0, "\(changed) of \(had.count) changed")
        if let baseline = state["assets"] as? Int {
            check(&checks, "library count unchanged", DeepPhotos.count() == baseline, "\(DeepPhotos.count()) vs \(baseline)")
        }
        info["checks"] = checks
        return info
    }

    // MARK: Video editor export, ended while it writes

    static func export(verify: Bool, update: @escaping (String) -> Void) async -> [String: Any] {
        var checks: [[String: Any]] = []
        var info: [String: Any] = [:]
        let exportsFolder = EditorExportFiles.folder
        func files(_ root: URL) -> [String] {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
            var found: [String] = []
            for case let url as URL in enumerator where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                found.append(url.path.replacingOccurrences(of: root.path, with: ""))
            }
            return found
        }
        let leftAtLaunch = files(exportsFolder)
        info["exportFilesAtLaunch"] = leftAtLaunch.count
        if verify {
            check(&checks, "no partial export left behind from the ended run", leftAtLaunch.isEmpty,
                  "\(leftAtLaunch.count) files: \(leftAtLaunch.prefix(3))")
        }
        let media = DeepTest.root.appendingPathComponent("QAExportMedia", isDirectory: true)
        try? FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        var clips: [EditorClip] = []
        var hashesBefore: [String: String] = [:]
        for index in 0..<8 {
            let url = media.appendingPathComponent("clip\(index).mov")
            if !FileManager.default.fileExists(atPath: url.path) {
                _ = await DeepTestMedia.writeMovie(to: url, index: index, date: Date(timeIntervalSince1970: 1_780_000_000 + Double(index) * 60))
            }
            guard let data = try? Data(contentsOf: url) else { continue }
            hashesBefore[url.lastPathComponent] = SHA256.hash(data: data).description
            let asset = AVURLAsset(url: url)
            let duration = (try? await asset.load(.duration).seconds) ?? 1
            var clip = EditorClip.video(.file(url.path), range: EditorTimeRange(start: .zero, duration: EditorTime(seconds: duration)),
                                        mediaDuration: EditorTime(seconds: duration), hasAudio: false)
            clip.transitionToNext = EditorTransition(kind: .crossDissolve, duration: EditorTime(seconds: 0.3))
            clips.append(clip)
        }
        var project = EditorProject(title: "QA Interrupted Export")
        project.settings.renderWidth = 640
        project.settings.renderHeight = 480
        project.settings.frameRate = EditorFrameRate(30)
        project.clips = clips
        info["clips"] = clips.count
        do {
            let resolver = EditorMediaResolver(documents: media, projectMedia: media, allowNetwork: false)
            let built = try await EditorCompositionBuilder.build(EditorRenderPlanner.plan(project),
                                                                 provider: EditorAssetProvider(resolver: resolver, useProxies: false),
                                                                 preview: false, renderSize: CGSize(width: 640, height: 480))
            var settings = EditorExportSettings()
            settings.codec = .hevc
            settings.includeSound = false
            let output = EditorExportFiles.newURL(title: "QA Interrupted Export")
            update("QA export of \(clips.count) clips")
            phase("qa-export", "working")
            let started = Date()
            try await EditorExporter().export(built, settings: settings, frameRate: project.settings.frameRate, estimatedBytes: 1_000_000,
                                              to: output) { _ in }
            info["exportSeconds"] = Date().timeIntervalSince(started)
            let duration = (try? await AVURLAsset(url: output).load(.duration).seconds) ?? 0
            info["exportedDuration"] = duration
            check(&checks, "export finishes with a playable file", duration > 1, "duration \(duration) s")
            try? FileManager.default.removeItem(at: output.deletingLastPathComponent())
        } catch {
            check(&checks, "export finishes", false, String(describing: error))
        }
        var changed = 0
        for (name, hash) in hashesBefore {
            let now = (try? Data(contentsOf: media.appendingPathComponent(name))).map { SHA256.hash(data: $0).description }
            if now != hash { changed += 1 }
        }
        check(&checks, "source files unchanged", changed == 0, "\(changed) changed")
        phase("qa-export", "done")
        info["checks"] = checks
        return info
    }

    // MARK: Last Look: deleting from Photos only after iOS's confirmation

    static func lastLook(update: @escaping (String) -> Void) async -> [String: Any] {
        var info: [String: Any] = [:]
        var checks: [[String: Any]] = []
        let base = Date(timeIntervalSince1970: 1_781_000_000)
        final class Box: @unchecked Sendable { var ids: [String] = [] }
        let box = Box()
        let datas = (0..<4).map { DeepTestMedia.jpeg(index: 900 + $0, date: base.addingTimeInterval(Double($0))) }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for (index, data) in datas.enumerated() {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = "QALL_\(index).JPG"
                    request.addResource(with: .photo, data: data, options: options)
                    request.creationDate = base.addingTimeInterval(Double(index))
                    if let id = request.placeholderForCreatedAsset?.localIdentifier { box.ids.append(id) }
                }
            }
        } catch {
            info["error"] = "could not create the test assets: \(error)"
            update("QALL|ERROR|create")
            return info
        }
        let ids = box.ids
        let countBefore = DeepPhotos.count()
        let source = PhotosCullSource(scope: .assets(ids, title: "QA Last Look"), excludeFavorites: false, allowNetwork: false)
        let items = (try? await source.loadItems(progress: { _ in })) ?? []
        info["items"] = items.count
        func existing() -> Int { ids.filter { DeepPhotos.exists($0) }.count }
        // Round 1: the UI test answers "Don't Allow".
        update("QALL|ASK|1")
        let first = await source.delete(items)
        let afterFirst = existing()
        info["round1"] = ["reportedDeleted": first.deletedItems, "failures": first.failures, "stillInPhotos": afterFirst]
        check(&checks, "nothing deleted without confirmation", afterFirst == ids.count, "\(afterFirst) of \(ids.count) still in Photos")
        check(&checks, "declined delete reports nothing deleted", first.deletedItems == 0 && !first.failures.isEmpty,
              "reported \(first.deletedItems) deleted, \(first.failures.count) failures")
        update("QALL|ROUND1|reported=\(first.deletedItems)|remaining=\(afterFirst)")
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        // Round 2: the UI test answers "Delete".
        update("QALL|ASK|2")
        let second = await source.delete(items)
        let afterSecond = existing()
        info["round2"] = ["reportedDeleted": second.deletedItems, "failures": second.failures, "stillInPhotos": afterSecond]
        check(&checks, "confirmed delete removes exactly the four", afterSecond == 0 && DeepPhotos.count() == countBefore - ids.count,
              "\(afterSecond) remain; library \(DeepPhotos.count()) (was \(countBefore))")
        check(&checks, "reported count matches what was deleted", second.deletedItems == ids.count - afterSecond,
              "reported \(second.deletedItems), deleted \(ids.count - afterSecond)")
        info["checks"] = checks
        let failed = checks.filter { ($0["ok"] as? Bool) != true }.count
        update("QALL|DONE|failed=\(failed)|r1reported=\(first.deletedItems)|r1remaining=\(afterFirst)|r2reported=\(second.deletedItems)|r2remaining=\(afterSecond)")
        // Keep the line on screen for the UI test before the harness shows "Finished".
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        return info
    }
}
#endif
