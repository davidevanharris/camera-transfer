import UIKit

/// What the screens call the device they run on: "iPhone" on an iPhone, "iPad" on an iPad.
/// (The app cannot tell a Mac running it from an iPad reliably, so it never says "Mac".)
enum DeviceWords {
    /// Pure, for tests.
    static func word(idiom: UIUserInterfaceIdiom) -> String {
        idiom == .pad ? "iPad" : "iPhone"
    }

    /// "iPhone" or "iPad".
    static var word: String { word(idiom: UIDevice.current.userInterfaceIdiom) }
}
