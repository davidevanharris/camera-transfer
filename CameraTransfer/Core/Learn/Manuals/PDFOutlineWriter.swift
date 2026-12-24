import Foundation
import PDFKit

/// Writes a PDF with an outline (the contents a reader shows in its sidebar).
///
/// PDFKit leaves out an outline set on a document that was opened from data when it writes that document back
/// (`dataRepresentation()` and `write(to:)` both drop it on current systems), so the outline is set on a new
/// document that holds copies of the pages, which keeps it.
enum PDFOutlineWriter {
    /// One entry: its label and the index of the page it opens.
    struct Entry: Equatable, Sendable {
        var label: String
        var page: Int
    }

    /// A new document with copies of `source`'s pages, `entries` as its outline (entries whose page does not
    /// exist are left out) and `title` as its title when given.
    static func document(pagesOf source: PDFDocument, outline entries: [Entry], title: String? = nil) -> PDFDocument {
        let document = PDFDocument()
        for index in 0..<source.pageCount {
            guard let page = source.page(at: index)?.copy() as? PDFPage else { continue }
            document.insert(page, at: document.pageCount)
        }
        if !entries.isEmpty {
            let root = PDFOutline()
            for entry in entries {
                guard let target = document.page(at: entry.page) else { continue }
                let item = PDFOutline()
                item.label = entry.label
                item.destination = PDFDestination(page: target, at: CGPoint(x: 0, y: target.bounds(for: .mediaBox).height))
                root.insertChild(item, at: root.numberOfChildren)
            }
            document.outlineRoot = root
        }
        if let title { document.documentAttributes = [PDFDocumentAttribute.titleAttribute: title] }
        return document
    }

    /// The PDF data of `document(pagesOf:outline:title:)`; nil when PDFKit cannot write it.
    static func data(pagesOf source: PDFDocument, outline entries: [Entry], title: String? = nil) -> Data? {
        document(pagesOf: source, outline: entries, title: title).dataRepresentation()
    }
}
