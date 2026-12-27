import SwiftUI

/// Screenshot mode for Share Results Between Devices (synthetic numbers only).
enum ResultsSyncSamples {
    @MainActor @ViewBuilder
    static func view(_ screen: SampleScreen) -> some View {
        NavigationStack {
            switch screen {
            case .resultsSyncImported:
                ResultsSyncPage(sample: .init(showsSwitch: true, switchOn: true,
                                              status: .upToDate(sampleTime),
                                              message: ResultsSyncWording.importMessage(importSummary)))
            default:
                ResultsSyncPage(sample: .init(showsSwitch: true, switchOn: false, status: .off, message: nil))
            }
        }
    }

    /// 2:14 PM on a fixed day.
    static var sampleTime: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14, minute: 14)) ?? Date()
    }

    static let importSummary = ResultsImportSummary(decisions: 412, analyses: 1_208, bestDays: 3, sessions: 2,
                                                    waitingForPhotos: 37, includesRejects: true)
}
