import XCTest
import CoreGraphics
import Speech
@testable import CameraTransfer

/// Synthetic transcripts and timelines only (no real footage or personal data).
enum StoryFixtures {
    /// Words of `sentences`, 0.3 s per word with 0.05 s gaps, `pause` seconds between sentences.
    static func words(_ sentences: [String], from start: Double = 0, pause: Double = 1.0, confidence: Double = 0.9) -> [StoryWord] {
        var t = start
        var result: [StoryWord] = []
        for sentence in sentences {
            for word in sentence.split(separator: " ") {
                result.append(StoryWord(String(word), t, t + 0.3, confidence: confidence))
                t += 0.35
            }
            t += pause
        }
        return result
    }

    static func item(_ name: String, duration: Double, date: Date?) -> BestVideoItem {
        BestVideoItem(id: CullContentID(rawValue: "VF|\(name)"), name: name, date: date, duration: duration,
                      assetIdentifier: nil, url: nil, fileSize: 0, cacheKey: "test|\(name)")
    }

    static func video(_ index: Int, duration: Double, date: Date?) -> StoryVideo {
        StoryVideo(id: "v\(index)", item: item("clip\(index)", duration: duration, date: date), duration: duration, date: date,
                   displaySize: CGSize(width: 1920, height: 1080))
    }

    static func transcript(_ words: [StoryWord], duration: Double) -> StoryTranscript {
        StoryTranscript(key: "k", locale: "en-US", engine: "test", duration: duration, words: words,
                        sound: StorySoundProfile(speech: 0.6, music: 0, wind: 0, peakLevel: -12, classified: true),
                        note: .speech, created: Date(timeIntervalSince1970: 0))
    }

    static func scores(duration: Double, peakAt: Double? = nil, windows: [VideoTimeRange] = []) -> StoryVideoScores {
        let seconds = Int(duration.rounded(.up))
        let curve = (0..<seconds).map { s -> Double in
            guard let peakAt else { return 0.5 }
            return max(0.1, 1 - abs(Double(s) - peakAt) / 10)
        }
        return StoryVideoScores(curve: curve, windows: windows, tags: ["steady"])
    }

    /// A day: four videos with talk and action, an hour apart.
    static func day() -> (inputs: [StoryCandidates.Input], candidates: [StoryCandidate]) {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let specs: [(sentences: [String], duration: Double, windows: [VideoTimeRange], peak: Double)] = [
            (["Good morning everyone.", "We are starting the hike to the lake today.", "The trail is steep here."], 40,
             [VideoTimeRange(start: 25, end: 33)], 28),
            (["Look at the waterfall over there.", "It is so loud.", "The water is freezing cold."], 35,
             [VideoTimeRange(start: 20, end: 30)], 24),
            (["We made it to the lake!", "This is the best view of the whole trip.", "Time for lunch by the water."], 45,
             [VideoTimeRange(start: 30, end: 40)], 6),
            (["Heading home now.", "What a great day at the lake.", "Goodbye from the trail."], 30,
             [VideoTimeRange(start: 18, end: 26)], 20)
        ]
        var inputs: [StoryCandidates.Input] = []
        for (index, spec) in specs.enumerated() {
            let video = video(index + 1, duration: spec.duration, date: t0.addingTimeInterval(Double(index) * 3600))
            let words = words(spec.sentences, from: 1, pause: 1.6)
            inputs.append(StoryCandidates.Input(video: video, transcript: transcript(words, duration: spec.duration),
                                                scores: scores(duration: spec.duration, peakAt: spec.peak, windows: spec.windows)))
        }
        return (inputs, StoryCandidates.build(inputs))
    }
}

final class StorySentenceTests: XCTestCase {
    func testSentencesSplitAtPunctuationAndPauses() {
        let words = StoryFixtures.words(["Hello there.", "this has no stop", "and another one"], pause: 1.0)
        let sentences = StorySentences.sentences(words)
        XCTAssertEqual(sentences.map(\.text), ["Hello there.", "this has no stop", "and another one"])
        XCTAssertEqual(sentences[0].firstWord, 0)
        XCTAssertEqual(sentences[1].lastWord, 5)
    }

    func testShortPausesDoNotSplitWithoutPunctuation() {
        let words = StoryFixtures.words(["one two three", "four five"], pause: 0.2)
        XCTAssertEqual(StorySentences.sentences(words).count, 1)
    }

    func testLongSentencesSplitAtTheLongestPause() {
        var words = StoryFixtures.words([Array(repeating: "word", count: 60).joined(separator: " ")], pause: 0)
        // Open a 0.6 s pause after word 25 (below the sentence break).
        for index in 26..<words.count { words[index].start += 0.6; words[index].end += 0.6 }
        let sentences = StorySentences.sentences(words)
        XCTAssertEqual(sentences.count, 2)
        XCTAssertEqual(sentences[0].lastWord, 25)
        XCTAssertTrue(sentences.allSatisfy { $0.duration <= StorySentences.longest })
    }

    func testSafeCutNeverLandsInsideAWord() {
        let words = [StoryWord("a", 1.0, 1.5), StoryWord("b", 2.0, 2.5)]
        XCTAssertEqual(StorySentences.safeCut(1.7, words: words, preferEarlier: true), 1.7, "already in a gap")
        let earlier = StorySentences.safeCut(2.2, words: words, preferEarlier: true)
        XCTAssertLessThanOrEqual(earlier, 2.0)
        XCTAssertGreaterThanOrEqual(earlier, 1.5)
        let later = StorySentences.safeCut(2.2, words: words, preferEarlier: false)
        XCTAssertGreaterThanOrEqual(later, 2.5)
        XCTAssertTrue(StorySentences.cutsCleanly(VideoTimeRange(start: earlier, end: later), words: words))
    }

    func testSnapWidensToWholeSentencesAndPadsIntoSilenceOnly() {
        let words = StoryFixtures.words(["First sentence here.", "Second one is longer than that.", "Third."], from: 2, pause: 1.0)
        let sentences = StorySentences.sentences(words)
        // A range starting and ending mid-sentence.
        let inside = VideoTimeRange(start: sentences[1].start + 0.4, end: sentences[1].end - 0.4)
        let snapped = StorySentences.snap(inside, sentences: sentences, words: words, duration: 30)
        XCTAssertLessThanOrEqual(snapped.start, sentences[1].start)
        XCTAssertGreaterThanOrEqual(snapped.end, sentences[1].end)
        XCTAssertGreaterThan(snapped.start, sentences[0].end, "padding stops before the previous sentence")
        XCTAssertLessThan(snapped.end, sentences[2].start, "padding stops before the next sentence")
        XCTAssertTrue(StorySentences.cutsCleanly(snapped, words: words))
    }

    func testSnapStaysInsideTheVideo() {
        let words = StoryFixtures.words(["Right at the start."], from: 0.05)
        let snapped = StorySentences.snap(VideoTimeRange(start: 0.2, end: 0.5), sentences: StorySentences.sentences(words),
                                          words: words, duration: 1.4)
        XCTAssertGreaterThanOrEqual(snapped.start, 0)
        XCTAssertLessThanOrEqual(snapped.end, 1.4)
    }
}

final class StoryCandidateTests: XCTestCase {
    func testCandidatesNeverCutWordsAndActionAvoidsSpeech() {
        let (inputs, candidates) = StoryFixtures.day()
        XCTAssertFalse(candidates.isEmpty)
        let words = Dictionary(uniqueKeysWithValues: inputs.map { ($0.video.id, $0.transcript?.words ?? []) })
        for c in candidates {
            XCTAssertTrue(StorySentences.cutsCleanly(c.range, words: words[c.videoID] ?? []), "c\(c.id) cuts a word")
            XCTAssertGreaterThan(c.duration, 0)
            if c.kind == .action {
                let speech = candidates.filter { $0.kind == .speech && $0.videoID == c.videoID }
                XCTAssertFalse(speech.contains { $0.range.start < c.range.end - 0.01 && c.range.start < $0.range.end - 0.01 },
                               "action c\(c.id) overlaps speech")
            }
        }
        XCTAssertEqual(Set(candidates.map(\.videoID)), Set(inputs.map(\.video.id)), "every video offers a moment")
        XCTAssertEqual(Set(candidates.map(\.id)).count, candidates.count, "ids are unique")
        XCTAssertTrue(candidates.contains { $0.kind == .action })
    }

    func testVideoWithoutSpeechOrWindowsStillOffersItsMiddle() {
        let video = StoryFixtures.video(1, duration: 12, date: nil)
        let candidates = StoryCandidates.build([StoryCandidates.Input(video: video, transcript: nil,
                                                                      scores: StoryVideoScores(curve: [], windows: []))])
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates[0].kind, .action)
        XCTAssertEqual(candidates[0].range.duration, 6, accuracy: 0.01)
    }

    func testSubtract() {
        let pieces = StoryCandidates.subtract(VideoTimeRange(start: 0, end: 10), [VideoTimeRange(start: 3, end: 5), VideoTimeRange(start: 8, end: 12)])
        XCTAssertEqual(pieces, [VideoTimeRange(start: 0, end: 3), VideoTimeRange(start: 5, end: 8)])
    }
}

final class StoryPlannerTests: XCTestCase {
    func testValidatorRefusesBadSelections() {
        let (_, candidates) = StoryFixtures.day()
        let limits = StoryLimits(target: 60)
        let speech = candidates.filter { $0.kind == .speech }
        XCTAssertThrowsError(try StoryValidator.validate([], candidates: candidates, limits: limits)) {
            XCTAssertEqual($0 as? StoryValidationError, .empty)
        }
        XCTAssertThrowsError(try StoryValidator.validate([999], candidates: candidates, limits: limits)) {
            XCTAssertEqual($0 as? StoryValidationError, .unknownID(999))
        }
        XCTAssertThrowsError(try StoryValidator.validate([speech[0].id, speech[0].id], candidates: candidates, limits: limits)) {
            XCTAssertEqual($0 as? StoryValidationError, .duplicate(speech[0].id))
        }
        // An overlapping copy of a candidate.
        var copy = speech[0]
        copy.id = 500
        copy.range.start += 0.5
        XCTAssertThrowsError(try StoryValidator.validate([speech[0].id, 500], candidates: candidates + [copy], limits: limits)) {
            XCTAssertEqual($0 as? StoryValidationError, .overlap(speech[0].id, 500))
        }
        XCTAssertThrowsError(try StoryValidator.validate(candidates.map(\.id), candidates: candidates, limits: StoryLimits(target: 30)))
        XCTAssertThrowsError(try StoryValidator.validate([speech[0].id], candidates: candidates, limits: StoryLimits(target: 120))) {
            guard case .tooShort = $0 as? StoryValidationError else { return XCTFail("\($0)") }
        }
        let ok = try? StoryValidator.validate(speech.map(\.id), candidates: candidates, limits: limits)
        XCTAssertNotNil(ok)
    }

    func testBuiltInPlanMeetsEveryLengthTarget() throws {
        let (inputs, candidates) = StoryFixtures.day()
        let words = Dictionary(uniqueKeysWithValues: inputs.map { ($0.video.id, $0.transcript?.words ?? []) })
        let available = candidates.reduce(0) { $0 + $1.duration }
        for length in StoryLength.allCases {
            let settings = StoryPlannerSettings(target: length.seconds)
            let plan = StoryPlanner.plan(candidates, settings: settings)
            XCTAssertFalse(plan.items.isEmpty)
            XCTAssertLessThanOrEqual(plan.duration, settings.limits.maxTotal + 1e-6, "\(length)")
            XCTAssertGreaterThanOrEqual(plan.duration, min(length.seconds, available) * 0.6, "\(length)")
            XCTAssertTrue(StoryValidator.check(plan, wordsByVideo: words), "no overlaps, no mid-word cuts")
            XCTAssertNoThrow(try StoryValidator.validate(plan.items.map(\.candidateID), candidates: candidates, limits: settings.limits))
            XCTAssertEqual(plan.source, .builtIn)
        }
    }

    func testBuiltInPlanIsDeterministicAndFollowsTheArc() {
        let (_, candidates) = StoryFixtures.day()
        let settings = StoryPlannerSettings(target: 60)
        let a = StoryPlanner.plan(candidates, settings: settings)
        let b = StoryPlanner.plan(candidates.shuffled(), settings: settings)
        XCTAssertEqual(a.items.map(\.candidateID), b.items.map(\.candidateID))
        XCTAssertTrue(a.items.first?.reason.hasPrefix("Opens the story") == true)
        XCTAssertTrue(a.items.last?.reason.hasPrefix("Closes the story") == true)
        XCTAssertTrue(a.items.contains { $0.reason.hasPrefix("The high point") })
        // Opening from the first video, closing from the last.
        XCTAssertEqual(a.items.first?.videoID, "v1")
        XCTAssertEqual(a.items.last?.videoID, "v4")
        // The middle is in time order.
        let byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
        let middle = a.items.dropFirst().dropLast().compactMap { byID[$0.candidateID] }
        XCTAssertEqual(middle.map(\.id), middle.sorted(by: StoryCandidates.chronological).map(\.id))
        XCTAssertGreaterThanOrEqual(Set(a.items.map(\.videoID)).count, 3, "spread over the videos")
        XCTAssertTrue(a.summary.contains("moments from"))
    }

    func testExclusionsTalkBiasAndSpeechOnly() {
        let (_, candidates) = StoryFixtures.day()
        let first = StoryPlanner.plan(candidates, settings: StoryPlannerSettings(target: 60))
        let removed = first.items[1].candidateID
        var settings = StoryPlannerSettings(target: 60)
        settings.excluded = [removed]
        XCTAssertFalse(StoryPlanner.plan(candidates, settings: settings).items.contains { $0.candidateID == removed })
        var talk = StoryPlannerSettings(target: 60)
        talk.includeBRoll = false
        XCTAssertTrue(StoryPlanner.plan(candidates, settings: talk).items.allSatisfy { $0.kind == .speech })
        var action = StoryPlannerSettings(target: 60)
        action.talkBias = 0
        var chatty = StoryPlannerSettings(target: 60)
        chatty.talkBias = 1
        let actionCount = StoryPlanner.plan(candidates, settings: action).items.filter { $0.kind == .action }.count
        let chattyCount = StoryPlanner.plan(candidates, settings: chatty).items.filter { $0.kind == .action }.count
        XCTAssertGreaterThanOrEqual(actionCount, chattyCount)
    }

    func testNoSpeechAtAllStillMakesAnEdit() {
        let videos = (1...3).map { StoryFixtures.video($0, duration: 30, date: Date(timeIntervalSince1970: Double($0) * 1000)) }
        let inputs = videos.map { StoryCandidates.Input(video: $0, transcript: nil,
                                                        scores: StoryFixtures.scores(duration: 30, peakAt: 15, windows: [VideoTimeRange(start: 10, end: 18)])) }
        let plan = StoryPlanner.plan(StoryCandidates.build(inputs), settings: StoryPlannerSettings(target: 30))
        XCTAssertFalse(plan.items.isEmpty)
        XCTAssertTrue(plan.items.allSatisfy { $0.kind == .action })
        XCTAssertLessThanOrEqual(plan.duration, 37.5)
    }

    func testWordOverlapAnalyzer() {
        let analyzer = StoryWordOverlapAnalyzer()
        XCTAssertEqual(analyzer.keywords("The lake and the lake trail"), ["lake", "trail"])
        XCTAssertGreaterThan(analyzer.similarity("the lake is cold", "a cold lake"), analyzer.similarity("the lake is cold", "lunch time"))
    }
}

final class StoryModelPlanTests: XCTestCase {
    func testPromptIsCompact() {
        let (_, candidates) = StoryFixtures.day()
        let prompt = StoryModelPrompt.prompt(candidates, settings: StoryPlannerSettings(target: 60))
        XCTAssertTrue(prompt.contains("c1 v1 0:"))
        XCTAssertTrue(prompt.contains("about 60 seconds"))
        let many = (1...200).map { StoryCandidate(id: $0, videoID: "v1", range: VideoTimeRange(start: Double($0), end: Double($0) + 1),
                                                   kind: .action, text: "", score: Double($0) / 200) }
        XCTAssertEqual(StoryModelPrompt.shown(many).count, StoryModelPrompt.maxLines)
        XCTAssertEqual(StoryModelPrompt.shown(many).first?.id, 200 - StoryModelPrompt.maxLines + 1, "the best are kept, in time order")
    }

    func testValidModelSelectionBecomesAPlan() throws {
        let (_, candidates) = StoryFixtures.day()
        let speech = candidates.filter { $0.kind == .speech }
        let selection = StoryModelSelection(summary: "A hike to the lake", picks: speech.map { .init(id: $0.id, reason: "good line") })
        let plan = try StoryModelPrompt.plan(from: selection, candidates: candidates, settings: StoryPlannerSettings(target: 60))
        XCTAssertEqual(plan.source, .onDeviceModel)
        XCTAssertEqual(plan.items.map(\.candidateID), speech.map(\.id))
        XCTAssertEqual(plan.summary, "A hike to the lake")
    }

    func testInvalidModelSelectionsAreRefused() {
        let (_, candidates) = StoryFixtures.day()
        let settings = StoryPlannerSettings(target: 60)
        let bad = StoryModelSelection(summary: "x", picks: [.init(id: 4242, reason: "made up")])
        XCTAssertThrowsError(try StoryModelPrompt.plan(from: bad, candidates: candidates, settings: settings))
        let twice = StoryModelSelection(summary: "x", picks: [.init(id: candidates[0].id, reason: ""), .init(id: candidates[0].id, reason: "")])
        XCTAssertThrowsError(try StoryModelPrompt.plan(from: twice, candidates: candidates, settings: settings))
        var excluded = settings
        excluded.excluded = [candidates[0].id]
        let removed = StoryModelSelection(summary: "x", picks: candidates.prefix(4).map { .init(id: $0.id, reason: "") })
        XCTAssertThrowsError(try StoryModelPrompt.plan(from: removed, candidates: candidates, settings: excluded), "a removed moment may not come back")
    }

    func testOverLongModelSelectionIsShortened() throws {
        let (_, candidates) = StoryFixtures.day()
        let settings = StoryPlannerSettings(target: 30)
        let all = StoryModelSelection(summary: "everything", picks: candidates.sorted(by: StoryCandidates.chronological).map { .init(id: $0.id, reason: "") })
        let plan = try StoryModelPrompt.plan(from: all, candidates: candidates, settings: settings)
        XCTAssertLessThanOrEqual(plan.duration, settings.limits.maxTotal + 1e-6)
        XCTAssertEqual(plan.items.first?.candidateID, all.picks.first?.id, "the opening stays")
        XCTAssertEqual(plan.items.last?.candidateID, all.picks.last?.id, "the ending stays")
        XCTAssertFalse(plan.items.contains { $0.reason.isEmpty })
    }

    func testIntentMapping() {
        XCTAssertEqual(StoryModelPrompt.change(StoryModelIntent(action: "shorter", subject: "")), .shorter)
        XCTAssertEqual(StoryModelPrompt.change(StoryModelIntent(action: "startWith", subject: "Waterfall")), .startWith("waterfall"))
        XCTAssertNil(StoryModelPrompt.change(StoryModelIntent(action: "removeMentioning", subject: " ")))
        XCTAssertNil(StoryModelPrompt.change(StoryModelIntent(action: "dance", subject: "")))
    }

    func testFallbackWhenTheModelIsUnavailable() {
        XCTAssertFalse(StoryModelAvailability.unavailable("x").isAvailable)
        // On the simulator the system model is either unavailable or available; both must answer without crashing.
        _ = StoryAppleModel().availability()
    }
}

final class StoryFeedbackTests: XCTestCase {
    private func start(_ target: Double = 60) -> (StoryEditState, [StoryCandidate]) {
        let (_, candidates) = StoryFixtures.day()
        let settings = StoryPlannerSettings(target: target)
        return (StoryEditState(plan: StoryPlanner.plan(candidates, settings: settings), settings: settings), candidates)
    }

    func testShorterAndLonger() {
        let (state, candidates) = start()
        let shorter = StoryEditor.apply(.shorter, to: state, candidates: candidates)
        XCTAssertLessThan(shorter.plan.duration, state.plan.duration)
        XCTAssertEqual(shorter.plan.items.first, state.plan.items.first, "the opening stays")
        XCTAssertEqual(shorter.plan.items.last, state.plan.items.last, "the ending stays")
        let longer = StoryEditor.apply(.longer, to: shorter, candidates: candidates)
        XCTAssertGreaterThan(longer.plan.duration, shorter.plan.duration)
        XCTAssertNoThrow(try StoryValidator.validate(longer.plan.items.map(\.candidateID), candidates: candidates,
                                                     limits: StoryLimits(target: longer.settings.target)))
    }

    func testRemoveAndMove() {
        let (state, candidates) = start()
        let victim = state.plan.items[1]
        let removed = StoryEditor.apply(.remove(candidateID: victim.candidateID), to: state, candidates: candidates)
        XCTAssertFalse(removed.plan.items.contains(victim))
        XCTAssertTrue(removed.settings.excluded.contains(victim.candidateID))
        // A removed moment does not come back when the edit grows.
        let longer = StoryEditor.apply(.longer, to: removed, candidates: candidates)
        XCTAssertFalse(longer.plan.items.contains { $0.candidateID == victim.candidateID })

        let moved = StoryEditor.apply(.move(from: 0, to: 3), to: state, candidates: candidates)
        XCTAssertEqual(moved.plan.items[2], state.plan.items[0])
        XCTAssertEqual(moved.plan.items.count, state.plan.items.count)
        XCTAssertEqual(moved.plan.source, .yourEdit)
    }

    func testMoreTalkingAndMoreAction() {
        let (state, candidates) = start()
        let talk = StoryEditor.apply(.moreTalking, to: state, candidates: candidates)
        XCTAssertGreaterThan(talk.settings.talkBias, state.settings.talkBias)
        XCTAssertGreaterThanOrEqual(talk.plan.items.filter { $0.kind == .speech }.count, state.plan.items.filter { $0.kind == .speech }.count)
        let action = StoryEditor.apply(.moreAction, to: state, candidates: candidates)
        XCTAssertLessThan(action.settings.talkBias, state.settings.talkBias)
        XCTAssertGreaterThanOrEqual(action.plan.items.filter { $0.kind == .action }.count, state.plan.items.filter { $0.kind == .action }.count)
        for result in [talk, action] {
            XCTAssertEqual(Set(result.plan.items.map(\.candidateID)).count, result.plan.items.count, "no duplicates")
        }
    }

    func testDifferentOpening() {
        let (state, candidates) = start(30)
        let changed = StoryEditor.apply(.differentOpening, to: state, candidates: candidates)
        XCTAssertNotEqual(changed.plan.items.first?.candidateID, state.plan.items.first?.candidateID)
        XCTAssertTrue(changed.settings.avoidOpenings.contains(state.plan.items[0].candidateID))
        let again = StoryEditor.apply(.differentOpening, to: changed, candidates: candidates)
        XCTAssertNotEqual(again.plan.items.first?.candidateID, state.plan.items.first?.candidateID, "earlier openings are not reused")
    }

    func testRemoveMentioningAndStartWith() {
        let (state, candidates) = start(120)
        let mentioning = state.plan.items.first { $0.text.lowercased().contains("lake") }
        XCTAssertNotNil(mentioning)
        let removed = StoryEditor.apply(.removeMentioning("lake"), to: state, candidates: candidates)
        XCTAssertFalse(removed.plan.items.contains { $0.text.lowercased().contains("lake") })
        let started = StoryEditor.apply(.startWith("waterfall"), to: state, candidates: candidates)
        XCTAssertTrue(started.plan.items.first?.text.lowercased().contains("waterfall") == true)
    }

    func testKeywordRules() {
        let items = start(120).0.plan.items
        XCTAssertEqual(StoryEditor.interpret("Make it shorter please", items: items), [.shorter])
        XCTAssertEqual(StoryEditor.interpret("too short", items: items), [.longer])
        XCTAssertEqual(StoryEditor.interpret("I want more talking", items: items), [.moreTalking])
        XCTAssertEqual(StoryEditor.interpret("less talking, more action", items: items), [.moreAction])
        XCTAssertEqual(StoryEditor.interpret("try a different opening", items: items), [.differentOpening])
        XCTAssertEqual(StoryEditor.interpret("make it 30 seconds", items: items), [.setLength(.short)])
        XCTAssertEqual(StoryEditor.interpret("two minutes", items: items), [.setLength(.long)])
        XCTAssertEqual(StoryEditor.interpret("start with the waterfall", items: items), [.startWith("waterfall")])
        XCTAssertTrue(StoryEditor.interpret("remove the part about the trail", items: items).contains(.removeMentioning("trail")))
        XCTAssertEqual(StoryEditor.interpret("purple elephants", items: items), [])
        XCTAssertEqual(StoryEditor.requestedSeconds("half a minute"), 30)
        XCTAssertEqual(StoryEditor.requestedSeconds("45s"), 45)
        XCTAssertNil(StoryEditor.requestedSeconds("3 clips"))
    }

    func testVersionHistoryKeepsEverythingAndUndoGoesToTheParent() {
        let (state, candidates) = start()
        var history = StoryVersionHistory()
        history.add(state, note: "First edit")
        XCTAssertFalse(history.canUndo)
        let shorter = StoryEditor.apply(.shorter, to: state, candidates: candidates)
        history.add(shorter, note: "Shorter")
        let longer = StoryEditor.apply(.longer, to: shorter, candidates: candidates)
        history.add(longer, note: "Longer")
        XCTAssertEqual(history.current?.id, 3)
        history.undo()
        XCTAssertEqual(history.current?.id, 2)
        history.select(1)
        history.add(StoryEditor.apply(.moreAction, to: state, candidates: candidates), note: "More action")
        XCTAssertEqual(history.versions.count, 4, "nothing is lost")
        XCTAssertEqual(history.current?.parent, 1)
        history.undo()
        XCTAssertEqual(history.current?.id, 1)
        XCTAssertFalse(history.canUndo)
        history.select(99)
        XCTAssertEqual(history.current?.id, 1)
    }

    func testTasteMovesGently() {
        var taste = StoryTaste()
        for _ in 0..<20 { taste.record(.moreTalking) }
        XCTAssertLessThanOrEqual(taste.talkBias, 0.85)
        XCTAssertGreaterThan(taste.talkBias, 0.5)
        taste.recordSave(duration: 50, transition: .cut, includeBRoll: false)
        XCTAssertEqual(taste.length, .medium)
        XCTAssertEqual(taste.transition, .cut)
        let defaults = UserDefaults(suiteName: "story-taste-test")!
        taste.save(defaults)
        XCTAssertEqual(StoryTaste.load(defaults), taste)
        StoryTaste.reset(defaults)
        XCTAssertEqual(StoryTaste.load(defaults), StoryTaste())
    }
}

final class StoryAudioAndTimelineTests: XCTestCase {
    func testChunksCutInTheQuietestWindow() {
        // 130 s; loud everywhere except a quiet window at 47.5 s and at 96 s.
        var levels = Array(repeating: -20.0, count: 520)
        levels[190] = -60
        levels[384] = -60
        let chunks = StoryAudio.chunks(duration: 130, levels: levels, window: 0.25, maxChunk: 50, search: 8)
        XCTAssertEqual(chunks.first?.end ?? 0, 47.625, accuracy: 0.001)
        XCTAssertEqual(chunks.last?.end, 130)
        XCTAssertTrue(chunks.allSatisfy { $0.duration <= 50 + 1e-9 })
        for (a, b) in zip(chunks, chunks.dropFirst()) { XCTAssertEqual(a.end, b.start) }
        XCTAssertEqual(StoryAudio.chunks(duration: 20, levels: []), [VideoTimeRange(start: 0, end: 20)])
    }

    func testSoundNotes() {
        XCTAssertEqual(StorySoundProfile(speech: 0.5, music: 0.1, wind: 0, peakLevel: -10, classified: true).note, .speech)
        XCTAssertEqual(StorySoundProfile(speech: 0.05, music: 0.8, wind: 0, peakLevel: -10, classified: true).note, .musicOnly)
        XCTAssertEqual(StorySoundProfile(speech: 0.0, music: 0.0, wind: 0.7, peakLevel: -10, classified: true).note, .windy)
        XCTAssertEqual(StorySoundProfile(speech: 0.3, music: 0.0, wind: 0.6, peakLevel: -10, classified: true).note, .windy)
        XCTAssertEqual(StorySoundProfile(speech: 0.0, music: 0.1, wind: 0.0, peakLevel: -10, classified: true).note, .noSpeech)
        XCTAssertEqual(StorySoundProfile(peakLevel: -70).note, .silent)
        XCTAssertEqual(StorySoundProfile(peakLevel: -10).note, .speech, "unclassified sound is transcribed")
        XCTAssertFalse(StorySoundProfile(speech: 0.05, music: 0.8, wind: 0, peakLevel: -10, classified: true).worthTranscribing)
        let profile = StorySoundClassifier.profile(windows: [["speech": 0.9], ["music": 0.8], ["wind_noise_microphone": 0.7], ["speech": 0.2]],
                                                   levels: [-30, -12])
        XCTAssertEqual(profile.speech, 0.25)
        XCTAssertEqual(profile.music, 0.25)
        XCTAssertEqual(profile.wind, 0.25)
        XCTAssertEqual(profile.peakLevel, -12)
    }

    func testTranscriptQualityPrefersConfidentWords() {
        let good = StoryFixtures.words(["we made it to the top of the hill"], confidence: 0.9)
        let poor = StoryFixtures.words(["wee maid"], confidence: 0.3)
        XCTAssertGreaterThan(StoryTranscriber.quality(good), StoryTranscriber.quality(poor))
        XCTAssertEqual(StoryTranscriber.quality([]), 0)
    }

    func testLayoutOverlapsCrossfadesAndCutsDoNot() {
        let cut = StoryTimeline.layout([5, 3, 4], transition: .cut)
        XCTAssertEqual(cut.map { $0.start }, [0, 5, 8])
        XCTAssertEqual(StoryTimeline.total([5, 3, 4], transition: .cut), 12)
        let fade = StoryTimeline.layout([5, 3, 0.6], transition: .crossfade)
        XCTAssertEqual(fade[1].overlapBefore, 0.4, accuracy: 1e-9)
        XCTAssertEqual(fade[1].start, 4.6, accuracy: 1e-9)
        XCTAssertEqual(fade[2].overlapBefore, 0.2, accuracy: 1e-9, "never more than a third of a moment")
        XCTAssertEqual(StoryTimeline.total([5, 3, 0.6], transition: .crossfade), 8.0, accuracy: 1e-9)
    }

    func testRenderSizeKeepsTheCommonOrientationAndCapsAt4K() {
        XCTAssertEqual(StoryTimeline.renderSize([CGSize(width: 1920, height: 1080), CGSize(width: 1080, height: 1920), CGSize(width: 3840, height: 2160)]),
                       CGSize(width: 3840, height: 2160))
        XCTAssertEqual(StoryTimeline.renderSize([CGSize(width: 1080, height: 1920), CGSize(width: 1080, height: 1920), CGSize(width: 1920, height: 1080)]),
                       CGSize(width: 1080, height: 1920))
        XCTAssertEqual(StoryTimeline.renderSize([CGSize(width: 6000, height: 4000)]), CGSize(width: 3240, height: 2160))
        XCTAssertEqual(StoryTimeline.renderSize([]), CGSize(width: 1920, height: 1080))
    }

    func testFitTransformLetterboxesWithoutCropping() {
        // A portrait phone video (landscape pixels rotated 90°) in a landscape edit.
        let natural = CGSize(width: 1920, height: 1080)
        let rotate = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 1080, ty: 0)
        let render = CGSize(width: 1920, height: 1080)
        let transform = StoryTimeline.fitTransform(natural: natural, preferred: rotate, render: render)
        let rect = CGRect(origin: .zero, size: natural).applying(transform)
        XCTAssertEqual(rect.height, 1080, accuracy: 0.5)
        XCTAssertEqual(rect.width, 1080 * 1080 / 1920, accuracy: 0.5)
        XCTAssertEqual(rect.midX, 960, accuracy: 0.5, "centred")
        XCTAssertGreaterThanOrEqual(rect.minX, -0.5)
        XCTAssertLessThanOrEqual(rect.maxX, 1920.5)
        // Same orientation fills the frame.
        let same = CGRect(origin: .zero, size: CGSize(width: 1280, height: 720))
            .applying(StoryTimeline.fitTransform(natural: CGSize(width: 1280, height: 720), preferred: .identity, render: render))
        XCTAssertEqual(same.width, 1920, accuracy: 0.5)
        XCTAssertEqual(same.minY, 0, accuracy: 0.5)
    }

    func testCutListAndWording() {
        let (inputs, candidates) = StoryFixtures.day()
        let plan = StoryPlanner.plan(candidates, settings: StoryPlannerSettings(target: 30))
        let entries = zip(plan.items, StoryTimeline.layout(plan.items.map(\.duration), transition: .cut)).map {
            StoryTimelineEntry(itemID: $0.0.candidateID, start: $0.1.start, duration: $0.0.duration, overlapBefore: 0)
        }
        let text = StoryExporter.cutList(plan, videos: inputs.map(\.video), entries: entries)
        XCTAssertTrue(text.hasPrefix("Story edit: "))
        XCTAssertTrue(text.contains("1. [0:00] clip1"))
        XCTAssertEqual(StoryText.length(45), "45 s")
        XCTAssertEqual(StoryText.length(90), "1 min 30 s")
        XCTAssertEqual(StoryText.length(360), "6 min")
        XCTAssertEqual(StoryText.clock(61), "1:01")
        XCTAssertEqual(StoryText.shorten("one two three four five", limit: 12), "one two\u{2026}")
    }

    func testTranscriptStoreKeepsTextLocalAndDeletes() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("story-store-\(UUID().uuidString)")
        let store = StoryTranscriptStore(directory: folder)
        var transcript = StoryFixtures.transcript(StoryFixtures.words(["hello there"]), duration: 5)
        transcript.key = "video-1"
        store.store(transcript, locale: "en-US")
        XCTAssertEqual(store.transcript(video: "video-1", locale: "en-US")?.words.count, 2)
        XCTAssertNil(store.transcript(video: "video-1", locale: "fr-FR"))
        XCTAssertEqual(store.count, 1)
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        store.deleteAll()
        XCTAssertEqual(store.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testBestOfDayStandInScores() {
        var analysis = VideoAnalysis(duration: 60)
        analysis.samples = (0..<60).map { VideoFrameSample(time: Double($0), sharpness: $0 > 30 && $0 < 40 ? 0.9 : 0.2, meanLuma: 0.5) }
        let scores = StoryBestOfDayScorer.scores(from: analysis)
        XCTAssertFalse(scores.curve.isEmpty)
        XCTAssertTrue(scores.curve.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertFalse(scores.windows.isEmpty)
        XCTAssertTrue(scores.windows.allSatisfy { $0.start >= 0 && $0.end <= 60 })
    }
}

final class StoryPlatformTests: XCTestCase {
    /// Apple Intelligence is the main path: the Foundation Models code must be compiled in, not skipped.
    func testFoundationModelsAreCompiledIn() {
        #if canImport(FoundationModels)
        XCTAssertTrue(true)
        #else
        XCTFail("FoundationModels is not in this SDK: Story Edit would always use the built-in rules")
        #endif
    }

    func testSpeechUsageStringSaysOnDevice() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CameraTransfer/Info.plist")
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
        let text = try XCTUnwrap(plist["NSSpeechRecognitionUsageDescription"] as? String)
        XCTAssertTrue(text.contains("on this device"))
        XCTAssertTrue(text.contains("never sent to Apple"))
    }

    /// Only "Allow" lets either engine transcribe: "Don't Allow" must stop the new engine too.
    func testOnlyAllowLetsTheAppTranscribe() {
        XCTAssertTrue(StorySpeechLanguages.allows(.authorized))
        XCTAssertFalse(StorySpeechLanguages.allows(.denied))
        XCTAssertFalse(StorySpeechLanguages.allows(.restricted))
        XCTAssertFalse(StorySpeechLanguages.allows(.notDetermined))
    }

    /// The permission check comes before both engines in the transcriber, and the search screen asks
    /// before it shows anything as running.
    func testPermissionIsCheckedBeforeEitherEngineAndBeforeTheBanner() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let transcriber = try String(contentsOf: root.appendingPathComponent("CameraTransfer/Core/Story/StoryTranscriber.swift"), encoding: .utf8)
        let recognize = try XCTUnwrap(transcriber.range(of: "private func recognize(_ asset: AVAsset, duration: Double, locale: Locale, levels"))
        let body = transcriber[recognize.upperBound...]
        let check = try XCTUnwrap(body.range(of: "guard StorySpeechLanguages.isAllowed else { throw StorySpeechError.notAuthorized }"))
        let newEngine = try XCTUnwrap(body.range(of: "StoryAnalyzerEngine().transcribe"))
        let classic = try XCTUnwrap(body.range(of: "StoryClassicEngine().transcribe"))
        XCTAssertLessThan(check.lowerBound, newEngine.lowerBound)
        XCTAssertLessThan(check.lowerBound, classic.lowerBound)

        let search = try String(contentsOf: root.appendingPathComponent("CameraTransfer/UI/Story/StorySearchView.swift"), encoding: .utf8)
        let ask = try XCTUnwrap(search.range(of: "guard await StorySpeechLanguages.authorize() else"))
        let banner = try XCTUnwrap(search.range(of: "self.work.begin(title: \"Transcribing videos\""))
        XCTAssertLessThan(ask.lowerBound, banner.lowerBound)
    }
}

final class StoryFeedbackBatchTests: XCTestCase {
    private func start(_ target: Double) -> (StoryEditState, [StoryCandidate]) {
        let (_, candidates) = StoryFixtures.day()
        let settings = StoryPlannerSettings(target: target)
        return (StoryEditState(plan: StoryPlanner.plan(candidates, settings: settings), settings: settings), candidates)
    }

    func testChipsExcludeTheirOppositeAndNotesReadNaturally() {
        var draft = StoryFeedbackDraft()
        XCTAssertTrue(draft.isEmpty)
        draft.toggle(.shorter)
        draft.toggle(.longer)
        draft.toggle(.moreTalking)
        draft.toggle(.moreAction)
        XCTAssertEqual(draft.chips, [.longer, .moreAction])
        draft.toggle(.longer)
        XCTAssertEqual(draft.chips, [.moreAction])
        var note = StoryFeedbackDraft()
        note.chips = [.shorter, .differentOpening]
        note.text = "End on the part where the boat comes back."
        XCTAssertEqual(note.note(textChanges: true), "Refined: shorter, different opening, \u{201C}End on the part where the boat comes back.\u{201D}")
        var left = StoryFeedbackDraft()
        left.leaveOut = [3, 4]
        XCTAssertEqual(left.note(textChanges: false), "Refined: left out 2 moments")
        XCTAssertFalse(left.isEmpty)
    }

    func testRequestsThatCannotBeMetAreRefusedWithAReason() {
        let (state, candidates) = start(120)
        let result = StoryEditor.applyAll([.longer, .shorter], to: state, candidates: candidates)
        XCTAssertEqual(result.refused.count, 1)
        XCTAssertEqual(result.refused.first?.0, .longer)
        XCTAssertEqual(result.refused.first?.1, "Can\u{2019}t make it longer: all the strong footage is already used.")
        XCTAssertLessThan(result.state.plan.duration, state.plan.duration, "the other choice still applies")
    }

    func testReorderAndLeavingOutWholeVideos() {
        let (state, candidates) = start(60)
        let reversed = Array(state.plan.items.map(\.candidateID).reversed())
        let reordered = StoryEditor.apply(.reorder(reversed), to: state, candidates: candidates)
        XCTAssertEqual(reordered.plan.items.map(\.candidateID), reversed)
        let without = StoryEditor.apply(.setVideos(excluded: ["v2"]), to: state, candidates: candidates)
        XCTAssertFalse(without.plan.items.contains { $0.videoID == "v2" })
        XCTAssertEqual(without.settings.excludedVideos, ["v2"])
        let longer = StoryEditor.apply(.longer, to: without, candidates: candidates)
        XCTAssertFalse(longer.plan.items.contains { $0.videoID == "v2" }, "a left-out clip stays out")
        let back = StoryEditor.apply(.setVideos(excluded: []), to: without, candidates: candidates)
        XCTAssertTrue(back.plan.items.contains { $0.videoID == "v2" })
        XCTAssertNoThrow(try StoryValidator.validate(back.plan.items.map(\.candidateID), candidates: candidates,
                                                     limits: StoryLimits(target: back.settings.target)))
    }

    func testDeletingVersionsKeepsUndoWorkingAndNeverReusesNumbers() {
        let (state, candidates) = start(60)
        var history = StoryVersionHistory()
        history.add(state, note: "First edit")
        history.add(StoryEditor.apply(.shorter, to: state, candidates: candidates), note: "Shorter")
        history.add(StoryEditor.apply(.moreAction, to: state, candidates: candidates), note: "More action")
        history.delete(3)
        XCTAssertEqual(history.versions.count, 3, "the version showing cannot be deleted")
        history.delete(2)
        XCTAssertEqual(history.versions.map(\.id), [1, 3])
        XCTAssertEqual(history.current?.parent, 1)
        history.add(state, note: "Again")
        XCTAssertEqual(history.current?.id, 4)
    }
}

final class StorySearchTests: XCTestCase {
    private func transcript(_ key: String, _ sentences: [String]) -> StoryTranscript {
        var t = StoryFixtures.transcript(StoryFixtures.words(sentences, pause: 1.0), duration: 60)
        t.key = key
        return t
    }

    func testWholeWordsSimpleVariantsAndPhrases() {
        let transcripts = [
            transcript("a", ["The rocks are slippery here.", "Rockets are loud."]),
            transcript("b", ["Rock on!", "It is coming back up."]),
            transcript("c", ["Nothing to see."])
        ]
        let hits = StorySearch.search("ROCK", transcripts: transcripts)
        XCTAssertEqual(hits.map(\.key), ["a", "b"])
        XCTAssertEqual(hits[0].matches.count, 1, "rockets is another word")
        XCTAssertEqual(hits[0].matches[0].highlights, [NSRange(location: 4, length: 5)])
        XCTAssertEqual(hits[0].matches[0].time, 0.35, accuracy: 1e-9)
        XCTAssertEqual(StorySearch.search("\"coming back\"", transcripts: transcripts).first?.key, "b")
        XCTAssertTrue(StorySearch.search("\"back coming\"", transcripts: transcripts).isEmpty)
        XCTAssertTrue(StorySearch.search("rocks slippery", transcripts: transcripts).count == 1, "every word must match")
        XCTAssertTrue(StorySearch.search("   ", transcripts: transcripts).isEmpty)
        XCTAssertEqual(StorySearch.summary(hits), "2 moments in 2 videos")
        XCTAssertEqual(StorySearch.stem("boxes"), "box")
        XCTAssertEqual(StorySearch.stem("berries"), "berry")
        XCTAssertEqual(StorySearch.stem("glass"), "glass")
    }

    func testProgressWording() {
        XCTAssertEqual(StoryProgressText.amount(done: 185, total: 420), "3 min 5 s of 7 min")
        XCTAssertNil(StoryProgressText.remaining(done: 60, total: 180, elapsed: 3))
        XCTAssertEqual(StoryProgressText.remaining(done: 60, total: 180, elapsed: 30), "About 1 min left")
        XCTAssertEqual(StoryProgressText.remaining(done: 170, total: 180, elapsed: 30), "Less than a minute left")
        XCTAssertEqual(StoryEditorModel.resolution(CGSize(width: 3840, height: 2160)), "4K")
        XCTAssertEqual(StoryEditorModel.resolution(CGSize(width: 1080, height: 1920)), "1080p")
    }
}

final class StoryHandEditTests: XCTestCase {
    private func setup() -> (StoryPlan, [String: [StoryWord]], [String: Double]) {
        let (inputs, candidates) = StoryFixtures.day()
        let plan = StoryPlanner.plan(candidates, settings: StoryPlannerSettings(target: 120))
        let words = Dictionary(uniqueKeysWithValues: inputs.map { ($0.video.id, $0.transcript?.words ?? []) })
        let durations = Dictionary(uniqueKeysWithValues: inputs.map { ($0.video.id, $0.video.duration) })
        return (plan, words, durations)
    }

    func testTrimNeverEndsInsideAWordAndRespectsLimits() throws {
        let (plan, words, durations) = setup()
        let item = try XCTUnwrap(plan.items.first { $0.kind == .speech && $0.text.split(separator: " ").count >= 6 })
        let spoken = words[item.videoID] ?? []
        // Move the end into the middle of a word.
        let inside = try XCTUnwrap(spoken.first { $0.start > item.range.start + 1.5 && $0.end < item.range.end })
        let trimmed = try XCTUnwrap(StoryHandEditor.apply(.trim(id: item.candidateID, start: item.range.start, end: (inside.start + inside.end) / 2),
                                                          to: plan, words: words, durations: durations))
        let range = try XCTUnwrap(trimmed.items.first { $0.candidateID == item.candidateID }?.range)
        XCTAssertTrue(StorySentences.cutsCleanly(range, words: spoken))
        XCTAssertLessThan(range.end, item.range.end)
        XCTAssertEqual(trimmed.source, .yourEdit)
        XCTAssertFalse(trimmed.items.first { $0.candidateID == item.candidateID }!.text.isEmpty)
        // Too short.
        XCTAssertNil(StoryHandEditor.apply(.trim(id: item.candidateID, start: item.range.start, end: item.range.start + 0.3),
                                           to: plan, words: words, durations: durations))
        // Over another moment of the same video.
        if let neighbour = plan.items.first(where: { $0.videoID == item.videoID && $0.candidateID != item.candidateID && $0.range.start > item.range.end }) {
            XCTAssertNil(StoryHandEditor.apply(.trim(id: item.candidateID, start: item.range.start, end: neighbour.range.start + 1),
                                               to: plan, words: words, durations: durations))
        }
    }

    func testMoveRemoveAndRestore() throws {
        let (plan, words, durations) = setup()
        let first = plan.items[0], second = plan.items[1]
        XCTAssertNil(StoryHandEditor.apply(.move(id: first.candidateID, by: -1), to: plan, words: words, durations: durations))
        let moved = try XCTUnwrap(StoryHandEditor.apply(.move(id: first.candidateID, by: 1), to: plan, words: words, durations: durations))
        XCTAssertEqual(moved.items[0], second)
        XCTAssertEqual(moved.items[1], first)
        let removed = try XCTUnwrap(StoryHandEditor.apply(.remove(id: second.candidateID), to: plan, words: words, durations: durations))
        XCTAssertFalse(removed.items.contains(second))
        XCTAssertEqual(removed.removed.map(\.id), [second.candidateID])
        let restored = try XCTUnwrap(StoryHandEditor.apply(.restore(id: second.candidateID), to: removed, words: words, durations: durations))
        XCTAssertEqual(restored.items, plan.items)
        XCTAssertTrue(restored.removed.isEmpty)
        let single = StoryPlan(items: [first], summary: "", source: .builtIn)
        XCTAssertNil(StoryHandEditor.apply(.remove(id: first.candidateID), to: single, words: words, durations: durations), "an edit keeps one moment")
        let dragged = try XCTUnwrap(StoryHandEditor.apply(.moveTo(from: 0, to: 3), to: plan, words: words, durations: durations))
        XCTAssertEqual(dragged.items[2], first)
    }

    func testHandEditsAreCountedOnTheWorkingVersion() {
        let (plan, _, _) = setup()
        var history = StoryVersionHistory()
        history.add(StoryEditState(plan: plan, settings: StoryPlannerSettings(target: 120)), note: "First edit")
        history.updateCurrent(plan)
        history.updateCurrent(plan)
        XCTAssertEqual(history.current?.description, "First edit. Then 2 edits by hand")
        XCTAssertEqual(history.versions.count, 1, "hand edits change the working version in place")
    }

    func testSaveOptionsSizesAndSpace() {
        let options = StorySaveEstimate.options(renderSize: CGSize(width: 3840, height: 2160), duration: 52)
        XCTAssertEqual(options.map(\.label), ["4K", "1080p", "720p"])
        XCTAssertEqual(Double(options[0].bytes), 97_500_000, accuracy: 1_000_000)
        XCTAssertLessThan(options[1].bytes, options[0].bytes)
        XCTAssertLessThan(options[2].bytes, options[1].bytes)
        XCTAssertEqual(StorySaveEstimate.options(renderSize: CGSize(width: 1080, height: 1920), duration: 10).map(\.label), ["1080p", "720p"])
        XCTAssertFalse(StorySaveEstimate.fits(100_000_000, free: 80_000_000))
        XCTAssertTrue(StorySaveEstimate.fits(31_000_000, free: 41_000_000_000))
        XCTAssertTrue(StorySaveEstimate.fits(1, free: nil))
        XCTAssertEqual(StorySaveEstimate.remaining(fraction: 0.5, elapsed: 20), "About 20 s left")
        XCTAssertNil(StorySaveEstimate.remaining(fraction: 0.01, elapsed: 20))
        XCTAssertTrue(StorySaveEstimate.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)))
        XCTAssertFalse(StorySaveEstimate.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: 4)))
    }
}

final class StoryClipFinderScorerTests: XCTestCase {
    func testClipFinderHighlightsBecomeStoryWindows() {
        let analysis = ClipAnalysis(duration: 30)
        var people = ClipFacts()
        people.isPeople = true
        people.steady = true
        let suggestions = [
            ClipSuggestion(id: 1, range: VideoTimeRange(start: 18, end: 24), score: 0.8, facts: people, reason: "x"),
            ClipSuggestion(id: 2, range: VideoTimeRange(start: 2, end: 6), score: 0.6, facts: ClipFacts(), reason: "y")
        ]
        let scores = StoryClipFinderScorer.scores(analysis: analysis, suggestions: suggestions)
        XCTAssertEqual(scores.curve.count, 30)
        XCTAssertTrue(scores.curve.allSatisfy { $0 >= 0 && $0 <= 1 })
        XCTAssertEqual(scores.windows, [VideoTimeRange(start: 2, end: 6), VideoTimeRange(start: 18, end: 24)])
        XCTAssertEqual(scores.tags, ["faces", "steady"])
        XCTAssertTrue(StoryDefaultScorer.make() is StoryClipFinderScorer)
    }
}
