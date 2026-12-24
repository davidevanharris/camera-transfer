import SwiftUI

/// Learn: how often each shutter speed came out sharp, per focal length or lens, camera by camera, and
/// your own safe handheld speed. Reads the profile only (`LearnSharpSpeeds`).
struct LearnSharpSpeedsView: View {
    let profile: LearnProfile
    @State private var filter = LearnSharpSpeedFilter()

    private var cameras: [LearnSharpSpeedCameraReport] { LearnSharpSpeeds.report(profile, filter: filter) }

    var body: some View {
        let cameras = cameras
        CardScroll {
            Text("How often frames came out sharp at each shutter speed, from Cull's checks for motion blur. Your safe handheld speed is the slowest one that was sharp at least \(LearnSharpSpeeds.percent(LearnSharpSpeeds.sharpShare)) of the time.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if cameras.isEmpty {
                emptyState
            } else {
                pickers(cameras)
                ForEach(cameras) { camera in
                    DSSectionHeader(title: camera.cameraName,
                                    subtitle: camera.analyzed == 1 ? "1 photo checked" : "\(camera.analyzed) photos checked")
                    if camera.rows.isEmpty {
                        Text(filter.grouping == .lens ? "No lens names written for these photos." : "No photos match.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(camera.rows) { row in
                        LearnSharpSpeedCard(row: row)
                    }
                }
            }
        }
        .navigationTitle("Sharp Shutter Speeds")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func pickers(_ cameras: [LearnSharpSpeedCameraReport]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            if cameras.contains(where: \.hasLenses) {
                Picker("Group By", selection: $filter.grouping) {
                    Text("Focal Length").tag(LearnSharpSpeedFilter.Grouping.focal)
                    Text("Lens").tag(LearnSharpSpeedFilter.Grouping.lens)
                }
                .pickerStyle(.segmented)
            }
            if cameras.contains(where: { $0.hasAnimals && $0.hasStill }) {
                Picker("Subjects", selection: $filter.subject) {
                    Text("All").tag(LearnSharpSpeedFilter.Subject.all)
                    Text("Animals").tag(LearnSharpSpeedFilter.Subject.animals)
                    Text("Still Subjects").tag(LearnSharpSpeedFilter.Subject.still)
                }
                .pickerStyle(.segmented)
            }
            if filter.grouping == .focal, cameras.contains(where: \.hasStabilisationSplit) {
                Picker("Stabilisation", selection: $filter.stabilisation) {
                    Text("Any Stabilisation").tag(LearnSharpSpeedFilter.Stabilisation.any)
                    Text("On").tag(LearnSharpSpeedFilter.Stabilisation.on)
                    Text("Off").tag(LearnSharpSpeedFilter.Stabilisation.off)
                }
                .pickerStyle(.segmented)
            }
        }
        .frame(minHeight: 44)
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label("Nothing to show yet", systemImage: "camera.aperture")
                .font(.dsCardTitle)
            Text("This fills in once Cull has checked photos whose shutter speed was written. Check some photos in Cull, then come back after Learn reads them.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
    }
}

/// One focal band or lens: its verdict and a bar per shutter-speed band (sharp share).
struct LearnSharpSpeedCard: View {
    let row: LearnSharpSpeedRow

    private var safeBand: Int? {
        if case .safe(let band) = row.verdict { return band }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(row.title)
                    .readout(.figure)
                if let subtitle = row.subtitle {
                    Text(subtitle)
                        .font(.dsSecondary)
                        .foregroundStyle(.secondary)
                }
            }
            Text(LearnSharpSpeeds.verdictText(row.verdict))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(safeBand == nil ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: Spacing.s) {
                ForEach(row.bands) { band in
                    bar(band)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LearnSharpSpeeds.accessibilityText(row))
    }

    private func tint(_ band: LearnSharpSpeedBand) -> Color {
        guard band.hasEnough else { return Color.secondary }
        return band.passes ? Color.dsSuccess : Color.dsWarning
    }

    private func bar(_ band: LearnSharpSpeedBand) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(alignment: .firstTextBaseline) {
                Text(band.label)
                    .font(.footnote.monospaced().weight(band.index == safeBand ? .semibold : .regular))
                if band.index == safeBand {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.dsSuccess)
                }
                Spacer(minLength: Spacing.s)
                Text(band.hasEnough || band.analyzed == 0 ? LearnSharpSpeeds.bandValue(band) : "\(band.sharp) of \(band.analyzed) sharp, too few")
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.dsFill)
                    Capsule()
                        .fill(tint(band))
                        .frame(width: proxy.size.width * (band.sharpShare ?? 0))
                }
            }
            .frame(height: 8)
        }
    }
}

/// The Learn home row that opens the chart.
struct LearnSharpSpeedsEntryRow: View {
    let profile: LearnProfile

    var body: some View {
        NavigationLink {
            LearnSharpSpeedsView(profile: profile)
        } label: {
            NavigationRowLabel(title: "Sharp Shutter Speeds", subtitle: LearnSharpSpeeds.headline(profile),
                               symbol: "camera.aperture", tint: .teal)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
                .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// Screenshot mode: a made-up profile (invented numbers, synthetic camera and lenses; nothing is read).
enum LearnSharpSpeedSamples {
    static func profile() -> LearnProfile {
        var builder = LearnProfileBuilder()
        var counter = LearnSharpSpeedCounter()
        let camera = LearnCamera(key: "SAMPLE|BODY-1", name: "Sample Camera", family: .omSystem)
        let times: [Double] = [1.0 / 3200, 1.0 / 1600, 1.0 / 800, 1.0 / 400, 1.0 / 200, 1.0 / 100, 1.0 / 50, 1.0 / 25]
        // Blur share per speed band: grows as the shutter slows, faster at the long end.
        let longBlur: [Double] = [0.04, 0.05, 0.08, 0.12, 0.3, 0.5, 0.7, 0.85]
        let shortBlur: [Double] = [0.02, 0.03, 0.04, 0.05, 0.08, 0.12, 0.25, 0.45]
        var seed: UInt64 = 11
        func random() -> Double {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(seed >> 11) / Double(1 << 53)
        }
        for index in 0..<1200 {
            var shot = LearnShot(camera: camera)
            let long = index % 3 != 0
            let band = index % times.count
            shot.exposureTime = times[band]
            shot.focalLength = long ? 300 : 25
            shot.focalLength35 = long ? 600 : 50
            shot.lens = long ? "Sample 150-400mm" : "Sample 25mm"
            var cull = LearnCullSignals()
            cull.animal = long
            cull.blurred = random() < (long ? longBlur[band] : shortBlur[band])
            shot.cull = cull
            builder.add(shot)
            counter.add(shot)
        }
        var profile = builder.finish(updated: nil)
        counter.merge(into: &profile)
        return profile
    }
}
