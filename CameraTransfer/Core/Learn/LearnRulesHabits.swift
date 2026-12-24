import Foundation

// Learn: the habit rules, read from the counts in `LearnHabits` (shutter speed against focal length and
// subject, depth of field, ISO for the sensor, exposure compensation, maker-note focus and drive settings,
// computational modes, zoom ends, light). Same table form as `LearnRules`. Every finding gives the user's
// own numbers; anything the data cannot show is said with "may". Feature descriptions are written for this
// app; camera facts are those of the bundled guides.

private func share(_ part: Int, _ whole: Int) -> Double { LearnRuleKit.share(part, whole) }

private func strength(_ value: Double, from threshold: Double, to full: Double) -> Double {
    LearnRuleKit.strength(value, from: threshold, to: full)
}

private func bar(_ label: String, _ part: Int, _ whole: Int) -> LearnEvidence { LearnRuleKit.bar(label, part, whole) }

private func of(_ part: Int, _ whole: Int) -> String { LearnText.of(part, whole) }

private func pct(_ value: Double) -> String { LearnText.percent(value) }

/// The same setup id in several guides.
private func setups(_ id: String, in guides: [String]) -> [String: String] {
    Dictionary(uniqueKeysWithValues: guides.map { ($0, id) })
}

private let birdGuides = ["om-3", "om-5", "a7cr"]

/// The ISO step at or below which this sensor still has room (ISO 3200 full frame, 800 Micro Four Thirds).
private func headroomISO(_ p: LearnCameraProfile) -> String {
    learnISOStep(fullFrame: LearnHabitCounter.headroomISO, crop: p.cropFactor).map { "ISO \(LearnText.count($0))" } ?? "a low ISO"
}

private func noisyISO(_ p: LearnCameraProfile) -> String {
    learnISOStep(fullFrame: LearnHabitCounter.noisyISO, crop: p.cropFactor).map { "ISO \(LearnText.count($0))" } ?? "a high ISO"
}

private func sensorHighISO(_ p: LearnCameraProfile) -> String {
    learnISOStep(fullFrame: LearnHabitCounter.sensorHighISO, crop: p.cropFactor).map { "ISO \(LearnText.count($0))" } ?? "a very high ISO"
}

/// "f/4" on full frame is "f/2" on Micro Four Thirds: the f-number that gives this depth of field here.
private func local(_ fullFrameF: Double, _ p: LearnCameraProfile) -> String {
    LearnText.fNumber(fullFrameF / (p.cropFactor ?? 1))
}

/// The ISO most photos pile up at (an Auto ISO ceiling), when there is one.
private struct ISOCeiling {
    var iso: Int
    var count: Int
    var slow: Int
    var above: Int
    var total: Int

    static func find(_ p: LearnCameraProfile) -> ISOCeiling? {
        var values: [Int: Int] = [:]
        for (key, count) in p.counts where key.hasPrefix("h.iso=") {
            if let iso = Int(key.dropFirst(6)) { values[iso] = count }
        }
        let total = values.values.reduce(0, +)
        guard total > 0, let top = values.filter({ $0.key >= 800 }).max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key < $1.key) }) else { return nil }
        let above = values.filter { $0.key > top.key }.values.reduce(0, +)
        return ISOCeiling(iso: top.key, count: top.value, slow: p.named("h.isoSlow=\(top.key)"), above: above, total: total)
    }
}

extension LearnRules {
    // MARK: Motion: shutter speed against subject and focal length

    static let habitMotion: [LearnRule] = [
        LearnRule(
            id: "motion.animalSlowForFocal", topic: .motion, kind: .problem,
            title: "Too slow for the focal length", minSample: 40,
            measure: { p in
                let n = p[habit: .animalTimed]
                let slow = p[habit: .animalSlowForFocal]
                let slowBlur = share(p[habit: .animalSlowForFocalBlurred], slow)
                let fastBlur = share(p[habit: .animalFastForFocalBlurred], p[habit: .animalFastForFocal])
                // Speak only when the slow photos are clearly blurrier than the fast ones.
                guard share(slow, n) >= 0.35, slow >= 15, slowBlur >= 0.2, slowBlur >= fastBlur * 1.5 else { return nil }
                return LearnMeasure(sample: n, metric: share(slow, n), strength: strength(slowBlur, from: 0.2, to: 0.5),
                                    finding: "\(of(slow, n)) of your animal and bird photos were slower than their focal length needs (1/1000 s at 300 mm equivalent or longer, 1/500 s from 100 mm, 1/250 s below). \(pct(slowBlur)) of those look blurred, against \(pct(fastBlur)) of the faster ones.",
                                    evidence: [bar("Slower than the focal length needs", slow, n),
                                               bar("…of them blurred", p[habit: .animalSlowForFocalBlurred], slow),
                                               bar("Faster ones blurred", p[habit: .animalFastForFocalBlurred], p[habit: .animalFastForFocal])],
                                    examples: .animalBlurred)
            },
            why: { _ in "A longer lens magnifies every twitch, so the speed that freezes a bird grows with the focal length. Your own photos show the slower ones blur more." },
            tryThis: { p in "Set a minimum shutter speed by focal length: about 1/1000 s at 300 mm equivalent and longer, 1/500 s from 100 mm. Let Auto ISO rise to pay for it, up to \(noisyISO(p)) or so on this sensor." },
            manual: { _ in "Shutter" },
            sample: { $0[habit: .animalTimed] },
            check: "fewer than 35% of your animal photos are slower than their focal length needs",
            group: "blur", setups: setups("perched-birds", in: ["a7cr"]).merging(["om-3": "perched-small-birds", "om-5": "perched-birds-foliage"]) { a, _ in a }),
        LearnRule(
            id: "motion.animalSlowLowISO", topic: .motion, kind: .problem,
            title: "Slow shutter while the ISO had room", minSample: 40,
            measure: { p in
                let n = p[habit: .animalTimed]
                let lowISO = p[habit: .animalSlowLowISO]
                let rate = share(lowISO, n)
                guard rate >= 0.2, lowISO >= 10, share(p[habit: .animalSlowForFocalBlurred], p[habit: .animalSlowForFocal]) >= 0.15 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.2, to: 0.5),
                                    finding: "In \(of(lowISO, n)) animal and bird photos the shutter was slower than the focal length needs while the ISO was \(headroomISO(p)) or lower.",
                                    evidence: [bar("Slow shutter, low ISO", lowISO, n)])
            },
            why: { _ in "With ISO to spare, a faster shutter costs only a little noise. The camera may have kept the ISO low because of a low Auto ISO limit, a fixed ISO, or a mode that favours low ISO." },
            tryThis: { p in "Check the Auto ISO upper limit and set it to about \(noisyISO(p)) on this sensor, or fix the shutter speed in S or M and let the ISO follow." },
            manual: { _ in "ISO" },
            sample: { $0[habit: .animalTimed] },
            check: "fewer than 1 in 5 of your animal photos are slow with a low ISO",
            group: "isoHeadroom", setups: setups("low-light-forest", in: birdGuides)),
        LearnRule(
            id: "motion.longLensSlowLowISO", topic: .motion, kind: .feature,
            title: "Long lens, slow shutter, low ISO", minSample: 40,
            measure: { p in
                let n = p[habit: .longLensWithISO]
                let count = p[habit: .longLensSlowLowISO]
                let rate = share(count, n)
                guard rate >= 0.3, count >= 15 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.3, to: 0.6),
                                    finding: "\(of(count, n)) photos at 300 mm equivalent or longer were taken at 1/250 s or slower with the ISO at \(headroomISO(p)) or lower.",
                                    evidence: [bar("Long lens, 1/250 s or slower, low ISO", count, n)])
            },
            why: { _ in "At long focal lengths 1/250 s is slow for anything alive. With the ISO this low there was room to go faster; this may be fine for a still subject on a support." },
            tryThis: { p in "Raise the minimum shutter speed for your long lens to about 1/1000 s, and the Auto ISO upper limit to about \(noisyISO(p))." },
            manual: { _ in "ISO" },
            sample: { $0[habit: .longLensWithISO] },
            check: "fewer than 3 in 10 long-lens photos are slow with a low ISO",
            group: "isoHeadroom", setups: setups("low-light-forest", in: birdGuides)),
        LearnRule(
            id: "motion.stabilisationOff", topic: .motion, kind: .problem,
            title: "Stabilisation off on slow shots", minSample: 20,
            families: [.omSystem, .sony],
            measure: { p in
                let n = p[habit: .stabilisationSlowRead]
                let off = p[habit: .stabilisationSlowOff]
                let rate = share(off, n)
                guard rate >= 0.3, off >= 8 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.3, to: 0.8),
                                    finding: "In \(of(off, n)) photos slower than 1 over the focal length, the camera's details say stabilisation was off.",
                                    evidence: [bar("Stabilisation off", off, n)])
            },
            why: { _ in "Below 1 over the focal length, hand-held photos depend on stabilisation. Off is right on a tripod, so this may be fine if these were on one." },
            tryThis: { p in p.camera.family == .omSystem
                ? "Leave image stabilisation on (S-IS Auto or S-IS1) for hand-held shooting, and turn it off only on a tripod."
                : "Leave SteadyShot on for hand-held shooting, and turn it off only on a tripod." },
            manual: { family in family == .omSystem ? "Image Stabilizer" : "SteadyShot" },
            sample: { $0[habit: .stabilisationSlowRead] },
            check: "stabilisation is on in at least 7 in 10 of your slow shots",
            setups: setups("travel-walkaround", in: birdGuides)),
        LearnRule(
            id: "motion.peopleMidSpeedBlur", topic: .motion, kind: .problem,
            title: "People blurred at 1/250–1/60 s", minSample: 20,
            measure: { p in
                let n = p[habit: .peopleMid]
                let blurred = p[habit: .peopleMidBlurred]
                let rate = share(blurred, n)
                guard rate >= 0.25 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.5),
                                    finding: "\(of(blurred, n)) photos of people taken between 1/250 s and 1/60 s look blurred.",
                                    evidence: [bar("Blurred at 1/250–1/60 s", blurred, n)], examples: .peopleSlowBlurred)
            },
            why: { _ in "1/125 s holds someone standing, not a running child or a swinging arm. Blur from movement cannot be fixed later." },
            tryThis: { _ in "For children on the move use 1/500 s or faster (1/1000 s when they run), in S mode or with a minimum shutter speed in Auto ISO." },
            sample: { $0[habit: .peopleMid] },
            check: "fewer than 1 in 4 of these people photos look blurred",
            group: "peopleBlur",
            setups: setups("kids-in-motion", in: birdGuides).merging(["gr-iv": "kids-moving"]) { a, _ in a }),
        LearnRule(
            id: "motion.burstsTooSlow", topic: .motion, kind: .problem,
            title: "Bursts at slow shutter speeds", minSample: 40,
            measure: { p in
                let n = p[habit: .animalBurstTimed]
                let slow = p[habit: .animalBurstSlow]
                let rate = share(slow, n)
                guard rate >= 0.5, share(p[.animalBlurred], p[.animalFrames]) >= 0.15 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.5, to: 0.9),
                                    finding: "\(of(slow, n)) frames from your animal and bird bursts were slower than 1/1000 s, and \(pct(share(p[.animalBlurred], p[.animalFrames]))) of your animal photos look blurred.",
                                    evidence: [bar("Burst frames slower than 1/1000 s", slow, n)])
            },
            why: { _ in "You reach for a burst when something happens: a take-off, a catch, a chase. That is when wings and heads move fastest." },
            tryThis: { _ in "Before you hold the button down, put the shutter at 1/2000 s or faster (a custom mode or a button that recalls it saves time)." },
            check: "fewer than half of your burst frames are slower than 1/1000 s",
            group: "blur", setups: setups("birds-in-flight", in: birdGuides)),
        LearnRule(
            id: "motion.speedMatchesFocal", topic: .motion, kind: .goingWell,
            title: "Shutter speed matched to the focal length", minSample: 40,
            measure: { p in
                let n = p[habit: .animalTimed]
                let fast = p[habit: .animalFastForFocal]
                let blur = share(p[habit: .animalFastForFocalBlurred] + p[habit: .animalSlowForFocalBlurred], n)
                guard share(fast, n) >= 0.8, blur <= 0.1 else { return nil }
                return LearnMeasure(sample: n, metric: blur, strength: share(fast, n),
                                    finding: "\(of(fast, n)) of your animal and bird photos were fast enough for their focal length, and only \(pct(blur)) look blurred.",
                                    evidence: [bar("Fast enough", fast, n)])
            },
            why: { _ in "You raise the shutter speed as you zoom in. That is the habit that keeps wildlife sharp." },
            tryThis: { _ in "Next, try 1/2000 s or faster for birds in flight." },
            sample: { $0[habit: .animalTimed] })
    ]

    // MARK: Exposure and ISO

    static let habitExposure: [LearnRule] = [
        LearnRule(
            id: "exposure.sameAperture", topic: .exposure, kind: .feature,
            title: "Nearly always the same aperture", minSample: 150,
            families: LearnRules.adjustableAperture,
            measure: { p in
                let n = p[.withAperture]
                guard let top = p.aperture.max(), let index = p.aperture.firstIndex(of: top) else { return nil }
                let rate = share(top, n)
                // Varied subjects: people and animals both, or several focal ranges.
                let focalRanges = p.focal.filter { share($0, p[.withFocal]) >= 0.1 }.count
                let varied = (p[.peopleFrames] >= 15 && p[.animalFrames] >= 15) || focalRanges >= 3
                guard rate >= 0.85, varied, share(p[.wideOpen], p[.withMaxAperture]) < 0.7 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.85, to: 1),
                                    finding: "\(of(top, n)) photos were taken at \(LearnBins.apertureLabels[index]), across people, wildlife and different focal lengths.",
                                    evidence: [bar(LearnBins.apertureLabels[index], top, n)], chart: LearnChart(title: "Apertures", labels: LearnBins.apertureLabels, values: p.aperture, highlighted: [index]))
            },
            why: { _ in "The aperture sets how much is sharp front to back. One setting for everything may be a good default left in place, but it gives up soft backgrounds in some photos and depth in others." },
            tryThis: { p in "For one outing, choose it on purpose: wide open for a single subject on a busy background, \(p.sensor?.sweetSpot ?? "a middle aperture") for groups and landscapes." },
            manual: { _ in "Aperture" },
            check: "no single aperture range has more than 85% of your photos", group: "aperture"),
        LearnRule(
            id: "exposure.compNeverUsed", topic: .exposure, kind: .feature,
            title: "Exposure compensation never used", minSample: 200,
            families: [.omSystem, .ricohGR, .sony, .other, .dji],
            measure: { p in
                let n = p[.withBias]
                let used = share(p[.biasUsed], n)
                let clipped = share(p[.clipped], p[.analyzed])
                guard used < 0.02, p[.analyzed] >= 40, clipped >= 0.05 else { return nil }
                return LearnMeasure(sample: n, metric: clipped, strength: strength(clipped, from: 0.05, to: 0.2),
                                    finding: "Only \(of(p[.biasUsed], n)) photos used exposure compensation, and \(pct(clipped)) of the photos Cull checked have clipped highlights.",
                                    evidence: [bar("Compensation used", p[.biasUsed], n), bar("Clipped highlights", p[.clipped], p[.analyzed])])
            },
            why: { _ in "The meter makes every scene average. White birds, snow and bright water come out too bright, dark animals too light: a third to one stop of compensation fixes that in the camera." },
            tryThis: { _ in "Put compensation on a dial you can reach without looking, and try −0.7 EV for white birds and bright water, +0.7 EV for snow scenes where the meter goes grey." },
            manual: { _ in "Exposure Compensation" },
            sample: { $0[.withBias] },
            check: "you use compensation in more than 1 in 50 photos, or clipped highlights fall below 5%",
            group: "clip",
            setups: setups("herons-waders", in: birdGuides).merging(["gr-iv": "high-contrast", "osmo-action-6": "stills-landscape"]) { a, _ in a }),
        LearnRule(
            id: "exposure.compLeftOn", topic: .exposure, kind: .feature,
            title: "Compensation left at one setting", minSample: 150,
            measure: { p in
                let n = p[.withBias]
                let values = p.counts.filter { $0.key.hasPrefix("h.bias=") }
                guard let top = values.max(by: { $0.value < $1.value }), let thirds = Int(top.key.dropFirst(7)), thirds != 0 else { return nil }
                let rate = share(top.value, n)
                guard rate >= 0.6 else { return nil }
                let ev = Double(thirds) / 3
                let label = (ev > 0 ? "+" : "−") + String(format: "%.1f EV", abs(ev))
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.6, to: 0.95),
                                    finding: "\(of(top.value, n)) photos were taken at \(label), across all kinds of scenes.",
                                    evidence: [bar("At \(label)", top.value, n)])
            },
            why: { _ in "Compensation is for one kind of scene. Left at one setting, it may be darkening or brightening photos that did not need it." },
            tryThis: { _ in "Set it back to 0 after each bright or dark scene, or use a camera setting that resets it when the camera turns off, if yours has one." },
            manual: { _ in "Exposure Compensation" },
            check: "no single compensation setting is used for more than 60% of your photos"),
        LearnRule(
            id: "exposure.positiveCompClipped", topic: .exposure, kind: .problem,
            title: "Plus compensation clips highlights", minSample: 25,
            measure: { p in
                let n = p[habit: .biasPositiveAnalyzed]
                let clipped = p[habit: .biasPositiveClipped]
                let rate = share(clipped, n)
                let others = share(p[.clipped] - clipped, p[.analyzed] - n)
                guard rate >= 0.25, rate >= others * 1.5 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.6),
                                    finding: "\(of(clipped, n)) photos taken with plus compensation have clipped highlights, against \(pct(others)) of the rest.",
                                    evidence: [bar("Clipped with plus compensation", clipped, n)], examples: .clipped)
            },
            why: { _ in "Plus compensation brightens a dark subject or a backlit scene, but the sky and bright edges go first. Once clipped, they have no detail, even in RAW." },
            tryThis: { _ in "Use less plus, watch the highlight warning before you shoot, or meter on the subject with spot metering instead." },
            manual: { _ in "Exposure Compensation" },
            sample: { $0[habit: .biasPositiveAnalyzed] },
            check: "fewer than 1 in 4 of your plus-compensation photos are clipped",
            group: "clip",
            setups: setups("herons-waders", in: birdGuides).merging(["gr-iv": "high-contrast"]) { a, _ in a }),
        LearnRule(
            id: "exposure.underexposedHighISO", topic: .exposure, kind: .problem,
            title: "Minus compensation at high ISO", minSample: 25,
            measure: { p in
                let n = p[habit: .noisyWithBias]
                let minus = p[habit: .noisyNegativeBias]
                let rate = share(minus, n)
                guard rate >= 0.3 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.3, to: 0.7),
                                    finding: "\(of(minus, n)) photos at \(noisyISO(p)) or higher were taken with −0.7 EV or more of compensation.",
                                    evidence: [bar("−0.7 EV or more at high ISO", minus, n)])
            },
            why: { _ in "In dim light, darkening the photo and brightening it later adds noise: the sensor caught less light. Unless there are bright highlights to protect, it may cost more than it saves." },
            tryThis: { _ in "In low light, set compensation back to 0 (or even +0.3 for dark subjects), and protect only the highlights that matter." },
            manual: { _ in "Exposure Compensation" },
            sample: { $0[habit: .noisyWithBias] },
            check: "fewer than 3 in 10 of your high-ISO photos have minus compensation",
            group: "noise",
            setups: setups("low-light-forest", in: birdGuides).merging(["gr-iv": "low-light", "osmo-action-6": "low-light-night"]) { a, _ in a }),
        LearnRule(
            id: "exposure.highISOForSensor", topic: .exposure, kind: .feature,
            title: "ISO high for this sensor", minSample: 60,
            measure: { p in
                let n = p[habit: .withFullFrameISO]
                let high = p[habit: .sensorHighISO]
                let rate = share(high, n)
                guard rate >= 0.25 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.6),
                                    finding: "\(of(high, n)) photos were at \(sensorHighISO(p)) or higher. On this \(p.sensor?.spoken ?? "") sensor that is about as noisy as ISO 25,600 on full frame.",
                                    evidence: [bar("\(sensorHighISO(p)) or higher", high, n)], examples: .highISO)
            },
            why: { _ in "A smaller sensor gathers less light for the same framing, so noise shows sooner. Fine detail such as feathers suffers first." },
            tryThis: { _ in "Where the subject allows, use a slower shutter (perched birds often hold at 1/500 s) or open the aperture first. Shoot RAW and use a modern noise reduction for the ones that must be high." },
            sample: { $0[habit: .withFullFrameISO] },
            check: "fewer than 1 in 4 photos are at this sensor's very high ISOs",
            group: "noise",
            setups: setups("low-light-forest", in: birdGuides).merging(["gr-iv": "low-light", "osmo-action-6": "low-light-night"]) { a, _ in a }),
        LearnRule(
            id: "exposure.isoCeiling", topic: .exposure, kind: .problem,
            title: "Auto ISO stops at its limit", minSample: 100,
            measure: { p in
                guard let ceiling = ISOCeiling.find(p) else { return nil }
                let atTop = share(ceiling.count, ceiling.total)
                let slow = share(ceiling.slow, ceiling.count)
                guard atTop >= 0.15, share(ceiling.above, ceiling.total) <= 0.02, slow >= 0.4, ceiling.count >= 20 else { return nil }
                return LearnMeasure(sample: ceiling.total, metric: atTop, strength: strength(slow, from: 0.4, to: 0.8),
                                    finding: "\(of(ceiling.count, ceiling.total)) photos were taken at exactly ISO \(LearnText.count(ceiling.iso)) and almost none higher. \(pct(slow)) of those were slower than the focal length needs.",
                                    evidence: [bar("At ISO \(LearnText.count(ceiling.iso))", ceiling.count, ceiling.total),
                                               bar("…of them too slow", ceiling.slow, ceiling.count)])
            },
            why: { _ in "This looks like an Auto ISO upper limit: when the light drops, the camera stops raising the ISO and slows the shutter instead. It may also be a fixed ISO you left in place." },
            tryThis: { p in "If it is an Auto ISO limit, raise it a stop (to about \(noisyISO(p)) on this sensor), or set a minimum shutter speed so the camera keeps the speed you need." },
            manual: { _ in "ISO" },
            check: "fewer than 15% of your photos pile up at one top ISO with a slow shutter",
            group: "isoHeadroom", setups: setups("low-light-forest", in: birdGuides)),
        LearnRule(
            id: "exposure.compBothWays", topic: .exposure, kind: .goingWell,
            title: "Compensation fitted to the scene", minSample: 100,
            measure: { p in
                let n = p[.withBias]
                let plus = share(p.named("h.biasPlus"), n)
                let minus = share(p.named("h.biasMinus"), n)
                guard plus >= 0.05, minus >= 0.05 else { return nil }
                return LearnMeasure(sample: n, metric: plus + minus, strength: min(1, (plus + minus) * 3),
                                    finding: "You brighten some scenes (\(pct(plus)) of photos) and darken others (\(pct(minus))).",
                                    evidence: [bar("Plus compensation", p.named("h.biasPlus"), n), bar("Minus compensation", p.named("h.biasMinus"), n)])
            },
            why: { _ in "Reading the scene and correcting the meter is a skill many photographers never pick up." },
            tryThis: { _ in "Keep going. The highlight warning tells you how far you can push before the sky clips." },
            sample: { $0[.withBias] }),
        LearnRule(
            id: "exposure.shutterPriorityWorks", topic: .exposure, kind: .goingWell,
            title: "Shutter priority keeps wildlife sharp", minSample: 40,
            measure: { p in
                let n = p[.animalFrames]
                let sm = p[habit: .animalSM]
                let blur = share(p[habit: .animalSMBlurred], sm)
                guard share(sm, n) >= 0.6, blur <= 0.1 else { return nil }
                return LearnMeasure(sample: n, metric: blur, strength: share(sm, n),
                                    finding: "You set the shutter speed yourself (S or M) for \(of(sm, n)) animal and bird photos, and only \(pct(blur)) of those look blurred.",
                                    evidence: [bar("In S or M", sm, n), bar("…of them blurred", p[habit: .animalSMBlurred], sm)])
            },
            why: { _ in "Choosing the speed for the subject, and letting ISO follow, is the most reliable way to freeze wildlife." },
            tryThis: { _ in "Save two speeds on custom modes: one for perched birds, one for flight." },
            sample: { $0[.animalFrames] })
    ]

    // MARK: Focus: depth of field, AF mode, detection

    static let habitFocus: [LearnRule] = [
        LearnRule(
            id: "focus.groupThinDOF", topic: .focus, kind: .problem,
            title: "Groups at wide apertures", minSample: 20,
            families: LearnRules.adjustableAperture,
            measure: { p in
                let n = p[habit: .groups]
                let thin = p[habit: .groupsThin]
                let rate = share(thin, n)
                let missed = share(p[habit: .groupsThinMissed], thin)
                guard rate >= 0.5, thin >= 10 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.5, to: 0.9) * 0.5 + strength(missed, from: 0, to: 0.3) * 0.5,
                                    finding: "\(of(thin, n)) photos of two or more people were taken at \(local(4, p)) or wider (like f/4 on full frame). In \(pct(missed)) of those Cull found the focus off the faces.",
                                    evidence: [bar("Groups at \(local(4, p)) or wider", thin, n), bar("…focus off", p[habit: .groupsThinMissed], thin)])
            },
            why: { _ in "At wide apertures only a thin slice is sharp. People standing at different distances may not all fit in it." },
            tryThis: { p in "For groups, use about \(local(8, p)) on this camera (like f/8 on full frame), and focus on someone in the middle row." },
            manual: { _ in "Aperture" },
            sample: { $0[habit: .groups] },
            check: "fewer than half of your group photos are at wide apertures",
            setups: setups("family-portraits", in: birdGuides).merging(["gr-iv": "family-indoor", "osmo-action-6": "stills-group"]) { a, _ in a }),
        LearnRule(
            id: "focus.wideTooDeep", topic: .focus, kind: .feature,
            title: "Wide-angle photos stopped down too far", minSample: 40,
            families: LearnRules.adjustableAperture,
            measure: { p in
                let n = p[habit: .wideShots]
                let deep = p[habit: .wideDeep]
                let rate = share(deep, n)
                guard rate >= 0.3, deep >= 10 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.3, to: 0.7),
                                    finding: "\(of(deep, n)) photos at 35 mm equivalent or wider were taken at \(local(22, p)) or narrower (like f/22 on full frame).",
                                    evidence: [bar("At \(local(22, p)) or narrower", deep, n)], examples: .diffraction)
            },
            why: { p in "Wide lenses already have deep focus. At 24 mm equivalent and \(local(11, p)) (like f/11 on full frame), focusing at about 2 m keeps everything from about 1 m to the horizon acceptably sharp. Going further softens the whole photo through diffraction." },
            tryThis: { p in "For landscapes stay around \(p.sensor?.sweetSpot ?? "a middle aperture"), focus about a third into the scene, and check the far edge at full size." },
            manual: { _ in "Aperture" },
            sample: { $0[habit: .wideShots] },
            check: "fewer than 3 in 10 of your wide photos are stopped down this far",
            group: "deep",
            setups: ["om-3": "landscapes", "om-5": "landscape", "a7cr": "landscape", "gr-iv": "landscape", "osmo-action-6": "stills-landscape"]),
        LearnRule(
            id: "focus.portraitDeep", topic: .focus, kind: .feature,
            title: "Portraits with busy backgrounds", minSample: 30,
            families: LearnRules.adjustableAperture,
            measure: { p in
                let n = p[habit: .portraits]
                let deep = p[habit: .portraitsDeep]
                let rate = share(deep, n)
                guard rate >= 0.6 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.6, to: 0.95) * 0.6,
                                    finding: "\(of(deep, n)) photos of one person at 50 mm equivalent or longer were taken at \(local(11, p)) or narrower (like f/11 on full frame).",
                                    evidence: [bar("Portraits at \(local(11, p)) or narrower", deep, n)])
            },
            why: { _ in "Deep focus keeps the background sharp, which may be what you wanted for travel portraits. For a portrait about the person, a softer background makes them stand out." },
            tryThis: { p in "Try the widest aperture you have (or about \(local(4, p))) and step back from the background." },
            manual: { _ in "Aperture" },
            sample: { $0[habit: .portraits] },
            check: "fewer than 6 in 10 of your single-person portraits are at narrow apertures",
            setups: setups("family-portraits", in: birdGuides).merging(["gr-iv": "portrait"]) { a, _ in a }),
        LearnRule(
            id: "focus.singleAFAnimals", topic: .focus, kind: .problem,
            title: "Single AF on animals and birds", minSample: 30,
            families: [.omSystem, .sony],
            measure: { p in
                let n = p[habit: .afAnimalRead]
                let single = p[habit: .afAnimalSingle]
                let singleMissed = share(p[habit: .afAnimalSingleMissed], single)
                let continuousMissed = share(p[habit: .afAnimalContinuousMissed], p[habit: .afAnimalContinuous])
                guard share(single, n) >= 0.5, singleMissed >= 0.15,
                      p[habit: .afAnimalContinuous] < 10 || singleMissed >= continuousMissed * 1.3 else { return nil }
                let compare = p[habit: .afAnimalContinuous] >= 10 ? ", against \(pct(continuousMissed)) with continuous AF" : ""
                return LearnMeasure(sample: n, metric: share(single, n), strength: strength(singleMissed, from: 0.15, to: 0.4),
                                    finding: "\(of(single, n)) animal and bird photos were taken with single AF (focus locks once). Focus missed in \(pct(singleMissed)) of them\(compare).",
                                    evidence: [bar("Single AF", single, n), bar("…focus missed", p[habit: .afAnimalSingleMissed], single)])
            },
            why: { _ in "Single AF locks focus at the half-press. If the animal shifts, or you recompose at a long focal length, the focus stays behind." },
            tryThis: { p in p.camera.family == .omSystem
                ? "Use C-AF for anything that may move, with a small or medium AF area over the subject."
                : "Use AF-C for anything that may move, with a Zone or Spot area over the subject." },
            manual: { family in family == .omSystem ? "C-AF" : "AF-C" },
            sample: { $0[habit: .afAnimalRead] },
            check: "fewer than half of your animal photos use single AF, or it misses under 15%",
            group: "afMode",
            setups: ["om-3": "mammals", "om-5": "mammals", "a7cr": "mammals"]),
        LearnRule(
            id: "focus.singleAFBursts", topic: .focus, kind: .problem,
            title: "Single AF during bursts", minSample: 30,
            families: [.omSystem, .sony],
            measure: { p in
                let n = p[habit: .afBurstAnimalRead]
                let single = p[habit: .afBurstAnimalSingle]
                let rate = share(single, n)
                guard rate >= 0.6 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.6, to: 1),
                                    finding: "\(of(single, n)) frames from your animal and bird bursts were taken with single AF.",
                                    evidence: [bar("Burst frames with single AF", single, n)])
            },
            why: { _ in "A burst means the subject is moving. With single AF the focus stays where it locked on the first frame, so later frames may drift out of focus." },
            tryThis: { p in p.camera.family == .omSystem
                ? "Switch to C-AF for action. Note that the fastest sequential modes on some OM bodies lock focus on the first frame anyway: check the guide's setup."
                : "Switch to AF-C for action, so focus follows the subject from frame to frame." },
            manual: { family in family == .omSystem ? "C-AF" : "AF-C" },
            check: "fewer than 6 in 10 of your burst frames use single AF",
            group: "afMode", setups: setups("birds-in-flight", in: birdGuides)),
        LearnRule(
            id: "focus.detectionOff", topic: .focus, kind: .feature,
            title: "Subject detection off for wildlife", minSample: 30,
            families: [.omSystem], guides: ["om-3"],
            measure: { p in
                let n = p[habit: .detectAnimalRead]
                let off = p[habit: .detectAnimalOff]
                let rate = share(off, n)
                guard rate >= 0.6, share(p[.animalMissedFocus], p[.animalFrames]) >= 0.1 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.6, to: 1),
                                    finding: "Subject detection was off in \(of(off, n)) of your animal and bird photos, and focus missed in \(pct(share(p[.animalMissedFocus], p[.animalFrames]))) of all of them.",
                                    evidence: [bar("Detection off", off, n), bar("Focus missed (all animal photos)", p[.animalMissedFocus], p[.animalFrames])])
            },
            why: { _ in "With detection set to birds or animals, the camera looks for the subject and its eye inside the AF area, which helps most when the subject is small or among branches." },
            tryThis: { _ in "Set subject detection to Birds (or Dogs and Cats for mammals). In the OM-3 guide's setup, detection works with C-AF and the AF area you choose." },
            manual: { _ in "Subject Detection" },
            sample: { $0[habit: .detectAnimalRead] },
            check: "detection is on in more than 4 in 10 of your wildlife photos",
            group: "detect", setups: ["om-3": "perched-small-birds"]),
        LearnRule(
            id: "focus.detectionWrongSubject", topic: .focus, kind: .problem,
            title: "Detection set for another subject", minSample: 20,
            families: [.omSystem],
            measure: { p in
                let n = p[habit: .detectAnimalRead]
                let other = p[habit: .detectAnimalOther]
                let rate = share(other, n)
                guard rate >= 0.25, other >= 8 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.6),
                                    finding: "In \(of(other, n)) animal and bird photos, subject detection was set to people or vehicles.",
                                    evidence: [bar("Detection set for people or vehicles", other, n)])
            },
            why: { _ in "Detection only looks for the subject it is set to. Set for people, it ignores a bird and the camera focuses as if detection were off." },
            tryThis: { _ in "Put the detection setting on a button or in a custom mode, so wildlife modes always start with Birds or Dogs and Cats." },
            manual: { _ in "Subject Detection" },
            sample: { $0[habit: .detectAnimalRead] },
            check: "fewer than 1 in 4 of your wildlife photos have detection set for another subject",
            group: "detect", setups: ["om-3": "perched-small-birds"]),
        LearnRule(
            id: "focus.detectionNotFinding", topic: .focus, kind: .feature,
            title: "Detection often finds nothing", minSample: 30,
            families: [.omSystem],
            measure: { p in
                let n = p[habit: .detectAnimalSet]
                let none = p[habit: .detectAnimalNotFound]
                let rate = share(none, n)
                guard rate >= 0.5 else { return nil }
                let tiny = share(p[.animalTiny], p[.animalFrames])
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.5, to: 0.9),
                                    finding: "Detection was on for birds or animals, but found nothing in \(of(none, n)) photos. \(pct(tiny)) of your animal photos show the subject very small.",
                                    evidence: [bar("Detection found nothing", none, n), bar("Subject very small", p[.animalTiny], p[.animalFrames])])
            },
            why: { _ in "Detection needs the subject large enough and clear enough to recognise. Tiny, hidden or back-turned subjects may not be found, and the camera then focuses on what is nearest or most contrasty." },
            tryThis: { _ in "When the bird is small or in branches, use a small AF target placed over it (detection still helps once it is found), or get closer." },
            manual: { _ in "Subject Detection" },
            sample: { $0[habit: .detectAnimalSet] },
            check: "detection finds the subject in more than half of these photos",
            group: "detect", setups: ["om-3": "perched-small-birds"]),
        LearnRule(
            id: "focus.manualOnAnimals", topic: .focus, kind: .problem,
            title: "Manual focus on wildlife", minSample: 30,
            families: [.omSystem, .sony],
            measure: { p in
                let n = p[habit: .afAnimalRead]
                let manual = p[habit: .afAnimalManual]
                let missed = share(p[habit: .afAnimalManualMissed], manual)
                guard share(manual, n) >= 0.3, missed >= 0.25 else { return nil }
                return LearnMeasure(sample: n, metric: share(manual, n), strength: strength(missed, from: 0.25, to: 0.5),
                                    finding: "\(of(manual, n)) animal and bird photos were taken in manual focus, and focus missed in \(pct(missed)) of them.",
                                    evidence: [bar("Manual focus", manual, n), bar("…focus missed", p[habit: .afAnimalManualMissed], manual)])
            },
            why: { _ in "Manual focus is good for a subject behind branches, but a live animal rarely holds still long enough at long focal lengths." },
            tryThis: { p in p.camera.family == .omSystem
                ? "Try S-AF+MF or C-AF with back-button focus: autofocus does the work, and you can still turn the ring to correct it."
                : "Try DMF or AF-C with back-button focus: autofocus does the work, and you can still turn the ring to correct it." },
            manual: { _ in "MF" },
            sample: { $0[habit: .afAnimalRead] },
            check: "fewer than 3 in 10 wildlife photos are manual focus, or it misses under 1 in 4",
            group: "afMode", setups: ["om-3": "mammals", "om-5": "mammals", "a7cr": "mammals"]),
        LearnRule(
            id: "focus.wideAreaSmallSubjects", topic: .focus, kind: .problem,
            title: "Wide AF area on small subjects", minSample: 25,
            families: [.sony],
            measure: { p in
                let n = p[habit: .areaTinyRead]
                let wide = p[habit: .areaTinyWide]
                let missed = share(p[habit: .areaTinyWideMissed], wide)
                guard share(wide, n) >= 0.6, missed >= 0.2 else { return nil }
                return LearnMeasure(sample: n, metric: share(wide, n), strength: strength(missed, from: 0.2, to: 0.5),
                                    finding: "\(of(wide, n)) photos of small subjects used the Wide AF area, and focus missed in \(pct(missed)) of them.",
                                    evidence: [bar("Wide area, small subject", wide, n), bar("…focus missed", p[habit: .areaTinyWideMissed], wide)])
            },
            why: { _ in "With the whole frame to choose from, autofocus may pick the nearest or most contrasty thing: a branch, a reed, the ground." },
            tryThis: { _ in "For small subjects use Zone or Flexible Spot over the subject, with animal or bird detection on." },
            manual: { _ in "Focus Area" },
            sample: { $0[habit: .areaTinyRead] },
            check: "fewer than 6 in 10 small-subject photos use the Wide area, or focus misses under 1 in 5",
            group: "focusMiss", setups: ["a7cr": "perched-birds"]),
        LearnRule(
            id: "focus.continuousWorks", topic: .focus, kind: .goingWell,
            title: "Continuous AF holds your subjects", minSample: 40,
            families: [.omSystem, .sony],
            measure: { p in
                let n = p[habit: .afAnimalRead]
                let continuous = p[habit: .afAnimalContinuous]
                let missed = share(p[habit: .afAnimalContinuousMissed], continuous)
                guard share(continuous, n) >= 0.6, missed <= 0.08 else { return nil }
                return LearnMeasure(sample: n, metric: missed, strength: share(continuous, n),
                                    finding: "You use continuous AF for \(of(continuous, n)) animal and bird photos, and focus missed in only \(pct(missed)).",
                                    evidence: [bar("Continuous AF", continuous, n)])
            },
            why: { _ in "Continuous AF with a fitting area is the right tool for live subjects, and your results show it." },
            tryThis: { _ in "Try it on harder subjects next: birds in flight against a busy background." },
            sample: { $0[habit: .afAnimalRead] })
    ]

    // MARK: Drive and camera features

    static let habitFeatures: [LearnRule] = [
        LearnRule(
            id: "features.proCaptureKeepers", topic: .features, kind: .feature,
            title: "Pro Capture: few keepers", minSample: 60,
            families: [.omSystem], guides: ["om-3", "om-5"],
            measure: { p in
                let n = p[habit: .proCaptureDecided]
                let kept = p[habit: .proCaptureKept]
                let rate = share(kept, n)
                guard rate <= 0.04 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: 1 - rate * 20,
                                    finding: "You kept \(of(kept, n)) of the Pro Capture frames you reviewed in Cull (\(LearnText.photos(p[habit: .proCaptureFrames])) taken in Pro Capture in all).",
                                    evidence: [bar("Pro Capture frames kept", kept, n)])
            },
            why: { _ in "Pro Capture records frames before and after the full press. With many pre-capture frames and a long hold, most frames show the bird sitting still." },
            tryThis: { _ in "Use fewer pre-capture frames, release the button soon after the take-off, and consider a frame limit. You still catch the moment, with far less to sort." },
            manual: { _ in "Pro Capture" },
            sample: { $0[habit: .proCaptureDecided] },
            check: "you keep more than 1 in 25 Pro Capture frames",
            setups: ["om-3": "take-offs", "om-5": "take-offs-pro-capture"]),
        LearnRule(
            id: "features.singleShotAnimals", topic: .features, kind: .feature,
            title: "Single shot for wildlife", minSample: 60,
            families: [.omSystem, .sony],
            measure: { p in
                let n = p[habit: .driveAnimalRead]
                let single = p[habit: .driveAnimalSingle]
                let rate = share(single, n)
                guard rate >= 0.9 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.9, to: 1),
                                    finding: "The camera was in single-shot drive for \(of(single, n)) of your animal and bird photos.",
                                    evidence: [bar("Single shot", single, n)])
            },
            why: { _ in "Single shot may be your choice for still subjects. For anything that moves, a short burst gives several chances at the wing position, the head turn, the sharpest frame." },
            tryThis: { p in p.camera.family == .omSystem
                ? "Put Sequential Low on a custom mode for wildlife and use it in short bursts. Cull picks the best frame of each burst."
                : "Use Continuous Mid or Hi in short bursts for wildlife. Cull picks the best frame of each burst." },
            manual: { family in family == .omSystem ? "Sequential" : "Continuous" },
            sample: { $0[habit: .driveAnimalRead] },
            check: "more than 1 in 10 of your wildlife photos are taken in a continuous drive mode",
            group: "bursts", setups: setups("birds-in-flight", in: birdGuides)),
        LearnRule(
            id: "features.focusStackMacro", topic: .features, kind: .feature,
            title: "Focus stacking for close-ups", minSample: 30,
            families: [.omSystem, .sony], guides: ["om-3", "om-5", "a7cr"],
            measure: { p in
                let n = p[habit: .macroShots]
                guard p[habit: .macroStackedOrBracketed] == 0, p[habit: .stackRead] + p[habit: .driveRead] > 0 else { return nil }
                let deep = share(p[habit: .macroDeep], n)
                return LearnMeasure(sample: n, metric: deep, strength: 0.3 + 0.4 * deep,
                                    finding: "You took \(LearnText.photos(n)) with a macro lens, none focus-stacked or focus-bracketed. \(pct(deep)) were at apertures where diffraction softens detail.",
                                    evidence: [bar("Macro at diffraction apertures", p[habit: .macroDeep], n)])
            },
            why: { p in LearnRule.guideID(for: p.camera) == "a7cr"
                ? "Close up, depth of field is a few millimetres. Focus Bracket takes a series of frames with the focus stepping through the subject, to combine on a computer."
                : "Close up, depth of field is a few millimetres. This camera can step the focus through the subject and combine the frames in the camera (Focus Stacking), for a still subject." },
            tryThis: { p in LearnRule.guideID(for: p.camera) == "a7cr"
                ? "On a still subject, try Focus Bracket from a tripod, at a middle aperture, and stack the frames on a computer."
                : "On a still flower or a resting insect, try Focus Stacking at a middle aperture (about f/4–f/5.6) instead of stopping down to f/11 or more." },
            manual: { family in family == .sony ? "Focus Bracket" : "Focus Stacking" },
            check: "the app sees a focus-stacked or focus-bracketed close-up",
            group: "macro", setups: setups("macro-insects", in: birdGuides)),
        LearnRule(
            id: "features.macroDiffraction", topic: .features, kind: .problem,
            title: "Macro photos stopped down too far", minSample: 30,
            families: LearnRules.adjustableAperture,
            measure: { p in
                let n = p[habit: .macroShots]
                let deep = p[habit: .macroDeep]
                let rate = share(deep, n)
                guard rate >= 0.4, let sensor = p.sensor else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.4, to: 0.8),
                                    finding: "\(of(deep, n)) photos with a macro lens were taken at \(LearnText.fNumber(sensor.diffractionFNumber)) or narrower.",
                                    evidence: [bar("At \(LearnText.fNumber(sensor.diffractionFNumber)) or narrower", deep, n)], examples: .diffraction)
            },
            why: { _ in "Close up, diffraction softens sooner than you would expect: the lens's effective aperture gets smaller as you focus closer. More depth from a small aperture may cost the fine detail you came for." },
            tryThis: { p in "Try \(p.sensor?.sweetSpot ?? "a middle aperture") and place the thin sharp zone on the eyes, or combine several frames (focus stacking) for a still subject." },
            manual: { _ in "Aperture" },
            sample: { $0[habit: .macroShots] },
            check: "fewer than 4 in 10 of your macro photos are at diffraction apertures",
            group: "macro", setups: setups("macro-insects", in: birdGuides)),
        LearnRule(
            id: "features.liveNDInsteadOfStoppingDown", topic: .features, kind: .feature,
            title: "Live ND instead of a tiny aperture", minSample: 20,
            families: [.omSystem], guides: ["om-3", "om-5"],
            measure: { p in
                let n = p[habit: .slowShots]
                let stopped = p[habit: .slowStoppedDown]
                let rate = share(stopped, n)
                guard rate >= 0.4, stopped >= 8, p[habit: .liveND] == 0 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.4, to: 0.8),
                                    finding: "\(of(stopped, n)) photos at 1/8 s or slower were taken at f/11 or narrower, and none with Live ND.",
                                    evidence: [bar("Slow and stopped down", stopped, n)])
            },
            why: { _ in "Stopping down is one way to get a slow shutter for moving water, but on this sensor it softens the photo. Live ND blends frames to the same effect, keeping a sharper aperture." },
            tryThis: { _ in "For water and clouds, set Live ND (start at ND8 or ND16) at about f/5.6, and hold steady or use a support." },
            manual: { _ in "Live ND" },
            sample: { $0[habit: .slowShots] },
            check: "the app sees Live ND photos, or fewer of your slow shots are stopped down",
            setups: ["om-3": "handheld-long-exposure", "om-5": "live-nd-water"]),
        LearnRule(
            id: "features.highResLandscapes", topic: .features, kind: .feature,
            title: "High Res Shot for still scenes", minSample: 80,
            families: [.omSystem], guides: ["om-3", "om-5"],
            measure: { p in
                let n = p[habit: .landscapeLike]
                guard p[habit: .highRes] == 0, p[habit: .stackRead] >= 40 else { return nil }
                return LearnMeasure(sample: n, metric: 0, strength: 0.25,
                                    finding: "You took \(LearnText.photos(n)) of still scenes (wide to normal, low ISO, no people or animals), and none with High Res Shot.",
                                    evidence: [])
            },
            why: { _ in "For a still landscape or building, High Res Shot combines several frames into one with far more detail than a single frame. Anything that moves blurs or ghosts." },
            tryThis: { _ in "On a calm day, try High Res Shot on a landscape, hand-held or on a tripod, and compare it with a normal frame at full size." },
            manual: { _ in "High Res Shot" },
            check: "the app sees a High Res Shot photo",
            group: "highRes", setups: ["om-3": "landscapes", "om-5": "landscape"]),
        LearnRule(
            id: "features.pixelShiftLandscapes", topic: .features, kind: .feature,
            title: "Pixel Shift for still scenes", minSample: 150,
            families: [.sony], guides: ["a7cr"],
            measure: { p in
                let n = p[habit: .landscapeLike]
                return LearnMeasure(sample: n, metric: 0, strength: 0.15,
                                    finding: "You took \(LearnText.photos(n)) of still scenes (wide to normal, low ISO, no people or animals). The app cannot see whether any were Pixel Shift.",
                                    evidence: [])
            },
            why: { _ in "Pixel Shift Multi Shoot records 4 or 16 RAW frames of a still scene. A computer combines them into one with more colour detail or resolution. Anything that moves spoils it." },
            tryThis: { _ in "For a still landscape or building on a tripod, try Pixel Shift with 4 frames, and combine them on a computer." },
            manual: { _ in "Pixel Shift" },
            check: "you mark this tip Got It",
            group: "highRes", setups: ["a7cr": "landscape"]),
        LearnRule(
            id: "features.osmoLowLight", topic: .features, kind: .feature,
            title: "Stills in low light on a small sensor", minSample: 40,
            families: [.dji], guides: ["osmo-action-6"],
            measure: { p in
                let n = p[.withISO]
                let dim = p[habit: .lowLight1600]
                let rate = share(dim, n)
                guard rate >= 0.25 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.25, to: 0.6),
                                    finding: "\(of(dim, n)) photos were taken at ISO 1600 or higher.",
                                    evidence: [bar("ISO 1600 or higher", dim, n)], examples: .highISO)
            },
            why: { _ in "An action camera's small sensor gets noisy quickly as the light drops; fine detail turns to smudges." },
            tryThis: { _ in "Use the guide's low-light setup, hold the camera still or set it down, and save action stills for daylight." },
            sample: { $0[.withISO] },
            check: "fewer than 1 in 4 photos are at ISO 1600 or higher",
            setups: ["osmo-action-6": "low-light-night"]),
        LearnRule(
            id: "features.proCaptureWorks", topic: .features, kind: .goingWell,
            title: "Pro Capture catches the moment", minSample: 60,
            families: [.omSystem], guides: ["om-3", "om-5"],
            measure: { p in
                let n = p[habit: .proCaptureDecided]
                let kept = p[habit: .proCaptureKept]
                let rate = share(kept, n)
                guard rate >= 0.08 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: min(1, rate * 5),
                                    finding: "You kept \(of(kept, n)) of the Pro Capture frames you reviewed.",
                                    evidence: [bar("Pro Capture frames kept", kept, n)])
            },
            why: { _ in "Pro Capture is working for you: you catch take-offs and still keep the frame count manageable." },
            tryThis: { _ in "Try it for landings and catches too." },
            sample: { $0[habit: .proCaptureDecided] })
    ]

    // MARK: Composition, light, people

    static let habitComposition: [LearnRule] = [
        LearnRule(
            id: "composition.zoomLongEnd", topic: .composition, kind: .feature,
            title: "Zoom almost always at its longest", minSample: 80,
            measure: { p in
                let n = p[habit: .zoomShots]
                let long = p[habit: .zoomLong]
                let rate = share(long, n)
                guard rate >= 0.7 else { return nil }
                let tiny = share(p[.tiny], p[.subjectFound])
                let small = p[.subjectFound] >= 20 && tiny >= 0.3 ? " \(pct(tiny)) of your subjects are also very small in the frame." : ""
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.7, to: 0.95),
                                    finding: "\(of(long, n)) photos with a zoom were taken at its longest focal length.\(small)",
                                    evidence: [bar("At the long end", long, n)], chart: LearnChart(title: "Focal length (35 mm equivalent)", labels: LearnBins.focalLabels, values: p.focal))
            },
            why: { _ in "Living at the long end usually means you want more reach: heavy cropping costs detail. It may also be habit, when a step back would frame better." },
            tryThis: { _ in "Get closer first (fieldcraft, a hide, waiting where birds return). If you still crop hard, a 1.4× teleconverter or a longer lens may be worth it." },
            manual: { _ in "Teleconverter" },
            sample: { $0[habit: .zoomShots] },
            check: "fewer than 7 in 10 of your zoom photos are at the long end",
            group: "focal"),
        LearnRule(
            id: "composition.zoomShortEnd", topic: .composition, kind: .feature,
            title: "Zoom almost always at its widest", minSample: 80,
            measure: { p in
                let n = p[habit: .zoomShots]
                let short = p[habit: .zoomShort]
                let rate = share(short, n)
                guard rate >= 0.7 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.7, to: 0.95) * 0.6,
                                    finding: "\(of(short, n)) photos with a zoom were taken at its widest focal length.",
                                    evidence: [bar("At the wide end", short, n)])
            },
            why: { _ in "The wide end fits everything in, but the subject may come out small and the photo busy. A little more focal length often makes a stronger picture." },
            tryThis: { _ in "Try zooming in until only what matters is in the frame, or take one wide and one close of each scene." },
            sample: { $0[habit: .zoomShots] },
            check: "fewer than 7 in 10 of your zoom photos are at the wide end",
            group: "focal"),
        LearnRule(
            id: "composition.neverVertical", topic: .composition, kind: .feature,
            title: "Almost never vertical", minSample: 300,
            measure: { p in
                let n = p[habit: .oriented]
                let vertical = p[habit: .vertical]
                let rate = share(vertical, n)
                guard rate < 0.03 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: 0.3 - rate * 5,
                                    finding: "Only \(of(vertical, n)) photos were taken with the camera upright.",
                                    evidence: [bar("Upright", vertical, n)])
            },
            why: { _ in "Tall subjects (a standing heron, a person, a waterfall) fit an upright frame. Upright photos also fill a phone screen." },
            tryThis: { _ in "For the next tall subject, take one frame upright as well." },
            sample: { $0[habit: .oriented] },
            check: "more than 3 in 100 of your photos are upright"),
        LearnRule(
            id: "people.groupsNoBurst", topic: .composition, kind: .feature,
            title: "Group photos without a burst", minSample: 25,
            measure: { p in
                let n = p[habit: .groupFrames]
                let inBurst = p[habit: .groupInBurst]
                let rate = share(inBurst, n)
                let blinks = share(p[.eyesClosed], p[.peopleFrames])
                guard rate < 0.15, blinks >= 0.06 else { return nil }
                return LearnMeasure(sample: n, metric: blinks, strength: strength(blinks, from: 0.06, to: 0.2),
                                    finding: "Only \(of(inBurst, n)) photos of two or more people are part of a burst, and eyes are closed in \(pct(blinks)) of your people photos.",
                                    evidence: [bar("Group photos in a burst", inBurst, n), bar("Eyes closed", p[.eyesClosed], p[.peopleFrames])])
            },
            why: { _ in "In a group, someone blinks in most single frames. Three or four frames make it likely one has everyone's eyes open." },
            tryThis: { _ in "Take 3–5 frames of every group. Cull's people picks can find the one where everyone's eyes are open." },
            manual: { family in family == .omSystem ? "Sequential" : "Continuous" },
            check: "more than 15% of your group photos are in a burst, or closed eyes fall below 6%",
            group: "blinks",
            setups: setups("family-portraits", in: birdGuides).merging(["gr-iv": "family-indoor", "osmo-action-6": "stills-group"]) { a, _ in a }),
        LearnRule(
            id: "light.animalsMidday", topic: .light, kind: .feature,
            title: "Wildlife mostly at midday", minSample: 60,
            measure: { p in
                let n = p[habit: .animalHour]
                let midday = p[habit: .animalMidday]
                let rate = share(midday, n)
                guard rate >= 0.5 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.5, to: 0.8),
                                    finding: "\(of(midday, n)) of your animal and bird photos were taken between 11:00 and 15:00 (camera clock).",
                                    evidence: [bar("11:00–15:00", midday, n)])
            },
            why: { _ in "Many birds and mammals are most active early and late, and the light is softer then. Midday may be when you can get out, which is fine: look for shade and overcast days." },
            tryThis: { _ in "Plan one outing for the first two hours after sunrise, and compare the keepers." },
            sample: { $0[habit: .animalHour] },
            check: "fewer than half of your wildlife photos are taken at midday",
            group: "midday"),
        LearnRule(
            id: "light.clippedMidday", topic: .light, kind: .problem,
            title: "Clipped highlights at midday", minSample: 40,
            measure: { p in
                let n = p[habit: .analyzedMidday]
                let clipped = p[habit: .clippedMidday]
                let rate = share(clipped, n)
                let other = share(p[habit: .clippedOther], p[habit: .analyzedOther])
                guard rate >= 0.15, p[habit: .analyzedOther] >= 20, rate >= other * 2 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.15, to: 0.4),
                                    finding: "\(of(clipped, n)) midday photos Cull checked have clipped highlights, against \(pct(other)) at other times.",
                                    evidence: [bar("Clipped at midday", clipped, n), bar("Clipped at other times", p[habit: .clippedOther], p[habit: .analyzedOther])],
                                    examples: .clipped)
            },
            why: { _ in "High sun makes the brightest parts much brighter than the shadows, more than the sensor can hold. White feathers and skin go first." },
            tryThis: { _ in "At midday, dial in −0.7 EV, turn on the highlight warning, and look for subjects in open shade." },
            manual: { _ in "Exposure Compensation" },
            sample: { $0[habit: .analyzedMidday] },
            check: "midday photos clip no more than twice as often as the rest",
            group: "clip", setups: ["gr-iv": "travel-day", "osmo-action-6": "stills-landscape"]),
        LearnRule(
            id: "light.animalsGoldenHours", topic: .light, kind: .goingWell,
            title: "Out with the wildlife early and late", minSample: 60,
            measure: { p in
                let n = p[habit: .animalHour]
                let golden = p[habit: .animalGolden]
                let rate = share(golden, n)
                guard rate >= 0.5 else { return nil }
                return LearnMeasure(sample: n, metric: rate, strength: strength(rate, from: 0.5, to: 0.8),
                                    finding: "\(of(golden, n)) of your animal and bird photos were taken early or late in the day.",
                                    evidence: [bar("05:00–09:00 or 17:00–21:00", golden, n)])
            },
            why: { _ in "You are out when animals are active and the light is kind." },
            tryThis: { _ in "Try backlit subjects against the low sun, with minus compensation for rim light." },
            sample: { $0[habit: .animalHour] }, group: "goldenGood")
    ]
}
