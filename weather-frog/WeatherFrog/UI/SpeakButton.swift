import SwiftUI
import UIKit

/// Hear it, say it, hear myself: the speaking control for one word or phrase in Language Animals.
///
///     SpeakButton(text: "el gato", languageCode: "es", speakingEnabled: settings.speakingOn)
///
/// With speaking off it shows only the two "hear it" buttons and a small note for grown-ups.
/// It owns its own `SpeechCoach`, stops everything when it leaves the screen, and keeps no recording.
@MainActor
struct SpeakButton: View {
    /// The word or phrase in the language being learned, as written (accents and nikud included).
    let text: String
    /// "es", "pt", "fr", "it", "ru", "he" or "bzj".
    let languageCode: String
    /// Voice codes to try, best first. Empty means no model voice (Belize Kriol).
    let voices: [String]
    /// Recognition locales to try, best first. Empty means "listen and compare" only.
    let localeCandidates: [String]
    /// The grown-up setting. When false the microphone is never shown or asked for.
    let speakingEnabled: Bool
    /// Direction of the target text (right-to-left for Hebrew).
    let layoutDirection: LayoutDirection
    /// Show the target text above the buttons. Turn off when the screen already shows the word.
    let showsText: Bool
    /// Called once for every finished try, for stars or streaks kept by the screen.
    let onAttempt: ((SpeechCoach.Attempt) -> Void)?

    @StateObject private var coach = SpeechCoach()
    @State private var hasVoice = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(text: String, languageCode: String, voices: [String]? = nil, localeCandidates: [String]? = nil,
         speakingEnabled: Bool, layoutDirection: LayoutDirection? = nil, showsText: Bool = true,
         onAttempt: ((SpeechCoach.Attempt) -> Void)? = nil) {
        self.text = text
        self.languageCode = languageCode
        self.voices = voices ?? PronunciationScore.voiceCandidates(for: languageCode)
        self.localeCandidates = localeCandidates ?? PronunciationScore.recognitionLocales(for: languageCode)
        self.speakingEnabled = speakingEnabled
        self.layoutDirection = layoutDirection ?? (PronunciationScore.isRightToLeft(languageCode) ? .rightToLeft : .leftToRight)
        self.showsText = showsText
        self.onAttempt = onAttempt
    }

    var body: some View {
        VStack(spacing: 14) {
            if showsText {
                Text(highlightedText)
                    .font(.system(.largeTitle, design: .rounded).weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .environment(\.layoutDirection, layoutDirection)
                    .accessibilityLabel(Text(verbatim: text))
            }
            buttons
            feedback
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            hasVoice = SpeechCoach.hasVoice(for: voices)
            coach.refresh(speakingEnabled: speakingEnabled)
        }
        .onChange(of: speakingEnabled) { _, isOn in coach.refresh(speakingEnabled: isOn) }
        .onChange(of: text) { _, _ in coach.reset() }
        .onChange(of: coach.state) { _, newState in
            guard newState == .result, let attempt = coach.attempt else { return }
            finished(attempt)
        }
        .onDisappear { coach.stopEverything() }
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack(spacing: 16) {
            if hasVoice {
                roundButton(symbol: "speaker.wave.2.fill", label: "Hear it", tint: .blue, isActive: coach.isSpeaking) {
                    coach.say(text, languageVoices: voices, slow: false)
                }
                roundButton(symbol: "tortoise.fill", label: "Hear it slowly", tint: .teal) {
                    coach.say(text, languageVoices: voices, slow: true)
                }
            }
            if speakingEnabled {
                microphone
                if coach.attempt?.hasRecording == true && coach.state == .result {
                    roundButton(symbol: "ear.fill", label: "Hear myself", tint: .purple, isActive: coach.isPlayingBack) {
                        coach.playBack()
                    }
                }
            }
        }
    }

    private var microphone: some View {
        let isListening = coach.state == .listening
        let isThinking = coach.state == .thinking
        let cannotListen = coach.state == .denied || coach.state == .unavailable
        return Button {
            if isListening {
                coach.stopListening()
            } else {
                Task {
                    await coach.listen(target: text, languageCode: languageCode, localeCandidates: localeCandidates,
                                       modelVoices: voices, speakingEnabled: speakingEnabled)
                }
            }
        } label: {
            ZStack {
                if isListening {
                    // The ring grows with the child's voice. With Reduce Motion it stays still.
                    Circle()
                        .stroke(Color.red.opacity(0.35), lineWidth: 6)
                        .frame(width: 92, height: 92)
                        .scaleEffect(reduceMotion ? 1 : 1 + 0.25 * coach.inputLevel)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: coach.inputLevel)
                }
                Circle()
                    .fill(cannotListen ? Color.gray : (isListening ? Color.red : Color.green))
                    .frame(width: 80, height: 80)
                if isThinking {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: isListening ? "stop.fill" : (coach.state == .result ? "arrow.counterclockwise" : "mic.fill"))
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 96, height: 96)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isThinking || cannotListen)
        .accessibilityLabel(microphoneLabel)
        .accessibilityHint(isListening ? "Stops listening" : "Listens while you say the words")
    }

    private var microphoneLabel: String {
        switch coach.state {
        case .listening: return "Listening. Stop"
        case .thinking: return "Thinking"
        case .result: return "Try again"
        case .denied, .unavailable: return "Say it. Not available"
        default: return "Say it"
        }
    }

    private func roundButton(symbol: String, label: String, tint: Color, isActive: Bool = false,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(Circle().fill(tint))
                .overlay(Circle().stroke(Color.primary.opacity(isActive ? 0.6 : 0), lineWidth: 3))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(coach.state == .listening || coach.state == .thinking)
        .accessibilityLabel(label)
    }

    // MARK: Feedback

    @ViewBuilder
    private var feedback: some View {
        switch coach.state {
        case .off:
            note("A grown-up can turn on speaking in Settings")
        case .needsGrownUp:
            note("Ask a grown-up to help the first time you tap the microphone")
        case .denied:
            note("A grown-up can allow the microphone in the Settings app")
        case .unavailable:
            note("The microphone is not available right now")
        case .ready:
            if !hasVoice { note("This language has no voice on this device. Say it together!") }
        case .listening:
            headline("Listening…")
        case .thinking:
            headline("Thinking…")
        case .result:
            if let attempt = coach.attempt { result(attempt) }
        }
    }

    @ViewBuilder
    private func result(_ attempt: SpeechCoach.Attempt) -> some View {
        if let score = attempt.score {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { index in
                        Image(systemName: index < score.stars ? "star.fill" : "star")
                            .font(.system(size: 30))
                            .foregroundStyle(index < score.stars ? Color.yellow : Color.secondary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(score.stars) out of 3 stars")
                headline(score.hint.kindWords)
                if score.hasWordsToPractise && hasVoice {
                    practiseWords(score.wordsToPractise)
                }
            }
        } else {
            VStack(spacing: 8) {
                headline(attempt.wasTooQuiet ? PronunciationScore.Hint.tryOnceMore.kindWords : "Listen: do they sound alike?")
                if !attempt.wasTooQuiet && attempt.hasRecording {
                    Button {
                        coach.playModelThenMine(text, languageVoices: voices)
                    } label: {
                        Label(hasVoice ? "Hear both" : "Hear myself", systemImage: "play.fill")
                            .font(.system(.headline, design: .rounded))
                            .padding(.horizontal, 22)
                            .frame(minHeight: 60)
                            .background(Capsule().fill(Color.purple.opacity(0.18)))
                    }
                    .buttonStyle(.plain)
                    if let rhythm = attempt.rhythmLikeness, rhythm >= 0.7 {
                        note("Your rhythm sounds a lot like it!")
                    }
                }
            }
        }
    }

    /// The words that did not match, each a button that says just that word, slowly.
    private func practiseWords(_ words: [String]) -> some View {
        HStack(spacing: 10) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, word in
                Button {
                    coach.say(word, languageVoices: voices, slow: true)
                } label: {
                    Label {
                        Text(verbatim: word).environment(\.layoutDirection, layoutDirection)
                    } icon: {
                        Image(systemName: "speaker.wave.2.fill")
                    }
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .padding(.horizontal, 18)
                    .frame(minHeight: 60)
                    .background(Capsule().fill(Color.orange.opacity(0.2)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Practise \(word)")
                .accessibilityHint("Says this word slowly")
            }
        }
    }

    private func headline(_ words: String) -> some View {
        Text(words)
            .font(.system(.title3, design: .rounded).weight(.semibold))
            .multilineTextAlignment(.center)
    }

    private func note(_ words: String) -> some View {
        Text(words)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The target with the words to practise picked out in colour and underlined (never colour alone).
    private var highlightedText: AttributedString {
        guard coach.state == .result, let score = coach.attempt?.score, score.hasWordsToPractise else {
            return AttributedString(text)
        }
        var whole = AttributedString()
        for (index, word) in score.targetWords.enumerated() {
            if index > 0 { whole.append(AttributedString(" ")) }
            var piece = AttributedString(word)
            if !score.matchedWords[index] {
                piece.foregroundColor = .orange
                piece.underlineStyle = .single
            }
            whole.append(piece)
        }
        return whole
    }

    // MARK: After a try

    private func finished(_ attempt: SpeechCoach.Attempt) {
        onAttempt?(attempt)
        let spoken: String
        if let score = attempt.score {
            var parts = ["\(score.stars) out of 3 stars.", score.hint.kindWords]
            if score.hasWordsToPractise { parts.append("Practise: " + score.wordsToPractise.joined(separator: ", ")) }
            spoken = parts.joined(separator: " ")
        } else {
            spoken = attempt.wasTooQuiet ? PronunciationScore.Hint.tryOnceMore.kindWords : "Listen: do they sound alike?"
        }
        if UIAccessibility.isVoiceOverRunning {
            AccessibilityNotification.Announcement(spoken).post()
        } else if let score = attempt.score, score.stars == 2, hasVoice {
            // "So close! Listen again:" and then the model voice says it once more.
            coach.say(text, languageVoices: voices, slow: false)
        }
    }
}
