import Foundation

/// Sharing results by hand: "Send Results" makes one file (AirDrop, Files), and opening such a file on the
/// other device merges it. Works today without any account.
enum ResultsManualShare {
    struct Outcome: Equatable, Sendable {
        var message: String
        var summary: ResultsImportSummary?
    }

    /// Writes this device's results (with analyses) to a new file in `folder` and returns it.
    static func makeFile(engine: ResultsSyncEngine, folder: URL = FileManager.default.temporaryDirectory
                            .appendingPathComponent("ResultsShare", isDirectory: true),
                         date: Date = Date()) async throws -> URL {
        let document = await engine.exportDocument(includeAnalyses: true)
        let data = try ResultsFileCodec.encode(document)
        let fileManager = FileManager.default
        // Only this app's own temporary folder is emptied (earlier shared files).
        try? fileManager.removeItem(at: folder)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(ResultsSyncWording.fileName(date))
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Whether a file opened in the app (AirDrop, Files, a link) is a results file.
    static func isResultsFile(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == ResultsFileCodec.fileExtension
    }

    /// Reads and merges a results file. Never throws; the outcome says in words what happened.
    static func open(_ url: URL, engine: ResultsSyncEngine) async -> Outcome {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try await Task.detached(priority: .userInitiated) {
                var coordinated: Data?
                var failure: Error?
                var coordinationError: NSError?
                NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
                    // A file far larger than any results file (a renamed video) is not read into memory.
                    let size = (try? readURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                    guard size <= ResultsFileCodec.maxFileBytes else {
                        failure = ResultsFileCodec.ReadError.unreadable
                        return
                    }
                    do { coordinated = try Data(contentsOf: readURL) } catch { failure = error }
                }
                if let error = failure ?? coordinationError { throw error }
                return coordinated ?? Data()
            }.value
        } catch {
            return Outcome(message: ResultsSyncWording.unreadable)
        }
        return await open(data, engine: engine)
    }

    static func open(_ data: Data, engine: ResultsSyncEngine) async -> Outcome {
        do {
            let document = try ResultsFileCodec.decode(data)
            let summary = await engine.importDocuments([document])
            return Outcome(message: ResultsSyncWording.importMessage(summary), summary: summary)
        } catch ResultsFileCodec.ReadError.newerVersion {
            return Outcome(message: ResultsSyncWording.newer)
        } catch {
            return Outcome(message: ResultsSyncWording.unreadable)
        }
    }
}
