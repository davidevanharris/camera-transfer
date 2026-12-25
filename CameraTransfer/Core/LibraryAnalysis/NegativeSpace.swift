import Foundation

// Slide backgrounds: is there a large calm area on one side (or the top or bottom) where a title would read,
// with the subject on the other side? Measured on a small grey copy of the photo, cut into a grid: a cell is
// calm when its brightness hardly varies and it has few edges, and no salient object (Vision's attention and
// objectness boxes) covers it. Pure: the grey pixels and the boxes come in, so it is unit-tested on
// generated images.

enum NegativeSpace {
    /// A grey image, values 0...1, row by row from the top.
    struct Luma: Sendable {
        var width: Int
        var height: Int
        var pixels: [Float]

        init(width: Int, height: Int, pixels: [Float]) {
            self.width = max(0, width)
            self.height = max(0, height)
            self.pixels = pixels
        }

        func value(_ x: Int, _ y: Int) -> Float { pixels[y * width + x] }
    }

    /// A salient object's box, normalised 0...1 with the origin at the top left.
    struct Box: Equatable, Sendable {
        var x: Double
        var y: Double
        var width: Double
        var height: Double

        var area: Double { max(0, width) * max(0, height) }

        func overlap(_ other: Box) -> Double {
            let w = min(x + width, other.x + other.width) - max(x, other.x)
            let h = min(y + height, other.y + other.height) - max(y, other.y)
            return w > 0 && h > 0 ? w * h : 0
        }
    }

    struct Cell: Sendable {
        var mean: Double
        var deviation: Double
        /// Mean absolute brightness step to the next pixel (edges).
        var edges: Double
        var salient: Bool
        var calm: Bool
    }

    /// Thresholds, tuned on generated skies, walls and textures.
    static let calmDeviation = 0.07
    static let calmEdges = 0.025
    static let salientCover = 0.25
    /// The calm band must have at least this share of calm cells.
    static let bandCalmShare = 0.9
    static let minimumCalmFraction = 0.4
    /// Mean edges outside the band below this: there is nothing to look at (a plain wall or sky).
    static let minimumInterest = 0.012

    static let columns = 16

    /// Cuts `image` into cells (16 across, rows to match the aspect).
    static func cells(_ image: Luma, salient: [Box]) -> (columns: Int, rows: Int, cells: [Cell])? {
        guard image.width >= 16, image.height >= 8, image.pixels.count >= image.width * image.height else { return nil }
        let cols = columns
        let rows = max(4, min(32, Int((Double(cols) * Double(image.height) / Double(image.width)).rounded())))
        var cells: [Cell] = []
        cells.reserveCapacity(cols * rows)
        for row in 0..<rows {
            let y0 = row * image.height / rows
            let y1 = max(y0 + 1, (row + 1) * image.height / rows)
            for col in 0..<cols {
                let x0 = col * image.width / cols
                let x1 = max(x0 + 1, (col + 1) * image.width / cols)
                var sum = 0.0
                var sumSquares = 0.0
                var edgeSum = 0.0
                var edgeCount = 0
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        let v = Double(image.value(x, y))
                        sum += v
                        sumSquares += v * v
                        if x + 1 < image.width {
                            edgeSum += abs(Double(image.value(x + 1, y)) - v)
                            edgeCount += 1
                        }
                        if y + 1 < image.height {
                            edgeSum += abs(Double(image.value(x, y + 1)) - v)
                            edgeCount += 1
                        }
                    }
                }
                let n = Double((x1 - x0) * (y1 - y0))
                let mean = sum / n
                let deviation = sqrt(max(0, sumSquares / n - mean * mean))
                let edges = edgeCount > 0 ? edgeSum / Double(edgeCount) : 0
                let cellBox = Box(x: Double(col) / Double(cols), y: Double(row) / Double(rows),
                                  width: 1 / Double(cols), height: 1 / Double(rows))
                let covered = salient.reduce(0) { $0 + $1.overlap(cellBox) } / cellBox.area
                let isSalient = covered >= salientCover
                cells.append(Cell(mean: mean, deviation: deviation, edges: edges, salient: isSalient,
                                  calm: !isSalient && deviation < calmDeviation && edges < calmEdges))
            }
        }
        return (cols, rows, cells)
    }

    /// The calm area and where the subject is, or nil when there is no usable calm side.
    static func measure(_ image: Luma, salient: [Box] = []) -> LASlideMeasure? {
        guard let grid = cells(image, salient: salient) else { return nil }
        let cols = grid.columns
        let rows = grid.rows
        func cell(_ c: Int, _ r: Int) -> Cell { grid.cells[r * cols + c] }

        struct Band { var side: LACalmSide; var fraction: Double; var inside: (Int, Int) -> Bool }
        var bands: [Band] = []
        for side in [LACalmSide.left, .right, .top, .bottom] {
            let span = side == .left || side == .right ? cols : rows
            let minimum = Int((Double(span) * minimumCalmFraction).rounded(.up))
            // The widest band on this side that is calm enough.
            for size in stride(from: Int(Double(span) * 0.7), through: minimum, by: -1) {
                let inside: (Int, Int) -> Bool
                switch side {
                case .left: inside = { c, _ in c < size }
                case .right: inside = { c, _ in c >= cols - size }
                case .top: inside = { _, r in r < size }
                default: inside = { _, r in r >= rows - size }
                }
                var calm = 0
                var total = 0
                for r in 0..<rows { for c in 0..<cols where inside(c, r) {
                    total += 1
                    if cell(c, r).calm { calm += 1 }
                } }
                guard total > 0, Double(calm) / Double(total) >= bandCalmShare else { continue }
                bands.append(Band(side: side, fraction: Double(size) / Double(span), inside: inside))
                break
            }
        }

        // The subject: salient boxes when Vision gave any, else where the edges are.
        var cx = 0.0
        var cy = 0.0
        var weight = 0.0
        for r in 0..<rows {
            for c in 0..<cols {
                let value = cell(c, r)
                if salient.isEmpty || value.salient {
                    let w = salient.isEmpty ? value.edges : 1
                    cx += (Double(c) + 0.5) / Double(cols) * w
                    cy += (Double(r) + 0.5) / Double(rows) * w
                    weight += w
                }
            }
        }
        guard weight > 0 else { return nil }
        cx /= weight
        cy /= weight

        var best: LASlideMeasure?
        for band in bands {
            var outsideEnergy = 0.0
            var totalEnergy = 0.0
            var outsideCells = 0
            var bandBrightness = 0.0
            var bandCells = 0
            for r in 0..<rows {
                for c in 0..<cols {
                    let value = cell(c, r)
                    let energy = value.edges + (value.salient ? 0.05 : 0)
                    totalEnergy += energy
                    if band.inside(c, r) {
                        bandBrightness += value.mean
                        bandCells += 1
                    } else {
                        outsideEnergy += energy
                        outsideCells += 1
                    }
                }
            }
            guard outsideCells > 0, bandCells > 0 else { continue }
            // Something to look at outside the calm band.
            guard outsideEnergy / Double(outsideCells) >= minimumInterest else { continue }
            // The subject is on the other side, not in the middle.
            let away: Bool
            switch band.side {
            case .left: away = cx >= 0.6
            case .right: away = cx <= 0.4
            case .top: away = cy >= 0.6
            case .bottom: away = cy <= 0.4
            case .none: away = false
            }
            guard away else { continue }
            let strength = totalEnergy > 0 ? min(1, outsideEnergy / totalEnergy) : 0
            let brightness = bandBrightness / Double(bandCells)
            let measure = LASlideMeasure(side: band.side, calmFraction: band.fraction,
                                         tone: brightness >= 0.55 ? .dark : .light, subjectStrength: strength)
            if measure.calmFraction > (best?.calmFraction ?? 0) { best = measure }
        }
        return best
    }

    /// The slide score (0...1), or nil when the photo is not a slide background: it must be landscape, at
    /// least `minimumWidth` pixels wide, not a utility image, have a calm side and a decent aesthetics score.
    static let minimumWidth = 1600
    static let minimumAesthetics = 0.4

    static func slideScore(measure: LASlideMeasure?, aesthetics: Double?, width: Int, height: Int, isUtility: Bool) -> Double? {
        guard let measure, !isUtility, width >= minimumWidth, Double(width) >= Double(height) * 1.2 else { return nil }
        let quality = aesthetics ?? 0.5
        guard quality >= minimumAesthetics else { return nil }
        let room = min(1, measure.calmFraction / 0.6)
        let score = 0.45 * quality + 0.35 * room + 0.2 * measure.subjectStrength
        return min(1, max(0, score))
    }
}
