import SwiftUI

/// Tap-a-word glossary on the Forecast screen. Words with a dotted underline open a small sheet with their meaning
/// and today's number. The words themselves live in Core/Glossary.swift (the same as web/js/glossary.js).
/// A dotted word never opens a web page: it only ever opens this sheet.

/// The sheet: each word, its two sentences, and one example with today's number when the forecast has it.
struct GlossarySheetView: View {
    var terms: [GlossaryTerm]
    var facts: Glossary.Facts
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entries = terms.map { Glossary.entry($0, facts: facts) }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(entries) { entry in
                        VStack(alignment: .leading, spacing: 10) {
                            if entries.count > 1 {
                                Text(entry.title).font(.headline).accessibilityAddTraits(.isHeader)
                            }
                            Text(entry.meaning.joined(separator: " "))
                                .font(.title3)
                                .fixedSize(horizontal: false, vertical: true)
                            if let example = entry.example {
                                (Text(Glossary.exampleLabel + " ").fontWeight(.semibold) + Text(example))
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle(entries.first?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// Makes a whole tile open the glossary for the word in its title. With no words it changes nothing.
private struct GlossaryTap: ViewModifier {
    var terms: [GlossaryTerm]
    @Environment(AppModel.self) private var model
    @State private var shown = false

    func body(content: Content) -> some View {
        if terms.isEmpty {
            content
        } else {
            content
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .onTapGesture { shown = true }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Glossary.hint)
                .sheet(isPresented: $shown) {
                    GlossarySheetView(terms: terms, facts: Glossary.facts(weather: model.selectedWeather, units: model.units))
                        .presentationDetents([.medium, .large])
                }
        }
    }
}

extension View {
    /// A tap opens the glossary sheet for these words (nothing happens when the list is empty).
    func glossaryWords(_ terms: [GlossaryTerm]) -> some View { modifier(GlossaryTap(terms: terms)) }
}

/// The word with the dotted underline that marks it as a glossary word (not a link: links here are never dotted).
struct GlossaryWordText: View {
    var text: String
    var dotted: Bool = true

    var body: some View {
        Text(text).underline(dotted, pattern: .dot)
    }
}

/// The last detail tile: four everyday weather words to tap.
struct GlossaryWordsTile: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @State private var shown: GlossaryTerm?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(Glossary.wordsTitle, systemImage: "character.book.closed")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.secondary)
                .accessibilityAddTraits(.isHeader)
            ForEach(Glossary.wordsTile) { term in
                Button { shown = term } label: {
                    GlossaryWordText(text: term.title)
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(Glossary.hint)
            }
            Text(Glossary.wordsHint).font(.footnote).foregroundStyle(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
        .padding(14)
        .background(palette.card.opacity(0.94), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .foregroundStyle(.white)
        .sheet(item: $shown) { term in
            GlossarySheetView(terms: [term], facts: Glossary.facts(weather: model.selectedWeather, units: model.units))
                .presentationDetents([.medium, .large])
        }
    }
}
