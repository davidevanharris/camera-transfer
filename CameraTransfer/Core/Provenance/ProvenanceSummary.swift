import Foundation

// What the UI shows about a photo's provenance, as pure values. Two sources fit the same protocol:
// C2PA Content Credentials (read and partly checked by this app) and Apple Reference Image (detected
// through PhotoKit on iOS 27). Wording rule: never claim "verified". There is no success tone, so no
// view can paint a green check from these values.

enum ProvenanceKind: String, Equatable, Sendable {
    case contentCredentials
    case appleReferenceImage
}

/// Deliberately without a "success" case.
enum ProvenanceTone: Equatable, Sendable {
    case neutral
    case attention
    case problem
}

struct ProvenanceSummary: Equatable, Sendable {
    var kind: ProvenanceKind
    /// "Content Credentials" / "Apple Reference Image".
    var title: String
    /// One line for lists and inspectors.
    var headline: String
    /// Further lines, most useful first.
    var details: [String]
    /// What was and was not checked, in plain words.
    var verification: String
    var tone: ProvenanceTone
}

/// A small marker for grid cells. One per photo; the most important wins.
enum ProvenanceBadge: Int, Equatable, Comparable, Sendable {
    case none = 0
    case appleReferenceImage = 1
    case contentCredentials = 2
    case aiContent = 3
    case problem = 4

    static func < (lhs: ProvenanceBadge, rhs: ProvenanceBadge) -> Bool { lhs.rawValue < rhs.rawValue }

    /// SF Symbols suggestion (none of them a check mark).
    var symbolName: String? {
        switch self {
        case .none: return nil
        case .appleReferenceImage: return "camera.aperture"
        case .contentCredentials: return "info.circle"
        case .aiContent: return "sparkles"
        case .problem: return "exclamationmark.triangle"
        }
    }

    var accessibilityLabel: String? {
        switch self {
        case .none: return nil
        case .appleReferenceImage: return "Has an Apple Reference Image"
        case .contentCredentials: return "Has Content Credentials"
        case .aiContent: return "Content Credentials mention AI-generated content"
        case .problem: return "Content Credentials do not match this file or are damaged"
        }
    }

    /// The badge for a photo with several reports.
    static func decide(_ reports: [any ProvenanceReport]) -> ProvenanceBadge {
        reports.map { $0.badge }.max() ?? ProvenanceBadge.none
    }
}

/// Whether an Apple Reference Image is attached. `unknown` before iOS 27 or when PhotoKit cannot say.
enum ReferenceImagePresence: Equatable, Sendable {
    case present
    case absent
    case unknown
}

/// What the safety rules need to know about one photo.
struct ProvenanceFacts: Equatable, Sendable {
    var hasContentCredentials = false
    var referenceImage: ReferenceImagePresence = .unknown
    /// The asset was created by this app (camera import, RAW pairing), so it is not an iPhone capture.
    var createdByThisApp = false

    init(hasContentCredentials: Bool = false, referenceImage: ReferenceImagePresence = .unknown, createdByThisApp: Bool = false) {
        self.hasContentCredentials = hasContentCredentials
        self.referenceImage = referenceImage
        self.createdByThisApp = createdByThisApp
    }

    /// Combines what several reports say about the same photo.
    static func merge(_ reports: [any ProvenanceReport], createdByThisApp: Bool = false) -> ProvenanceFacts {
        var facts = ProvenanceFacts(createdByThisApp: createdByThisApp)
        for report in reports {
            let other = report.facts
            facts.hasContentCredentials = facts.hasContentCredentials || other.hasContentCredentials
            if other.referenceImage == .present || (other.referenceImage == .absent && facts.referenceImage == .unknown) {
                facts.referenceImage = other.referenceImage
            }
        }
        return facts
    }
}

/// The protocol the UI uses: one report per provenance source found for a photo.
protocol ProvenanceReport: Sendable {
    var kind: ProvenanceKind { get }
    var summary: ProvenanceSummary { get }
    var badge: ProvenanceBadge { get }
    var facts: ProvenanceFacts { get }
}

// MARK: - C2PA history and summary

/// What the manifests say happened, in the order they were written. Stated, not proven.
struct C2PAHistory: Equatable, Sendable {
    /// Generator of the oldest manifest, when it records a creation.
    var createdBy: String?
    /// The creation is a camera/scanner capture (IPTC digitalCapture, computationalCapture, film, print).
    var isCapture = false
    /// Software that recorded edits (action agents, or the generators of later manifests).
    var editedIn: [String] = []
    var hasEdits = false
    /// IPTC terms that mark AI-generated content.
    var aiMarkers: [String] = []
    /// IPTC terms that mark other computer-generated content.
    var syntheticMarkers: [String] = []
    var manifestCount = 0
    var ingredientTitles: [String] = []

    static let captureTerms: Set<String> = ["digitalCapture", "computationalCapture", "negativeFilm", "positiveFilm", "print"]
    static let aiTerms: Set<String> = ["trainedAlgorithmicMedia", "compositeWithTrainedAlgorithmicMedia"]
    static let syntheticTerms: Set<String> = ["algorithmicMedia", "compositeSynthetic"]
    /// Actions that do not change the content.
    static let nonEditActions: Set<String> = ["c2pa.created", "c2pa.opened", "c2pa.published", "c2pa.repackaged", "c2pa.managed"]

    init(manifests: [C2PAManifest]) {
        manifestCount = manifests.count
        for (index, manifest) in manifests.enumerated() {
            for action in manifest.actions {
                let base = C2PAReader.baseLabel(action.action)
                if let term = action.digitalSourceType {
                    if C2PAHistory.aiTerms.contains(term), !aiMarkers.contains(term) { aiMarkers.append(term) }
                    if C2PAHistory.syntheticTerms.contains(term), !syntheticMarkers.contains(term) { syntheticMarkers.append(term) }
                }
                if base == "c2pa.created" && index == 0 && createdBy == nil {
                    createdBy = action.softwareAgent ?? manifest.claimGenerator
                    isCapture = action.digitalSourceType.map { C2PAHistory.captureTerms.contains($0) } ?? false
                }
                if !C2PAHistory.nonEditActions.contains(base) {
                    hasEdits = true
                    let editor = action.softwareAgent ?? manifest.claimGenerator
                    if let editor, !editedIn.contains(editor) { editedIn.append(editor) }
                }
            }
            if index > 0, let generator = manifest.claimGenerator, !editedIn.contains(generator),
               manifest.actions.contains(where: { !C2PAHistory.nonEditActions.contains(C2PAReader.baseLabel($0.action)) }) {
                editedIn.append(generator)
            }
            ingredientTitles += manifest.ingredients.compactMap(\.title)
        }
    }
}

enum C2PASummaryBuilder {
    static func defaultDate(_ date: Date) -> String {
        DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
    }

    static func summary(store: C2PAManifestStore, validation: C2PAValidationReport, history: C2PAHistory,
                        formatDate: (Date) -> String = defaultDate) -> ProvenanceSummary {
        let active = store.active
        var headline: String
        if let creator = history.createdBy {
            headline = history.isCapture ? "Captured by \(creator)" : "Created by \(creator)"
        } else {
            headline = "Signed by \(active?.claimGenerator ?? "unknown software")"
        }
        if let time = active?.signature?.statedTime {
            headline += ", signed \(formatDate(time))"
        }
        if history.hasEdits {
            headline += history.editedIn.isEmpty ? "; edited" : "; edited in \(history.editedIn.joined(separator: ", "))"
        } else {
            headline += "; not edited"
        }
        if !history.aiMarkers.isEmpty {
            headline += "; contains AI-generated content markers"
        } else if !history.syntheticMarkers.isEmpty {
            headline += "; contains computer-generated content markers"
        }

        var details: [String] = []
        if let signer = active?.signature?.signer {
            details.append("Signer certificate: \(signer.subject.displayName) (issued by \(signer.issuer.displayName)), as stated in the manifest")
        }
        if let time = active?.signature?.statedTime {
            details.append("Signing time from the manifest's time-stamp: \(formatDate(time)) (time-stamp not verified)")
        } else {
            details.append("The manifest states no signing time")
        }
        if let generator = active?.claimGenerator {
            details.append("Written by: \(generator)")
        }
        if history.manifestCount > 1 {
            details.append("Edit history: \(history.manifestCount) manifests")
        }
        if !history.ingredientTitles.isEmpty {
            details.append("Made from: \(history.ingredientTitles.joined(separator: ", "))")
        }
        if !history.aiMarkers.isEmpty {
            details.append("AI markers (IPTC digital source type): \(history.aiMarkers.joined(separator: ", "))")
        }
        details += store.problems

        return ProvenanceSummary(kind: .contentCredentials,
                                 title: "Content Credentials",
                                 headline: headline,
                                 details: details,
                                 verification: verificationText(validation),
                                 tone: tone(validation: validation, history: history))
    }

    static func verificationText(_ validation: C2PAValidationReport) -> String {
        switch validation.level {
        case .intactSignerNotChecked:
            return "Checked on this device: the file matches its Content Credentials and the signature matches the certificate in them. The signer was not checked against the C2PA trust list (\(C2PAValidator.trustListNote))."
        case .partiallyChecked:
            let skipped = validation.checks.compactMap { check -> String? in
                if case .notChecked(let reason) = check { return reason }
                return nil
            }
            return "Partly checked on this device; not checked: \(skipped.joined(separator: "; ")). Present, not verified; \(C2PAValidator.trustListNote)."
        case .presentNotVerified:
            return "Present, not verified; \(C2PAValidator.trustListNote)."
        case .failed:
            return "Problem: \(validation.firstFailure ?? "a check failed")"
        }
    }

    static func tone(validation: C2PAValidationReport, history: C2PAHistory) -> ProvenanceTone {
        if validation.level == .failed { return .problem }
        if !history.aiMarkers.isEmpty { return .attention }
        return .neutral
    }

    /// Shown when Content Credentials are there but cannot be read. `reason` is the reader's technical
    /// detail (byte counts, parser errors): it stays in `C2PAReport.content` for debugging and is never
    /// shown, so the person sees what happened and what they can do instead.
    static func damagedSummary(format: C2PAContainerFormat, reason: String) -> ProvenanceSummary {
        ProvenanceSummary(kind: .contentCredentials,
                          title: "Content Credentials",
                          headline: "Content Credentials are present but damaged",
                          details: [damagedDetail],
                          verification: "Problem: the Content Credentials can't be read, so they were not checked.",
                          tone: .problem)
    }

    static let damagedDetail = "This file has Content Credentials, but they can't be read, so who made the photo and how it was edited can't be shown. The photo itself is not affected. A copy from the original source may have readable credentials."
}

/// Content Credentials found in one file.
struct C2PAReport: ProvenanceReport, Equatable {
    enum Content: Equatable, Sendable {
        case manifests(C2PAManifestStore, C2PAValidationReport, C2PAHistory)
        case damaged(C2PAContainerFormat, String)
    }

    var content: Content
    var summary: ProvenanceSummary

    var kind: ProvenanceKind { .contentCredentials }

    var badge: ProvenanceBadge {
        switch content {
        case .damaged:
            return .problem
        case .manifests(_, let validation, let history):
            if validation.level == .failed { return .problem }
            return history.aiMarkers.isEmpty ? .contentCredentials : .aiContent
        }
    }

    var facts: ProvenanceFacts { ProvenanceFacts(hasContentCredentials: true) }

    var validation: C2PAValidationReport? {
        if case .manifests(_, let validation, _) = content { return validation }
        return nil
    }

    var history: C2PAHistory? {
        if case .manifests(_, _, let history) = content { return history }
        return nil
    }

    /// Reads, checks and summarises the Content Credentials of a file's bytes; nil when there are none.
    /// With `sidecar` (the bytes of a ".c2pa" file next to the asset), the manifest comes from the
    /// sidecar and the hash binding is checked against `data`.
    static func inspect(_ data: Data, sidecar: Data? = nil,
                        formatDate: (Date) -> String = C2PASummaryBuilder.defaultDate) -> C2PAReport? {
        switch C2PAReader.read(data: sidecar ?? data) {
        case .none:
            return nil
        case .damaged(let format, let reason):
            return C2PAReport(content: .damaged(format, reason), summary: C2PASummaryBuilder.damagedSummary(format: format, reason: reason))
        case .store(let store):
            guard let active = store.active else { return nil }
            let validation = C2PAValidator.validate(active, in: store, fileData: data)
            let history = C2PAHistory(manifests: store.manifests)
            let summary = C2PASummaryBuilder.summary(store: store, validation: validation, history: history, formatDate: formatDate)
            return C2PAReport(content: .manifests(store, validation, history), summary: summary)
        }
    }
}
