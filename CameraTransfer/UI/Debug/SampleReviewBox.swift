import SwiftUI

/// Debug (sample mode only): the real Burst Review inside a box of an exact size, scaled down to fit the screen, so
/// a portrait simulator shows what a landscape iPad column renders. `-SampleBoxSize 1000x690` sets the box (the
/// column with its navigation bar; default 1000 x 690); `-SampleBoxAspect 4x3` makes the sample photos 4:3 (default
/// 3:2). Opens the first burst on its third frame, so both neighbours show. Synthetic photos only.
@MainActor
struct SampleReviewBox: View {
    let app: AppModel
    @State private var ready: (session: CullSessionModel, burst: CullContentID)?

    /// The box's size from `-SampleBoxSize WxH`.
    static var boxSize: CGSize {
        let text = UserDefaults.standard.string(forKey: "SampleBoxSize") ?? ""
        let parts = text.lowercased().split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts[0] > 100, parts[1] > 100 else { return CGSize(width: 1000, height: 690) }
        return CGSize(width: parts[0], height: parts[1])
    }

    static var isFourThree: Bool { UserDefaults.standard.string(forKey: "SampleBoxAspect") == "4x3" }

    /// Pixel size of the sample photos.
    static var photoSize: CGSize { isFourThree ? CGSize(width: 1200, height: 900) : CGSize(width: 1500, height: 1000) }

    /// Its own card per shape, so the photos written for one shape are never reused for the other.
    static var cardName: String { isFourThree ? "BOX_CARD_4x3" : "BOX_CARD_3x2" }

    var body: some View {
        GeometryReader { screen in
            let box = Self.boxSize
            let scale = min(1, screen.size.width / box.width, screen.size.height / box.height)
            ZStack {
                Color(white: 0.25)
                Group {
                    if let ready {
                        NavigationStack {
                            BurstReviewView(model: ready.session, burstID: ready.burst)
                        }
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: box.width, height: box.height)
                .border(Color.yellow, width: 1)
                .scaleEffect(scale)
                .frame(width: box.width * scale, height: box.height * scale)
            }
            .frame(width: screen.size.width, height: screen.size.height)
        }
        .ignoresSafeArea()
        .task {
            for _ in 0..<80 {
                guard let session = app.sampleCullSession,
                      let burst = session.visibleBursts.first(where: { $0.count > 2 }) else {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                // Let the analysis finish (the badge and facts on the line under the photo), at most half a minute.
                for _ in 0..<120 where session.burst(burst.id)?.isReady != true {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                }
                let frames = session.burst(burst.id)?.frameIDs ?? burst.frameIDs
                session.restoreFrameID = frames[min(2, frames.count - 1)]
                session.selectedBurstID = burst.id
                ready = (session, burst.id)
                return
            }
        }
    }
}
