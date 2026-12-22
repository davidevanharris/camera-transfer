import Foundation
import Photos
import PhotosUI
import UIKit

// Culling's view of Photos library access. Status and requests go through the app-wide `PhotoAccess`;
// this type only adds the culling-specific levels and the limited-library picker.

/// What culling may do with the Photos library.
enum CullPhotosAccessLevel: Equatable, Sendable {
    /// Never asked for read access (add-only may still be granted).
    case notDetermined
    /// Read access refused (the app may still add photos with add-only access).
    case denied
    /// Parental controls / MDM.
    case restricted
    /// Only the photos the user picked (plus the ones the app added) are visible.
    case limited
    /// The whole library is visible. Used only on this device: the app makes no network connections.
    case full

    var canRead: Bool { self == .limited || self == .full }

    var label: String {
        switch self {
        case .notDetermined: return "Add to Photos only (not asked)"
        case .denied: return "Add to Photos only"
        case .restricted: return "Restricted"
        case .limited: return "Limited (selected photos)"
        case .full: return "Full access to Photos"
        }
    }
}

enum CullPhotosAccess {
    static var level: CullPhotosAccessLevel {
        map(PhotoAccess.readWriteStatus())
    }

    /// Shows iOS's Photos access prompt (the user chooses Limited or Full there).
    static func request() async -> CullPhotosAccessLevel {
        map(await PhotoAccess.requestReadWrite())
    }

    /// Albums ("Cull – Keepers" / "Cull – Rejects") follow the app-wide rule: the "Full library" mode in
    /// Settings and iOS Full Access.
    static var canUseAlbums: Bool {
        PhotoAccess.hasFullLibrary()
    }

    /// Lets the user change the limited selection. Returns only the identifiers newly selected.
    /// Does nothing (returns []) unless access is Limited.
    @MainActor
    static func presentLimitedPicker() async -> [String] {
        guard level == .limited, let controller = topViewController() else { return [] }
        return await PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller)
    }

    static func map(_ status: PHAuthorizationStatus) -> CullPhotosAccessLevel {
        switch status {
        case .notDetermined: return .notDetermined
        case .restricted: return .restricted
        case .denied: return .denied
        case .limited: return .limited
        case .authorized: return .full
        @unknown default: return .denied
        }
    }

    @MainActor
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
        var controller = window?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
