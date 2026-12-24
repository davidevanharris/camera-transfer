import SwiftUI

/// Skills: every topic with what is going well and what to try, from all tips (not only the top three).
struct LearnSkillsView: View {
    let model: LearnModel
    @State private var expanded: Set<String> = []
    @State private var openManual: LearnManualRoute?
    @State private var guideRoute: CameraGuideRoute?

    var body: some View {
        CardScroll {
            Text("What your photos show, topic by topic. Tips appear only when enough photos show the same thing.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            DSSectionHeader(title: LearnCoachWording.mapHeader, subtitle: "Your last 4 weeks against the weeks before, strongest first")
            LearnSkillsMap(trends: model.trends)
            ForEach(model.skills) { skill in
                topic(skill)
            }
            if !model.tipSet.dismissed.isEmpty {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("\(model.tipSet.dismissed.count == 1 ? "1 tip" : "\(model.tipSet.dismissed.count) tips") hidden with Got It or Not Useful. They come back when the numbers change a lot.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Show Hidden Tips Again") { model.showDismissedAgain() }
                        .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                        .disabled(model.isSample)
                }
                .padding(.top, Spacing.m)
            }
        }
        .navigationTitle("Skills")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $guideRoute) { route in
            CameraGuideDestination(library: .shared, route: route)
        }
        .navigationDestination(item: $openManual) { route in
            LearnManualReader(manual: route.manual, library: model.library, search: route.search, startPage: route.page)
        }
    }

    private func feedback(for tip: LearnTip) -> ((LearnFeedback.Verdict) -> Void)? {
        guard tip.kind != .goingWell else { return nil }
        return { verdict in model.give(verdict, to: tip) }
    }

    @ViewBuilder
    private func topic(_ skill: LearnSkill) -> some View {
        DSSectionHeader(title: skill.topic.title, subtitle: skill.summary) {
            Image(systemName: skill.topic.symbol)
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
        }
        ForEach(skill.goingWell + skill.toWorkOn) { tip in
            LearnTipCard(tip: tip,
                         isExpanded: Binding(get: { expanded.contains(tip.id) },
                                             set: { if $0 { expanded.insert(tip.id) } else { expanded.remove(tip.id) } }),
                         manual: model.manual(for: tip.camera),
                         openManual: { manual, term in openManual = LearnManualRoute(manual: manual, search: term) },
                         feedback: feedback(for: tip),
                         openSetup: { guideRoute = $0 },
                         openManualPage: { match, term in
                             openManual = LearnManualRoute(manual: match.manual, search: term, page: match.page)
                         })
        }
    }
}

/// Your shooting profile: what the photos say about each camera's settings.
struct LearnProfileView: View {
    let model: LearnModel
    @State private var cameraKey: String?
    @State private var confirmStartOver = false

    private var selected: LearnCameraProfile? {
        model.cameras.first { $0.camera.key == cameraKey } ?? model.cameras.first
    }

    var body: some View {
        CardScroll {
            if model.cameras.count > 1 {
                // A menu whose label wraps (a menu-style Picker is cut off at large text sizes).
                Menu {
                    Picker("Camera", selection: Binding(get: { selected?.camera.key ?? "" }, set: { cameraKey = $0 })) {
                        ForEach(model.cameras) { camera in
                            Text(camera.camera.name).tag(camera.camera.key)
                        }
                    }
                } label: {
                    HStack(spacing: Spacing.s) {
                        Text(selected?.camera.name ?? "Camera")
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .frame(minHeight: HitTarget.minimum)
                }
                .accessibilityLabel("Camera: \(selected?.camera.name ?? "")")
            }
            if let profile = selected {
                facts(profile)
                charts(profile)
            }
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text("What Learn can't see").font(.headline)
                Text(LearnWording.notVisible)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Only counts are stored, plus a few example photos per tip. Photos only in iCloud are left out: this app never downloads them.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            Button("Start Over…") { confirmStartOver = true }
                .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
                .disabled(model.isSample)
        }
        .navigationTitle("Your Shooting Profile")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Start the profile over?", isPresented: $confirmStartOver, titleVisibility: .visible) {
            Button("Start Over") { model.startOver() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Learn forgets the counts from \(LearnText.photos(model.profile.photosRead)) and reads them again. Your photos, manuals and tip choices are not touched.")
        }
    }

    private func facts(_ p: LearnCameraProfile) -> some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(p.camera.name).font(.headline)
            FactRow(title: "Photos read", value: LearnText.count(p.photos))
            if let sensor = p.sensor {
                FactRow(title: "Sensor size", value: sensor.spoken.prefix(1).uppercased() + sensor.spoken.dropFirst())
            }
            if let max = p.maxFocal {
                FactRow(title: "Longest focal length", value: "\(LearnText.millimetres(max)) (35 mm equivalent)")
            }
            if let fastest = p.fastestExposure, let slowest = p.slowestExposure {
                FactRow(title: "Shutter speeds", value: "\(LearnText.shutter(fastest)) to \(LearnText.shutter(slowest))")
            }
            FactRow(title: "Exposure modes", value: programText(p))
            FactRow(title: "Metering", value: meteringText(p))
            FactRow(title: "Exposure compensation", value: shareText(p[.biasUsed], p[.withBias]))
            FactRow(title: "Flash fired", value: shareText(p[.flashFired], p[.withFlash]))
            FactRow(title: "Custom white balance", value: shareText(p[.whiteBalanceManual], p[.withWhiteBalance]))
            FactRow(title: "Saved as RAW", value: shareText(p[.raw], p[.raw] + p[.jpegOnly]))
            FactRow(title: "In bursts", value: "\(shareText(p[.burstFrames], p.photos)) · longest \(p.maxBurst)")
            if p[.bracketed] > 0 { FactRow(title: "Bracketed", value: LearnText.count(p[.bracketed])) }
            if p.photosInApp > 0 { FactRow(title: "Videos kept in this app", value: LearnText.count(p.videos)) }
            if !p.lenses.isEmpty {
                FactRow(title: "Lenses", value: p.lenses.sorted { $0.value > $1.value }.prefix(4).map(\.key).joined(separator: ", "))
            }
            Divider()
            Text("What Cull found").font(.subheadline.weight(.semibold))
            if p[.analyzed] == 0 {
                Text("None of these photos was analyzed in Cull yet. Cull's findings (blur, focus, subject size) add more tips.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                FactRow(title: "Analyzed in Cull", value: LearnText.count(p[.analyzed]))
                FactRow(title: "Motion-blurred", value: shareText(p[.blurred], p[.analyzed]))
                FactRow(title: "Focus behind the subject", value: shareText(p[.missedFocus], p[.analyzed]))
                FactRow(title: "Subject tiny in the frame", value: shareText(p[.tiny], p[.subjectFound]))
                FactRow(title: "Clipped highlights", value: shareText(p[.clipped], p[.analyzed]))
                if p[.decided] > 0 { FactRow(title: "Kept in Cull", value: shareText(p[.kept], p[.decided])) }
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func charts(_ p: LearnCameraProfile) -> some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            LearnBarChart(chart: LearnChart(title: "Shutter speeds", labels: LearnBins.shutterLabels, values: p.shutter))
            LearnBarChart(chart: LearnChart(title: "Apertures", labels: LearnBins.apertureLabels, values: p.aperture))
            LearnBarChart(chart: LearnChart(title: "ISO", labels: LearnBins.isoLabels, values: p.iso))
            LearnBarChart(chart: LearnChart(title: "Focal length (35 mm equivalent)", labels: LearnBins.focalLabels, values: p.focal))
            LearnBarChart(chart: LearnChart(title: "Time of day (camera clock)", labels: (0..<24).map { String(format: "%02d", $0) }, values: p.hours))
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func shareText(_ part: Int, _ whole: Int) -> String {
        whole == 0 ? "Not recorded" : "\(LearnText.percent(LearnCameraProfile.share(part, whole))) (\(LearnText.of(part, whole)))"
    }

    private func programText(_ p: LearnCameraProfile) -> String {
        let parts = LearnExposureProgram.allCases.compactMap { program -> String? in
            let count = p.programCount(program)
            guard count > 0, program != .unknown else { return nil }
            return "\(program.short) \(LearnText.percent(LearnCameraProfile.share(count, p.photos)))"
        }
        return parts.isEmpty ? "Not recorded" : parts.joined(separator: ", ")
    }

    private func meteringText(_ p: LearnCameraProfile) -> String {
        let parts = LearnMetering.allCases.compactMap { mode -> String? in
            let count = p.meteringCount(mode)
            guard count > 0, mode != .unknown else { return nil }
            return "\(mode.spoken) \(LearnText.percent(LearnCameraProfile.share(count, p.photos)))"
        }
        return parts.isEmpty ? "Not recorded" : parts.joined(separator: ", ")
    }
}
