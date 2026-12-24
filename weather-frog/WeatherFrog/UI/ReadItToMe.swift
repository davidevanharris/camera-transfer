import AVFoundation
import SwiftUI

/// "Read it to me": the device's own voice reads a few sentences aloud. A second tap stops it.
/// The voice is made on the device (AVSpeechSynthesizer); nothing is sent anywhere and nothing is recorded.
/// The words come from Core/Briefing.swift (spoken..., spokenAnimal...), the same as the web app.
@MainActor
final class ReadAloud: NSObject, ObservableObject {
    static let shared = ReadAloud()

    /// What is being read right now ("forecast", or "animal-" and its id), or nil when it is quiet.
    @Published private(set) var reading: String?
    /// The sentences of the last reading (for tests and for VoiceOver).
    private(set) var lastParts: [String] = []

    private let synthesizer = AVSpeechSynthesizer()
    private var lastUtterance: AVSpeechUtterance?

    override private init() {
        super.init()
        synthesizer.delegate = self
    }

    /// An English voice that is on this device, or nil when there is none (the buttons then stay away).
    static let voice: AVSpeechSynthesisVoice? = {
        let own = Locale.preferredLanguages.first { $0.hasPrefix("en") } ?? "en-US"
        return AVSpeechSynthesisVoice(language: own) ?? AVSpeechSynthesisVoice(language: "en-US")
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix("en") }
    }()
    static var canSpeak: Bool { voice != nil }

    /// Starts reading `parts`, or stops when `id` is already being read.
    func toggle(_ id: String, parts: [String]) {
        if reading == id { stop(); return }
        stop()
        guard let voice = Self.voice, !parts.isEmpty else { return }
        // Heard even with the ring switch on silent, because the child asked for it; other sound gets quieter meanwhile.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        lastParts = parts
        reading = id
        // One sentence at a time gives a small pause between them.
        for (index, part) in parts.enumerated() {
            let utterance = AVSpeechUtterance(string: part)
            utterance.voice = voice
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.9
            utterance.postUtteranceDelay = 0.15
            if index == parts.count - 1 { lastUtterance = utterance }
            synthesizer.speak(utterance)
        }
    }

    /// Stops the voice. Safe to call when nothing is being read.
    func stop() {
        guard reading != nil else { return }
        reading = nil
        lastUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Stops only when `id` is the thing being read (a screen going away stops its own reading, not another's).
    func stop(_ id: String) {
        if reading == id { stop() }
    }

    fileprivate func finished(_ utterance: AVSpeechUtterance) {
        guard reading != nil, utterance === lastUtterance else { return }
        reading = nil
        lastUtterance = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

extension ReadAloud: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.finished(utterance) }
    }
}

extension ReadAloud {
    // Plain words, so they can be read from anywhere (the unit tests are not on the main actor).
    nonisolated static var readLabel: String { "Read it to me" }
    nonisolated static var stopLabel: String { "Stop reading" }

    /// The forecast sentences for the forecast on screen: the place, the temperature (of the hour shown), the frog's
    /// sentence, what to wear for a walk, and the alert sentence when there is an official alert.
    static func forecastParts(place: Place, weather: Weather, units: Units, preview: HourPoint?) -> [String] {
        let zone = weather.timeZone
        let line = preview.map { FrogBrain.line(for: $0, in: zone) } ?? FrogBrain.line(for: weather, units: units)
        var title = "What to wear now", wear: [String] = []
        if let hour = preview ?? weather.upcomingHours.first, let walk = Activity.all.first(where: { $0.id == "walk" }) {
            wear = ActivityPlanner.outfit(for: walk, hour: hour, units: units)
            if preview != nil { title = "What to wear at \(Fmt.hour(hour.time, in: zone)) \(Fmt.dayPart(hour.time, in: zone).lowercased())" }
        }
        return Briefing.spoken(place: place.name, temperature: preview?.temperature ?? weather.current.temperature,
                               line: line, wearTitle: title, wear: wear, alert: !weather.alerts.isEmpty)
    }
}

/// The speaker button. `onDark` is for the forecast header (white on the sky); otherwise it uses the app's tint.
/// Nothing moves or flashes: only the words on the button change, so it is the same with Reduce Motion on.
struct ReadItButton: View {
    /// What this button reads: "forecast", or "animal-" and the animal's id.
    let id: String
    /// The sentences, worked out when the button is tapped so they match the screen at that moment.
    let parts: () -> [String]
    var onDark = false
    @ObservedObject private var voice = ReadAloud.shared
    @Environment(\.scenePhase) private var scenePhase

    private static let shade = Color(red: 0.03, green: 0.08, blue: 0.14)

    var body: some View {
        if ReadAloud.canSpeak {
            let on = voice.reading == id
            Button {
                voice.toggle(id, parts: parts())
            } label: {
                Label(on ? ReadAloud.stopLabel : ReadAloud.readLabel, systemImage: on ? "stop.fill" : "speaker.wave.2.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(onDark ? Color.white : Color.accentColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .background(onDark ? Self.shade.opacity(0.5) : Color.accentColor.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(onDark ? Color.white.opacity(0.55) : Color.accentColor.opacity(0.4), lineWidth: 1))
                    // A small pill inside a full-size touch target.
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(on ? "Stops the voice" : "Reads this aloud")
            // The tab changed, the sheet closed or the app was put away: this button's reading stops.
            .onDisappear { voice.stop(id) }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { voice.stop(id) }
            }
        }
    }
}
