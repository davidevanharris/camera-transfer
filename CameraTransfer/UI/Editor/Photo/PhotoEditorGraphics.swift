import SwiftUI
import UIKit

// Histogram, waveform, tone-curve editor and colour wheel.

/// RGB and luminance histogram with clipping indicators.
struct PhotoEditHistogramView: View {
    let histogram: PhotoEditHistogram
    var showsClippingMarks = true

    var body: some View {
        Canvas { context, size in
            guard histogram.samples > 0 else { return }
            let peak = Double(([histogram.red, histogram.green, histogram.blue].flatMap { $0.dropFirst().dropLast() }.max() ?? 1))
            func path(_ bins: [Int]) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: size.height))
                for (i, count) in bins.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(bins.count - 1)
                    let h = min(1, sqrt(Double(count) / max(peak, 1)))
                    p.addLine(to: CGPoint(x: x, y: size.height * (1 - CGFloat(h))))
                }
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                return p
            }
            context.blendMode = .plusLighter
            context.fill(path(histogram.red), with: .color(Color(red: 0.9, green: 0.2, blue: 0.2).opacity(0.7)))
            context.fill(path(histogram.green), with: .color(Color(red: 0.2, green: 0.8, blue: 0.3).opacity(0.7)))
            context.fill(path(histogram.blue), with: .color(Color(red: 0.25, green: 0.45, blue: 1).opacity(0.7)))
            context.blendMode = .normal
            context.stroke(path(histogram.luma), with: .color(.white.opacity(0.8)), lineWidth: 1)
            if showsClippingMarks {
                let mark: CGFloat = 8
                if histogram.shadowClipped > 0.001 {
                    var t = Path()
                    t.move(to: .zero); t.addLine(to: CGPoint(x: mark, y: 0)); t.addLine(to: CGPoint(x: 0, y: mark)); t.closeSubpath()
                    context.fill(t, with: .color(Color(red: 0.3, green: 0.6, blue: 1)))
                }
                if histogram.highlightClipped > 0.001 {
                    var t = Path()
                    t.move(to: CGPoint(x: size.width, y: 0)); t.addLine(to: CGPoint(x: size.width - mark, y: 0)); t.addLine(to: CGPoint(x: size.width, y: mark)); t.closeSubpath()
                    context.fill(t, with: .color(.red))
                }
            }
        }
        .background(Color.black.opacity(0.35))
        .accessibilityElement()
        .accessibilityLabel("Histogram")
        .accessibilityValue(PhotoEditHistogram.clippingSentence(highlights: histogram.highlightClipped, shadows: histogram.shadowClipped))
    }
}

/// Luminance waveform: left to right as in the photo, black at the bottom, white at the top.
struct PhotoEditWaveformView: View {
    let histogram: PhotoEditHistogram

    var body: some View {
        Canvas { context, size in
            let columns = histogram.waveformColumns, rows = histogram.waveformRows
            guard columns > 0, rows > 0, histogram.waveform.count == columns * rows else { return }
            let peak = Double(histogram.waveform.max() ?? 1)
            let cw = size.width / CGFloat(columns), rh = size.height / CGFloat(rows)
            for row in 0..<rows {
                for column in 0..<columns {
                    let count = histogram.waveform[row * columns + column]
                    if count == 0 { continue }
                    let intensity = min(1, log(1 + Double(count)) / log(1 + peak) * 1.2)
                    let rect = CGRect(x: CGFloat(column) * cw, y: size.height - CGFloat(row + 1) * rh, width: cw + 0.5, height: rh + 0.5)
                    context.fill(Path(rect), with: .color(Color.white.opacity(intensity)))
                }
            }
        }
        .background(Color.black.opacity(0.35))
        .accessibilityElement()
        .accessibilityLabel("Waveform")
        .accessibilityValue(PhotoEditHistogram.clippingSentence(highlights: histogram.highlightClipped, shadows: histogram.shadowClipped))
    }
}

/// Tone curve editor: drag a point to move it, drag on the curve to add one, double-tap a point
/// to remove it. VoiceOver and large text get a list of the points with adjustable outputs.
struct PhotoEditCurveEditor: View {
    let curve: PhotoEditCurve
    let channel: PhotoEditCurves.Channel
    let histogram: PhotoEditHistogram
    var onChange: (PhotoEditCurve) -> Void
    var onCommit: (String) -> Void

    @State private var dragging: Int?
    @State private var working: PhotoEditCurve?

    private var shown: PhotoEditCurve { (working ?? curve).normalised() }

    private var tint: Color {
        switch channel {
        case .rgb: return .white
        case .red: return Color(red: 1, green: 0.35, blue: 0.35)
        case .green: return Color(red: 0.35, green: 0.9, blue: 0.45)
        case .blue: return Color(red: 0.4, green: 0.6, blue: 1)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let frame = CGRect(x: (geo.size.width - side) / 2, y: (geo.size.height - side) / 2, width: side, height: side)
            ZStack {
                PhotoEditHistogramView(histogram: histogram, showsClippingMarks: false)
                    .opacity(0.35)
                    .frame(width: side, height: side)
                    .position(x: frame.midX, y: frame.midY)
                    .accessibilityHidden(true)
                Canvas { context, _ in
                    var grid = Path()
                    for i in 1..<4 {
                        let t = CGFloat(i) / 4
                        grid.move(to: CGPoint(x: frame.minX + side * t, y: frame.minY))
                        grid.addLine(to: CGPoint(x: frame.minX + side * t, y: frame.maxY))
                        grid.move(to: CGPoint(x: frame.minX, y: frame.minY + side * t))
                        grid.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + side * t))
                    }
                    context.stroke(grid, with: .color(.white.opacity(0.15)), lineWidth: 1)
                    context.stroke(Path(frame), with: .color(.white.opacity(0.3)), lineWidth: 1)
                    var diagonal = Path()
                    diagonal.move(to: CGPoint(x: frame.minX, y: frame.maxY))
                    diagonal.addLine(to: CGPoint(x: frame.maxX, y: frame.minY))
                    context.stroke(diagonal, with: .color(.white.opacity(0.2)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    let table = PhotoEditCurveTable(shown)
                    var line = Path()
                    for i in 0...128 {
                        let x = Float(i) / 128
                        let y = table.value(x)
                        let p = CGPoint(x: frame.minX + CGFloat(x) * side, y: frame.maxY - CGFloat(y) * side)
                        if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
                    }
                    context.stroke(line, with: .color(tint), lineWidth: 2)
                    for (index, point) in shown.points.enumerated() {
                        let c = CGPoint(x: frame.minX + CGFloat(point.x) * side, y: frame.maxY - CGFloat(point.y) * side)
                        let r: CGFloat = index == dragging ? 8 : 6
                        context.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(tint))
                        context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(.black.opacity(0.6)), lineWidth: 1)
                    }
                }
                .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(frame: frame))
            .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { tap in
                removePoint(near: tap.location, frame: frame)
            })
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(channel.title) curve")
    }

    private func unit(_ location: CGPoint, frame: CGRect) -> PhotoEditCurvePoint {
        // A view with no size yet gives 0/0 = NaN, which the clamps let through and the curve then keeps.
        PhotoEditCurvePoint(Double(min(max((location.x - frame.minX) / max(frame.width, 1), 0), 1)),
                            Double(min(max((frame.maxY - location.y) / max(frame.height, 1), 0), 1)))
    }

    private func nearest(_ location: CGPoint, frame: CGRect, in curve: PhotoEditCurve) -> Int? {
        var best: (Int, CGFloat)?
        for (i, p) in curve.points.enumerated() {
            let c = CGPoint(x: frame.minX + CGFloat(p.x) * frame.width, y: frame.maxY - CGFloat(p.y) * frame.height)
            let d = hypot(c.x - location.x, c.y - location.y)
            if d < 28, d < (best?.1 ?? .infinity) { best = (i, d) }
        }
        return best?.0
    }

    private func dragGesture(frame: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                var c = working ?? curve.normalised()
                if dragging == nil {
                    if let index = nearest(drag.startLocation, frame: frame, in: c) {
                        dragging = index
                    } else {
                        let start = unit(drag.startLocation, frame: frame)
                        let table = PhotoEditCurveTable(c)
                        let onCurve = PhotoEditCurvePoint(start.x, Double(table.value(Float(start.x))))
                        c.points.append(onCurve)
                        c.points.sort { $0.x < $1.x }
                        dragging = c.points.firstIndex(of: onCurve)
                    }
                }
                guard let index = dragging, index < c.points.count else { return }
                var p = unit(drag.location, frame: frame)
                // A point stays between its neighbours; the end points move only vertically
                // unless they are the only ones.
                let lower = index > 0 ? c.points[index - 1].x + 0.01 : 0
                let upper = index < c.points.count - 1 ? c.points[index + 1].x - 0.01 : 1
                if index == 0 && c.points.count > 1 { p.x = min(p.x, upper) }
                if index == c.points.count - 1 && c.points.count > 1 { p.x = max(p.x, lower) }
                p.x = min(max(p.x, lower), upper)
                c.points[index] = p
                working = c
                onChange(c)
            }
            .onEnded { _ in
                if let c = working { onChange(c.normalised()) }
                working = nil
                dragging = nil
                onCommit("\(channel.title) Curve")
            }
    }

    private func removePoint(near location: CGPoint, frame: CGRect) {
        var c = curve.normalised()
        guard let index = nearest(location, frame: frame, in: c), c.points.count > 2 else { return }
        c.points.remove(at: index)
        onChange(c)
        onCommit("Remove Curve Point")
    }
}

/// The curve's points as adjustable rows (VoiceOver and the largest text sizes).
struct PhotoEditCurvePointList: View {
    let curve: PhotoEditCurve
    var onChange: (PhotoEditCurve) -> Void
    var onCommit: (String) -> Void

    var body: some View {
        let c = curve.normalised()
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(Array(c.points.enumerated()), id: \.offset) { index, point in
                let spec = PhotoEditParamSpec(param: PhotoEditParam("curve.point.\(index)"), title: "Input \(Int((point.x * 100).rounded())): Output",
                                              section: .curve, range: 0...100, defaultValue: (point.x * 100).rounded(), style: .amount,
                                              hint: "Output brightness for this input brightness.")
                PhotoEditSlider(spec: spec, value: point.y * 100, onChange: { v in
                    var next = c
                    next.points[index].y = v / 100
                    onChange(next)
                }, onCommit: { onCommit("Curve Point") })
            }
            HStack {
                Button("Add Midpoint") {
                    var next = c
                    let table = PhotoEditCurveTable(c)
                    // The middle of the widest gap.
                    var gap = (0, 0.0)
                    for i in 0..<(c.points.count - 1) where c.points[i + 1].x - c.points[i].x > gap.1 {
                        gap = (i, c.points[i + 1].x - c.points[i].x)
                    }
                    let x = c.points[gap.0].x + gap.1 / 2
                    next.points.append(PhotoEditCurvePoint(x, Double(table.value(Float(x)))))
                    onChange(next.normalised())
                    onCommit("Add Curve Point")
                }
                if c.points.count > 2 {
                    Button("Remove Last Point") {
                        var next = c
                        next.points.remove(at: c.points.count - 2)
                        onChange(next)
                        onCommit("Remove Curve Point")
                    }
                }
            }
            .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
        }
    }
}

/// Hue (angle) and saturation (distance from the centre) of one colour-grading range.
struct PhotoEditColorWheel: View {
    let title: String
    let hue: Double
    let saturation: Double
    var onChange: (Double, Double) -> Void
    var onCommit: () -> Void

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let radius = side / 2
            let centre = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let angle = hue * .pi / 180
            let distance = CGFloat(saturation / 100) * radius
            let knob = CGPoint(x: centre.x + CGFloat(cos(angle)) * distance, y: centre.y - CGFloat(sin(angle)) * distance)
            ZStack {
                Circle()
                    .fill(AngularGradient(gradient: Gradient(colors: stride(from: 0.0, through: 360.0, by: 30.0).map {
                        Color(hue: (360 - $0).truncatingRemainder(dividingBy: 360) / 360, saturation: 0.8, brightness: 0.9)
                    }), center: .center, angle: .degrees(0)))
                    .frame(width: side, height: side)
                Circle()
                    .fill(RadialGradient(colors: [Color(white: 0.5), Color(white: 0.5).opacity(0)], center: .center, startRadius: 0, endRadius: radius))
                    .frame(width: side, height: side)
                Circle()
                    .stroke(Color.white, lineWidth: 2)
                    .background(Circle().fill(Color.black.opacity(0.3)))
                    .frame(width: 20, height: 20)
                    .position(knob)
            }
            .position(centre)
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let dx = Double(drag.location.x - centre.x), dy = Double(centre.y - drag.location.y)
                    var h = atan2(dy, dx) * 180 / .pi
                    if h < 0 { h += 360 }
                    let s = min(1, (dx * dx + dy * dy).squareRoot() / Double(max(radius, 1))) * 100
                    onChange(h, s)
                }
                .onEnded { _ in onCommit() })
            .onTapGesture(count: 2) {
                onChange(hue, 0)
                onCommit()
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("\(title) color")
        .accessibilityValue("Hue \(Int(hue.rounded())) degrees, strength \(Int(saturation.rounded()))")
        .accessibilityHint("Swipe up or down to change the strength. Use the actions to turn the hue.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(hue, min(100, saturation + 5))
            case .decrement: onChange(hue, max(0, saturation - 5))
            @unknown default: break
            }
            onCommit()
        }
        .accessibilityAction(named: "Turn Hue Forward") {
            onChange((hue + 15).truncatingRemainder(dividingBy: 360), saturation)
            onCommit()
        }
        .accessibilityAction(named: "Turn Hue Back") {
            onChange((hue + 345).truncatingRemainder(dividingBy: 360), saturation)
            onCommit()
        }
    }
}
