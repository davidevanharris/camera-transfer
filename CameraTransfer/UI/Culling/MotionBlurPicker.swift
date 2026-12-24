import SwiftUI

/// Cull Settings: one "Motion blur" picker in place of the older two switches. It writes both stored settings;
/// picking the row already chosen changes nothing.
struct MotionBlurPicker: View {
    @Binding var strictSharpness: Bool
    @Binding var wingBlurIntentional: Bool

    private var current: MotionBlurChoice {
        MotionBlurChoice(strictSharpness: strictSharpness, wingBlurIntentional: wingBlurIntentional)
    }

    var body: some View {
        Picker("Motion blur", selection: selection) {
            ForEach(MotionBlurChoice.options(current: current)) { choice in
                Text(choice.title).tag(choice)
            }
        }
    }

    private var selection: Binding<MotionBlurChoice> {
        Binding(get: { current }, set: { choice in
            guard choice != current, let values = choice.stored else { return }
            strictSharpness = values.strictSharpness
            wingBlurIntentional = values.wingBlurIntentional
        })
    }
}
