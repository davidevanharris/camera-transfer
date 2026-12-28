import Foundation

/// Size checks for the buffers photo analysis allocates (grey copies, weight maps, masks, feature prints).
/// A size that is not positive, overflows, or is larger than any real photo needs is refused before anything
/// is allocated, and the caller skips that measurement the way it already skips a region it cannot render.
/// A Swift array that cannot be allocated stops the app; a refused size only leaves one value unmeasured.
enum AnalysisBudget {
    /// The most pixels of one buffer on the analysis path: 4096 × 4096, four times a 2048 px working image
    /// (16.8 million values, 67 MB as floats). Real analysis buffers are at most 2048 × 2048.
    static let maxPixels = 4096 * 4096
    /// The same in the background (the overnight run): 2560 × 2560, what the largest image handed to the analyser
    /// (the working size plus a quarter) needs, and no more. iOS gives a background app far less memory.
    static let backgroundMaxPixels = 2560 * 2560

    /// The limit that applies now.
    static func maxPixels(background: Bool) -> Int { background ? backgroundMaxPixels : maxPixels }
    static var currentMaxPixels: Int { maxPixels(background: BackgroundCompute.isBackground) }
    /// The most values of a Vision feature print (real prints have a few thousand).
    static let maxPrintValues = 1 << 20

    /// `width × height` when both are positive, the product does not overflow and it is at most `limit` (by
    /// default the limit of the moment, lower in the background); nil otherwise.
    static func pixelCount(width: Int, height: Int, limit: Int = currentMaxPixels) -> Int? {
        guard width > 0, height > 0 else { return nil }
        let (product, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, product <= limit else { return nil }
        return product
    }

    /// A pixel dimension from a floating-point value: nil when it is not finite or not between 1 and `limit`.
    static func dimension(_ value: Double, limit: Int = 1 << 20) -> Int? {
        guard value.isFinite, value >= 1, value <= Double(limit) else { return nil }
        return Int(value)
    }
}
