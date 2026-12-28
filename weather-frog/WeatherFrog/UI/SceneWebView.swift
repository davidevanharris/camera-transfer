import SwiftUI
import UIKit
import WebKit

/// Builds the one line of JavaScript that tells the web scene what to show.
enum SceneScript {
    /// The name of the message handler the page posts to (window.webkit.messageHandlers.wf).
    static let handlerName = "wf"

    /// Only the local page may load; every other address is refused.
    static func allowsNavigation(to url: URL?) -> Bool {
        guard let url = url else { return false }
        return url.isFileURL
    }

    /// `window.WFScene.set({...})` with every value checked, so the result is always valid JavaScript.
    /// `sounds` is the "Animal sounds" switch: the page is told only when it is off, so the usual call reads as before.
    static func call(day: Int, mood: String, night: Bool, speed: Double, calm: Bool, style: String = ArtStyle.storybook.rawValue, sounds: Bool = true, topPad: Double = 0) -> String {
        // `topPad`: how much of the top of the page is behind the caption above it; name tags stay below that.
        let soundsText = (sounds ? "" : ",\"sounds\":false") + (topPad.isFinite && topPad >= 1 ? ",\"topPad\":\(Int(min(topPad, 400).rounded()))" : "")
        let safeSpeed: Double = speed.isFinite ? min(max(speed, 0.25), 3) : 1
        let speedText = String(format: "%.3f", safeSpeed)
        let nightText = night ? "true" : "false"
        let calmText = calm ? "true" : "false"
        return "window.WFScene && window.WFScene.set({\"day\":\(day),\"mood\":\"\(cleanMood(mood))\",\"night\":\(nightText),\"speed\":\(speedText),\"calm\":\(calmText),\"style\":\"\(ArtStyle(rawValue: style)?.rawValue ?? ArtStyle.storybook.rawValue)\"\(soundsText)});"
    }

    /// Only plain letters and digits can reach the page; anything else becomes "sunny".
    /// (An art style reaches the page only as one of the fixed names in ArtStyle.)
    static func cleanMood(_ mood: String) -> String {
        let kept = String(mood.filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
        return kept.isEmpty ? "sunny" : kept
    }
}

/// What the web scene tells the app.
enum SceneMessage: Equatable {
    case ready
    /// The day's landscape picture is on screen (or could not be loaded): the page can take over from the still.
    case shown
    case animal(String)
    case spots([Int], String)
    /// An animal starts to call: the app plays its recording (AnimalSoundPlayer). Only the animal's id is kept;
    /// the file name the page also sends is never used.
    case voice(String)
    /// The call was cut short (the scene was calmed or hidden, or sounds were switched off).
    case voiceStop
    /// A script error in the page (a short text, never shown to the child). Fatal: the page could not show any scene.
    case error(String, fatal: Bool)

    /// Reads a message body posted by the page; nil when it is not one of ours.
    static func parse(_ body: Any) -> SceneMessage? {
        guard let dict = body as? [String: Any], let type = dict["type"] as? String else { return nil }
        switch type {
        case "ready":
            return .ready
        case "shown":
            return .shown
        case "animal":
            guard let id = dict["id"] as? String, !id.isEmpty else { return nil }
            return .animal(id)
        case "spots":
            let list: [Any] = (dict["found"] as? [Any]) ?? []
            let found: [Int] = list.compactMap { item in (item as? Int) ?? (item as? NSNumber)?.intValue }
            let name: String = (dict["name"] as? String) ?? ""
            return .spots(found, name)
        case "voice":
            guard let id = dict["id"] as? String, !id.isEmpty else { return nil }
            return .voice(id)
        case "voiceStop":
            return .voiceStop
        case "error":
            let text = String(((dict["message"] as? String) ?? "").prefix(300))
            let fatal = (dict["fatal"] as? Bool) ?? false
            return .error(text, fatal: fatal)
        default:
            return nil
        }
    }
}

/// The landscape, animals, name tags and hidden spots, drawn by the shared web animation engine
/// in a see-through web view over the app's own sky.
struct SceneWebView: UIViewRepresentable {
    /// The page in the app bundle, or nil when it is missing.
    static var sceneURL: URL? {
        Bundle.main.url(forResource: "scene", withExtension: "html")
    }

    /// False in previews, in tests and when the page is not in the app; the native scene is used then.
    static var isAvailable: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["XCODE_RUNNING_FOR_PREVIEWS"] == "1" { return false }
        if env["XCTestConfigurationFilePath"] != nil { return false }
        return sceneURL != nil
    }

    /// The `WFScene.set(...)` call for the current values (see SceneScript).
    var script: String
    var onReady: () -> Void = {}
    var onAnimal: (String) -> Void = { _ in }
    var onSpots: ([Int], String) -> Void = { _, _ in }
    var onFailed: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let coordinator = context.coordinator
        coordinator.script = script
        coordinator.onReady = onReady
        coordinator.onAnimal = onAnimal
        coordinator.onSpots = onSpots
        coordinator.onFailed = onFailed

        let controller = WKUserContentController()
        controller.add(WeakScriptHandler(target: coordinator), name: SceneScript.handlerName)
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = controller
        // Animal voices: the page plays no sound itself (a web view's sound ignores the silent switch and
        // interrupts music). It says which animal calls, and AnimalSoundPlayer plays the recording.
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        // Nothing in the page may open anything: no phone numbers or addresses turned into links, no new windows.
        configuration.dataDetectorTypes = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        // A web view that tells the page when it leaves the screen (another tab, a pushed screen), so the page
        // stops working out and drawing a scene nobody can see.
        let hostView = SceneHostWebView(frame: .zero, configuration: configuration)
        hostView.host = coordinator
        let webView: WKWebView = hostView
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.underPageBackgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        webView.scrollView.bounces = false
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.scrollView.minimumZoomScale = 1
        webView.scrollView.maximumZoomScale = 1
        webView.scrollView.showsVerticalScrollIndicator = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        webView.allowsLinkPreview = false
        webView.allowsBackForwardNavigationGestures = false
        webView.navigationDelegate = coordinator
        #if DEBUG
        webView.isInspectable = true
        #endif
        coordinator.webView = webView

        if let url = Self.sceneURL {
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        } else {
            coordinator.fail()
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onReady = onReady
        coordinator.onAnimal = onAnimal
        coordinator.onSpots = onSpots
        coordinator.onFailed = onFailed
        coordinator.script = script
        coordinator.push()
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        coordinator.tearDown()   // nothing more is sent to the page or reported to the app after this
        (webView as? SceneHostWebView)?.host = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: SceneScript.handlerName)
        webView.navigationDelegate = nil
        webView.stopLoading()
        AnimalSoundPlayer.shared.stop()   // the scene has gone: no call plays on without its animal
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var script: String = ""
        var onReady: () -> Void = {}
        var onAnimal: (String) -> Void = { _ in }
        var onSpots: ([Int], String) -> Void = { _, _ in }
        var onFailed: () -> Void = {}
        weak var webView: WKWebView?

        private var ready = false
        private var shown = false
        private var failed = false
        /// The view has been taken down (dismantleUIView): nothing more is sent or reported.
        private var gone = false
        private var sentScript: String?
        /// A `set` call is still running in the page. Values that change meanwhile (the day slider moving) wait,
        /// and only the latest is sent when it is done, so the page never works through a backlog of old values.
        private var inFlight = false
        /// When the call now running was sent. A call that never answers (a stuck page) holds nothing up for long.
        private var inFlightSince = Date.distantPast
        /// Counts page loads; answers that belong to an earlier load (before the page's process ended) are ignored.
        private var loadGeneration = 0
        /// When the page's process ended lately; a page that keeps crashing is given up on (see below).
        private var crashTimes: [Date] = []
        /// The view is off screen (SceneHostWebView); the page is told so it can stop its clock.
        private var away = false

        /// Sends the current values to the page once it is ready, and again only when they change.
        func push() {
            guard ready, !failed, !gone, let webView = webView, sentScript != script else { return }
            if inFlight && Date().timeIntervalSince(inFlightSince) < 2 { return }   // sent when the running one is done
            sentScript = script
            inFlight = true
            inFlightSince = Date()
            let generation = loadGeneration
            webView.evaluateJavaScript(script) { [weak self] _, _ in
                guard let self = self, generation == self.loadGeneration else { return }
                self.inFlight = false
                self.push()   // values that changed while this one ran: only the latest is sent
            }
        }

        /// The view has left the screen (true) or come back (false).
        func setAway(_ isAway: Bool) {
            guard isAway != away else { return }
            away = isAway
            sendAway()
        }

        private func sendAway() {
            guard ready, !failed, !gone, let webView = webView else { return }
            webView.evaluateJavaScript("window.WFScene && window.WFScene.away && window.WFScene.away(\(away ? "true" : "false"));", completionHandler: nil)
        }

        /// Tells the app, once per page load, that the page's scene is on screen.
        private func show() {
            guard ready, !shown, !failed, !gone else { return }
            shown = true
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.gone else { return }
                self.onReady()
            }
        }

        /// Reports a failure once; the app then shows its own scene.
        func fail() {
            guard !failed, !gone else { return }
            failed = true
            DispatchQueue.main.async { [weak self] in
                guard let self = self, !self.gone else { return }
                self.onFailed()
            }
        }

        /// The view is being taken down: callbacks that are still waiting do nothing.
        func tearDown() {
            gone = true
            webView = nil
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == SceneScript.handlerName, let parsed = SceneMessage.parse(message.body) else { return }
            switch parsed {
            case .ready:
                // The page has loaded and gets its values now. The app keeps its still landscape up until the page
                // says its own picture is showing, so the scene is never an empty sky with name tags.
                ready = true
                shown = false
                sentScript = nil
                inFlight = false
                if away { sendAway() }   // a page that loads while its view is off screen starts with its clock stopped
                // Animal voices: the page cannot fetch a file itself, so it is handed the list of recordings.
                if let sounds = AnimalSounds.pageScript(from: AnimalSounds.indexData()) {
                    webView?.evaluateJavaScript(sounds, completionHandler: nil)
                }
                push()
                let generation = loadGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self = self, generation == self.loadGeneration else { return }
                    self.show()   // a page that never says so still takes over
                }
            case .shown:
                show()
            case .animal(let id):
                DispatchQueue.main.async { [weak self] in
                    self?.onAnimal(id)
                }
            case .spots(let found, let name):
                DispatchQueue.main.async { [weak self] in
                    self?.onSpots(found, name)
                }
            case .voice(let id):
                // Refused (and silent) with sounds switched off, with speaking practice at work, or for an id
                // that is not one of the app's own recordings.
                AnimalSoundPlayer.shared.play(id: id)
            case .voiceStop:
                AnimalSoundPlayer.shared.stop()
            case .error(let text, let fatal):
                #if DEBUG
                print("Scene page error\(fatal ? " (fatal)" : ""): \(text)")
                #endif
                // No scene could be shown at all: the app's own scene instead of an empty sky.
                if fatal { fail() }
            }
        }

        /// Only the bundled page may load, and only in the page itself: a link never opens anything (no new window,
        /// no other address). Every way out of the app goes through the app's own grown-up gate instead.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let allowed = navigationAction.targetFrame != nil && SceneScript.allowsNavigation(to: navigationAction.request.url)
            decisionHandler(allowed ? .allow : .cancel)
        }

        /// The page and its script have loaded. The script says "ready" as its last step, before this, so a page
        /// that has still not said it shortly after has failed to start (a script error): the app's own scene
        /// shows at once instead of after a long wait.
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let generation = loadGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self = self, !self.gone, generation == self.loadGeneration, !self.ready else { return }
                self.fail()
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if !ready { fail() }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if !ready { fail() }
        }

        /// iOS can end the page's process while the app is in the background: load the page again
        /// instead of giving up on it. The page says "ready" again and gets the latest values as on first load.
        /// A page that keeps crashing (a fourth time within two minutes) is given up on, and each reload waits a
        /// little longer than the one before, so a crash can never turn into an endless reload loop.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            AnimalSoundPlayer.shared.stop()   // the page that asked for the sound is gone
            guard !gone else { return }
            let now = Date()
            crashTimes = crashTimes.filter { now.timeIntervalSince($0) < 120 } + [now]
            loadGeneration += 1   // answers still due from the old page are ignored
            ready = false
            shown = false
            sentScript = nil
            inFlight = false
            guard !failed, crashTimes.count <= 3, let url = SceneWebView.sceneURL else { fail(); return }
            let delay: Double = crashTimes.count <= 1 ? 0 : 0.5 * pow(2, Double(crashTimes.count - 1))   // 0, 1, 2 s
            let generation = loadGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak webView] in
                guard let self = self, let webView = webView, !self.gone, !self.failed,
                      generation == self.loadGeneration else { return }
                webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            }
        }
    }
}

/// The scene's web view: tells its coordinator when it leaves the screen or comes back (a tab that is not showing,
/// a screen pushed over it), so the page can stop its clock instead of drawing for nobody.
final class SceneHostWebView: WKWebView {
    weak var host: SceneWebView.Coordinator?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        host?.setAway(window == nil)
    }
}

/// Holds the message handler weakly, so the web view's content controller does not keep the coordinator alive.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?

    init(target: WKScriptMessageHandler) {
        self.target = target
        super.init()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}


/// How the landscape scene is finished. Every style shows the same animals and the same picture.
/// The names match the ids in the scene page (web/js/artstyles.js).
enum ArtStyle: String, CaseIterable, Identifiable {
    case storybook, watercolor, paper, clay, crayon, photo, ink, shadow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .storybook: return "Storybook"
        case .watercolor: return "Watercolor"
        case .paper: return "Paper cut-outs"
        case .clay: return "Claymation"
        case .crayon: return "Crayon"
        case .photo: return "Lifelike"
        case .ink: return "Ink wash"
        case .shadow: return "Shadow puppets"
        }
    }

    var about: String {
        switch self {
        case .storybook: return "Soft, smooth picture-book shapes."
        case .watercolor: return "Washes of paint on rough paper."
        case .paper: return "Cut paper shapes, moved by hand."
        case .clay: return "Soft clay models, one pose at a time."
        case .crayon: return "Drawn with wax crayons."
        case .photo: return "Lifelike pictures of each animal and its home, made for this app."
        case .ink: return "Brush and ink on paper."
        case .shadow: return "Dark shapes against a glowing screen."
        }
    }
}
