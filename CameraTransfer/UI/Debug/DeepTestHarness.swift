#if DEBUG
import SwiftUI
import Photos
import Darwin

// Deep tests: drives the real importer (ImporterModel, ImportEngine, PhotoKit) against generated
// "cards" in the app's own Library folder, on the iOS Simulator in CI. Debug builds only, and inert
// unless the app is launched with `-DeepTest <scenario>`. It only ever reads or deletes files it
// generated itself (Library/DeepTest), and only adds to Photos; it never deletes from Photos.
// Results are JSON files in Library/DeepTest/Results that the workflow reads back.

enum DeepTest {
    static let scenario: String? = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-DeepTest"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }()

    static var isActive: Bool { scenario != nil }

    static func value(_ key: String) -> String? { UserDefaults.standard.string(forKey: key) }

    static var root: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeepTest", isDirectory: true)
    }
    static var cardsRoot: URL { root.appendingPathComponent("Cards", isDirectory: true) }
    static var resultsRoot: URL { root.appendingPathComponent("Results", isDirectory: true) }
    static func card(_ name: String) -> URL { cardsRoot.appendingPathComponent(name, isDirectory: true) }

    static func writeJSON(_ name: String, _ object: [String: Any]) {
        try? FileManager.default.createDirectory(at: resultsRoot, withIntermediateDirectories: true)
        let url = resultsRoot.appendingPathComponent(name)
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func log(_ line: String) {
        try? FileManager.default.createDirectory(at: resultsRoot, withIntermediateDirectories: true)
        let stamp = String(format: "%.3f", Date().timeIntervalSince1970)
        try? JSONLines.append(Data("\(stamp) \(line)\n".utf8), to: resultsRoot.appendingPathComponent("harness-log.txt"), sync: false)
    }
}

/// Faults injected at `ImportTestHooks` checkpoints: `-DeepTestFault point:count[:action]`, where
/// action is `kill` (default: the process ends at once, like iOS killing it) or a named action the
/// running scenario handles (for example `vanish`: the card folder disappears).
enum DeepTestFaults {
    private static let lock = NSLock()
    private static var counts: [String: Int] = [:]
    private static var handler: ((String) -> Void)?

    static let plan: (point: String, count: Int, action: String)? = {
        guard DeepTest.isActive, let text = DeepTest.value("DeepTestFault") else { return nil }
        let parts = text.split(separator: ":").map(String.init)
        guard parts.count >= 2, let count = Int(parts[1]) else { return nil }
        return (parts[0], count, parts.count > 2 ? parts[2] : "kill")
    }()

    static var batchUnitsOverride: Int? {
        guard DeepTest.isActive, let text = DeepTest.value("DeepTestBatchUnits") else { return nil }
        return Int(text)
    }

    static var hideInFlightSeconds: TimeInterval? {
        guard DeepTest.isActive, let text = DeepTest.value("DeepTestHideInFlight") else { return nil }
        return TimeInterval(text)
    }

    /// When the first look for in-flight assets happened (set by that look).
    static let firstInFlightLook = Date()

        static var freeSpaceOverride: Int64? {
        guard DeepTest.isActive, let text = DeepTest.value("DeepTestFreeSpace") else { return nil }
        return Int64(text)
    }

    static func setHandler(_ newHandler: ((String) -> Void)?) {
        lock.lock()
        handler = newHandler
        lock.unlock()
    }

    static func hit(_ point: String) {
        guard let plan, plan.point == point else { return }
        lock.lock()
        counts[point, default: 0] += 1
        let count = counts[point] ?? 0
        let action = handler
        lock.unlock()
        guard count == plan.count else { return }
        DeepTest.log("fault \(plan.action) at \(point) #\(count)")
        if plan.action == "kill" {
            let marker = DeepTest.resultsRoot.appendingPathComponent("killed.txt")
            try? "\(point):\(count)\n".write(to: marker, atomically: true, encoding: .utf8)
            kill(getpid(), SIGKILL)
        } else {
            action?(plan.action)
        }
    }
}

/// Shown instead of the app while a deep test runs.
struct DeepTestHostView: View {
    @State private var status = "Running"

    var body: some View {
        VStack(spacing: 12) {
            Text("Deep test: \(DeepTest.scenario ?? "")").font(.headline)
            Text(status).font(.footnote).multilineTextAlignment(.center)
        }
        .padding()
        .task {
            await DeepTestRunner.run { status = $0 }
        }
    }
}

@MainActor
enum DeepTestRunner {
    static func run(update: @escaping (String) -> Void) async {
        let label = DeepTest.value("DeepTestLabel") ?? (DeepTest.scenario ?? "run")
        let started = Date()
        DeepTest.log("start \(DeepTest.scenario ?? "") label \(label)")
        var result: [String: Any]
        switch DeepTest.scenario {
        case "import":
            result = await DeepImportRunner().run(step: DeepTest.value("DeepTestStep") ?? "import", update: update)
        case "cull":
            result = await DeepCullRunner().run(update: update)
        case let name? where name.hasPrefix("qa-"):
            // QA deep tests (tools/qa-deep): kill-and-relaunch scenarios and the Last Look delete check.
            result = await QADeepScenarios.run(name, update: update)
        default:
            result = ["error": "unknown scenario \(DeepTest.scenario ?? "")"]
        }
        result["label"] = label
        result["seconds"] = Date().timeIntervalSince(started)
        DeepTest.writeJSON("result-\(label).json", result)
        DeepTest.log("end \(label)")
        update("Finished \(label)")
    }

    /// Polls `condition` on the main actor until it holds or `timeout` passes.
    static func waitUntil(_ timeout: TimeInterval, poll: (() -> Void)? = nil, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            poll?()
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return condition()
    }
}

// MARK: - Checks

/// One named pass/fail check of a result.
struct DeepCheck {
    var name: String
    var ok: Bool
    var detail: String
    var json: [String: Any] { ["name": name, "ok": ok, "detail": detail] }
}

@MainActor
enum DeepPhotos {
    struct Asset {
        var id: String
        var primaryName: String
        var resourceNames: [String]
        var resourceTypes: [Int]
        var created: Date?
    }

    static var authorization: String {
        PhotoAccess.statusText(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    static func count() -> Int {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        return PHAsset.fetchAssets(with: options).count
    }

    static func all() -> [Asset] {
        let options = PHFetchOptions()
        options.includeHiddenAssets = true
        let result = PHAsset.fetchAssets(with: options)
        var assets: [Asset] = []
        for index in 0..<result.count {
            let asset = result.object(at: index)
            let resources = PHAssetResource.assetResources(for: asset)
            let primary = resources.first { $0.type == .photo || $0.type == .video } ?? resources.first
            assets.append(Asset(id: asset.localIdentifier,
                                primaryName: primary?.originalFilename.uppercased() ?? "",
                                resourceNames: resources.map { $0.originalFilename.uppercased() },
                                resourceTypes: resources.map { $0.type.rawValue },
                                created: asset.creationDate))
        }
        return assets
    }

    static func albumAssetIDs(title: String) -> Set<String>? {
        var ids: Set<String>?
        let albums = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        for index in 0..<albums.count {
            let album = albums.object(at: index)
            guard album.localizedTitle == title else { continue }
            let assets = PHAsset.fetchAssets(in: album, options: nil)
            var found = ids ?? []
            for assetIndex in 0..<assets.count { found.insert(assets.object(at: assetIndex).localIdentifier) }
            ids = found
        }
        return ids
    }

    static func exists(_ identifier: String) -> Bool {
        PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).count > 0
    }
}

enum DeepExpectation: String {
    /// Every unit of the card is in Photos exactly once.
    case all
    /// Nothing of the card is in Photos.
    case none
}

@MainActor
enum DeepVerifier {
    static let albumTitle = "Deep Test Imports"

    static func timesAgree(_ lhs: Date?, _ rhs: Date) -> Bool {
        guard let lhs else { return false }
        return ContentIdentity.timesAgree(Int64(lhs.timeIntervalSince1970.rounded(.down)),
                                          Int64(rhs.timeIntervalSince1970.rounded(.down)), tolerance: 2)
    }

    static func stagingFiles() -> [String] {
        let root = ImportPaths.staging
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        var files: [String] = []
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                files.append(url.path.replacingOccurrences(of: root.path, with: ""))
            }
        }
        return files
    }

    static func cardFiles(_ name: String) -> [String] {
        let root = DeepTest.card(name)
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return []
        }
        var files: [String] = []
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                var relative = url.standardizedFileURL.path.replacingOccurrences(of: root.standardizedFileURL.path, with: "")
                if relative.hasPrefix("/") { relative.removeFirst() }
                files.append(relative)
            }
        }
        return files.sorted()
    }

    /// Compares Photos, the album, the ledger, staging and the journal with the card's manifest.
    /// The import records (sessions) of one card, newest first.
    static func sessions(ofCard name: String) -> [ImportSessionState] {
        ImportJournal.shared.loadAll().filter { $0.header.sourceName == name }
    }

    static func verify(_ manifest: DeepCardManifest, expect: DeepExpectation, failures: [String]) -> (info: [String: Any], checks: [DeepCheck]) {
        var checks: [DeepCheck] = []
        var info: [String: Any] = [:]
        let fetchStart = Date()
        let assets = DeepPhotos.all()
        DeepTest.log("Photos: \(assets.count) assets and their resources read in \(Int(Date().timeIntervalSince(fetchStart))) s")
        var byName: [String: [DeepPhotos.Asset]] = [:]
        for asset in assets { byName[asset.primaryName, default: []].append(asset) }
        let album = DeepPhotos.albumAssetIDs(title: albumTitle)
        var found = 0
        var missing: [String] = []
        var duplicates: [String] = []
        var resourceProblems: [String] = []
        var notInAlbum: [String] = []
        var matchedIDs: Set<String> = []
        for unit in manifest.units {
            let candidates = (byName[unit.primary.uppercased()] ?? []).filter { unit.isVideo || timesAgree($0.created, unit.date) }
            if candidates.isEmpty { missing.append(unit.relativePath); continue }
            if candidates.count > 1 { duplicates.append("\(unit.relativePath) x\(candidates.count)") }
            found += 1
            for asset in candidates { matchedIDs.insert(asset.id) }
            let asset = candidates[0]
            if let raw = unit.raw {
                // The RAW must be the asset's alternate resource. (Photos may rename the synthetic DNG's
                // extension: it is a minimal linear DNG that the simulator files as TIFF; compare stems.)
                let rawStem = (raw.uppercased() as NSString).deletingPathExtension
                let hasRAW = zip(asset.resourceNames, asset.resourceTypes).contains {
                    ($0.0 as NSString).deletingPathExtension == rawStem && $0.1 == PHAssetResourceType.alternatePhoto.rawValue
                }
                if !hasRAW { resourceProblems.append("\(unit.relativePath): resources \(asset.resourceNames) types \(asset.resourceTypes)") }
            }
            if let album, !album.contains(asset.id) { notInAlbum.append(unit.relativePath) }
        }
        info["units"] = manifest.units.count
        info["found"] = found
        info["missing"] = Array(missing.prefix(30))
        info["missingCount"] = missing.count
        info["duplicates"] = Array(duplicates.prefix(30))
        info["duplicateCount"] = duplicates.count
        info["resourceProblems"] = Array(resourceProblems.prefix(20))
        info["resourceProblemCount"] = resourceProblems.count
        info["albumFound"] = album != nil
        info["notInAlbumCount"] = notInAlbum.count
        info["photosAssetsTotal"] = assets.count

        switch expect {
        case .all:
            checks.append(DeepCheck(name: "every unit in Photos", ok: missing.isEmpty,
                                    detail: "\(found)/\(manifest.units.count) found" + (missing.isEmpty ? "" : "; missing e.g. \(missing.prefix(5))")))
            checks.append(DeepCheck(name: "RAW+JPEG pairs are one asset with the RAW as alternate", ok: resourceProblems.isEmpty,
                                    detail: resourceProblems.isEmpty ? "ok" : "\(resourceProblems.count) problems, e.g. \(resourceProblems.prefix(2))"))
            checks.append(DeepCheck(name: "imports are in the album", ok: album != nil && notInAlbum.isEmpty,
                                    detail: album == nil ? "album \"\(albumTitle)\" not found" : "\(notInAlbum.count) not in album"))
        case .none:
            checks.append(DeepCheck(name: "nothing of this card in Photos", ok: found == 0, detail: "\(found) found"))
        }
        checks.append(DeepCheck(name: "nothing imported twice", ok: duplicates.isEmpty,
                                detail: duplicates.isEmpty ? "ok" : "\(duplicates.count) duplicated, e.g. \(duplicates.prefix(5))"))

        // Problem files: imported, or reported per file. Never silent.
        var problemFates: [String] = []
        var silent: [String] = []
        for file in manifest.problemFiles {
            if byName[file.uppercased()]?.isEmpty == false {
                problemFates.append("\(file): imported")
            } else if let failure = failures.first(where: { $0.uppercased().contains(file.uppercased()) }) {
                problemFates.append("\(file): reported (\(failure.prefix(140)))")
            } else {
                problemFates.append("\(file): SILENT")
                silent.append(file)
            }
        }
        info["problemFiles"] = problemFates
        if expect == .all && !manifest.problemFiles.isEmpty {
            checks.append(DeepCheck(name: "damaged files imported or reported per file", ok: silent.isEmpty,
                                    detail: silent.isEmpty ? problemFates.joined(separator: "; ") : "silently dropped: \(silent)"))
        }
        let ignoredImported = manifest.ignoredFiles.filter { byName[$0.uppercased()]?.isEmpty == false }
        checks.append(DeepCheck(name: "sidecars and litter ignored", ok: ignoredImported.isEmpty,
                                detail: ignoredImported.isEmpty ? "ok" : "imported: \(ignoredImported)"))

        // Ledger: one entry per imported file, pointing at an asset that exists.
        let names = Set(manifest.units.flatMap { [$0.primary.uppercased()] + ($0.raw.map { [$0.uppercased()] } ?? []) })
        let dates = manifest.units.map(\.date)
        let earliest = (dates.min() ?? Date()).addingTimeInterval(-15 * 3600)
        let latest = (dates.max() ?? Date()).addingTimeInterval(15 * 3600)
        let entries = ImportLedger.shared.entries().filter { entry in
            guard names.contains(entry.identity.filename) else { return false }
            guard let second = entry.identity.captureSecond else { return true }
            let date = Date(timeIntervalSince1970: TimeInterval(second))
            return date >= earliest && date <= latest
        }
        var seen: [String: Int] = [:]
        for entry in entries {
            seen["\(entry.identity.path ?? entry.identity.filename)|\(entry.identity.size)", default: 0] += 1
        }
        let repeated = seen.filter { $0.value > 1 }.map(\.key).sorted()
        let dangling = entries.filter { entry in entry.assetIdentifier.map { !DeepPhotos.exists($0) } ?? true }
        // Pairs in Photos whose RAW check Photos has not answered yet are recorded once checked.
        let rawPending = sessions(ofCard: manifest.name).first?.rawCheckPendingIDs.count ?? 0
        info["rawCheckPending"] = rawPending
        let expectedFiles = manifest.units.reduce(0) { $0 + ($1.raw == nil ? 1 : 2) } - 2 * rawPending
        info["ledgerEntries"] = entries.count
        info["ledgerRepeated"] = Array(repeated.prefix(20))
        info["ledgerDangling"] = dangling.count
        if expect == .all {
            checks.append(DeepCheck(name: "ledger: one entry per imported file", ok: seen.count == expectedFiles,
                                    detail: "\(seen.count) distinct files recorded, \(expectedFiles) expected; \(entries.count) entries"
                                        + (rawPending > 0 ? "; \(rawPending) pairs RAW check pending" : "")))
            checks.append(DeepCheck(name: "ledger entries point at existing assets", ok: dangling.isEmpty,
                                    detail: "\(dangling.count) dangling"))
        } else {
            checks.append(DeepCheck(name: "ledger records nothing for a card not imported", ok: entries.isEmpty,
                                    detail: "\(entries.count) entries"))
        }
        info["ledgerRepeatedCount"] = repeated.count

        let staged = stagingFiles()
        info["stagingFiles"] = Array(staged.prefix(30))
        let journal = sessions(ofCard: manifest.name).first
        let journalText: String
        if let journal {
            journalText = (journal.isComplete ? "complete" : "incomplete: \(journal.remaining(includingFailed: false).count) to do")
                + ", \(journal.stagedRecords.count) staged"
        } else {
            journalText = "none"
        }
        info["journal"] = journalText
        if expect == .all {
            // Copies may stay only for items an import record still refers to (Photos refused them:
            // Try Again or Keep in Files); nothing may be orphaned.
            let recorded = ImportJournal.shared.sessionIDs().map(ImportJournal.folderName)
            let orphaned = staged.filter { path in
                let first = path.split(separator: "/").first.map(String.init) ?? ""
                return !recorded.contains(first)
            }
            let keptForRetry = ImportJournal.shared.loadAll().reduce(0) { $0 + $1.stagedRecords.values.reduce(0) { $0 + $1.files.count } }
            checks.append(DeepCheck(name: "no orphaned staged files", ok: orphaned.isEmpty && staged.count <= keptForRetry,
                                    detail: "\(staged.count) staged files, \(keptForRetry) kept by import records for Try Again; orphaned \(orphaned.prefix(3))"))
            checks.append(DeepCheck(name: "journal finished", ok: journal == nil || journal?.isComplete == true, detail: journalText))
        }
        return (info, checks)
    }
}

// MARK: - Import scenario

@MainActor
final class DeepImportRunner {
    let model = ImporterModel()
    private var lastProgress = Date.distantPast

    private func setUpDefaults() {
        PhotoAccess.setMode(.fullLibrary)
        let defaults = UserDefaults.standard
        defaults.set(true, forKey: SettingsKey.importAlbumEnabled)
        defaults.set(DeepVerifier.albumTitle, forKey: SettingsKey.importAlbumTitle)
        defaults.removeObject(forKey: SettingsKey.importAlbumIdentifier)
    }

    func run(step: String, update: @escaping (String) -> Void) async -> [String: Any] {
        setUpDefaults()
        switch step {
        case "prepare": return await prepare(update: update)
        case "import": return await importStep(update: update)
        default: return ["error": "unknown step \(step)"]
        }
    }

    private func prepare(update: @escaping (String) -> Void) async -> [String: Any] {
        let started = Date()
        ImportJournal.shared.clear()
        ImportLedger.shared.reset()
        ImportHistoryStore.shared.clear()
        ImportLog.shared.clear()
        try? FileManager.default.removeItem(at: ImportPaths.staging)
        var cards: [String: Any] = [:]
        var errors: [String] = []
        for plan in DeepTestCards.plans() {
            update("Writing card \(plan.name)")
            do {
                let manifest = try await DeepTestCards.write(plan)
                cards[plan.name] = ["units": manifest.units.count, "files": manifest.allFiles.count, "bytes": manifest.bytes,
                                    "videos": manifest.videosWritten, "dngDecodes": manifest.dngDecodes] as [String: Any]
            } catch {
                errors.append("\(plan.name): \(error.localizedDescription)")
            }
        }
        return ["step": "prepare", "photosAccess": DeepPhotos.authorization, "baselineAssets": DeepPhotos.count(),
                "cards": cards, "errors": errors, "generateSeconds": Date().timeIntervalSince(started)]
    }

    /// Whether the progress card ever said everything is off the card (safety review #1).
    private var sawCardFinished = false

    private func writeProgress() {
        if model.isImporting && model.cardFinished && !model.addingStagedOnly && model.cardFinishedText.contains("you can remove it") {
            sawCardFinished = true
        }
        guard Date().timeIntervalSince(lastProgress) > 0.25 else { return }
        lastProgress = Date()
        let progress = model.progress
        DeepTest.writeJSON("progress.json", ["importing": model.isImporting, "unitsDone": progress.unitsDone,
                                             "unitsTotal": progress.unitsTotal, "cardUnitsDone": progress.cardUnitsDone,
                                             "deliveredUnits": progress.deliveredUnits, "cardFinished": progress.cardFinished,
                                             "time": Date().timeIntervalSince1970])
    }

    /// Waits for a running import (or the hand-over of already copied files at launch) to end.
    private func waitForImport(timeout: TimeInterval) async -> Bool {
        await DeepTestRunner.waitUntil(timeout, poll: { self.writeProgress() }) { !self.model.isImporting }
    }

    private func open(_ card: String) async -> (ok: Bool, detail: String) {
        model.folderPicked(.success(DeepTest.card(card)))
        let ok = await DeepTestRunner.waitUntil(300) {
            (self.model.phase == .browsing && self.model.pendingEnrichIDs.isEmpty) || self.model.phase == .noSource
        }
        // The card's own Photos check (one bounded read); Import waits for it in any case.
        let checkStart = Date()
        _ = await DeepTestRunner.waitUntil(60) { !self.model.cardLibraryCheckPending }
        DeepTest.log("card Photos check \(model.cardLibraryCheckPending ? "STILL PENDING" : "done") after \(String(format: "%.1f", Date().timeIntervalSince(checkStart))) s")
        return (ok && model.phase == .browsing,
                "phase \(model.phase), \(model.items.count) items, \(model.visible.count) shown, message: \(model.message ?? "-")")
    }

    private static func describe(_ summary: ImportRunSummary?) -> [String: Any] {
        guard let summary else { return ["none": true] }
        return ["imported": summary.imported,
                "skippedAlreadyImported": summary.skippedAlreadyImported,
                "skippedForSpace": summary.skippedForSpace.prefix(20).map { "\($0.name): \($0.reason)" },
                "skippedForSpaceCount": summary.skippedForSpace.count,
                "failed": summary.failed.prefix(40).map { "\($0.name): [\($0.cause?.title ?? "-")] \($0.reason)" },
                "failedCount": summary.failed.count,
                "cancelled": summary.cancelled,
                "stopReason": summary.stopReason?.rawValue ?? "",
                "stopCause": summary.stopCause?.title ?? "",
                "mode": summary.mode.rawValue,
                "cardFinished": summary.cardFinished,
                "leftOnCard": summary.leftOnCard,
                "line": summary.line,
                "timingLine": summary.timings.line,
                "timingLog": summary.timings.logLine,
                "wallSeconds": summary.timings.wallSeconds,
                "cardBytes": summary.timings.cardBytes,
                "cardSeconds": summary.timings.cardSeconds,
                "photosItems": summary.timings.photosItems,
                "photosBlocks": summary.timings.photosBlocks,
                "photosSeconds": summary.timings.photosSeconds,
                "readBackSeconds": summary.timings.readBackSeconds ?? 0,
                "readBackItems": summary.timings.readBackItems ?? 0]
    }

    private func failures() -> [String] {
        var lines = (model.summary?.failed ?? []).map { "\($0.name): \($0.cause?.title ?? "") \($0.reason)" }
        lines += (model.summary?.skippedForSpace ?? []).map { "\($0.name): \($0.reason)" }
        for entry in model.history.prefix(5) {
            lines += entry.problems.map { "\($0.name): \($0.cause?.title ?? "") \($0.reason)" }
        }
        return lines
    }

    /// Starts (or resumes) the import of the open card and waits for it to end.
    private func runImport(label: String) async -> [String: Any] {
        var info: [String: Any] = ["plannedUnits": model.plannedUnits.count]
        let started = Date()
        if let pending = ImportJournal.shared.loadAll().first(where: { !$0.isComplete && $0.header.sourceID == model.currentSourceID }) {
            info["path"] = "resume (\(pending.remaining(includingFailed: false).count) to do, \(pending.stagedPendingIDs.count) staged)"
            model.resume(pending)
        } else {
            info["path"] = "new import"
            model.startImport()
        }
        let began = await DeepTestRunner.waitUntil(20) { self.model.isImporting }
        info["started"] = began
        if !began { info["message"] = model.message ?? "" }
        sawCardFinished = false
        DeepTest.log("\(label): \(info["path"] ?? "") started \(began)")
        let ended = await waitForImport(timeout: 420)
        info["ended"] = ended
        if !ended { DeepTest.log("\(label): STILL RUNNING after 420 s: \(model.progress)") }
        info["saidAllOffCard"] = sawCardFinished
        if let summary = model.summary {
            let notCopied = summary.failed.filter { $0.phase == .copying || $0.phase == .checking }.count + summary.skippedForSpace.count
            info["notCopiedOffCard"] = notCopied
            info["cardFinishedCheck"] = DeepCheck(name: "never says all files are off the card when some were not copied",
                                                  ok: !(sawCardFinished && notCopied > 0),
                                                  detail: "said so: \(sawCardFinished); not copied: \(notCopied)").json
        }
        info["seconds"] = Date().timeIntervalSince(started)
        info["summary"] = DeepImportRunner.describe(model.summary)
        info["pipelineNote"] = model.pipelineNote ?? ""
        info["historyHeadline"] = model.history.first?.headline ?? ""
        info["historyOutcome"] = model.history.first?.outcome.rawValue ?? ""
        info["stopSentence"] = model.history.first?.stopReason?.sentence ?? ""
        info["causeSummary"] = model.history.first?.cause?.summary ?? ""
        DeepTest.log("\(label): \(model.summary?.line ?? "no summary")")
        return info
    }

    private func importStep(update: @escaping (String) -> Void) async -> [String: Any] {
        let card = DeepTest.value("DeepTestCard") ?? "A"
        let expect = DeepExpectation(rawValue: DeepTest.value("DeepTestExpect") ?? "all") ?? .all
        let deleteAfter = DeepTest.value("DeepTestDeleteAfter") == "YES"
        var result: [String: Any] = ["step": "import", "card": card, "expect": expect.rawValue,
                                     "fault": DeepTest.value("DeepTestFault") ?? "",
                                     "freeSpace": DeepTest.value("DeepTestFreeSpace") ?? "",
                                     "photosAccess": DeepPhotos.authorization]
        var checks: [DeepCheck] = []
        guard let manifest = DeepTestCards.loadManifest(card) else {
            return result.merging(["error": "no manifest for card \(card); run prepare first"]) { $1 }
        }
        let before = DeepPhotos.count()
        result["assetsBefore"] = before
        let killedBefore = (try? String(contentsOf: DeepTest.resultsRoot.appendingPathComponent("killed.txt"), encoding: .utf8)) ?? ""
        result["resumingAfter"] = killedBefore.trimmingCharacters(in: .whitespacesAndNewlines)
        try? FileManager.default.removeItem(at: DeepTest.resultsRoot.appendingPathComponent("killed.txt"))
        result["stagingAtLaunch"] = DeepVerifier.stagingFiles().count
        let journalAtLaunch = DeepVerifier.sessions(ofCard: card).first
        let failedAtLaunch = journalAtLaunch?.statuses.values.filter { if case .failed = $0 { return true }; return false }.count ?? 0
        result["journalAtLaunch"] = journalAtLaunch.map { "\($0.header.sourceName): \($0.remaining(includingFailed: true).count) to retry, \($0.stagedRecords.count) staged" } ?? "none"
        if DeepTest.value("DeepTestExpectRetry") == "YES" {
            // The previous run had items Photos refused; their copies were kept for Try Again.
            checks.append(DeepCheck(name: "items Photos refused can still be retried after a relaunch",
                                    ok: failedAtLaunch > 0 && (journalAtLaunch?.stagedRecords.isEmpty == false),
                                    detail: "journal at launch: \(result["journalAtLaunch"] as? String ?? ""); staged files on disk \(result["stagingAtLaunch"] as? Int ?? 0)"))
        }

        // Launch: files copied before the app ended go on to Photos without the card.
        update("Starting the importer")
        DeepTest.log("\(card): start(), \(DeepVerifier.stagingFiles().count) staged files")
        model.start()
        if model.isImporting {
            result["continuedStagedAtLaunch"] = true
            DeepTest.log("\(card): adding files copied before the app ended")
            let finished = await waitForImport(timeout: 300)
            DeepTest.log("\(card): staged run \(finished ? "ended" : "STILL RUNNING after 300 s"): \(model.summary?.line ?? "-")")
            result["stagedRunEnded"] = finished
            result["stagedRun"] = DeepImportRunner.describe(model.summary)
        }

        update("Reading card \(card)")
        DeepTest.log("\(card): opening the card")
        let opened = await open(card)
        DeepTest.log("\(card): \(opened.detail)")
        result["listing"] = opened.detail
        checks.append(DeepCheck(name: "card listed", ok: opened.ok, detail: opened.detail))

        var options = model.options
        options.what = .everything
        options.rawJPEG = .pairAsOne
        options.destination = .photos
        options.alsoKeepCopy = false
        options.deleteAfterImport = deleteAfter
        options.rememberDelete = false
        model.options = options

        let vanishing = DeepTestFaults.plan?.action == "vanish"
        let cardURL = DeepTest.card(card)
        let goneURL = DeepTest.cardsRoot.appendingPathComponent(card + ".gone", isDirectory: true)
        if vanishing {
            DeepTestFaults.setHandler { _ in
                try? FileManager.default.moveItem(at: cardURL, to: goneURL)
                DeepTest.log("card \(card) removed")
            }
        }

        update("Importing card \(card)")
        let first = await runImport(label: "run")
        result["run"] = first
        if let check = first["cardFinishedCheck"] as? [String: Any] {
            checks.append(DeepCheck(name: check["name"] as? String ?? "", ok: check["ok"] as? Bool ?? false,
                                    detail: check["detail"] as? String ?? ""))
        }
        var failureLines = failures()

        if vanishing {
            DeepTestFaults.setHandler(nil)
            let summary = model.summary
            let entry = model.history.first
            let stopped = summary?.stopReason != nil || summary?.stopCause != nil
            checks.append(DeepCheck(name: "card removed: the import stops with a clear reason", ok: stopped,
                                    detail: "stopReason \(summary?.stopReason?.rawValue ?? "none"), cause \(summary?.stopCause?.title ?? "none"), "
                                        + "outcome \(entry?.outcome.rawValue ?? "-"), \(summary?.failed.count ?? 0) failed: "
                                        + "\(summary?.failed.prefix(3).map { "\($0.name) [\($0.cause?.title ?? "-")]" } ?? [])"))
            let pending = DeepVerifier.sessions(ofCard: card).first
            let toDo = pending?.remaining(includingFailed: false).count ?? 0
            checks.append(DeepCheck(name: "card removed: what was not imported stays to do (Resume)", ok: toDo > 0,
                                    detail: "\(toDo) to do in the journal; \(pending?.statuses.values.filter { if case .failed = $0 { return true }; return false }.count ?? 0) marked failed"))
            try? FileManager.default.moveItem(at: goneURL, to: cardURL)
            update("Card back: resuming")
            let reopened = await open(card)
            result["reopened"] = reopened.detail
            let second = await runImport(label: "resume")
            result["resume"] = second
            failureLines += failures()
            if let state = DeepVerifier.sessions(ofCard: card).first, !state.isComplete {
                // What a person would do next: Retry for items marked failed while the card was gone.
                result["retryNeeded"] = state.remaining(includingFailed: true).count
            }
        }

        if deleteAfter {
            let deletable = Set(model.deletableItems.map(\.relativePath))
            let importedFiles = Set(manifest.units.flatMap { unit -> [String] in
                let folder = (unit.relativePath as NSString).deletingLastPathComponent
                return [unit.relativePath] + (unit.raw.map { ["\(folder)/\($0)"] } ?? [])
            })
            checks.append(DeepCheck(name: "delete offers only verified, imported files", ok: deletable.isSubset(of: importedFiles),
                                    detail: "\(deletable.count) offered; not imported but offered: \(Array(deletable.subtracting(importedFiles)).prefix(5))"))
            checks.append(DeepCheck(name: "delete offers every verified file", ok: deletable == importedFiles,
                                    detail: "\(deletable.count) of \(importedFiles.count)"))
            model.deleteFromSource()
            let deleted = await DeepTestRunner.waitUntil(60) { self.model.deleteReport != nil }
            let report = model.deleteReport
            result["deleteReport"] = ["deleted": report?.deleted.count ?? -1, "failed": report?.failed.map { "\($0.0): \($0.1)" } ?? []] as [String: Any]
            let remaining = Set(DeepVerifier.cardFiles(card))
            let expectedRemaining = Set(manifest.allFiles).subtracting(deletable)
            checks.append(DeepCheck(name: "after delete the card holds exactly the files not imported", ok: deleted && remaining == expectedRemaining,
                                    detail: "left \(remaining.sorted().prefix(6)); unexpected \(Array(remaining.symmetricDifference(expectedRemaining)).prefix(6))"))
        }

        DeepTest.log("\(card): verifying")
        let after = DeepPhotos.count()
        result["assetsAfter"] = after
        result["assetsAdded"] = after - before
        let verifyStart = Date()
        let verification = DeepVerifier.verify(manifest, expect: expect, failures: failureLines)
        result["verifySeconds"] = Date().timeIntervalSince(verifyStart)
        DeepTest.log("\(card): verified in \(Int(Date().timeIntervalSince(verifyStart))) s")
        result["verify"] = verification.info
        checks += verification.checks
        if let summary = model.summary {
            checks.append(DeepCheck(name: "timing line in the report", ok: !summary.timings.line.isEmpty || summary.imported == 0,
                                    detail: summary.timings.line))
        }
        result["checks"] = checks.map(\.json)
        result["failedChecks"] = checks.filter { !$0.ok }.count
        result["importLogTail"] = Array(ImportLog.shared.lines(limit: 1500).filter { !$0.contains("  Imported ") }.suffix(120))
        return result
    }
}
#endif
