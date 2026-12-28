import Foundation
import ImageIO

/// Reads the shooting settings Learn needs from a photo's metadata: standard EXIF, plus a few maker-note
/// settings for OM System and Sony (`LearnMakerNotes`). Capture time, make, model and the basic exposure come from Cull's own reader
/// (`CullMetadataReader`), so both see a photo the same way. Metadata only, never pixels.
enum LearnExifReader {
    /// From an image source's properties (`CGImageSourceCopyPropertiesAtIndex`). nil without a camera make
    /// or model (screenshots, edited exports, and images from apps write none).
    static func shot(from properties: [CFString: Any], ref: LearnPhotoRef?, format: LearnFileFormat,
                     catalog: CameraCatalog? = CameraCatalog.shared) -> LearnShot? {
        let base = CullMetadataReader.metadata(from: properties)
        guard let camera = LearnCamera.identify(make: base.cameraMake, model: base.cameraModel, catalog: catalog) else { return nil }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        var shot = LearnShot(ref: ref, camera: camera)
        shot.date = base.date
        shot.localHour = hour(fromEXIF: exif[kCGImagePropertyExifDateTimeOriginal] as? String)
            ?? hour(fromEXIF: (properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFDateTime] as? String)
        shot.exposureTime = positive(base.shot?.exposureTime)
        shot.fNumber = positive(base.shot?.fNumber)
        shot.iso = base.shot?.iso.flatMap { $0 > 0 ? $0 : nil }
        shot.focalLength = positive(base.shot?.focalLength)
        shot.focalLength35 = positive(number(exif[kCGImagePropertyExifFocalLenIn35mmFilm]))
        if let apex = number(exif[kCGImagePropertyExifMaxApertureValue]), apex.isFinite, apex >= 0, apex < 16 {
            // APEX aperture value: f-number = 2^(AV / 2).
            shot.maxAperture = (pow(2, apex / 2) * 10).rounded() / 10
        }
        shot.program = LearnExposureProgram.from(exif: integer(exif[kCGImagePropertyExifExposureProgram]))
        // Phones write "Normal program" for their automatic mode: count it as Auto, which it is.
        if camera.family == .iPhone, shot.program == .program || shot.program == .unknown { shot.program = .auto }
        shot.metering = LearnMetering.from(exif: integer(exif[kCGImagePropertyExifMeteringMode]))
        if let bias = number(exif[kCGImagePropertyExifExposureBiasValue]), bias.isFinite, abs(bias) <= 10 {
            shot.exposureBias = bias
        }
        if let flash = integer(exif[kCGImagePropertyExifFlash]) {
            // Bit 0: the flash fired.
            shot.flashFired = flash & 1 == 1
        }
        if let balance = integer(exif[kCGImagePropertyExifWhiteBalance]) {
            shot.whiteBalanceManual = balance == 1
        }
        shot.bracketed = integer(exif[kCGImagePropertyExifExposureMode]) == 2
        if let zoom = number(exif[kCGImagePropertyExifDigitalZoomRatio]), zoom.isFinite, zoom > 0 {
            shot.digitalZoom = zoom
        }
        if let lens = exif[kCGImagePropertyExifLensModel] as? String {
            let cleaned = LearnCamera.clean(lens)
            shot.lens = cleaned.isEmpty ? nil : String(cleaned.prefix(60))
        }
        shot.format = format
        if let orientation = integer(properties[kCGImagePropertyOrientation]), (1...8).contains(orientation) {
            shot.vertical = orientation >= 5
        }
        return shot
    }

    /// Adds the maker-note settings found in `bytes` (the start of the same file).
    static func addMakerNotes(_ bytes: Data, to shot: inout LearnShot) {
        shot.maker = LearnMakerNotes.read(bytes, family: shot.camera.family)
    }

    /// Reads a file's header only (ImageIO does not decode pixels for properties). For OM System and Sony
    /// photos the first bytes are also read for the maker notes.
    static func shot(fileAt url: URL, ref: LearnPhotoRef?, format: LearnFileFormat) -> LearnShot? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              var shot = shot(from: properties, ref: ref, format: format) else { return nil }
        if shot.camera.family == .omSystem || shot.camera.family == .sony,
           let handle = try? FileHandle(forReadingFrom: url) {
            defer { try? handle.close() }
            if let head = try? handle.read(upToCount: LearnMakerNotes.maxBytes) { addMakerNotes(head, to: &shot) }
        }
        return shot
    }

    /// From the first bytes of a file (a Photos resource read only as far as its metadata). nil when the
    /// bytes hold no camera details yet.
    static func shot(fromData data: Data, ref: LearnPhotoRef?, format: LearnFileFormat) -> LearnShot? {
        guard var shot = shotFromImageIO(data, ref: ref, format: format) else { return nil }
        addMakerNotes(data, to: &shot)
        return shot
    }

    private static func shotFromImageIO(_ data: Data, ref: LearnPhotoRef?, format: LearnFileFormat) -> LearnShot? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let source = CGImageSourceCreateIncremental(options)
        CGImageSourceUpdateData(source, data as CFData, false)
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
           properties[kCGImagePropertyExifDictionary] != nil || properties[kCGImagePropertyTIFFDictionary] != nil {
            return shot(from: properties, ref: ref, format: format)
        }
        // Some formats answer only when the data is marked complete: try once that way.
        guard let whole = CGImageSourceCreateWithData(data as CFData, options),
              CGImageSourceGetCount(whole) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(whole, 0, options) as? [CFString: Any] else { return nil }
        return shot(from: properties, ref: ref, format: format)
    }

    /// "2026:05:01 07:42:10" -> 7.
    static func hour(fromEXIF text: String?) -> Int? {
        guard let text else { return nil }
        let parts = text.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let time = parts[1].split(separator: ":")
        guard let first = time.first, let hour = Int(first), (0...23).contains(hour) else { return nil }
        return hour
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? [NSNumber] { return value.first?.doubleValue }
        return nil
    }

    private static func integer(_ value: Any?) -> Int? {
        // Nil for NaN, infinity and values past Int's range (a damaged EXIF field), which `Int(_:)` would trap on.
        number(value).flatMap { Int(exactly: $0.rounded(.towardZero)) }
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }
}
