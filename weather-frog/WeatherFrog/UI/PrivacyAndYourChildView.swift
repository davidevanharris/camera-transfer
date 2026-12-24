import SwiftUI

/// "Privacy and your child": a plain page of text, opened from Settings. The words are in Core/PrivacyPage.swift.
/// There are no links and nothing to tap.
struct PrivacyAndYourChildView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(PrivacyPage.parts) { part in
                    if !part.heading.isEmpty {
                        Text(part.heading)
                            .font(.title3.bold())
                            .padding(.top, 8)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(part.paragraphs, id: \.self) { text in
                        paragraph(text)
                    }
                    ForEach(part.points, id: \.self) { text in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").accessibilityHidden(true)
                            paragraph(text)
                        }
                    }
                    ForEach(part.closing, id: \.self) { text in
                        paragraph(text)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 700, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(PrivacyPage.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.body)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
