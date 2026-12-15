#if DEBUG
import SwiftUI
import Photos

// Deep tests of culling end to end (Debug builds, `-DeepTest cull` only): bursts already imported
// into Photos (card C, imported by an earlier deep-test step) are culled through the real session
// model and the real Photos actions, then checked by querying PhotoKit; a second card (CC) is culled
// before import through the real "Cull and import" flow. Only test assets are touched; nothing is
// deleted from Photos.

@MainActor
final class DeepCullRunner {
    private var checks: [DeepCheck] = []

    private func check(_ name: String, _ ok: Bool, _ detail: String) {
        checks.append(DeepCheck(name: name, ok: ok, detail: detail))
    }

    /// Asset id of each manifest unit that is in Photos (matched by file name and capture time).
    private func assetIDs(_ manifest: DeepCardManifest) -> [(unit: DeepCardManifest.Unit, id: String)] {
        let assets = DeepPhotos.all()
        var result: [(unit: DeepCardManifest.Unit, id: String)] = []
        for unit in manifest.units {
            if let asset = assets.first(where: { $0.primaryName == unit.primary.uppercased() && DeepVerifier.timesAgree($0.created, unit.date) }) {
                result.append((unit, asset.id))
            }
        }
        return result
    }

    private func photosState(_ ids: [String]) -> [String: (favorite: Bool, stars: Int)] {
        var state: [String: (favorite: Bool, stars: Int)] = [:]
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        for index in 0..<assets.count {
            let asset = assets.object(at: index)
            var stars = 0
            if #available(iOS 27, *) { stars = PhotoMetadataIO.stars(asset.rating) }
            state[asset.localIdentifier] = (asset.isFavorite, stars)
        }
        return state
    }

    func run(update: @escaping (String) -> Void) async -> [String: Any] {
        var result: [String: Any] = ["step": "cull", "photosAccess": DeepPhotos.authorization]
        PhotoAccess.setMode(.fullLibrary)
        guard let manifest = DeepTestCards.loadManifest("C"), let cardManifest = DeepTestCards.loadManifest("CC") else {
            return ["error": "no manifest for cards C/CC; run prepare and import C first"]
        }
        let pairs = assetIDs(manifest)
        check("card C is in Photos before culling", pairs.count == manifest.units.count, "\(pairs.count)/\(manifest.units.count)")
        guard !pairs.isEmpty else {
            result["checks"] = checks.map(\.json)
            result["failedChecks"] = checks.filter { !$0.ok }.count
            return result
        }
        let groupOf = Dictionary(pairs.map { ($0.id, $0.unit.group ?? -1) }, uniquingKeysWith: { first, _ in first })
        let ids = pairs.map { $0.id }

        // Existing marks that culling must never lower or clear.
        let preFavorite = pairs.first { $0.unit.group == 1 }.map { $0.id }
        let preRated = pairs.last { $0.unit.group == 0 }.map { $0.id }
        if let preFavorite { try? await CullPhotosUserState.setFavorite(true, identifiers: [preFavorite]) }
        var canRate = false
        if #available(iOS 27, *), let preRated {
            canRate = true
            try? await PHPhotoLibrary.shared().performChanges {
                let assets = PHAsset.fetchAssets(withLocalIdentifiers: [preRated], options: nil)
                if let asset = assets.firstObject {
                    PHAssetChangeRequest(for: asset).rating = PhotoMetadataIO.rating(stars: 5)
                }
            }
        }
        result["canRate"] = canRate
        let countBefore = DeepPhotos.count()

        update("Culling card C in Photos")
        let session = CullSessionModel()
        session.skipCameraChooser = true
        let started = Date()
        session.start(PhotosCullSource(scope: .assets(ids, title: "Deep cull"), excludeFavorites: false))
        let analysed = await DeepTestRunner.waitUntil(400) { session.phase == .finished }
        result["analysisSeconds"] = Date().timeIntervalSince(started)
        result["analysisPhase"] = "\(session.phase)"
        result["analysisFailures"] = Array(session.failures.values.prefix(5))
        check("analysis finishes", analysed, "phase \(session.phase), \(session.progressDone)/\(session.progressTotal), \(session.failures.count) failures")

        // Grouping: each burst shown is one generated burst, whole; single photos are hidden.
        let bursts = session.visibleBursts
        var groupProblems: [String] = []
        for burst in bursts {
            let groups = Set(burst.frameIDs.compactMap { session.item($0)?.assetIdentifier }.map { groupOf[$0] ?? -2 })
            if groups.count != 1 || groups.first == -1 || burst.count != 6 {
                groupProblems.append("burst of \(burst.count) from groups \(groups.sorted())")
            }
        }
        result["bursts"] = bursts.map { "\($0.count) frames, kind \($0.burst.kind)" }
        let showSingles = CullPreferences.showSingles()
        check("bursts are grouped whole and alone", bursts.count == 4 && groupProblems.isEmpty,
              "\(bursts.count) bursts shown (4 expected); \(groupProblems.prefix(4))")
        if !showSingles {
            check("single photos are hidden", !bursts.contains { $0.count == 1 }, "\(bursts.filter { $0.count == 1 }.count) singles shown")
        }
        let ordered = bursts.sorted { lhs, rhs in
            let l = session.item(lhs.frameIDs[0])?.assetIdentifier.flatMap { groupOf[$0] } ?? 99
            let r = session.item(rhs.frameIDs[0])?.assetIdentifier.flatMap { groupOf[$0] } ?? 99
            return l < r
        }

        // Decisions: burst 0 keeps one manual frame, then "Reject the rest"; burst 1 accepts the
        // suggestions; burst 2 is rejected whole; burst 3 stays undecided.
        if ordered.count == 4 {
            let first = ordered[0]
            let manual = first.frameIDs.first { !first.picks.contains($0) } ?? first.frameIDs[0]
            session.setDecision(.keep, for: manual)
            session.rejectAllButPicks(first)
            let picks = Set(first.picks)
            let wrong = first.frameIDs.filter { id in
                let expected: CullDecision = (id == manual || picks.contains(id)) ? .keep : .reject
                return session.decision(id) != expected
            }
            check("Reject the rest keeps manual keeps and picks", wrong.isEmpty,
                  "picks \(picks.count), manual keep kept: \(session.decision(manual) == .keep), \(wrong.count) wrong")
            session.acceptSuggestions(ordered[1])
            session.rejectWholeBurst(ordered[2])
            check("Reject whole burst rejects every frame", ordered[2].frameIDs.allSatisfy { session.decision($0) == .reject },
                  "\(ordered[2].frameIDs.filter { session.decision($0) == .reject }.count)/\(ordered[2].count)")
        }

        // Apply in Photos, the way the Apply screen does: Favorites, ratings, rejects album.
        update("Applying in Photos")
        let keepers = CullActionPlanner.keepers(session.scopedItems, decisions: session.decisions)
        let rejects = CullActionPlanner.rejects(session.scopedItems, decisions: session.decisions)
        let rejectIDs = Set(rejects.flatMap(\.allAssetIdentifiers))
        let marks = session.photoMarks()
        let before = photosState(ids)
        var applyErrors: [String] = []
        _ = await session.applyPendingFavorites()
        var firstApply = (rated: -1, favorited: -1)
        do { firstApply = try await CullPhotosActions.applyMarks(marks) } catch { applyErrors.append("marks: \(error.localizedDescription)") }
        do {
            try await CullPhotosActions.addToAlbum(titled: CullPhotosLibrary.rejectsAlbumTitle, identifiers: Array(rejectIDs))
        } catch {
            applyErrors.append("rejects album: \(error.localizedDescription)")
        }
        result["apply"] = ["keepers": keepers.count, "rejects": rejects.count, "marks": marks.count,
                           "rated": firstApply.rated, "favorited": firstApply.favorited, "errors": applyErrors] as [String: Any]
        let after = photosState(ids)
        var markProblems: [String] = []
        for (id, mark) in marks {
            guard let state = after[id] else { markProblems.append("\(id) gone"); continue }
            if mark.favorite && !state.favorite { markProblems.append("best pick not Favorite") }
            if canRate && state.stars < mark.stars { markProblems.append("\(state.stars) stars < \(mark.stars)") }
        }
        check("Apply marks the best picks Favorite (and rates on iOS 27)", applyErrors.isEmpty && markProblems.isEmpty && !marks.isEmpty,
              "\(marks.count) marks; problems \(markProblems.prefix(4)); errors \(applyErrors)")
        var lowered: [String] = []
        for (id, old) in before {
            guard let new = after[id] else { continue }
            if old.favorite && !new.favorite { lowered.append("Favorite cleared") }
            if new.stars < old.stars { lowered.append("\(old.stars)->\(new.stars) stars") }
        }
        check("Apply never lowers a rating or clears a Favorite", lowered.isEmpty, lowered.isEmpty ? "ok" : "\(lowered)")
        if let preFavorite {
            check("a photo that was a Favorite before stays one", after[preFavorite]?.favorite == true, "")
        }
        if canRate, let preRated {
            check("a 5-star photo stays 5 stars", (after[preRated]?.stars ?? 0) == 5, "\(after[preRated]?.stars ?? -1)")
        }
        let album = DeepPhotos.albumAssetIDs(title: CullPhotosLibrary.rejectsAlbumTitle) ?? []
        let inAlbum = album.intersection(Set(ids))
        check("rejects go to the rejects album, and only rejects", inAlbum == rejectIDs,
              "\(inAlbum.count) of card C in album, \(rejectIDs.count) rejected")
        check("nothing deleted by culling", DeepPhotos.count() == countBefore, "\(countBefore) -> \(DeepPhotos.count())")

        // Applying twice changes nothing.
        var second = (rated: -1, favorited: -1)
        do { second = try await CullPhotosActions.applyMarks(session.photoMarks()) } catch { applyErrors.append("second: \(error.localizedDescription)") }
        try? await CullPhotosActions.addToAlbum(titled: CullPhotosLibrary.rejectsAlbumTitle, identifiers: Array(rejectIDs))
        let afterSecond = photosState(ids)
        let changed = ids.filter { afterSecond[$0]?.favorite != after[$0]?.favorite || afterSecond[$0]?.stars != after[$0]?.stars }
        let albumSecond = (DeepPhotos.albumAssetIDs(title: CullPhotosLibrary.rejectsAlbumTitle) ?? []).intersection(Set(ids))
        check("applying twice changes nothing", second.rated == 0 && second.favorited == 0 && changed.isEmpty && albumSecond == inAlbum,
              "second apply rated \(second.rated), favorited \(second.favorited); \(changed.count) assets changed")
        session.close()

        // Cull before import (card CC): reject one burst, then import everything but rejects.
        update("Cull and import card CC")
        let flow = CullImportFlowModel()
        flow.open(folder: DeepTest.card("CC"), mode: .keepersOnly)
        let scanned = await DeepTestRunner.waitUntil(400) { flow.session.phase == .finished }
        check("cull-before-import: card analysed", scanned, "phase \(flow.session.phase), \(flow.session.items.count) shots")
        let items = flow.session.items
        let unpaired = items.filter { $0.files.count != 2 }
        check("RAW+JPEG stay together as one shot", items.count == cardManifest.units.count && unpaired.isEmpty,
              "\(items.count) shots for \(cardManifest.units.count) pairs; \(unpaired.count) not paired")
        var rejectedNames: Set<String> = []
        if let firstBurst = flow.session.visibleBursts.sorted(by: { ($0.frameIDs.first.flatMap { flow.session.item($0)?.captureDate } ?? .distantFuture) < ($1.frameIDs.first.flatMap { flow.session.item($0)?.captureDate } ?? .distantFuture) }).first {
            flow.session.rejectWholeBurst(firstBurst)
            rejectedNames = Set(firstBurst.frameIDs.compactMap { flow.session.item($0)?.name.uppercased() })
        }
        let plan = flow.plan
        result["cullImportPlan"] = ["kept": plan.kept.count, "rejected": plan.rejected.count, "notReviewed": plan.notReviewed.count,
                                    "hiddenSingles": plan.hiddenSingles.count, "otherCameras": plan.otherCameras.count] as [String: Any]
        let importStart = Date()
        flow.importPlanned()
        let imported = await DeepTestRunner.waitUntil(600) { flow.report != nil && !flow.isImporting }
        result["cullImportSeconds"] = Date().timeIntervalSince(importStart)
        result["cullImportReport"] = ["headline": flow.report?.headline ?? "", "detail": flow.report?.detail ?? "",
                                      "cardNote": flow.report?.cardNote ?? "", "everythingIn": flow.report?.everythingIn ?? false,
                                      "message": flow.message ?? ""] as [String: Any]
        check("cull-before-import finishes with a report", imported, flow.report?.headline ?? "no report")
        func stem(_ name: String) -> String { (name as NSString).deletingPathExtension.uppercased() }
        var keptManifest = cardManifest
        keptManifest.units = cardManifest.units.filter { !rejectedNames.contains(stem($0.primary)) }
        var rejectedManifest = cardManifest
        rejectedManifest.units = cardManifest.units.filter { rejectedNames.contains(stem($0.primary)) }
        let keptInfo = DeepVerifier.verify(keptManifest, expect: .all, failures: []).info
        let rejectedInfo = DeepVerifier.verify(rejectedManifest, expect: .none, failures: []).info
        check("cull-before-import imports everything except rejects",
              (keptInfo["missingCount"] as? Int) == 0 && (rejectedInfo["found"] as? Int) == 0 && !rejectedNames.isEmpty,
              "\(keptInfo["found"] ?? "-")/\(keptManifest.units.count) imported; \(rejectedInfo["found"] ?? "-") of \(rejectedNames.count) rejects imported")
        check("cull-before-import: nothing twice, RAW+JPEG as one asset",
              (keptInfo["duplicateCount"] as? Int) == 0 && (keptInfo["resourceProblemCount"] as? Int) == 0,
              "duplicates \(keptInfo["duplicateCount"] ?? "-"), resource problems \(keptInfo["resourceProblems"] ?? "-")")
        let note = flow.report?.cardNote ?? ""
        check("the report says what stayed on the card", !note.isEmpty, note)
        flow.close()

        result["checks"] = checks.map(\.json)
        result["failedChecks"] = checks.filter { !$0.ok }.count
        result["sessionLog"] = Array(session.log.suffix(20))
        return result
    }
}
#endif
