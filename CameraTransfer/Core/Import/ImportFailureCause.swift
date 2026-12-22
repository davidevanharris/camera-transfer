import Foundation

/// Which step of an import an error happened in (for the cause and the log).
enum ImportPhase: String, Codable, Sendable {
    case checking
    case copying
    case keepingCopy
    case delivering
    case recording
}

/// The underlying error, kept for the report and the log (never just "failed").
struct ImportErrorDetail: Codable, Equatable, Sendable {
    var domain: String
    var code: Int
    var description: String

    init(domain: String, code: Int, description: String) {
        self.domain = domain
        self.code = code
        self.description = description
    }

    init(_ error: Error) {
        let ns = error as NSError
        domain = ns.domain
        code = ns.code
        description = CameraError.userMessage(for: error, baseURL: nil)
    }

    /// "NSCocoaErrorDomain 640: description".
    var line: String { "\(domain) \(code): \(description)" }
}

/// Why an item (or a whole import) did not go through, in plain words, with the next step.
enum ImportFailureCause: Codable, Equatable, Sendable {
    /// The card, reader or camera went away during the import.
    case sourceDisconnected
    /// One file could not be read from the card.
    case readError(file: String)
    /// This device ran out of space (bytes needed, bytes free when known).
    case storageFull(needed: Int64?, free: Int64?)
    /// Photos did not accept the item: the format, a permission change, or the library was busy.
    case photosUnsupported
    case photosPermission
    case photosBusy
    /// iOS suspended the app or ended its background time.
    case suspended
    /// Access to the chosen card folder (security-scoped) was lost.
    case folderAccessLost
    /// The app could not check or record what is already imported.
    case duplicateCheckFailed
    case cancelled
    case unknown(ImportErrorDetail)

    /// Whether the rest of the import cannot continue (the run stops and can be resumed).
    var stopsImport: Bool {
        switch self {
        case .sourceDisconnected, .storageFull, .suspended, .folderAccessLost, .cancelled, .photosPermission: return true
        default: return false
        }
    }

    /// One sentence: what happened.
    var summary: String {
        switch self {
        case .sourceDisconnected:
            return "The card or camera was disconnected during the import."
        case .readError(let file):
            return "\(file) couldn't be read from the card."
        case .storageFull(let needed, let free):
            if let needed, let free {
                return "This device is out of space: it needs \(ImportFormat.bytes(needed)) and has \(ImportFormat.bytes(free)) free."
            }
            return "This device is out of space."
        case .photosUnsupported:
            return "Photos didn't accept the item; the file may be damaged or in a format Photos can't open."
        case .photosPermission:
            return "Photos access was turned off for this app, so nothing more can be added."
        case .photosBusy:
            return "The Photos library was busy (for example syncing with iCloud) and didn't take the item."
        case .suspended:
            return "iOS paused the app before the import finished."
        case .folderAccessLost:
            return "The app lost permission to read the chosen card folder."
        case .duplicateCheckFailed:
            return "The app couldn't check or record what was already imported."
        case .cancelled:
            return "You stopped the import."
        case .unknown(let detail):
            return "Something unexpected went wrong (\(detail.domain) \(detail.code)): \(detail.description)"
        }
    }

    /// What to do next.
    var nextStep: String {
        switch self {
        case .sourceDisconnected:
            return "Reconnect the card or camera, keep the cable still, then tap Resume. Items already imported won't be imported again."
        case .readError:
            return "Try again later; if the same file keeps failing, copy it with a computer or check the card in the camera."
        case .storageFull:
            return "Free up space in iOS Settings › General › Storage, then tap Resume."
        case .photosUnsupported:
            return "Try importing it to Files instead (import options › Destination), then open it on a computer."
        case .photosPermission:
            return "Allow \u{201C}Add Photos Only\u{201D} or Full Access for this app in iOS Settings › Privacy & Security › Photos, then tap Resume."
        case .photosBusy:
            return "Wait a moment and tap Try again."
        case .suspended:
            return "Open the app and tap Resume. Keeping it open, or the device charging, helps long imports finish."
        case .folderAccessLost:
            return "Choose the card folder again (••• › Choose a folder), then tap Resume."
        case .duplicateCheckFailed:
            return "Tap Resume. If it happens again, share the report from Import history."
        case .cancelled:
            return "Tap Resume to carry on where it stopped."
        case .unknown:
            return "Tap Resume to try again. If it fails again, share the report."
        }
    }

    /// Short title for lists.
    var title: String {
        switch self {
        case .sourceDisconnected: return "Disconnected"
        case .readError: return "Couldn't read the file"
        case .storageFull: return "Out of space"
        case .photosUnsupported: return "Photos didn't accept it"
        case .photosPermission: return "Photos access off"
        case .photosBusy: return "Photos was busy"
        case .suspended: return "Paused by iOS"
        case .folderAccessLost: return "Folder access lost"
        case .duplicateCheckFailed: return "Couldn't check duplicates"
        case .cancelled: return "Stopped"
        case .unknown: return "Something went wrong"
        }
    }
}

/// Pure mapping from underlying errors to causes.
enum ImportFailureClassifier {
    static let photosDomain = "PHPhotosErrorDomain"
    static let imageCaptureDomains: Set<String> = ["com.apple.ImageCaptureCore", "ICErrorDomain", "ICReturnCodeErrorDomain"]

    /// - Parameters:
    ///   - file: the card-relative name of the file, for read errors.
    ///   - needed/free: space figures for out-of-space errors, when known.
    ///   - suspendedBySystem: iOS ended the app's background time (the run was stopped for that).
    static func classify(_ error: Error, phase: ImportPhase, file: String,
                         needed: Int64? = nil, free: Int64? = nil,
                         suspendedBySystem: Bool = false) -> ImportFailureCause {
        if suspendedBySystem { return .suspended }
        if error is CancellationError { return .cancelled }
        if let sourceError = error as? ImportSourceError {
            switch sourceError {
            case .notAvailable: return .sourceDisconnected
            case .sizeMismatch, .unknownItem: return .readError(file: file)
            case .deleteNotSupported: return .unknown(ImportErrorDetail(error))
            }
        }
        if error is PhotoExportError { return .photosPermission }
        if let delivery = error as? ImportDeliveryError {
            switch delivery {
            case .noAsset: return .photosBusy
            // Photos took the change but did not keep the item: it stays retryable.
            case .notKept: return .unknown(ImportErrorDetail(error))
            }
        }

        let ns = error as NSError
        // Look through to the underlying POSIX error when Foundation wraps one.
        let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError

        switch ns.domain {
        case NSCocoaErrorDomain:
            switch ns.code {
            case NSFileWriteOutOfSpaceError:
                return .storageFull(needed: needed, free: free)
            case NSFileReadNoPermissionError, NSFileWriteNoPermissionError:
                return phase == .copying ? .folderAccessLost : .unknown(ImportErrorDetail(error))
            case NSFileReadNoSuchFileError, NSFileNoSuchFileError:
                return phase == .copying ? .readError(file: file) : .unknown(ImportErrorDetail(error))
            case NSFileReadCorruptFileError, NSFileReadUnknownError, NSFileReadTooLargeError:
                if let underlying, underlying.domain == NSPOSIXErrorDomain {
                    return classifyPOSIX(underlying.code, error: error, phase: phase, file: file, needed: needed, free: free)
                }
                return .readError(file: file)
            case NSFileWriteUnknownError, NSFileWriteVolumeReadOnlyError:
                if let underlying, underlying.domain == NSPOSIXErrorDomain {
                    return classifyPOSIX(underlying.code, error: error, phase: phase, file: file, needed: needed, free: free)
                }
                return .unknown(ImportErrorDetail(error))
            default:
                if let underlying, underlying.domain == NSPOSIXErrorDomain {
                    return classifyPOSIX(underlying.code, error: error, phase: phase, file: file, needed: needed, free: free)
                }
                return phase == .recording || phase == .checking ? .duplicateCheckFailed : .unknown(ImportErrorDetail(error))
            }
        case NSPOSIXErrorDomain:
            return classifyPOSIX(ns.code, error: error, phase: phase, file: file, needed: needed, free: free)
        case photosDomain:
            switch ns.code {
            case 3305: return .storageFull(needed: needed, free: free)              // notEnoughSpace
            case 3310, 3311: return .photosPermission                             // accessRestricted, accessUserDenied
            case 3300, 3302, 3303, 3306: return .photosUnsupported                // changeNotSupported, invalid/missing resource, not supported for asset
            case -1, 3114, 3142, 3143, 3301, 3164, 3169: return .photosBusy       // internal, volume offline, library switching, interrupted, network
            default: return .unknown(ImportErrorDetail(error))
            }
        default:
            if imageCaptureDomains.contains(ns.domain) {
                // ImageCaptureCore: the device closed its session or went away (negative ICReturn codes
                // around -9900 are communication and device-state errors).
                if (-9999 ... -9900).contains(ns.code) { return .sourceDisconnected }
                return .readError(file: file)
            }
            if phase == .recording { return .duplicateCheckFailed }
            return .unknown(ImportErrorDetail(error))
        }
    }

    private static func classifyPOSIX(_ code: Int, error: Error, phase: ImportPhase, file: String,
                                      needed: Int64?, free: Int64?) -> ImportFailureCause {
        switch Int32(code) {
        case ENOSPC, EDQUOT: return .storageFull(needed: needed, free: free)
        case ENXIO, ENODEV, ENOTCONN, ESHUTDOWN, ENETDOWN: return .sourceDisconnected
        case EIO, EBADMSG, EILSEQ: return .readError(file: file)
        case EPERM, EACCES: return phase == .copying ? .folderAccessLost : .unknown(ImportErrorDetail(error))
        case ENOENT: return phase == .copying ? .readError(file: file) : .unknown(ImportErrorDetail(error))
        case ECANCELED: return .cancelled
        default: return .unknown(ImportErrorDetail(error))
        }
    }
}
