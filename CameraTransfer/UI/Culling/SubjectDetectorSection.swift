import SwiftUI

/// Cull Settings › Subject detector: Animal model or Built-in, one row each. A choice whose model is not
/// in this build is shown dimmed with the reason and cannot be picked. Rows rather than a Picker, so a single choice
/// can be disabled with its reason readable at every text size.
struct SubjectDetectorSection: View {
    @Binding var selection: String
    /// Whether a choice can be used in this build (Built-in always can).
    let isAvailable: (SubjectDetectorChoice) -> Bool
    /// A line under the rows (e.g. a fallback of the last run), or nil.
    var note: String? = nil
    /// Section header (the sample screen labels its three states).
    var header: String = SubjectDetectorSetting.title

    /// The default first.
    static let order: [SubjectDetectorChoice] = [.animalModel, .builtIn]

    private var selected: SubjectDetectorChoice {
        SubjectDetectorChoice(rawValue: selection) ?? SubjectDetectorSetting.defaultChoice
    }

    var body: some View {
        Section {
            ForEach(SubjectDetectorSection.order) { choice in
                row(choice)
            }
        } header: {
            Text(header)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if let note {
                    Text(note)
                }
                Text(SubjectDetectorSetting.footer)
            }
        }
    }

    private func row(_ choice: SubjectDetectorChoice) -> some View {
        let available = isAvailable(choice)
        let isSelected = selected == choice
        return Button {
            selection = choice.rawValue
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title)
                        .foregroundStyle(available ? .primary : .secondary)
                    Text(available ? choice.summary : SubjectDetectorSetting.notInBuild)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(available ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(available ? "\(choice.title). \(choice.summary)" : "\(choice.title). \(SubjectDetectorSetting.notInBuild)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The same choice with its own storage, for Settings › Cull Settings (outside a Cull session).
struct SubjectDetectorSettingsSection: View {
    @AppStorage(SubjectDetectorSetting.key) private var selection = SubjectDetectorSetting.defaultChoice.rawValue

    var body: some View {
        SubjectDetectorSection(selection: $selection,
                               isAvailable: { SubjectDetectorCenter.shared.isChoiceAvailable($0) },
                               note: SubjectDetectorTuning.note(stored: selection,
                                                                isAvailable: { SubjectDetectorCenter.shared.isChoiceAvailable($0) })
                                   ?? SubjectDetectorCenter.shared.lastRunNotice)
    }
}
