import SwiftUI

extension Text {
    /// A headline that keeps every count with its noun on one line (`HeadlineText.keepingCounts`).
    init(headline: String) {
        self.init(verbatim: HeadlineText.keepingCounts(headline))
    }
}
