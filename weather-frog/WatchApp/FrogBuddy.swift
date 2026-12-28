import SwiftUI

/// The app's own little frog: a round green head with two big eyes on top. It blinks, looks around, breathes,
/// puffs its throat now and then, and its mouth shows how it feels about the weather (a grin in the rain,
/// panting in the heat, chattering in the cold, worried in a storm). Tap it for a hop and a happy grin.
///
/// It holds a still, friendly pose under Reduce Motion, when the screen dims (always on) and when the app is
/// not active.
struct FrogBuddy: View {
    var size: CGFloat = 26
    var mood: AnimalReaction = .calm
    var animated: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var dimmed
    @Environment(\.scenePhase) private var scenePhase
    @State var tapDate: Date = .distantPast
    @State var cheering = false
    @State var tapCount = 0

    var body: some View {
        let moving = WatchMotion.allowsMotion(animated, reduceMotion: reduceMotion, dimmed: dimmed, phase: scenePhase)
        let shownMood = mood
        let isDimmed = dimmed
        let isCheering = cheering
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !moving)) { context in
            let time: Double? = moving ? WatchMotion.clock(context.date) : nil
            let sinceTap = moving ? context.date.timeIntervalSince(tapDate) : 99
            let pose = FrogPose.at(time, mood: shownMood, sinceTap: sinceTap, cheering: isCheering)
            Canvas { ctx, canvasSize in
                FrogPainter.paint(pose, mood: shownMood, dimmed: isDimmed, in: &ctx, size: canvasSize)
            }
            .frame(width: size, height: size)
            .scaleEffect(x: CGFloat(pose.squashX), y: CGFloat(pose.squashY), anchor: .bottom)
            .offset(y: -CGFloat(pose.hop) * size * 0.35)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .onTapGesture {
            WatchMotion.tapHaptic()
            tapDate = Date()
            cheering = true
            tapCount += 1
        }
        .task(id: tapCount) {
            // Back to the weather face a moment after a tap. Cancelled on its own if the frog goes away.
            guard tapCount > 0 else { return }
            try? await Task.sleep(for: .seconds(1.1))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.3)) { cheering = false }
        }
        .accessibilityHidden(true)
    }
}

/// The frog's face and body at one moment.
struct FrogPose {
    /// Where the pupils look, -1 to 1 each way.
    var lookX: Double = 0
    var lookY: Double = 0
    /// 0 eyes open, 1 shut.
    var blink: Double = 0
    /// 0 on the ground, 1 at the top of a hop.
    var hop: Double = 0
    var squashX: Double = 1
    var squashY: Double = 1
    /// A sideways shake, as a share of the size.
    var shiver: Double = 0
    /// 0 to 1: the throat puffed out.
    var throat: Double = 0
    /// 0 to 1: the mouth opening while panting.
    var pant: Double = 0.5
    /// The happy grin after a tap.
    var cheer = false

    static func at(_ time: Double?, mood: AnimalReaction, sinceTap: Double, cheering: Bool) -> FrogPose {
        var pose = FrogPose()
        pose.cheer = cheering || sinceTap < 1.0
        guard let t = time else { return pose }
        let twoPi = 2 * Double.pi

        // Looking around: a new spot every few seconds, gliding there quickly; every third look is straight ahead.
        let lookPeriod = 2.8
        let slot = Int((t / lookPeriod).rounded(.down))
        let glide = WatchMotion.smoothstep((t - Double(slot) * lookPeriod) / 0.3)
        let from = lookTarget(slot - 1)
        let to = lookTarget(slot)
        pose.lookX = from.0 + (to.0 - from.0) * glide
        pose.lookY = from.1 + (to.1 - from.1) * glide

        // Blinking: once every few seconds, sometimes twice.
        let blinkPeriod = 3.6
        let bslot = Int((t / blinkPeriod).rounded(.down))
        let bstart = 0.3 + WatchMotion.seeded(bslot, 53) * 2.6
        let be = t - Double(bslot) * blinkPeriod - bstart
        pose.blink = WatchMotion.bump(be / 0.16)
        if WatchMotion.seeded(bslot, 54) > 0.7 {
            pose.blink = max(pose.blink, WatchMotion.bump((be - 0.26) / 0.16))
        }

        // Breathing.
        let breath = sin(t * twoPi / 2.6)
        pose.squashY = 1 + 0.025 * breath
        pose.squashX = 1 - 0.012 * breath

        // A throat puff now and then, like a quiet croak.
        let cslot = Int((t / 5.2).rounded(.down))
        if WatchMotion.seeded(cslot, 55) < 0.6 {
            let ce = t - Double(cslot) * 5.2 - 1.5
            pose.throat = WatchMotion.bump(ce / 0.6)
        }

        switch mood {
        case .cold, .snowy:
            let local = t.truncatingRemainder(dividingBy: mood == .cold ? 2.8 : 3.8)
            if local < 0.8 {
                pose.shiver = sin(t * 50) * 0.025 * WatchMotion.bump(local / 0.8)
            }
        case .hot:
            pose.pant = 0.5 + 0.5 * sin(t * 9)
            pose.squashY *= 0.98
        case .rainy:
            // Happy little hops in the rain.
            let local = t.truncatingRemainder(dividingBy: 3.0)
            pose.hop = max(pose.hop, WatchMotion.bump(local / 0.45) * 0.35)
        case .stormy:
            if let e = WatchMotion.secondsSinceLightning(at: t) {
                let flinch = e < 0.06 ? 1 : exp(-(e - 0.06) * 4)
                pose.blink = max(pose.blink, flinch)
                pose.squashY *= 1 - 0.08 * flinch
                pose.squashX *= 1 + 0.05 * flinch
            }
        case .windy:
            pose.lookX = pose.lookX * 0.5 - 0.5
        case .calm:
            break
        }

        // A tap: a hop with a croak.
        if sinceTap >= 0, sinceTap < 0.6 {
            pose.hop = max(pose.hop, WatchMotion.bump(sinceTap / 0.55))
            pose.throat = max(pose.throat, WatchMotion.bump(sinceTap / 0.6))
            pose.lookX = 0
            pose.lookY = 0
        }
        return pose
    }

    private static func lookTarget(_ slot: Int) -> (Double, Double) {
        if slot % 3 == 0 { return (0, 0) }
        return (WatchMotion.seeded(slot, 51) * 2 - 1, (WatchMotion.seeded(slot, 52) * 2 - 1) * 0.6)
    }
}

/// Draws the frog into a square.
enum FrogPainter {
    static func paint(_ pose: FrogPose, mood: AnimalReaction, dimmed: Bool, in context: inout GraphicsContext, size: CGSize) {
        let s = Double(min(size.width, size.height))
        guard s > 4 else { return }
        var ctx = context
        ctx.translateBy(x: pose.shiver * s, y: 0)

        let skin = dimmed ? Color(hex: 0x2F6B39) : Color(hex: 0x5CC46A)
        let outline = dimmed ? Color(hex: 0x1E4426) : Color(hex: 0x2E7D3A)
        let belly = dimmed ? Color(hex: 0x3F7F47) : Color(hex: 0xB4EBA4)
        let line = max(1, s * 0.04)

        // Head and body.
        let head = Path(ellipseIn: CGRect(x: s * 0.07, y: s * 0.30, width: s * 0.86, height: s * 0.64))
        ctx.fill(head, with: .color(skin))
        ctx.stroke(head, with: .color(outline), lineWidth: line)
        ctx.fill(Path(ellipseIn: CGRect(x: s * 0.27, y: s * 0.64, width: s * 0.46, height: s * 0.26)),
                 with: .color(belly.opacity(0.8)))

        // The throat puff.
        if pose.throat > 0.01 {
            let r = s * (0.06 + 0.1 * pose.throat)
            ctx.fill(Path(ellipseIn: CGRect(x: s * 0.5 - r * 1.2, y: s * 0.80 - r * 0.6, width: r * 2.4, height: r * 1.5)),
                     with: .color(Color(hex: 0xDDF7CF).opacity(dimmed ? 0.4 : 0.9)))
        }

        // Eye bumps.
        let eyeCentres: [(Double, Double)] = [(s * 0.30, s * 0.30), (s * 0.70, s * 0.30)]
        for (cx, cy) in eyeCentres {
            let bumpR = s * 0.19
            let bumpRect = CGRect(x: cx - bumpR, y: cy - bumpR, width: bumpR * 2, height: bumpR * 2)
            ctx.fill(Path(ellipseIn: bumpRect), with: .color(skin))
            ctx.stroke(Path(ellipseIn: bumpRect), with: .color(outline), lineWidth: line)
        }

        // Eyes.
        let open = 1 - min(1, max(0, pose.blink))
        for (cx, cy) in eyeCentres {
            let r = s * 0.13
            if open < 0.15 {
                var lid = Path()
                lid.move(to: CGPoint(x: cx - r * 0.8, y: cy))
                lid.addQuadCurve(to: CGPoint(x: cx + r * 0.8, y: cy), control: CGPoint(x: cx, y: cy + r * 0.5))
                ctx.stroke(lid, with: .color(outline), style: StrokeStyle(lineWidth: line, lineCap: .round))
            } else {
                let height = r * 2 * open
                ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - height / 2, width: r * 2, height: height)),
                         with: .color(dimmed ? Color.white.opacity(0.6) : .white))
                if open > 0.5 {
                    let pr = s * 0.065
                    let px = cx + pose.lookX * s * 0.05
                    let py = cy + pose.lookY * s * 0.04
                    ctx.fill(Path(ellipseIn: CGRect(x: px - pr, y: py - pr, width: pr * 2, height: pr * 2)),
                             with: .color(Color(hex: 0x1B2420)))
                    let hr = pr * 0.4
                    ctx.fill(Path(ellipseIn: CGRect(x: px - pr * 0.2, y: py - pr * 0.75, width: hr * 2, height: hr * 2)),
                             with: .color(.white.opacity(0.9)))
                }
            }
        }

        // Cheeks: pink, or a cold blue.
        let cheek = (mood == .cold || mood == .snowy) ? Color(hex: 0x9FD8FF) : Color(hex: 0xFF9AA8)
        for x in [s * 0.21, s * 0.79] {
            let r = s * 0.06
            ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: s * 0.6 - r, width: r * 2, height: r * 2)),
                     with: .color(cheek.opacity(dimmed ? 0.25 : 0.6)))
        }

        paintMouth(pose, mood: mood, dimmed: dimmed, in: &ctx, s: s, line: line, outline: outline)

        // A drop of sweat in the heat.
        if mood == .hot, !dimmed {
            var drop = Path()
            let dx = s * 0.88, dy = s * 0.42
            drop.move(to: CGPoint(x: dx, y: dy - s * 0.08))
            drop.addQuadCurve(to: CGPoint(x: dx, y: dy + s * 0.04), control: CGPoint(x: dx + s * 0.08, y: dy + s * 0.02))
            drop.addQuadCurve(to: CGPoint(x: dx, y: dy - s * 0.08), control: CGPoint(x: dx - s * 0.08, y: dy + s * 0.02))
            ctx.fill(drop, with: .color(Color(hex: 0x7FD3FF)))
        }
    }

    private static func paintMouth(_ pose: FrogPose, mood: AnimalReaction, dimmed: Bool,
                                   in ctx: inout GraphicsContext, s: Double, line: Double, outline: Color) {
        let mouthDark = Color(hex: 0x2B3A2B)
        let tongue = Color(hex: 0xFF7F8F)
        let cy = s * 0.62
        if pose.cheer || mood == .rainy {
            // A wide open grin.
            var grin = Path()
            grin.move(to: CGPoint(x: s * 0.32, y: cy - s * 0.02))
            grin.addQuadCurve(to: CGPoint(x: s * 0.68, y: cy - s * 0.02), control: CGPoint(x: s * 0.5, y: cy - s * 0.04))
            grin.addQuadCurve(to: CGPoint(x: s * 0.32, y: cy - s * 0.02), control: CGPoint(x: s * 0.5, y: cy + s * 0.2))
            grin.closeSubpath()
            ctx.fill(grin, with: .color(mouthDark))
            if !dimmed {
                ctx.fill(Path(ellipseIn: CGRect(x: s * 0.43, y: cy + s * 0.04, width: s * 0.14, height: s * 0.06)),
                         with: .color(tongue))
            }
            return
        }
        switch mood {
        case .hot:
            let h = s * (0.06 + 0.06 * pose.pant)
            ctx.fill(Path(ellipseIn: CGRect(x: s * 0.4, y: cy - h * 0.3, width: s * 0.2, height: h)), with: .color(mouthDark))
            if !dimmed {
                ctx.fill(Path(ellipseIn: CGRect(x: s * 0.45, y: cy + h * 0.35, width: s * 0.1, height: s * 0.09)),
                         with: .color(tongue))
            }
        case .cold, .snowy:
            // Chattering: a small zigzag.
            var zig = Path()
            let steps = 5
            for i in 0...steps {
                let x = s * (0.38 + 0.24 * Double(i) / Double(steps))
                let y = cy + (i % 2 == 0 ? -1.0 : 1.0) * s * 0.025
                if i == 0 { zig.move(to: CGPoint(x: x, y: y)) } else { zig.addLine(to: CGPoint(x: x, y: y)) }
            }
            ctx.stroke(zig, with: .color(outline), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
        case .stormy:
            // Worried: a wobbly line that turns down.
            var worried = Path()
            worried.move(to: CGPoint(x: s * 0.36, y: cy + s * 0.04))
            worried.addCurve(to: CGPoint(x: s * 0.64, y: cy + s * 0.04),
                             control1: CGPoint(x: s * 0.44, y: cy - s * 0.04),
                             control2: CGPoint(x: s * 0.56, y: cy + s * 0.06))
            ctx.stroke(worried, with: .color(outline), style: StrokeStyle(lineWidth: line, lineCap: .round))
        case .calm, .windy, .rainy:
            var smile = Path()
            smile.move(to: CGPoint(x: s * 0.33, y: cy - s * 0.01))
            smile.addQuadCurve(to: CGPoint(x: s * 0.67, y: cy - s * 0.01), control: CGPoint(x: s * 0.5, y: cy + s * 0.11))
            ctx.stroke(smile, with: .color(outline), style: StrokeStyle(lineWidth: line, lineCap: .round))
        }
    }
}
