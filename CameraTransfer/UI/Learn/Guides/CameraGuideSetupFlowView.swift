import SwiftUI

/// "Set Up Step by Step": one setting at a time in a large card, "Done, Next" at the bottom within thumb
/// reach, every step below with a checkmark, and saving to the custom mode last. Ticks are kept.
struct CameraGuideSetupFlowView: View {
    let guide: CameraGuide
    let situation: CameraGuideSituation
    var store = CameraGuideSetupStore()
    @State private var flow: CameraGuideSetupFlow
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(guide: CameraGuide, situation: CameraGuideSituation, store: CameraGuideSetupStore = CameraGuideSetupStore()) {
        self.guide = guide
        self.situation = situation
        self.store = store
        _flow = State(initialValue: store.flow(guide: guide, situation: situation))
    }

    /// The camera's own way of saving to a custom mode, from the guide's save-and-load options.
    private var saveSteps: [String] {
        guide.settingsTransfer.options.first { $0.kind == .onCamera }?.steps ?? []
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.l) {
                        progressHeader
                        if let step = flow.currentStep {
                            currentCard(step)
                                .id("current")
                        }
                        allSteps
                    }
                    .padding(.horizontal, Spacing.screen)
                    .padding(.vertical, Spacing.s)
                    .dsReadableWidth()
                }
                .background(Color.dsBackground)
                .onChange(of: flow.current) {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo("current", anchor: .top) }
                }
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .navigationTitle("Step by Step")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Start Over") {
                        flow.reset()
                        store.save(flow)
                    }
                    .disabled(flow.doneCount == 0)
                }
            }
            .sensoryFeedback(.success, trigger: flow.isComplete) { _, complete in complete }
            .sensoryFeedback(.selection, trigger: flow.doneCount)
        }
    }

    private var progressHeader: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("\(situation.title) · \(guide.shortName)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(flow.isComplete ? CameraGuideWording.finished : flow.progressText)
                .font(.headline)
                .monospacedDigit()
            ProgressView(value: flow.progress)
                .accessibilityLabel(flow.progressText)
            Text("Set each one on the camera, then tap \(CameraGuideWording.doneNext).")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func currentCard(_ step: CameraGuideSetupFlow.Step) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Step \(flow.current + 1) of \(flow.count)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            switch step.kind {
            case .setting(let setting):
                Text(setting.name).font(.title3.weight(.semibold))
                Text(setting.value)
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                if let menu = setting.menu, !menu.isEmpty {
                    Label(menu, systemImage: "list.bullet.indent")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if setting.check { CameraGuideCheckNote(note: setting.checkNote) }
            case .save(let slot):
                Text(step.title).font(.title2.weight(.bold))
                Text("Save these settings so you can return to them with one turn of the dial or one menu.")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(Array(saveSteps.enumerated()), id: \.offset) { index, text in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                        Text("\(index + 1).").font(.body.weight(.semibold)).monospacedDigit()
                        Text(text).font(.body).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("Use \(slot) unless you keep something else there.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if flow.isDone(step) {
                Label("Set", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.dsSuccess)
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var allSteps: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(flow.steps.enumerated()), id: \.element.id) { index, step in
                if index > 0 { Divider() }
                HStack(spacing: Spacing.m) {
                    Button {
                        flow.toggle(step.id)
                        store.save(flow)
                    } label: {
                        Image(systemName: flow.isDone(step) ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(flow.isDone(step) ? Color.dsSuccess : .secondary)
                            .frame(minWidth: HitTarget.minimum, minHeight: HitTarget.minimum)
                    }
                    .accessibilityLabel(flow.isDone(step) ? "Mark \(step.title) as not set" : "Mark \(step.title) as set")
                    Button {
                        flow.go(to: index)
                    } label: {
                        VStack(alignment: .leading, spacing: Spacing.xxs) {
                            Text(step.title)
                                .font(.subheadline.weight(index == flow.current ? .semibold : .regular))
                                .foregroundStyle(.primary)
                            if case .setting(let setting) = step.kind {
                                Text(setting.value)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: HitTarget.minimum, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, Spacing.s)
        .background(Color.dsSurface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private var bottomBar: some View {
        HStack(spacing: Spacing.s) {
            Button {
                flow.back()
            } label: {
                Label("Back", systemImage: "chevron.left").labelStyle(.iconOnly)
            }
            .buttonStyle(.ds(.secondary, fullWidth: false))
            .disabled(flow.current == 0)
            .accessibilityLabel("Previous step")
            if flow.isComplete {
                Button(CameraGuideWording.finished) { dismiss() }
                    .buttonStyle(.ds(.primary))
            } else {
                Button(CameraGuideWording.doneNext) {
                    flow.completeCurrent()
                    store.save(flow)
                }
                .buttonStyle(.ds(.primary))
            }
            Button {
                flow.skip()
            } label: {
                Label("Skip", systemImage: "chevron.right").labelStyle(.iconOnly)
            }
            .buttonStyle(.ds(.secondary, fullWidth: false))
            .disabled(flow.current >= flow.count - 1)
            .accessibilityLabel("Next step without marking")
        }
        .padding(.horizontal, Spacing.screen)
        .padding(.vertical, Spacing.s)
        .background(.bar)
    }
}
