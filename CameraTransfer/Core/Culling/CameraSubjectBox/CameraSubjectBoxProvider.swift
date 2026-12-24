import Foundation

/// Gives Cull the camera's own subject detection for a file, when the camera wrote one (OM SYSTEM and newer
/// Olympus bodies). Reads only the file's metadata bytes (the JPEG Exif segment, about 40 KB, or a RAW's
/// directories and MakerNote), never the picture. Safe to call from any thread.
///
/// Photos library items: `PHImageManager` gives a rendered image without the MakerNote, so the analysis of a
/// Photos item has no camera box; reading one would need the original resource's bytes through
/// `PHAssetResourceManager.requestData(for:options:...)` (see docs/CAMERA-SUBJECT-BOX.md for the cost).
enum CameraSubjectBoxProvider {
    /// File types that can carry it: OM SYSTEM / Olympus JPEG and ORF (other TIFF-based files are tried too;
    /// a MakerNote of another make gives nil after reading its first bytes).
    static let extensions: Set<String> = ["jpg", "jpeg", "orf", "ori", "tif", "tiff"]

    /// The camera's boxes for the file at `url`, or nil (no such data, another make, an unreadable file).
    static func box(for url: URL) -> CameraSubjectBox? {
        guard extensions.contains(url.pathExtension.lowercased()) else { return nil }
        return CameraSubjectBoxReader.read(url: url)
    }

    /// The boxes reduced to what Cull may use (see `CameraSubjectBox.prior`), or nil.
    static func prior(for url: URL) -> CameraSubjectPrior? {
        box(for: url)?.prior
    }
}
