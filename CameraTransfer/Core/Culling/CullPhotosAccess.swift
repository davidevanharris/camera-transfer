import Foundation
import Photos
import PhotosUI
import UIKit

// The ONE place where culling checks and requests Photos library access. The `importer` branch introduces a
// central `PhotoAccess` type with a "Photos library access" setting; when the branches merge, replace the
// bodies below with calls to it (the rest of culling only uses `CullPhotosAccess`).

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
        case .notDetermined: return "Add only (not asked)"
        case .denied: return "Add only"
        case .restricted: return "Restricted"
        case .limited: return "Limited (selected photos)"
        case .full: return "Full library"
        }
    }
}

enum CullPhotosAccess {
    static var level: CullPhotosAccessLevel {
        map(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    /// Shows iOS's Photos access prompt (the user chooses Limited or Full there).
    static func request() async -> CullPhotosAccessLevel {
        map(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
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
