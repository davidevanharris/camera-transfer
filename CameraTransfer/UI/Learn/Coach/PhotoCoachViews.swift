import SwiftUI

// Photo Coach on screen: "How to Make This Better" for one photo (Cull and Best Photos), and "Your
// Photography" in Learn. Each says plainly who wrote the advice: Apple Intelligence on this device (checked
// by the app) or the app's own rules. Advice is written only when asked for, never on every swipe.

enum PhotoCoachWording {
    static let cardTitle = "How to Make This Better"
    static let getAdvice = "Get Advice"
    static let writing = "Writing advice…"
    static let doneWell = "What worked"
    static let changeNext = "Next time"
    static let edit = "Edit to try now"
    static let setting = "Setting"
    static let nothing = "Cull has not analysed this photo yet, so there is little to say. Analyse it in Cull first."

    static let reviewTitle = "Your Photography"
    static let reviewRowSubtitle = "Strengths, three habits to change, and a plan for your next outing"
    static let strengths = "Strengths"
    static let habits = "Three habits to change"
    static let plan = "Practice plan for your next outing"
    static let notEnough = "Not enough photos yet. Read at least 30 photos in Learn, then come back."
    static let writeAgain = "Write Again"
}

/// One line of advice: what to do, why, and the setting to use.
struct CoachItemRow: View {
    let item: CoachItem
    var symbol: String
    var tint: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(item.text).font(.subheadline.weight(.semibold))
                if let reason = item.reason {
                    Text(reason).font(.subheadline).foregroundStyle(.secondary)
                }
                if let setting = item.setting {
                    Text("\(PhotoCoachWording.setting): \(setting)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.top, Spacing.xxs)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Who wrote it, under the advice.
struct CoachAuthorshipLabel: View {
    let authorship: CoachAuthorship

    var body: some View {
        Label {
            Text(authorship.label)
        } icon: {
            Image(systemName: authorship.symbol)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A titled group of advice lines (left out when empty).
struct CoachSection: View {
    let title: String
    let items: [CoachItem]
    var symbol: String
    var tint: Color

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.s) {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                    .accessibilityAddTraits(.isHeader)
                ForEach(items) { item in
                    CoachItemRow(item: item, symbol: symbol, tint: tint)
                }
            }
        }
    }
}

// MARK: - One photo

/// "How to Make This Better" for one photo. Advice is written when the button is tapped.
struct PhotoCoachCard: View {
    let facts: PhotoCoachFacts
    var coach: any PhotoCoach = PhotoCoachFactory.standard()
    @State private var advice: PhotoAdvice?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Label {
                Text(PhotoCoachWording.cardTitle).font(.subheadline.weight(.semibold))
            } icon: {
                Image(systemName: "wand.and.stars").foregroundStyle(Color.accentColor)
            }
            .accessibilityAddTraits(.isHeader)
            if let advice {
                if advice.isEmpty {
                    Text(PhotoCoachWording.nothing).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    CoachSection(title: PhotoCoachWording.doneWell, items: advice.doneWell, symbol: "checkmark.circle", tint: .green)
                    CoachSection(title: PhotoCoachWording.changeNext, items: advice.changeNext, symbol: "arrow.up.forward.circle", tint: .orange)
                    CoachSection(title: PhotoCoachWording.edit, items: advice.edit.map { [$0] } ?? [], symbol: "slider.horizontal.3", tint: .dsAccent)
                }
                CoachAuthorshipLabel(authorship: advice.authorship)
            } else if working {
                HStack(spacing: Spacing.s) {
                    ProgressView()
                    Text(PhotoCoachWording.writing).font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                Button(PhotoCoachWording.getAdvice) { write() }
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: facts) { _, _ in
            advice = nil
            working = false
        }
    }

    private func write() {
        working = true
        let facts = facts
        let coach = coach
        Task {
            let result = await coach.advice(for: facts)
            await MainActor.run {
                advice = result
                working = false
            }
        }
    }
}

/// The card with its facts looked up: the photo's EXIF and Cull analysis are handed in; Learn's tips for the
/// camera are read from Learn's stored profile off the main thread. Drop this into a photo detail.
struct PhotoCoachSlot: View {
    /// Changes when the photo shown changes (its content id).
    let photoID: String
    let shot: LearnShot?
    let analysis: FrameAnalysis?
    var burstLength: Int?
    var decision: CullDecision = .undecided
    @State private var facts: PhotoCoachFacts?

    var body: some View {
        Group {
            if let facts {
                PhotoCoachCard(facts: facts)
            } else {
                Color.clear.frame(height: 0).accessibilityHidden(true)
            }
        }
        .task(id: photoID) {
            let shot = shot
            let analysis = analysis
            let burstLength = burstLength
            let decision = decision
            facts = await Task.detached(priority: .utility) {
                PhotoCoachSlot.load(shot: shot, analysis: analysis, burstLength: burstLength, decision: decision)
            }.value
        }
    }

    nonisolated static func load(shot: LearnShot?, analysis: FrameAnalysis?, burstLength: Int?,
                                 decision: CullDecision) -> PhotoCoachFacts {
        let state = LearnStore.shared.load()
        let profile = state.photos.merged(with: state.files)
        let tips = LearnTipEngine.evaluate(profile, feedback: LearnFeedbackStore.shared.all()).tips
        return PhotoCoachFacts.make(shot: shot, analysis: analysis, cameraTips: tips, burstLength: burstLength, decision: decision)
    }
}

// MARK: - The body of work

/// The row in Learn that opens "Your Photography" (for the lead to place in Learn's overview rows).
struct LearnPhotographyReviewRow: View {
    let model: LearnModel

    var body: some View {
        NavigationLink {
            LearnPhotographyReviewView(model: model)
        } label: {
            NavigationRowLabel(title: PhotoCoachWording.reviewTitle, subtitle: PhotoCoachWording.reviewRowSubtitle,
                               symbol: "wand.and.stars", tint: .indigo)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.s)
                .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

/// "Your Photography": strengths, three habits to change, and a practice plan, from everything Learn has read.
struct LearnPhotographyReviewView: View {
    let model: LearnModel
    var coach: any PhotoCoach = PhotoCoachFactory.standard()
    @State private var review: BodyOfWorkReview?
    @State private var working = false
    @State private var attempt = 0

    private var facts: BodyOfWorkFacts {
        BodyOfWorkFacts.make(profile: model.profile, tipSet: model.tipSet, personal: model.personalTips,
                             answers: model.answers, now: model.now())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                content
            }
            .padding(Spacing.screen)
            .frame(maxWidth: Spacing.readableWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(PhotoCoachWording.reviewTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await write() }
    }

    @ViewBuilder
    private var content: some View {
        if !facts.hasEnough {
            Text(PhotoCoachWording.notEnough).font(.body).foregroundStyle(.secondary)
        } else if let review {
            Text(review.basis).font(.subheadline).foregroundStyle(.secondary)
            card(CoachSection(title: PhotoCoachWording.strengths, items: review.strengths, symbol: "star.circle", tint: .green))
            card(CoachSection(title: PhotoCoachWording.habits, items: review.habits, symbol: "arrow.triangle.2.circlepath", tint: .orange))
            card(CoachSection(title: PhotoCoachWording.plan, items: review.practicePlan, symbol: "figure.walk", tint: .dsAccent))
            CoachAuthorshipLabel(authorship: review.authorship)
            Button(PhotoCoachWording.writeAgain) { attempt += 1 }
                .buttonStyle(.bordered)
                .disabled(working)
        } else {
            HStack(spacing: Spacing.s) {
                ProgressView()
                Text(PhotoCoachWording.writing).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func card<Content: View>(_ content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.l)
            .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func write() async {
        let facts = facts
        guard facts.hasEnough else { return }
        working = true
        let coach = model.isSample ? RuleBasedPhotoCoach() : coach
        review = await coach.review(of: facts)
        working = false
    }
}
