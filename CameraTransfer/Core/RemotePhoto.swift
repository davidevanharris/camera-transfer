import Foundation

/// Broad category of a camera file, decided purely from its file extension.
enum FileKind: String, Codable, Sendable, CaseIterable {
    case jpeg
    case raw
    case video
    case other

    static let jpegExtensions: Set<String> = ["jpg", "jpeg"]
    static let rawExtensions: Set<String> = ["dng", "arw", "orf", "ori", "raf", "cr3", "nef", "rw2"]
    static let videoExtensions: Set<String> = ["mov", "mp4"]

    static func classify(filename: String) -> FileKind {
        let ext = (filename as NSString).pathExtension.lowercased()
        if jpegExtensions.contains(ext) { return .jpeg }
        if rawExtensions.contains(ext) { return .raw }
        if videoExtensions.contains(ext) { return .video }
        return .other
    }

    var label: String {
        switch self {
        case .jpeg: return "JPEG"
        case .raw: return "RAW"
        case .video: return "Video"
        case .other: return "File"
        }
    }

    var systemImage: String {
        switch self {
        case .jpeg: return "photo"
        case .raw: return "camera.aperture"
        case .video: return "video"
        case .other: return "doc"
        }
    }
}

/// A file that lives on the camera's memory card.
struct RemotePhoto: Identifiable, Hashable, Codable, Sendable {
    /// Stable identifier: "[<storage>/]<folder>/<filename>".
    let id: String
    /// Folder on the camera, e.g. "100RICOH" (Ricoh) or "/DCIM/100OMSYS" (OM System).
    let folder: String
    let filename: String
    let size: Int64?
    let date: Date?
    let kind: FileKind
    /// Ricoh storage name ("in" = internal memory, "sd1" = SD card); nil when the camera has one storage.
    let storage: String?

    init(folder: String, filename: String, size: Int64? = nil, date: Date? = nil, storage: String? = nil) {
        self.folder = folder
        self.filename = filename
        self.size = size
        self.date = date
        self.storage = storage
        self.kind = FileKind.classify(filename: filename)
        let path: String
        if folder.isEmpty {
            path = filename
        } else if folder.hasSuffix("/") {
            path = folder + filename
        } else {
            path = folder + "/" + filename
        }
        if let storage, !storage.isEmpty {
            self.id = storage + (path.hasPrefix("/") ? "" : "/") + path
        } else {
            self.id = path
        }
    }

    /// Path on the camera without the storage prefix.
    var cameraPath: String {
        if folder.isEmpty { return filename }
        return folder.hasSuffix("/") ? folder + filename : folder + "/" + filename
    }
}

/// How the app reaches a camera.
enum CameraRoute: Equatable, Sendable {
    /// Bluetooth wake, then the camera's Wi-Fi + HTTP API (RicohClient).
    case ricohWiFi
    /// Camera Wi-Fi + OI.Share-style HTTP API (OlympusClient).
    case olympusWiFi
    /// The camera pushes files to the app's FTP server.
    case ftpPush
    /// No wireless route: memory card in a card reader, or the camera as a USB drive.
    case cardOrUSB
    /// DJI: Bluetooth (DJI's R SDK remote; DUML pairing and wake), then the camera's Wi-Fi with a UDP
    /// datalink for the file list and HTTP for the files (experimental). Card or USB stays available.
    case djiWiFi
}

/// The supported cameras. The raw values are stored on disk (download indexes, auto-transfer
/// baselines, the photo link store) and must never change: `.olympus` is the OM-3 and keeps its
/// pre-OM-5 identity so existing data stays valid.
enum CameraModel: String, CaseIterable, Identifiable, Codable, Sendable {
    case ricoh
    case sony
    case olympus
    case om5
    case djiAction6

    var id: String { rawValue }

    /// Order of the rows in the Cameras tab.
    static let displayOrder: [CameraModel] = [.olympus, .om5, .ricoh, .djiAction6, .sony]

    /// Cameras whose files can be browsed and downloaded over Wi-Fi (CameraBrowserViewModel).
    static var wifiCameras: [CameraModel] {
        displayOrder.filter(\.supportsWiFiBrowsing)
    }

    var displayName: String {
        switch self {
        case .ricoh: return "Ricoh GR IV"
        case .sony: return "Sony A7CR"
        case .olympus: return "OM System OM-3"
        case .om5: return "OM System OM-5"
        case .djiAction6: return "DJI Osmo Action 6"
        }
    }

    var shortName: String {
        switch self {
        case .ricoh: return "GR IV"
        case .sony: return "A7CR"
        case .olympus: return "OM-3"
        case .om5: return "OM-5"
        case .djiAction6: return "Action 6"
        }
    }

    /// Folder name inside the app's Documents directory.
    var folderName: String { displayName }

    var route: CameraRoute {
        switch self {
        case .ricoh: return .ricohWiFi
        case .olympus, .om5: return .olympusWiFi
        case .sony: return .ftpPush
        case .djiAction6: return .djiWiFi
        }
    }

    var supportsWiFiBrowsing: Bool {
        route == .ricohWiFi || route == .olympusWiFi || route == .djiWiFi
    }

    /// One short line for the Cameras list.
    var connectionSummary: String {
        switch self {
        case .olympus: return "Camera Wi-Fi (join it in iOS Settings)"
        case .om5: return "Camera Wi-Fi, as the OM-3 (unverified)"
        case .ricoh: return "Bluetooth wake-up, then camera Wi-Fi"
        case .djiAction6: return "Card or USB; Bluetooth remote; Wi-Fi transfer (experimental)"
        case .sony: return "Camera sends files to this phone (FTP)"
        }
    }

    var systemImage: String {
        switch self {
        case .olympus, .om5: return "camera.aperture"
        case .ricoh: return "camera"
        case .djiAction6: return "sdcard"
        case .sony: return "antenna.radiowaves.left.and.right"
        }
    }
}
