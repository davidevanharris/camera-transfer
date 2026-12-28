import SwiftUI

/// The one style for an inline navigation title: SF Mono headline, as the UIKit bar appearance sets it
/// (`InstrumentTheme`), on one line that shrinks to fit (down to 60 %) instead of being cut off. UIKit cuts a
/// long inline title ("Photos Access & Sa…", "Burst · 5 fr…") at large text sizes and beside wide toolbars.
struct DSInlineTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.headline.monospaced())
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Sets the navigation title (still used for Back and the app switcher) and shows it in the shared
    /// inline style, so a long title shrinks rather than being cut.
    func dsInlineTitle(_ title: String) -> some View {
        navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { DSInlineTitle(title: title) }
            }
    }
}
