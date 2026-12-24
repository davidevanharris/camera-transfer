import SwiftUI

/// One calm line under the language chooser while the chosen language has not been read by its speakers.
/// It shows nothing once the language file says "reviewed": true.
struct LanguageNotCheckedLine: View {
    var pack: LanguagePack

    var body: some View {
        if let notice = pack.notCheckedNotice {
            Text(notice)
                .font(.subheadline)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A small dotted ring on a word the translators were not sure of. VoiceOver reads it as "still being checked".
struct LanguageStillBeingCheckedMark: View {
    var body: some View {
        Circle()
            .strokeBorder(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 4.5]))
            .frame(width: 16, height: 16)
            .accessibilityElement()
            .accessibilityLabel(LanguagePack.stillBeingCheckedLabel)
    }
}
