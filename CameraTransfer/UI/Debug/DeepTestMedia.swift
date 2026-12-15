#if DEBUG
import Foundation
import UIKit
import ImageIO
import UniformTypeIdentifiers
import AVFoundation
import CoreVideo

// Deep tests only (Debug builds, launch argument -DeepTest): synthetic media for test "cards".
// Everything is generated: gradient images, tiny DNGs written by hand, short H.264 clips. No real
// photos, places, people or devices.

enum DeepTestMedia {
    /// "yyyy:MM:dd HH:mm:ss" in UTC (the files also say offset +00:00, so the instant is unambiguous).
    static func exifStamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.string(from: date)
    }

    /// A JPEG with EXIF capture date (UTC offset) and a placeholder camera.
    static func jpeg(index: Int, date: Date, width: Int = 480, height: Int = 320) -> Data {
        let image = SampleImages.image(index: index, size: CGSize(width: width, height: height))
        let data = NSMutableData()
        guard let cgImage = image.cgImage,
              let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return image.jpegData(compressionQuality: 0.8) ?? Data()
        }
        let stamp = exifStamp(date)
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.75,
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: stamp,
                kCGImagePropertyExifDateTimeDigitized: stamp,
                kCGImagePropertyExifOffsetTimeOriginal: "+00:00",
                kCGImagePropertyExifOffsetTimeDigitized: "+00:00"
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "DeepTest",
                kCGImagePropertyTIFFModel: "Synthetic Camera",
                kCGImagePropertyTIFFDateTime: stamp
            ]
        ]
        CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    // MARK: DNG

    private struct Entry {
        var tag: UInt16
        var type: UInt16
        var count: UInt32
        var bytes: [UInt8]
    }

    private static func le16(_ value: UInt16) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8)] }
    private static func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)]
    }
    private static func shorts(_ tag: UInt16, _ values: [UInt16]) -> Entry {
        Entry(tag: tag, type: 3, count: UInt32(values.count), bytes: values.flatMap { le16($0) })
    }
    private static func longs(_ tag: UInt16, _ values: [UInt32]) -> Entry {
        Entry(tag: tag, type: 4, count: UInt32(values.count), bytes: values.flatMap { le32($0) })
    }
    private static func ascii(_ tag: UInt16, _ text: String) -> Entry {
        let bytes = Array(text.utf8) + [0]
        return Entry(tag: tag, type: 2, count: UInt32(bytes.count), bytes: bytes)
    }
    private static func bytes(_ tag: UInt16, _ values: [UInt8], type: UInt16 = 1) -> Entry {
        Entry(tag: tag, type: type, count: UInt32(values.count), bytes: values)
    }
    private static func rationals(_ tag: UInt16, _ values: [(UInt32, UInt32)]) -> Entry {
        Entry(tag: tag, type: 5, count: UInt32(values.count), bytes: values.flatMap { le32($0.0) + le32($0.1) })
    }
    private static func signedRationals(_ tag: UInt16, _ values: [(Int32, Int32)]) -> Entry {
        Entry(tag: tag, type: 10, count: UInt32(values.count),
              bytes: values.flatMap { le32(UInt32(bitPattern: $0.0)) + le32(UInt32(bitPattern: $0.1)) })
    }

    /// One IFD at `start` (its out-of-line values follow it), with no next IFD.
    private static func ifd(_ entries: [Entry], at start: Int) -> [UInt8] {
        let sorted = entries.sorted { $0.tag < $1.tag }
        var out = le16(UInt16(sorted.count))
        var extra: [UInt8] = []
        let extraStart = start + 2 + 12 * sorted.count + 4
        for entry in sorted {
            out += le16(entry.tag) + le16(entry.type) + le32(entry.count)
            if entry.bytes.count <= 4 {
                out += entry.bytes + [UInt8](repeating: 0, count: 4 - entry.bytes.count)
            } else {
                out += le32(UInt32(extraStart + extra.count))
                extra += entry.bytes
                if extra.count % 2 == 1 { extra.append(0) }
            }
        }
        out += le32(0)
        return out + extra
    }

    /// A tiny but valid linear (demosaiced) DNG: 16-bit RGB, uncompressed, with a capture date.
    /// 1 MB of varied bytes, appended to make RAW-sized files.
    static let paddingBlock: Data = {
        var bytes = [UInt8](repeating: 0, count: 1 << 20)
        var state: UInt32 = 2_463_534_242
        for i in 0..<bytes.count {
            state ^= state << 13; state ^= state >> 17; state ^= state << 5
            bytes[i] = UInt8(truncatingIfNeeded: state)
        }
        return Data(bytes)
    }()

    static func dng(index: Int, date: Date, width: Int = 32, height: Int = 24) -> Data {
        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 6)
        for y in 0..<height {
            for x in 0..<width {
                let r = UInt16(truncatingIfNeeded: (x * 2000 + index * 977) % 60000 + 2000)
                let g = UInt16(truncatingIfNeeded: (y * 2400 + index * 331) % 60000 + 2000)
                let b = UInt16(truncatingIfNeeded: ((x + y) * 1200 + index * 101) % 60000 + 2000)
                pixels += le16(r) + le16(g) + le16(b)
            }
        }
        let stamp = exifStamp(date)
        let exif: [Entry] = [
            bytes(36864, Array("0231".utf8), type: 7),
            ascii(36867, stamp),
            ascii(36868, stamp),
            ascii(36881, "+00:00")
        ]
        let matrix: [(Int32, Int32)] = [(32406, 10000), (-15372, 10000), (-4986, 10000),
                                        (-9689, 10000), (18758, 10000), (415, 10000),
                                        (557, 10000), (-2040, 10000), (10570, 10000)]
        func main(exifOffset: UInt32, pixelOffset: UInt32) -> [Entry] {
            [
                longs(254, [0]),
                longs(256, [UInt32(width)]),
                longs(257, [UInt32(height)]),
                shorts(258, [16, 16, 16]),
                shorts(259, [1]),
                shorts(262, [34892]),
                ascii(271, "DeepTest"),
                ascii(272, "Synthetic Camera"),
                longs(273, [pixelOffset]),
                shorts(274, [1]),
                shorts(277, [3]),
                longs(278, [UInt32(height)]),
                longs(279, [UInt32(pixels.count)]),
                shorts(284, [1]),
                ascii(306, stamp),
                longs(34665, [exifOffset]),
                bytes(50706, [1, 4, 0, 0]),
                bytes(50707, [1, 1, 0, 0]),
                ascii(50708, "DeepTest Synthetic Camera"),
                longs(50717, [65535, 65535, 65535]),
                signedRationals(50721, matrix),
                rationals(50728, [(1, 1), (1, 1), (1, 1)]),
                shorts(50778, [21])
            ]
        }
        let header: [UInt8] = [0x49, 0x49] + le16(42) + le32(8)
        let ifd0Length = ifd(main(exifOffset: 0, pixelOffset: 0), at: 8).count
        let exifStart = 8 + ifd0Length
        let exifBytes = ifd(exif, at: exifStart)
        let pixelStart = exifStart + exifBytes.count
        let ifd0 = ifd(main(exifOffset: UInt32(exifStart), pixelOffset: UInt32(pixelStart)), at: 8)
        return Data(header + ifd0 + exifBytes + pixels)
    }

    // MARK: Video

    /// A short H.264 clip (about a second). Returns false if the simulator could not encode it.
    static func writeMovie(to url: URL, index: Int, date: Date) async -> Bool {
        try? FileManager.default.removeItem(at: url)
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return false }
        let width = 160, height = 120
        let settings: [String: Any] = [AVVideoCodecKey: AVVideoCodecType.h264,
                                       AVVideoWidthKey: width, AVVideoHeightKey: height]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                         kCVPixelBufferWidthKey as String: width,
                                         kCVPixelBufferHeightKey as String: height]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attributes)
        guard writer.canAdd(input) else { return false }
        writer.add(input)
        let creation = AVMutableMetadataItem()
        creation.identifier = .commonIdentifierCreationDate
        creation.value = ISO8601DateFormatter().string(from: date) as NSString
        writer.metadata = [creation]
        guard writer.startWriting() else { return false }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<12 {
            var waited = 0
            while !input.isReadyForMoreMediaData && waited < 300 {
                try? await Task.sleep(nanoseconds: 10_000_000)
                waited += 1
            }
            guard let pool = adaptor.pixelBufferPool else { return false }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let buffer else { return false }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                let length = CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer)
                memset(base, Int32((frame * 19 + index * 41) % 255), length)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            if !adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 12)) {
                return false
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        return writer.status == .completed
    }
}

/// What a generated card holds and what an import of it must produce.
struct DeepCardManifest: Codable {
    struct Unit: Codable {
        var primary: String
        var raw: String?
        var isVideo: Bool
        /// The capture instant written into the files.
        var date: Date
        var relativePath: String
        /// Cull cards: the burst the shot belongs to (nil for single photos).
        var group: Int? = nil
    }
    var name: String
    var units: [Unit] = []
    /// Files the importer must either import or report per file (damaged, empty, not a photo).
    var problemFiles: [String] = []
    /// Files the importer must ignore (sidecars, litter, text).
    var ignoredFiles: [String] = []
    /// Every file written (card-relative), for the delete-from-card check.
    var allFiles: [String] = []
    var videosWritten = 0
    var dngDecodes = false
    var bytes: Int64 = 0
}

enum DeepTestCards {
    struct Plan {
        var name: String
        var folders: [String]
        var pairsPerFolder: Int
        var prefix: String
        var base: Date
        var extras: Bool
        var junkOnly: Bool
        var twoCards = false
        var cullBursts = false
        /// Bytes appended to each DNG (after the TIFF data), for cards with RAW-sized files.
        var rawPadding = 0
    }

    /// The cards of the import tests. Names and dates differ per card so cards never count as
    /// duplicates of each other; card A has the same file names in two folders on purpose.
    static func plans() -> [Plan] {
        let day: TimeInterval = 86_400
        let start = Date(timeIntervalSince1970: 1_772_359_200)   // 2026-03-01 10:00 UTC
        var plans = [Plan(name: "A", folders: ["100DEEP", "101DEEP"], pairsPerFolder: 150, prefix: "IMG_",
                          base: start, extras: true, junkOnly: false)]
        let small: [(String, Int, Bool)] = [("K1", 40, false), ("K2", 40, false), ("K3", 40, false), ("K4", 40, false),
                                           ("K5", 40, false), ("V", 40, false), ("L1", 8, false), ("L2", 12, false),
                                           ("D", 20, true), ("K6", 40, false), ("K7", 40, false), ("K8", 40, false)]
        for (offset, entry) in small.enumerated() {
            plans.append(Plan(name: entry.0, folders: ["100DEEP"], pairsPerFolder: entry.1, prefix: entry.0 + "_",
                              base: start.addingTimeInterval(Double(offset + 5) * 7 * day), extras: false, junkOnly: entry.2))
        }
        for (offset, name) in ["C", "CC"].enumerated() {
            plans.append(Plan(name: name, folders: [], pairsPerFolder: 0, prefix: name + "_",
                              base: start.addingTimeInterval(Double(22 + offset) * 7 * day), extras: false, junkOnly: false,
                              cullBursts: true))
        }
        // Same composition (300 RAW+JPEG pairs), imported with different Photos block sizes.
        for (offset, name) in ["B20", "B40", "B80"].enumerated() {
            plans.append(Plan(name: name, folders: ["100DEEP", "101DEEP"], pairsPerFolder: 150, prefix: name + "_",
                              base: start.addingTimeInterval(Double(30 + 2 * offset) * 7 * day), extras: false, junkOnly: false))
        }
        // RAW-sized files (25 MB per DNG): the card stage with real volumes, checksums streamed while
        // copying (BIGS) and, for comparison, computed after the copy (BIGP).
        for (offset, name) in ["BIGS", "BIGP"].enumerated() {
            plans.append(Plan(name: name, folders: ["100DEEP"], pairsPerFolder: 40, prefix: name + "_",
                              base: start.addingTimeInterval(Double(40 + 2 * offset) * 7 * day), extras: false, junkOnly: false,
                              rawPadding: 25_000_000))
        }
        plans.append(Plan(name: "M", folders: [], pairsPerFolder: 0, prefix: "M_",
                          base: start.addingTimeInterval(20 * 7 * day), extras: false, junkOnly: false, twoCards: true))
        // QA scale test (tools/qa-deep, launch argument -DeepTestQAScale YES only): 3,000 RAW+JPEG
        // pairs in 10 folders, the import speed and memory at volume.
        if DeepTest.value("DeepTestQAScale") == "YES" {
            plans.append(Plan(name: "S3K", folders: (0..<10).map { "1\(String(format: "%02d", $0))QASCL" }, pairsPerFolder: 300,
                              prefix: "S3K_", base: start.addingTimeInterval(60 * 7 * day), extras: false, junkOnly: false))
        }
        return plans
    }

    static func manifestURL(_ name: String) -> URL {
        DeepTest.resultsRoot.appendingPathComponent("manifest-\(name).json")
    }

    static func loadManifest(_ name: String) -> DeepCardManifest? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let data = try? Data(contentsOf: manifestURL(name)) else { return nil }
        return try? decoder.decode(DeepCardManifest.self, from: data)
    }

    @MainActor
    static func write(_ plan: Plan) async throws -> DeepCardManifest {
        let fileManager = FileManager.default
        let root = DeepTest.card(plan.name)
        try? fileManager.removeItem(at: root)
        var manifest = DeepCardManifest(name: plan.name)
        func put(_ data: Data, _ relative: String) throws {
            let url = root.appendingPathComponent(relative)
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            manifest.allFiles.append(relative)
            manifest.bytes += Int64(data.count)
        }
        var index = 0
        for (folderIndex, folder) in plan.folders.enumerated() where plan.pairsPerFolder > 0 {
            for number in 1...plan.pairsPerFolder {
                let stem = plan.prefix + String(format: "%04d", number)
                let date = plan.base.addingTimeInterval(Double(folderIndex) * 86_400 + Double(number) * 7)
                let jpegPath = "DCIM/\(folder)/\(stem).JPG"
                let rawPath = "DCIM/\(folder)/\(stem).DNG"
                try put(DeepTestMedia.jpeg(index: index, date: date), jpegPath)
                var raw = DeepTestMedia.dng(index: index, date: date)
                if plan.rawPadding > 0 {
                    raw.append(contentsOf: [UInt8](repeating: UInt8(truncatingIfNeeded: index), count: 64))
                    var left = plan.rawPadding
                    while left > 0 {
                        let piece = min(left, DeepTestMedia.paddingBlock.count)
                        raw.append(DeepTestMedia.paddingBlock.prefix(piece))
                        left -= piece
                    }
                }
                try put(raw, rawPath)
                manifest.units.append(.init(primary: stem + ".JPG", raw: stem + ".DNG", isVideo: false, date: date,
                                            relativePath: jpegPath))
                index += 1
            }
        }
        let probe = DeepTestMedia.dng(index: 1, date: plan.base)
        if let source = CGImageSourceCreateWithData(probe as CFData, nil),
           CGImageSourceCreateImageAtIndex(source, 0, nil) != nil {
            manifest.dngDecodes = true
        }
        let extraDate = plan.base.addingTimeInterval(3 * 86_400)
        if plan.extras {
            let folder = "DCIM/102DEEP"
            for number in 1...3 {
                let name = String(format: "MOV_%04d.MOV", number)
                let url = root.appendingPathComponent("\(folder)/\(name)")
                try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let date = extraDate.addingTimeInterval(Double(number) * 60)
                if await DeepTestMedia.writeMovie(to: url, index: number, date: date) {
                    manifest.videosWritten += 1
                    manifest.allFiles.append("\(folder)/\(name)")
                    let size = (try? fileManager.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
                    manifest.bytes += size?.int64Value ?? 0
                    manifest.units.append(.init(primary: name, raw: nil, isVideo: true, date: date, relativePath: "\(folder)/\(name)"))
                } else {
                    try? fileManager.removeItem(at: url)
                }
            }
            // A RAW without its JPEG: Photos may not open the minimal synthetic DNG on its own, so it
            // only has to be imported or reported (a real camera RAW is tested on the device).
            let soloRAW = extraDate.addingTimeInterval(600)
            try put(DeepTestMedia.dng(index: 900, date: soloRAW), "\(folder)/SOLO_0001.DNG")
            manifest.problemFiles.append("SOLO_0001.DNG")
            let soloJPEG = extraDate.addingTimeInterval(660)
            try put(DeepTestMedia.jpeg(index: 901, date: soloJPEG), "\(folder)/SOLO_0002.JPG")
            manifest.units.append(.init(primary: "SOLO_0002.JPG", raw: nil, isVideo: false, date: soloJPEG,
                                        relativePath: "\(folder)/SOLO_0002.JPG"))
            // Problem files: must be imported or reported, never dropped silently.
            try put(Data(), "\(folder)/ZERO_0001.JPG")
            let whole = DeepTestMedia.jpeg(index: 902, date: extraDate.addingTimeInterval(720))
            try put(whole.prefix(whole.count * 3 / 5), "\(folder)/TRUNC_0001.JPG")
            manifest.problemFiles += ["ZERO_0001.JPG", "TRUNC_0001.JPG"]
            // Ignored: sidecars and computer litter.
            try put(Data("synthetic card for tests\n".utf8), "README.TXT")
            try put(Data("<x:xmpmeta/>".utf8), "\(folder)/SOLO_0001.XMP")
            try put(Data(repeating: 0, count: 4096), "\(folder)/._IMG_0004.JPG")
            try put(Data(repeating: 0, count: 6148), "\(folder)/.DS_Store")
            try put(Data(repeating: 7, count: 2048), "\(folder)/MOV_0001.THM")
            manifest.ignoredFiles += ["README.TXT", "SOLO_0001.XMP", "._IMG_0004.JPG", ".DS_Store", "MOV_0001.THM"]
        }
        if plan.extras || plan.junkOnly {
            let folder = plan.extras ? "DCIM/102DEEP" : "DCIM/\(plan.folders[0])"
            var generator = DeepTestRandom(seed: UInt64(plan.name.unicodeScalars.reduce(7) { $0 &* 31 &+ UInt64($1.value) }))
            let junk = Data((0..<5000).map { _ in UInt8.random(in: 0...255, using: &generator) })
            let junkName = plan.junkOnly ? plan.prefix + "JUNK.JPG" : "JUNK_0001.JPG"
            try put(junk, "\(folder)/\(junkName)")
            manifest.problemFiles.append(junkName)
            if plan.junkOnly {
                try put(Data("not a photo\n".utf8), "\(folder)/NOTES.TXT")
                manifest.ignoredFiles.append("NOTES.TXT")
            }
        }
        if plan.cullBursts {
            // Four bursts of six RAW+JPEG frames a second apart (same scene within a burst), ten
            // minutes between bursts, then three single photos far apart.
            var number = 1
            for burst in 0..<4 {
                for frame in 0..<6 {
                    let stem = plan.prefix + String(format: "%04d", number)
                    let date = plan.base.addingTimeInterval(Double(burst) * 600 + Double(frame))
                    try put(DeepTestMedia.jpeg(index: burst * 7, date: date, width: 640, height: 427), "DCIM/100CULL/\(stem).JPG")
                    try put(DeepTestMedia.dng(index: burst * 7 + frame, date: date), "DCIM/100CULL/\(stem).DNG")
                    manifest.units.append(.init(primary: stem + ".JPG", raw: stem + ".DNG", isVideo: false, date: date,
                                                relativePath: "DCIM/100CULL/\(stem).JPG", group: burst))
                    number += 1
                }
            }
            for single in 0..<3 {
                let stem = plan.prefix + String(format: "%04d", number)
                let date = plan.base.addingTimeInterval(4000 + Double(single) * 900)
                try put(DeepTestMedia.jpeg(index: 60 + single * 11, date: date, width: 640, height: 427), "DCIM/100CULL/\(stem).JPG")
                try put(DeepTestMedia.dng(index: 60 + single, date: date), "DCIM/100CULL/\(stem).DNG")
                manifest.units.append(.init(primary: stem + ".JPG", raw: stem + ".DNG", isVideo: false, date: date,
                                            relativePath: "DCIM/100CULL/\(stem).JPG"))
                number += 1
            }
        }
        if plan.twoCards {
            // Two card dumps in one picked folder (safety review #9): same paths below DCIM, same
            // sizes, different photos and dates.
            for (dump, offset) in [("CARD1", 0.0), ("CARD2", 2 * 86_400.0)] {
                for number in 1...5 {
                    let name = plan.prefix + String(format: "%04d.JPG", number)
                    let date = plan.base.addingTimeInterval(offset + Double(number) * 30)
                    var data = DeepTestMedia.jpeg(index: number * 13 + Int(offset) % 7, date: date)
                    if data.count < 90_000 { data.append(Data(count: 90_000 - data.count)) }
                    try put(data, "\(dump)/DCIM/100DEEP/\(name)")
                    manifest.units.append(.init(primary: name, raw: nil, isVideo: false, date: date,
                                                relativePath: "\(dump)/DCIM/100DEEP/\(name)"))
                }
            }
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try fileManager.createDirectory(at: DeepTest.resultsRoot, withIntermediateDirectories: true)
        try encoder.encode(manifest).write(to: manifestURL(plan.name))
        return manifest
    }
}

/// A small deterministic generator (SplitMix64) so every run writes the same bytes.
struct DeepTestRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
#endif
