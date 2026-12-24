import SwiftUI

/// One lesson, laid out for reading: a comfortable column, headings, numbered steps, a highlighted drill card
/// with "I Did This", the sources, and a suggestion of what to read next.
struct LearnLessonReader: View {
    let lesson: LearnLesson
    let library: LearnLessonLibrary
    let progress: LearnLessonProgress

    /// The widest the text column grows (about 70 characters of body text), so lines stay easy to follow.
    static let measure: CGFloat = 640

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                header
                ForEach(Array(lesson.sections.enumerated()), id: \.offset) { _, section in
                    if section.kind == .drill {
                        LearnLessonDrillCard(lesson: lesson, section: section, progress: progress)
                    } else {
                        LearnLessonSectionView(section: section)
                    }
                }
                readButton
                if let next = library.next(after: lesson, read: progress.state.readIDs.union([lesson.id])) {
                    nextCard(next)
                }
                sourcesView
            }
            .padding(.horizontal, Spacing.screen + Spacing.xs)
            .padding(.top, Spacing.s)
            .padding(.bottom, Spacing.xxl)
            .frame(maxWidth: Self.measure, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle(lesson.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label(LearnLessonWording.group(lesson.skill), systemImage: lesson.skill.symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.dsTintedLabel)
            Text(lesson.title)
                .font(.largeTitle.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(lesson.promise)
                .font(.title3)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Spacing.s) {
                Text(LearnLessonWording.meta(lesson))
                if progress.isRead(lesson) {
                    Label {
                        Text(LearnLessonWording.readLabel)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.dsSuccess)
                    }
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var readButton: some View {
        let isRead = progress.isRead(lesson)
        return Button {
            progress.setRead(lesson, !isRead)
        } label: {
            Label(isRead ? LearnLessonWording.markUnread : LearnLessonWording.markRead,
                  systemImage: isRead ? "arrow.uturn.backward" : "checkmark")
        }
        .buttonStyle(.ds(isRead ? .secondary : .primary))
        .sensoryFeedback(.success, trigger: isRead) { old, new in !old && new }
    }

    private func nextCard(_ next: LearnLesson) -> some View {
        NavigationLink {
            LearnLessonReader(lesson: next, library: library, progress: progress)
        } label: {
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(LearnLessonWording.next)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.dsTintedLabel)
                    Text(next.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(next.promise)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Spacing.s)
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(Spacing.l)
            .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
            .background(Color.dsInset, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the lesson")
    }

    private var sourcesView: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(LearnLessonWording.sources)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(lesson.sources, id: \.self) { source in
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(source.title).font(.footnote.weight(.semibold))
                    Text(source.note.map { "\(source.by). \($0)" } ?? source.by)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            Text(LearnLessonWording.sourcesNote)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, Spacing.s)
    }
}

/// A section: heading, paragraphs, bullet points, numbered steps, "what you see / cause / fix" rows, a diagram.
struct LearnLessonSectionView: View {
    let section: LearnLesson.Section

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(section.heading)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            LearnLessonParagraphs(text: section.text ?? [])
            if let diagram = section.diagram.flatMap(LearnLessonDiagramID.init(rawValue:)) {
                LearnLessonDiagram(id: diagram)
            }
            if let points = section.points { LearnLessonBullets(points: points) }
            if let steps = section.steps { LearnLessonSteps(steps: steps) }
            if let signs = section.signs {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    ForEach(signs, id: \.self) { LearnLessonSignCard(sign: $0) }
                }
            }
        }
    }
}

struct LearnLessonParagraphs: View {
    let text: [String]

    var body: some View {
        ForEach(text, id: \.self) { paragraph in
            Text(paragraph)
                .font(.body)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct LearnLessonBullets: View {
    let points: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(points, id: \.self) { point in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text("•").font(.body.weight(.bold)).foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(point)
                        .font(.body)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct LearnLessonSteps: View {
    let steps: [String]
    @ScaledMetric(relativeTo: .body) private var badge: CGFloat = 26

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                    Text("\(index + 1)")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(Color.dsTintedLabel)
                        .frame(minWidth: badge, minHeight: badge)
                        .background(Color.accentColor.opacity(DSButtonStyle.tintedFillOpacity), in: Circle())
                        .accessibilityHidden(true)
                    Text(step)
                        .font(.body)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Step \(index + 1). \(step)")
            }
        }
    }
}

/// "In the photo … / Likely cause … / Fix …".
struct LearnLessonSignCard: View {
    let sign: LearnLesson.Sign

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Label {
                Text(sign.see).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "eye").foregroundStyle(.secondary)
            }
            line("Likely cause", sign.cause, symbol: "questionmark.circle", tint: .secondary)
            line("Fix", sign.fix, symbol: "wrench.and.screwdriver", tint: .dsTintedLabel)
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsInset, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("In the photo: \(sign.see). Likely cause: \(sign.cause). Fix: \(sign.fix).")
    }

    private func line(_ title: String, _ text: String, symbol: String, tint: Color) -> some View {
        Label {
            (Text(title + ": ").font(.subheadline.weight(.semibold)) + Text(text).font(.subheadline))
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
    }
}

/// The field drill, highlighted: what to do, the pass mark, and "I Did This", which records the day.
struct LearnLessonDrillCard: View {
    let lesson: LearnLesson
    let section: LearnLesson.Section
    let progress: LearnLessonProgress

    var body: some View {
        let dates = progress.drillDates(lesson)
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label {
                Text(section.heading)
                    .font(.title2.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "figure.walk").foregroundStyle(Color.dsTintedLabel)
            }
            .accessibilityAddTraits(.isHeader)
            LearnLessonParagraphs(text: section.text ?? [])
            if let steps = section.steps { LearnLessonSteps(steps: steps) }
            if let pass = section.pass {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Label(LearnLessonWording.passMark, systemImage: "flag.checkered")
                        .font(.subheadline.weight(.semibold))
                    Text(pass.hasPrefix("Pass: ") ? String(pass.dropFirst(6)) : pass)
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(uiColor: .systemBackground).opacity(0.7), in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                .accessibilityElement(children: .combine)
            }
            Button {
                progress.recordDrill(lesson)
            } label: {
                Label(dates.isEmpty ? LearnLessonWording.drillButton : LearnLessonWording.drillAgain, systemImage: "checkmark.circle")
            }
            .buttonStyle(.ds(.primary))
            .sensoryFeedback(.success, trigger: dates.count) { old, new in new > old }
            if let done = LearnLessonWording.drillDone(dates) {
                HStack(alignment: .firstTextBaseline) {
                    Label {
                        Text(done).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "checkmark.seal.fill").foregroundStyle(Color.dsSuccess)
                    }
                    .font(.subheadline.weight(.medium))
                    Spacer(minLength: Spacing.s)
                }
                Button(LearnLessonWording.drillUndo) { progress.removeLastDrill(lesson) }
                    .buttonStyle(.ds(.secondary, fullWidth: false, compact: true))
            }
        }
        .padding(Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1))
    }
}
