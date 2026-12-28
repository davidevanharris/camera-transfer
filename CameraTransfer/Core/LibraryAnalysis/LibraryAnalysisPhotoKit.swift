import Foundation
import Photos
import ImageIO
import UIKit

// The real Library Analysis library and photo reader. Everything is read from this device only: every
// PhotoKit request here has network access off, so a photo whose original is only in iCloud is never
// downloaded. Its camera details are counted as "not on this device"; its pixels are measured from the
// small copy Photos keeps on the device when there is one.

/// Photos access, as the analysis needs it.
enum LAPhotoAccess {
    static func current() -> LAAccess {
        switch CullPhotosAccess.level {
        case .full: return .full
        case .limited: return .limited
        case .notDetermined, .denied, .restricted: return .none
        }
    }

    /// The photos the app can see (with limited access, the ones the person selected). Off the main thread.
    static func visibleIdentifiers() -> Set<String> {
        var ids: Set<String> = []
        PHAsset.fetchAssets(with: .image, options: nil).enumerateObjects { asset, _, _ in ids.insert(asset.localIdentifier) }
        return ids
    }
}

struct LAPhotoLibrary: LALibrary {
    var calendar: Calendar = .current

    func access() -> LAAccess { LAPhotoAccess.current() }

    private static func options(predicate: NSPredicate?, ascending: Bool, limit: Int = 0) -> PHFetchOptions {
        let options = PHFetchOptions()
        options.predicate = predicate
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: ascending)]
        options.includeAssetSourceTypes = [.typeUserLibrary]
        options.includeHiddenAssets = false
        options.wantsIncrementalChangeDetails = false
        if limit > 0 { options.fetchLimit = limit }
        return options
    }

    private func range(of year: Int) -> (start: Date, end: Date)? {
        guard let start = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = calendar.date(byAdding: .year, value: 1, to: start) else { return nil }
        return (start, end)
    }

    private func predicate(year: Int) -> NSPredicate? {
        if year == 0 { return NSPredicate(format: "creationDate == nil") }
        guard let range = range(of: year) else { return nil }
        return NSPredicate(format: "creationDate >= %@ AND creationDate < %@", range.start as NSDate, range.end as NSDate)
    }

    func years() async -> [LAYearCount] {
        guard access() != .none else { return [] }
        let newest = PHAsset.fetchAssets(with: .image, options: Self.options(predicate: NSPredicate(format: "creationDate != nil"), ascending: false, limit: 1))
        let oldest = PHAsset.fetchAssets(with: .image, options: Self.options(predicate: NSPredicate(format: "creationDate != nil"), ascending: true, limit: 1))
        var result: [LAYearCount] = []
        if let last = newest.firstObject?.creationDate, let first = oldest.firstObject?.creationDate {
            let to = calendar.component(.year, from: last)
            let from = max(1800, calendar.component(.year, from: first))
            if to >= from {
                for year in stride(from: to, through: from, by: -1) {
                    guard let predicate = predicate(year: year) else { continue }
                    let count = PHAsset.fetchAssets(with: .image, options: Self.options(predicate: predicate, ascending: false)).count
                    if count > 0 { result.append(LAYearCount(year: year, count: count)) }
                }
            }
        }
        let undated = PHAsset.fetchAssets(with: .image, options: Self.options(predicate: predicate(year: 0), ascending: false)).count
        if undated > 0 { result.append(LAYearCount(year: 0, count: undated)) }
        return result
    }

    func stubs(year: Int) async -> [LAAssetStub] {
        guard access() != .none, let predicate = predicate(year: year) else { return [] }
        let assets = PHAsset.fetchAssets(with: .image, options: Self.options(predicate: predicate, ascending: false))
        var result: [LAAssetStub] = []
        result.reserveCapacity(assets.count)
        // In batches with their own autorelease pool: a year can have tens of thousands of photos.
        let batch = 500
        var start = 0
        while start < assets.count {
            let end = min(assets.count, start + batch)
            autoreleasepool {
                assets.enumerateObjects(at: IndexSet(integersIn: start..<end), options: []) { asset, _, _ in
                    result.append(Self.stub(asset))
                }
            }
            start = end
            if Task.isCancelled { break }
        }
        return result
    }

    static func stub(_ asset: PHAsset) -> LAAssetStub {
        var subtypes: LASubtypes = []
        let kinds = asset.mediaSubtypes
        if kinds.contains(.photoScreenshot) { subtypes.insert(.screenshot) }
        if kinds.contains(.photoPanorama) { subtypes.insert(.panorama) }
        if kinds.contains(.photoLive) { subtypes.insert(.livePhoto) }
        if kinds.contains(.photoHDR) { subtypes.insert(.hdr) }
        if kinds.contains(.photoDepthEffect) { subtypes.insert(.depthEffect) }
        return LAAssetStub(id: asset.localIdentifier,
                           modified: (asset.modificationDate ?? asset.creationDate)?.timeIntervalSince1970 ?? 0,
                           created: asset.creationDate?.timeIntervalSince1970,
                           favorite: asset.isFavorite,
                           burstID: asset.burstIdentifier,
                           burstRepresentative: asset.representsBurst,
                           subtypes: subtypes,
                           pixelWidth: asset.pixelWidth,
                           pixelHeight: asset.pixelHeight)
    }
}

enum LAReadError: Error {
    case missing
}

/// Reads one photo: its camera details from the file header, then its pixels from a small copy.
final class LAPhotoKitAnalyzer: LAAnalyzing, @unchecked Sendable {
    let pixels: LAPixelAnalyzer
    /// Long edge of the copy measured (pixels).
    var imageSide: CGFloat = 512

    init(pixels: LAPixelAnalyzer = LAPixelAnalyzer()) {
        self.pixels = pixels
    }

    func releaseMemory() { pixels.releaseMemory() }

    func analyze(_ stub: LAAssetStub) async throws -> LARecord {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [stub.id], options: nil).firstObject else {
            throw LAReadError.missing
        }
        var record = LARecord(stub: stub)
        if record.isScreenshot {
            // Nothing to learn from a screenshot's file; it is counted and left out of the photo statistics.
            record.exifState = .skipped
            return record
        }
        let details = await LAExifReader.read(asset)
        record.exifState = details.state
        record.exif = details.exif
        try Task.checkCancellation()
        if let image = await LAImageLoader.image(of: asset, side: imageSide) {
            try Task.checkCancellation()
            let landscape = stub.pixelWidth > stub.pixelHeight
            record.pixels = pixels.analyze(image, measureSlide: landscape && stub.pixelWidth >= NegativeSpace.minimumWidth)
        } else {
            record.pixels.notOnDevice = true
        }
        record.slideScore = NegativeSpace.slideScore(measure: record.pixels.slide, aesthetics: record.pixels.aesthetics,
                                                     width: stub.pixelWidth, height: stub.pixelHeight,
                                                     isUtility: record.pixels.isUtility)
        return record
    }
}

/// The small copy of a photo, from this device only.
enum LAImageLoader {
    static func image(of asset: PHAsset, side: CGFloat) async -> CGImage? {
        if let image = await request(asset, side: side, mode: .highQualityFormat) { return image }
        // No local copy at that size: the fast format is whatever small copy is on the device.
        return await request(asset, side: side, mode: .fastFormat)
    }

    private static func request(_ asset: PHAsset, side: CGFloat, mode: PHImageRequestOptionsDeliveryMode) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = false
        options.deliveryMode = mode
        options.resizeMode = .fast
        options.isSynchronous = false
        options.version = .current
        let box = LAImageRequestBox()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<CGImage?, Never>) in
                let once = LAOnce(continuation)
                let id = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                               contentMode: .aspectFit, options: options) { image, info in
                    // A degraded first result may come before the final one; only the final one counts.
                    if (info?[PHImageResultIsDegradedKey] as? Bool) == true, mode == .highQualityFormat { return }
                    once.resume(image?.cgImage)
                }
                box.set(id) { once.resume(nil) }
            }
        } onCancel: {
            box.cancel()
        }
    }
}

final class LAImageRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var id: PHImageRequestID?
    private var finish: (() -> Void)?
    private var cancelled = false

    func set(_ id: PHImageRequestID, finish: @escaping () -> Void) {
        lock.lock()
        self.id = id
        self.finish = finish
        let already = cancelled
        lock.unlock()
        if already { cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let pending = (id, finish)
        lock.unlock()
        if let id = pending.0 { PHImageManager.default().cancelImageRequest(id) }
        pending.1?()
    }
}

/// Camera details from the first bytes of the photo's file, from this device only.
enum LAExifReader {
    static let headerBytes = 256 * 1024
    /// HEIF files can keep their details further in: one more, longer read up to this size.
    static let deeperBytes = 4 * 1024 * 1024

    static func read(_ asset: PHAsset) async -> (state: LAExifState, exif: LAExif) {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: [PHAssetResourceType] = [.photo, .alternatePhoto, .fullSizePhoto]
        let ordered = preferred.flatMap { type in resources.filter { $0.type == type } }
        let nonRAW = ordered.filter { RawPairing.role(of: $0.originalFilename) != .raw }
        guard let resource = nonRAW.first ?? ordered.first else { return (.noDetails, LAExif()) }
        let stream = PhotosResourceStream(resource: resource)
        switch await PhotosResourceBytes.read(stream, into: .prefix(limit: headerBytes), timeout: 20) {
        case .bytes(let data, let complete):
            if let exif = parse(data), !exif.isEmpty { return (.read, exif) }
            if complete { return (.noDetails, LAExif()) }
        case .notLocal:
            return (.notOnDevice, LAExif())
        default:
            return (.noDetails, LAExif())
        }
        // In memory (at most 4 MB, one photo at a time): through a temporary file, every such photo was written to
        // storage once more.
        switch await PhotosResourceBytes.read(stream, into: .prefix(limit: deeperBytes), timeout: 30) {
        case .bytes(let data, _):
            guard let exif = parse(data), !exif.isEmpty else { return (.noDetails, LAExif()) }
            return (.read, exif)
        case .notLocal:
            return (.notOnDevice, LAExif())
        default:
            return (.noDetails, LAExif())
        }
    }

    static func parse(_ data: Data) -> LAExif? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let source = CGImageSourceCreateIncremental(options)
        CGImageSourceUpdateData(source, data as CFData, false)
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
           properties[kCGImagePropertyExifDictionary] != nil || properties[kCGImagePropertyTIFFDictionary] != nil {
            return exif(from: properties)
        }
        // HEIF answers only when the data is marked complete (as Learn reads it): without this, a phone's HEIF
        // photo never gave its details, and each one was read again, deeper, for nothing.
        guard let whole = CGImageSourceCreateWithData(data as CFData, options), CGImageSourceGetCount(whole) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(whole, 0, options) as? [CFString: Any] else { return nil }
        return exif(from: properties)
    }

    /// Pure: the details from ImageIO's properties.
    static func exif(from properties: [CFString: Any]) -> LAExif {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let aux = properties[kCGImagePropertyExifAuxDictionary] as? [CFString: Any] ?? [:]
        func number(_ value: Any?) -> Double? {
            guard let value = (value as? NSNumber)?.doubleValue, value.isFinite, value > 0 else { return nil }
            return value
        }
        var result = LAExif()
        result.make = LANames.trimmed(tiff[kCGImagePropertyTIFFMake] as? String)
        result.model = LANames.trimmed(tiff[kCGImagePropertyTIFFModel] as? String)
        result.lens = LANames.trimmed(exif[kCGImagePropertyExifLensModel] as? String)
            ?? LANames.trimmed(aux[kCGImagePropertyExifAuxLensModel] as? String)
        result.focalLength = number(exif[kCGImagePropertyExifFocalLength])
        result.focalLength35 = number(exif[kCGImagePropertyExifFocalLenIn35mmFilm])
        result.fNumber = number(exif[kCGImagePropertyExifFNumber])
        result.exposureTime = number(exif[kCGImagePropertyExifExposureTime])
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first?.intValue, iso > 0 { result.iso = iso }
        result.hour = hour(exif[kCGImagePropertyExifDateTimeOriginal] as? String)
        // Crop factor from the focal plane resolution: sensor width = pixels / pixels per millimetre.
        if let resolution = number(exif[kCGImagePropertyExifFocalPlaneXResolution]) {
            let unit = (exif[kCGImagePropertyExifFocalPlaneResolutionUnit] as? NSNumber)?.intValue ?? 2
            let perMM: Double?
            switch unit {
            case 2: perMM = resolution / 25.4
            case 3: perMM = resolution / 10
            case 4: perMM = resolution
            default: perMM = nil
            }
            let width = number(exif[kCGImagePropertyExifPixelXDimension]) ?? number(properties[kCGImagePropertyPixelWidth])
            let height = number(exif[kCGImagePropertyExifPixelYDimension]) ?? number(properties[kCGImagePropertyPixelHeight])
            if let perMM, perMM > 0, let width, let height {
                let sensorWidth = max(width, height) / perMM
                let crop = 36 / sensorWidth
                if crop.isFinite, crop >= 0.9, crop <= 12 { result.cropFactor = (crop * 100).rounded() / 100 }
            }
        }
        if result.cropFactor == nil, let focal = result.focalLength, let focal35 = result.focalLength35 {
            let crop = focal35 / focal
            if crop.isFinite, crop >= 0.9, crop <= 12 { result.cropFactor = (crop * 100).rounded() / 100 }
        }
        return result
    }

    /// "2024:05:01 16:20:03" -> 16.
    static func hour(_ text: String?) -> Int? {
        guard let text, text.count >= 13 else { return nil }
        let start = text.index(text.startIndex, offsetBy: 11)
        let end = text.index(start, offsetBy: 2)
        guard let hour = Int(text[start..<end]), (0..<24).contains(hour) else { return nil }
        return hour
    }
}

/// What the device is doing (thermal state, Low Power Mode, background, memory warnings).
struct LASystemConditions: LAConditions {
    init() {
        AnalysisMemoryPressure.shared.startListening()
    }

    var thermal: NightConditions.Thermal { NightConditions.thermal(ProcessInfo.processInfo.thermalState) }
    var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    var isBackground: Bool { BackgroundCompute.isBackground }
    func secondsSinceMemoryWarning() -> TimeInterval? { AnalysisMemoryPressure.shared.secondsSinceWarning() }
    var memoryShort: Bool {
        AnalysisLoad.shouldPause(background: BackgroundCompute.isBackground, availableMB: AnalysisLoad.availableMemoryMB())
    }
}
