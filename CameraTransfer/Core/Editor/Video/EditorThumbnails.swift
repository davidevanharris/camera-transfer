import Foundation
import AVFoundation
import UIKit

// Video editor: filmstrip thumbnails and sound waveforms, made in the background and cached (memory, then
// Caches on disk). Times are quantised so scrolling and zooming reuse what was already made.

actor EditorThumbnailCache {
    static let shared = EditorThumbnailCache()

    private let memory = NSCache<NSString, UIImage>()
    private var generators: [String: AVAssetImageGenerator] = [:]
    /// Photos placed in the timeline, at the strip's size. Was a dictionary that only grew, for the life of the
    /// app (nothing called `clearMemory`).
    private let stills = NSCache<NSString, UIImage>()
    private let folder: URL
    static let memoryLimit = 48 * 1024 * 1024
    static let stillsLimit = 32 * 1024 * 1024

    init(folder: URL = EditorCacheName.folder("Thumbnails")) {
        self.folder = folder
        memory.countLimit = 600
        memory.totalCostLimit = Self.memoryLimit
        stills.countLimit = 200
        stills.totalCostLimit = Self.stillsLimit
        // Emptied on a memory warning and when the app goes to the background (the disk copies stay).
        ImageCacheRegistry.shared.register(memory, name: "Editor filmstrip")
        ImageCacheRegistry.shared.register(stills, name: "Editor stills")
    }

    /// Times are rounded to this step (seconds).
    static func quantise(_ time: EditorTime, step: Double) -> EditorTime {
        guard step > 0 else { return time }
        return EditorTime(seconds: (time.seconds / step).rounded(.down) * step)
    }

    func thumbnail(for ref: EditorMediaRef, at time: EditorTime, height: CGFloat, resolver: EditorMediaResolving) async -> UIImage? {
        if ref.isNone { return nil }
        let pixelHeight = max(32, (height * 2).rounded())
        if resolver.isStill(ref) {
            let key = "still|\(ref.cacheKey)|\(Int(pixelHeight))"
            if let image = stills.object(forKey: key as NSString) { return image }
            guard let cg = try? await resolver.image(for: ref, maxPixelSize: pixelHeight * 2) else { return nil }
            let image = UIImage(cgImage: cg)
            stills.setObject(image, forKey: key as NSString, cost: ThumbnailCacheLimits.cost(image))
            return image
        }
        let key = "\(EditorCacheName.hash(ref.cacheKey))-\(time.ticks)-\(Int(pixelHeight))"
        if let image = memory.object(forKey: key as NSString) { return image }
        let file = folder.appendingPathComponent(key + ".jpg")
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            memory.setObject(image, forKey: key as NSString, cost: ThumbnailCacheLimits.cost(image))
            return image
        }
        guard let generator = await generator(for: ref, height: pixelHeight, resolver: resolver) else { return nil }
        guard let cg = try? await generator.image(at: time.cmTime).image else { return nil }
        let image = UIImage(cgImage: cg)
        memory.setObject(image, forKey: key as NSString, cost: ThumbnailCacheLimits.cost(image))
        if let data = image.jpegData(compressionQuality: 0.7) { try? data.write(to: file, options: [.atomic]) }
        return image
    }

    private func generator(for ref: EditorMediaRef, height: CGFloat, resolver: EditorMediaResolving) async -> AVAssetImageGenerator? {
        let key = "\(ref.cacheKey)|\(Int(height))"
        if let generator = generators[key] { return generator }
        guard let asset = try? await resolver.asset(for: ref) else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: height * 3, height: height)
        let tolerance = CMTime(value: 1, timescale: 4)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        generators[key] = generator
        return generator
    }

    func clearMemory() {
        memory.removeAllObjects()
        generators.removeAll()
        stills.removeAllObjects()
    }
}

/// Peak levels of a sound track (0...1), `perSecond` values per second of media.
struct EditorWaveform: Sendable, Equatable {
    static let perSecond = 50

    var peaks: [Float]

    /// Peaks for a source range, reduced to `count` bars (max of each bucket).
    func bars(for range: EditorTimeRange, count: Int) -> [Float] {
        guard count > 0, !peaks.isEmpty else { return [] }
        let first = Int.clamped(range.start.seconds * Double(Self.perSecond), to: 0...peaks.count)
        let last = Int.clamped((range.end.seconds * Double(Self.perSecond)).rounded(.up), to: 0...peaks.count)
        guard last > first else { return Array(repeating: 0, count: count) }
        let slice = peaks[first..<last]
        let step = Double(slice.count) / Double(count)
        return (0..<count).map { index in
            let a = slice.startIndex + Int(Double(index) * step)
            let b = min(slice.endIndex, max(a + 1, slice.startIndex + Int(Double(index + 1) * step)))
            return slice[a..<b].max() ?? 0
        }
    }
}

actor EditorWaveformCache {
    static let shared = EditorWaveformCache()

    private var memory: [String: EditorWaveform] = [:]
    private var running: [String: Task<EditorWaveform?, Never>] = [:]
    private let folder: URL

    init(folder: URL = EditorCacheName.folder("Waveforms")) {
        self.folder = folder
    }

    func waveform(for ref: EditorMediaRef, resolver: EditorMediaResolving) async -> EditorWaveform? {
        let key = ref.cacheKey
        if let cached = memory[key] { return cached }
        let file = folder.appendingPathComponent(EditorCacheName.hash(key) + ".peaks")
        if let data = try? Data(contentsOf: file) {
            let peaks = data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            let waveform = EditorWaveform(peaks: peaks)
            memory[key] = waveform
            return waveform
        }
        if let task = running[key] { return await task.value }
        let task = Task<EditorWaveform?, Never> {
            guard let asset = try? await resolver.asset(for: ref) else { return nil }
            return try? await EditorWaveform.read(asset)
        }
        running[key] = task
        let result = await task.value
        running[key] = nil
        if let result {
            memory[key] = result
            let data = result.peaks.withUnsafeBufferPointer { Data(buffer: $0) }
            try? data.write(to: file, options: [.atomic])
        }
        return result
    }
}

extension EditorWaveform {
    /// Reads the sound (all tracks mixed to mono at 8 kHz) and keeps the peak of every 20 ms.
    static func read(_ asset: AVAsset) async throws -> EditorWaveform? {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard !tracks.isEmpty else { return nil }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 8_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }
        let perPeak = 8_000 / perSecond
        var peaks: [Float] = []
        var current: Float = 0
        var count = 0
        while let sample = output.copyNextSampleBuffer() {
            try Task.checkCancellation()
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var data = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            guard !data.isEmpty else { continue }
            _ = data.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: raw.count, destination: raw.baseAddress!)
            }
            for value in data {
                current = max(current, abs(value))
                count += 1
                if count == perPeak {
                    peaks.append(min(1, current))
                    current = 0
                    count = 0
                }
            }
        }
        if count > 0 { peaks.append(min(1, current)) }
        return EditorWaveform(peaks: peaks)
    }
}
