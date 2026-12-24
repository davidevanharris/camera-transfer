import XCTest
@testable import WeatherFrog

/// The pure parts of the speaking engine: text normalising, star scoring, rhythm likeness and the in-memory WAV.
/// Nothing here touches the microphone, the recogniser or a voice.
final class SpeechCoachTests: XCTestCase {
    private func exact(_ text: String, _ language: String) -> String {
        PronunciationScore.normalise(text, languageCode: language, leniency: .exact)
    }

    private func lenient(_ text: String, _ language: String) -> String {
        PronunciationScore.normalise(text, languageCode: language, leniency: .lenient)
    }

    private func score(_ target: String, _ heard: String, _ language: String = "es",
                       alternatives: [String] = [], confidences: [Double] = []) -> PronunciationScore.Result {
        PronunciationScore.score(target: target, heard: heard, alternatives: alternatives,
                                 confidences: confidences, languageCode: language)
    }

    // MARK: Normalising

    func testNormaliseSpanish() {
        XCTAssertEqual(exact("¡Hola, Señor Búho!", "es"), "hola señor búho")
        XCTAssertEqual(lenient("¡Hola, Señor Búho!", "es"), "hola senor buho")
        XCTAssertEqual(lenient("¿Dónde   está\nel pingüino?", "es-MX"), "donde esta el pinguino")
        XCTAssertEqual(PronunciationScore.normalise("El gato", languageCode: "es", dropLeadingArticle: true), "gato")
        // A lone article is a word in its own right and is kept.
        XCTAssertEqual(PronunciationScore.normalise("El", languageCode: "es", dropLeadingArticle: true), "el")
    }

    func testNormalisePortuguese() {
        XCTAssertEqual(exact("Coração, pão e maçã.", "pt"), "coração pão e maçã")
        XCTAssertEqual(lenient("Coração, pão e maçã.", "pt"), "coracao pao e maca")
        XCTAssertEqual(PronunciationScore.normalise("A onça-pintada", languageCode: "pt-BR", dropLeadingArticle: true), "onca pintada")
    }

    func testNormaliseFrench() {
        XCTAssertEqual(exact("L'oiseau, s’il vous plaît ?", "fr"), "l oiseau s il vous plaît")
        XCTAssertEqual(lenient("L'oiseau, s’il vous plaît ?", "fr"), "l oiseau s il vous plait")
        XCTAssertEqual(PronunciationScore.normalise("L'éléphant", languageCode: "fr", dropLeadingArticle: true), "elephant")
        XCTAssertEqual(lenient("Ça va, la grenouille ?", "fr"), "ca va la grenouille")
    }

    func testNormaliseItalian() {
        XCTAssertEqual(exact("Perché? È così!", "it"), "perché è così")
        XCTAssertEqual(lenient("Perché? È così!", "it"), "perche e cosi")
        XCTAssertEqual(PronunciationScore.normalise("Gli uccelli", languageCode: "it", dropLeadingArticle: true), "uccelli")
    }

    func testNormaliseRussianStressMarks() {
        // соба́ка written with a combining stress mark (U+0301), as lesson text often is.
        XCTAssertEqual(exact("Соба\u{0301}ка!", "ru"), "собака")
        XCTAssertEqual(exact("ко\u{0301}шка — э\u{0301}то", "ru"), "кошка это")
        // ё is kept in the exact form and folded to е only when lenient; й is never folded to и.
        XCTAssertEqual(exact("Ёж", "ru"), "ёж")
        XCTAssertEqual(lenient("Ёж", "ru"), "еж")
        XCTAssertEqual(lenient("Мой зайчик", "ru"), "мой зайчик")
        XCTAssertEqual(PronunciationScore.normalise("Лягушка", languageCode: "ru", dropLeadingArticle: true), "лягушка")
    }

    func testNormaliseHebrewNikud() {
        // כֶּלֶב (dog) with dagesh and segol points; חָתוּל (cat) with qamats and shuruk.
        XCTAssertEqual(exact("כ\u{05BC}\u{05B6}ל\u{05B6}ב", "he"), "כלב")
        XCTAssertEqual(lenient("ח\u{05B8}תו\u{05BC}ל!", "he"), "חתול")
        // The maqaf joins words like a hyphen.
        XCTAssertEqual(exact("בית\u{05BE}ספר", "he"), "בית ספר")
        XCTAssertEqual(PronunciationScore.baseLanguageCode("iw-IL"), "he")
    }

    func testNormaliseBelizeKriol() {
        XCTAssertEqual(exact("Weh di gaan an?", "bzj"), "weh di gaan an")
        XCTAssertEqual(PronunciationScore.normalise("Di frag", languageCode: "bzj", dropLeadingArticle: true), "frag")
    }

    func testLanguageMaps() {
        XCTAssertEqual(PronunciationScore.recognitionLocales(for: "es"), ["es-MX", "es-US", "es-ES"])
        XCTAssertEqual(PronunciationScore.recognitionLocales(for: "pt"), ["pt-BR"])
        XCTAssertEqual(PronunciationScore.recognitionLocales(for: "fr"), ["fr-FR", "fr-CA"])
        XCTAssertEqual(PronunciationScore.recognitionLocales(for: "it"), ["it-IT"])
        XCTAssertEqual(PronunciationScore.recognitionLocales(for: "ru"), ["ru-RU"])
        XCTAssertEqual(PronunciationScore.recognitionLocales(for: "he"), ["he-IL"])
        XCTAssertEqual(PronunciationScore.recognitionLocales(for: "bzj"), [])
        XCTAssertEqual(PronunciationScore.voiceCandidates(for: "bzj"), [])
        XCTAssertEqual(PronunciationScore.voiceCandidates(for: "es").first, "es-MX")
        XCTAssertTrue(PronunciationScore.isRightToLeft("he"))
        XCTAssertFalse(PronunciationScore.isRightToLeft("ru"))
    }

    // MARK: Distance

    func testEditDistanceAndSimilarity() {
        XCTAssertEqual(PronunciationScore.editDistance(Array("gato"), Array("gato")), 0)
        XCTAssertEqual(PronunciationScore.editDistance(Array("gato"), Array("pato")), 1)
        XCTAssertEqual(PronunciationScore.editDistance(Array("gato"), Array("")), 4)
        XCTAssertEqual(PronunciationScore.editDistance(["el", "gato"], ["el", "pato", "negro"]), 2)
        XCTAssertEqual(PronunciationScore.similarity("gato", "gato"), 1, accuracy: 0.0001)
        XCTAssertEqual(PronunciationScore.similarity("gato", "pato"), 0.75, accuracy: 0.0001)
        XCTAssertEqual(PronunciationScore.similarity("", ""), 1, accuracy: 0.0001)
        XCTAssertEqual(PronunciationScore.similarity("gato", ""), 0, accuracy: 0.0001)
    }

    // MARK: Scoring

    func testExactMatchIsThreeStars() {
        let result = score("gato", "Gato.")
        XCTAssertEqual(result.stars, 3)
        XCTAssertEqual(result.hint, .great)
        XCTAssertEqual(result.matchedWords, [true])
        XCTAssertEqual(result.wordsToPractise, [])
        XCTAssertEqual(result.hint.kindWords, "Great!")
    }

    func testAccentOnlyDifferenceIsThreeStars() {
        XCTAssertEqual(score("búho", "buho").stars, 3)
        XCTAssertEqual(score("el pingüino", "El pinguino").stars, 3)
        XCTAssertEqual(score("maçã", "maca", "pt").stars, 3)
        XCTAssertEqual(score("l'éléphant", "l'elephant", "fr").stars, 3)
        // Lesson text with stress marks or nikud against the recogniser's plain spelling.
        XCTAssertEqual(score("соба\u{0301}ка", "собака", "ru").stars, 3)
        XCTAssertEqual(score("ёж", "еж", "ru").stars, 3)
        XCTAssertEqual(score("כ\u{05BC}\u{05B6}ל\u{05B6}ב", "כלב", "he").stars, 3)
    }

    func testOneLetterSlipIsTwoStars() {
        let result = score("gato", "pato")
        XCTAssertEqual(result.stars, 2)
        XCTAssertEqual(result.hint, .soClose)
        XCTAssertEqual(result.matchedWords, [false])
        XCTAssertEqual(result.closestHeard, "pato")
        XCTAssertEqual(score("собака", "сабака", "ru").stars, 2)
    }

    func testDifferentWordIsOneStar() {
        let result = score("gato", "perro")
        XCTAssertEqual(result.stars, 1)
        XCTAssertEqual(result.hint, .tryOnceMore)
        XCTAssertEqual(result.matchedWords, [false])
        XCTAssertTrue(result.heardSomething)
    }

    func testEmptyHeardIsOneStarAndTryOnceMore() {
        for heard in ["", "   ", "?!"] {
            let result = score("el gato", heard)
            XCTAssertEqual(result.stars, 1)
            XCTAssertEqual(result.hint, .tryOnceMore)
            XCTAssertEqual(result.hint.kindWords, "Let's try once more")
            XCTAssertEqual(result.matchedWords, [false, false])
            XCTAssertEqual(result.closestHeard, "")
            XCTAssertFalse(result.heardSomething)
        }
    }

    func testStarsAreNeverZero() {
        let tries = ["", "x", "perro", "el gato", "gato", "zzzzzzzzzzzzzzzzzzzz", "el", "9"]
        for heard in tries {
            XCTAssertTrue((1...3).contains(score("el gato", heard).stars), heard)
        }
    }

    func testMultiWordPartialMatchMarksTheRightWords() {
        let middle = score("el gato negro", "el pato negro")
        XCTAssertEqual(middle.stars, 2)
        XCTAssertEqual(middle.targetWords, ["el", "gato", "negro"])
        XCTAssertEqual(middle.matchedWords, [true, false, true])
        XCTAssertEqual(middle.wordsToPractise, ["gato"])
        XCTAssertTrue(middle.hasWordsToPractise)

        // A word left out: the others still line up.
        let missing = score("la rana verde salta", "la rana salta")
        XCTAssertEqual(missing.matchedWords, [true, true, false, true])
        XCTAssertEqual(missing.wordsToPractise, ["verde"])
        XCTAssertEqual(missing.stars, 2)

        // An extra word heard: nothing in the target is blamed for it.
        let extra = score("buenos días", "muy buenos días")
        XCTAssertEqual(extra.matchedWords, [true, true])
        XCTAssertEqual(extra.stars, 2)

        // Words to practise are given as written, punctuation off, accents on.
        let written = score("¡Buenos días, búho!", "buenos dias gato")
        XCTAssertEqual(written.targetWords, ["Buenos", "días", "búho"])
        XCTAssertEqual(written.wordsToPractise, ["búho"])
    }

    func testMissingArticleIsForgiven() {
        XCTAssertEqual(score("el gato", "gato").stars, 3)
        XCTAssertEqual(score("gato", "el gato").stars, 3)
        XCTAssertEqual(score("l'oiseau", "oiseau", "fr").stars, 3)
        // The wrong article is a near miss, with the article picked out.
        let wrong = score("la casa", "una casa")
        XCTAssertEqual(wrong.stars, 2)
        XCTAssertEqual(wrong.wordsToPractise, ["la"])
    }

    func testJoinedOrSplitWordsStillMatch() {
        XCTAssertEqual(score("buenos días", "buenosdías").stars, 3)
        XCTAssertEqual(score("mariposa", "mari posa").stars, 3)
    }

    func testAlternativesRescueAMatch() {
        XCTAssertEqual(score("perro", "pero").stars, 2)
        let rescued = score("perro", "pero", alternatives: ["cero", "Perro"])
        XCTAssertEqual(rescued.stars, 3)
        XCTAssertEqual(rescued.closestHeard, "Perro")
        XCTAssertEqual(rescued.matchedWords, [true])
        // Alternatives also rescue an empty best transcription.
        XCTAssertEqual(score("perro", "", alternatives: ["perro"]).stars, 3)
    }

    func testConfidenceOnlyChoosesBetweenTwoAndThreeStars() {
        XCTAssertEqual(score("gato", "gato", confidences: [0.9]).stars, 3)
        XCTAssertEqual(score("gato", "gato", confidences: [0.05]).stars, 2)
        XCTAssertEqual(score("gato", "gato", confidences: [0.05]).matchedWords, [true])
        // Zero means the recogniser gave no confidence, not that it was unsure.
        XCTAssertEqual(score("gato", "gato", confidences: [0, 0]).stars, 3)
        // High confidence never lifts a near miss or a different word.
        XCTAssertEqual(score("gato", "pato", confidences: [0.99]).stars, 2)
        XCTAssertEqual(score("gato", "perro", confidences: [0.99]).stars, 1)
        // Low confidence never drops below the stars the words earned.
        XCTAssertEqual(score("gato", "pato", confidences: [0.01]).stars, 2)
        XCTAssertEqual(score("gato", "perro", confidences: [0.01]).stars, 1)
    }

    // MARK: Rhythm likeness

    private func bumps(_ count: Int, width: Int = 10) -> [Float] {
        var values: [Float] = []
        for _ in 0..<count {
            for step in 0..<width {
                values.append(Float(sin(Double(step) / Double(width - 1) * Double.pi)))
            }
        }
        return values
    }

    func testRhythmLikenessIsOneForIdentical() {
        let envelope = bumps(3)
        XCTAssertEqual(PronunciationScore.rhythmLikeness(model: envelope, child: envelope), 1, accuracy: 0.000_001)
        // Louder or quieter, and with silence either side, is still the same rhythm.
        let quiet = [Float](repeating: 0, count: 7) + envelope.map { $0 * 0.2 } + [Float](repeating: 0, count: 12)
        XCTAssertEqual(PronunciationScore.rhythmLikeness(model: envelope, child: quiet), 1, accuracy: 0.05)
    }

    func testRhythmLikenessIsLowerForVeryDifferent() {
        let oneBeat = bumps(1)
        let fiveBeats = bumps(5, width: 14)
        let different = PronunciationScore.rhythmLikeness(model: oneBeat, child: fiveBeats)
        XCTAssertLessThan(different, 0.7)
        XCTAssertGreaterThanOrEqual(different, 0)
        // The same three beats said a little slower stay closer than a different number of beats.
        let slower = PronunciationScore.rhythmLikeness(model: bumps(3), child: bumps(3, width: 13))
        XCTAssertGreaterThan(slower, different)
        XCTAssertGreaterThan(slower, 0.8)
        // It does not matter which way round they are given.
        XCTAssertEqual(different, PronunciationScore.rhythmLikeness(model: fiveBeats, child: oneBeat), accuracy: 0.000_001)
    }

    func testRhythmLikenessHandlesEmptyAndSilentInput() {
        let envelope = bumps(2)
        XCTAssertEqual(PronunciationScore.rhythmLikeness(model: [], child: envelope), 0)
        XCTAssertEqual(PronunciationScore.rhythmLikeness(model: envelope, child: []), 0)
        XCTAssertEqual(PronunciationScore.rhythmLikeness(model: [], child: []), 0)
        XCTAssertEqual(PronunciationScore.rhythmLikeness(model: envelope, child: [0, 0, 0, 0]), 0)
        // One single value on each side does not crash and is a sensible number.
        let single = PronunciationScore.rhythmLikeness(model: [0.4], child: [0.9])
        XCTAssertTrue((0...1).contains(single))
    }

    func testBeatCountAndLoudnessEnvelope() {
        XCTAssertEqual(PronunciationScore.beatCount(bumps(1)), 1)
        XCTAssertEqual(PronunciationScore.beatCount(bumps(3)), 3)
        XCTAssertEqual(PronunciationScore.beatCount([]), 0)
        XCTAssertEqual(PronunciationScore.beatCount([0, 0, 0]), 0)

        // 100 samples a second in 0.1 second windows: ten samples a window.
        let loud = [Float](repeating: 0.5, count: 10), silent = [Float](repeating: 0, count: 10)
        let envelope = PronunciationScore.loudnessEnvelope(samples: loud + silent + loud, sampleRate: 100, windowSeconds: 0.1)
        XCTAssertEqual(envelope.count, 3)
        XCTAssertEqual(envelope[0], 0.5, accuracy: 0.0001)
        XCTAssertEqual(envelope[1], 0, accuracy: 0.0001)
        XCTAssertEqual(envelope[2], 0.5, accuracy: 0.0001)
        XCTAssertEqual(PronunciationScore.loudnessEnvelope(samples: [], sampleRate: 100), [])
    }

    // MARK: The in-memory recording

    func testWavDataHasAValidHeader() {
        let samples: [Float] = [0, 0.5, -0.5, 1, -1]
        let data = SpeechCoach.wavData(samples: samples, sampleRate: 16_000, makeLouder: false)
        XCTAssertEqual(data.count, 44 + samples.count * 2)
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: data[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(String(decoding: data[36..<40], as: UTF8.self), "data")
        // Sample rate, little-endian, at byte 24: 16000 = 0x3E80.
        XCTAssertEqual(Array(data[24..<28]), [0x80, 0x3E, 0x00, 0x00])
        // The second sample, 0.5, is 16383 = 0x3FFF.
        XCTAssertEqual(Array(data[46..<48]), [0xFF, 0x3F])
        XCTAssertEqual(SpeechCoach.wavData(samples: [], sampleRate: 16_000).count, 44)
    }
}
