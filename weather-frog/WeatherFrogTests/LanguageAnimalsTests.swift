import XCTest
@testable import WeatherFrog

final class LanguageAnimalsTests: XCTestCase {
    /// A small language file in the shape of WeatherFrog/Animals/lang-<code>.json.
    private let sample = """
    {
      "version": 1,
      "language": { "code": "ru", "en": "Russian", "own": "Русский", "dir": "ltr", "voices": ["ru-RU", "ru"] },
      "about": "A field the app does not know is ignored.",
      "animals": {
        "golden": { "t": "золота́я лягу́шка", "tr": "zolotaya lyagushka", "en": "the golden frog", "kind": "лягушка", "say": "za-la-TA-ya" },
        "broken": 7
      },
      "groups": [
        { "id": "weather", "en": "Weather", "t": "Пого́да", "tr": "Pogoda", "say": "po-GO-da" },
        { "id": "empty", "en": "Nothing in it", "t": "Ничего" }
      ],
      "words": [
        { "id": "sun", "group": "weather", "t": "со́лнце", "tr": "solntse", "en": "the sun", "say": "SON-tse", "icon": "wx:sun" },
        { "id": "moon", "group": "weather", "t": "луна́", "tr": "luna", "en": "the moon", "say": "lu-NA", "icon": null },
        { "id": "rain", "group": "weather", "t": "дождь", "tr": "dozhd", "en": "the rain", "icon": 12 },
        { "id": "tree", "group": "nature", "t": "де́рево", "en": "the tree" },
        "not a word",
        { "id": "", "t": "без имени", "en": "no id" }
      ],
      "moods": {
        "sunny": { "t": "Со́лнечно.", "tr": "Solnechno.", "en": "It is sunny." },
        "clear-night": { "t": "Я́сная ночь.", "en": "The night is clear." },
        "hot": "not a sentence"
      },
      "phrases": [
        { "id": "wears", "t": "{animal} но́сит {clothes}.", "en": "{animal} is wearing {clothes}." },
        { "id": "almost", "t": "Почти! Это {word}.", "en": "Almost! It is {word}." },
        { "id": "yes", "t": "Молодец!", "en": "Well done!" }
      ]
    }
    """

    private func samplePack() throws -> LanguagePack {
        try XCTUnwrap(LanguagePack.decode(Data(sample.utf8), code: "ru"))
    }

    /// Words for the game, each with its own picture (the game shows pictures alone, so a word without one sits out).
    private func words(_ count: Int) -> [LanguageWord] {
        (0..<count).map { LanguageWord(id: "w\($0)", group: "g", t: "palabra \($0)", en: "word \($0)", icon: "dots:\($0 + 1)") }
    }

    // MARK: Reading the files

    func testDecodesASample() throws {
        let pack = try samplePack()
        XCTAssertEqual(pack.code, "ru")
        XCTAssertEqual(pack.language.en, "Russian")
        XCTAssertEqual(pack.language.own, "Русский")
        XCTAssertEqual(pack.language.voices, ["ru-RU", "ru"])
        XCTAssertEqual(pack.animals["golden"]?.t, "золота́я лягу́шка")
        XCTAssertEqual(pack.animals["golden"]?.tr, "zolotaya lyagushka")
        XCTAssertEqual(pack.animals["golden"]?.en, "the golden frog")
        XCTAssertEqual(pack.animals["golden"]?.say, "za-la-TA-ya")
        XCTAssertEqual(pack.word(id: "sun")?.t, "со́лнце")
        XCTAssertEqual(pack.word(id: "sun")?.tr, "solntse")
        XCTAssertEqual(pack.word(id: "sun")?.icon, "wx:sun")
        XCTAssertEqual(pack.groups.first?.say, "po-GO-da")
        XCTAssertEqual(pack.phrase(id: "yes")?.t, "Молодец!")
    }

    func testOneBadEntryDoesNotLoseTheRest() throws {
        let pack = try samplePack()
        // The animal that is a number, the word that is a string and the word with no id are dropped.
        XCTAssertEqual(Array(pack.animals.keys), ["golden"])
        XCTAssertEqual(pack.words.map(\.id), ["sun", "moon", "rain", "tree"])
        // A null icon, a number for an icon and a missing field all read as empty text.
        XCTAssertEqual(pack.word(id: "moon")?.icon, "")
        XCTAssertEqual(pack.word(id: "rain")?.icon, "")
        XCTAssertEqual(pack.word(id: "rain")?.say, "")
        XCTAssertEqual(pack.word(id: "tree")?.tr, "")
        XCTAssertNil(pack.moods["hot"])
    }

    func testBadInputGivesNoPackAndNeverCrashes() {
        XCTAssertNil(LanguagePack.decode(Data(), code: "es"))
        XCTAssertNil(LanguagePack.decode(Data("not json".utf8), code: "es"))
        XCTAssertNil(LanguagePack.decode(Data("[1, 2, 3]".utf8), code: "es"))
        XCTAssertNil(LanguagePack.decode(Data("\"words\"".utf8), code: "es"))
        // Valid JSON with nothing to show is not offered either.
        XCTAssertNil(LanguagePack.decode(Data("{}".utf8), code: "es"))
        XCTAssertNil(LanguagePack.decode(Data(#"{"words": "many", "animals": [], "moods": 3}"#.utf8), code: "es"))
    }

    func testAFileWithoutLanguageDetailsUsesItsFileName() throws {
        let json = #"{"words": [{"id": "sun", "t": "שמש", "tr": "shemesh", "en": "the sun"}]}"#
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json.utf8), code: "he"))
        XCTAssertEqual(pack.code, "he")
        XCTAssertEqual(pack.language.en, "Hebrew")
        XCTAssertTrue(pack.isRightToLeft)
        // With no code in the file and none from the file name, there is no language to offer.
        XCTAssertNil(LanguagePack.decode(Data(json.utf8)))
    }

    func testIndexLists() {
        XCTAssertEqual(LanguageLibrary.decodeIndex(Data(#"{"languages": ["es", "pt", 4, "es", " he ", "../x", ""]}"#.utf8)),
                       ["es", "pt", "he"])
        XCTAssertEqual(LanguageLibrary.decodeIndex(Data("nonsense".utf8)), [])
        XCTAssertEqual(LanguageLibrary.decodeIndex(Data("{}".utf8)), [])
    }

    func testChoosingAPack() throws {
        let russian = try samplePack()
        let spanish = LanguagePack(language: LanguageInfo(code: "es"), words: words(3))
        XCTAssertNil(LanguageLibrary.pack(code: "es", in: []))
        XCTAssertEqual(LanguageLibrary.pack(code: "ru", in: [spanish, russian])?.code, "ru")
        // Nothing saved, or a language that has gone: Spanish when it is there, otherwise the first.
        XCTAssertEqual(LanguageLibrary.pack(code: nil, in: [russian, spanish])?.code, "es")
        XCTAssertEqual(LanguageLibrary.pack(code: "xx", in: [russian, spanish])?.code, "es")
        XCTAssertEqual(LanguageLibrary.pack(code: nil, in: [russian])?.code, "ru")
    }

    /// Every language file that is in the app can be read, and has what each part of the screen needs.
    func testBundledLanguageFiles() {
        for pack in LanguageLibrary.packs {
            XCTAssertFalse(pack.language.en.isEmpty, pack.code)
            XCTAssertFalse(pack.language.own.isEmpty, pack.code)
            XCTAssertFalse(pack.words.isEmpty, pack.code)
            XCTAssertFalse(pack.wordGroups.isEmpty, pack.code)
            XCTAssertNotNil(LanguagePack.matchQuestion(from: pack.words, seed: 1), pack.code)
            for mood in FrogMood.allCases {
                XCTAssertNotNil(pack.moodSentence(mood.rawValue), "\(pack.code) \(mood.rawValue)")
            }
        }
        XCTAssertEqual(Set(LanguageLibrary.packs.map(\.code)).count, LanguageLibrary.packs.count)
    }

    // MARK: Direction and voices

    func testRightToLeftComesFromDir() {
        XCTAssertTrue(LanguagePack(language: LanguageInfo(code: "he", dir: "rtl")).isRightToLeft)
        XCTAssertTrue(LanguagePack(language: LanguageInfo(code: "zz", dir: "RTL")).isRightToLeft)
        XCTAssertFalse(LanguagePack(language: LanguageInfo(code: "es", dir: "ltr")).isRightToLeft)
        // The file's word wins over the code; with no word, Hebrew is still right to left.
        XCTAssertFalse(LanguagePack(language: LanguageInfo(code: "he", dir: "ltr")).isRightToLeft)
        XCTAssertTrue(LanguagePack(language: LanguageInfo(code: "he")).isRightToLeft)
        XCTAssertFalse(LanguagePack(language: LanguageInfo(code: "ru")).isRightToLeft)
    }

    /// One language, one voice: the choice does not depend on the order the device lists its voices in.
    func testTheSameVoiceIsPickedWhateverTheOrder() {
        let voices: [(id: String, quality: Int)] = [("voice.b", 1), ("voice.a", 1), ("voice.usual", 1), ("voice.eloquence.x", 2)]
        XCTAssertEqual(SpeechCoach.pickVoice(voices, usual: "voice.usual"), "voice.usual")
        XCTAssertEqual(SpeechCoach.pickVoice(voices.reversed(), usual: "voice.usual"), "voice.usual")
        XCTAssertEqual(SpeechCoach.pickVoice(voices, usual: nil), "voice.a")
        XCTAssertEqual(SpeechCoach.pickVoice(voices + [("voice.better", 2)], usual: "voice.usual"), "voice.better")
        XCTAssertNil(SpeechCoach.pickVoice([], usual: nil))
    }

    func testVoiceChoiceFollowsTheFilesOrder() {
        let spanish = ["es-MX", "es-US", "es"]
        XCTAssertEqual(LanguagePack.voiceCode(preferred: spanish, languageCode: "es", available: ["en-US", "es-ES", "es-US", "es-MX"]), "es-MX")
        XCTAssertEqual(LanguagePack.voiceCode(preferred: spanish, languageCode: "es", available: ["en-US", "es-ES", "es-US"]), "es-US")
        // "es" alone stands for any Spanish voice.
        XCTAssertEqual(LanguagePack.voiceCode(preferred: spanish, languageCode: "es", available: ["en-US", "es-ES"]), "es-ES")
        XCTAssertNil(LanguagePack.voiceCode(preferred: spanish, languageCode: "es", available: ["en-US", "fr-FR"]))
        // A code with a region is not stretched to another region, but the language itself is a last resort.
        XCTAssertEqual(LanguagePack.voiceCode(preferred: ["pt-BR"], languageCode: "pt", available: ["pt-PT"]), "pt-PT")
        XCTAssertEqual(LanguagePack.voiceCode(preferred: ["pt-BR"], languageCode: "pt", available: ["pt-PT", "pt_br"]), "pt_br")
        // Belize Kriol has no voice: the speaker is hidden.
        XCTAssertNil(LanguagePack.voiceCode(preferred: [], languageCode: "bzj", available: ["en-US", "es-MX", "he-IL"]))
        XCTAssertNil(LanguagePack.voiceCode(preferred: ["es-MX"], languageCode: "es", available: []))
        XCTAssertEqual(LanguagePack(language: LanguageInfo(code: "he", voices: ["he-IL"])).voiceCode(available: ["en-US", "he-IL"]), "he-IL")
    }

    func testTextForTheVoiceDropsStressMarksOnly() {
        XCTAssertEqual(LanguagePack.speakable("со\u{0301}лнце"), "солнце")
        // An accent that belongs to its letter stays, however it was typed.
        XCTAssertEqual(LanguagePack.speakable("est\u{00E1}"), "est\u{00E1}")
        XCTAssertEqual(LanguagePack.speakable("esta\u{0301}"), "est\u{00E1}")
        XCTAssertEqual(LanguagePack.speakable("el sol"), "el sol")
    }

    func testTextCarriesItsLanguageForVoiceOver() {
        XCTAssertEqual(LanguagePack.attributed("el sol", code: "es").languageIdentifier, "es")
        XCTAssertEqual(String(LanguagePack.attributed("el sol", code: "es").characters), "el sol")
    }

    // MARK: Today

    func testMoodSentenceLookup() throws {
        let pack = try samplePack()
        XCTAssertEqual(pack.moodSentence("sunny")?.t, "Со́лнечно.")
        // The file may spell a mood id another way.
        XCTAssertEqual(pack.moodSentence("clearNight")?.en, "The night is clear.")
        XCTAssertEqual(LanguagePack.moodKeys("clearNight"), ["clearNight", "clearnight", "clear-night", "clear_night", "night"])
        // A mood the file does not have gives no sentence in the language, and plain English instead.
        XCTAssertNil(pack.moodSentence("windy"))
        XCTAssertNil(pack.moodLine("windy").sentence)
        XCTAssertEqual(pack.moodLine("windy").en, "It is windy.")
        XCTAssertEqual(pack.moodLine("hot").en, "It is hot.")
        XCTAssertEqual(pack.moodLine("sunny").sentence?.tr, "Solnechno.")
        XCTAssertEqual(pack.moodLine("sunny").en, "It is sunny.")
        // Every mood the app has gets some English.
        for mood in FrogMood.allCases {
            XCTAssertNotEqual(LanguagePack.englishMood(mood.rawValue), LanguagePack.englishMood("no such mood"), mood.rawValue)
        }
    }

    func testPhrasesAreFilledIn() {
        XCTAssertEqual(LanguagePack.fill("{animal} lleva {clothes}.", values: ["animal": "la rana dorada", "clothes": "un sombrero"]),
                       "La rana dorada lleva un sombrero.")
        // A gap left open means the sentence is not shown.
        XCTAssertNil(LanguagePack.fill("{animal} lleva {clothes}.", values: ["animal": "la rana dorada"]))
        XCTAssertNil(LanguagePack.fill("{animal} lleva {clothes}.", values: ["animal": "la rana dorada", "clothes": ""]))
        XCTAssertEqual(LanguagePack.fill("¡Muy bien!", values: [:]), "¡Muy bien!")
    }

    func testAnimalSentenceForTheWeather() {
        let pack = LanguagePack(
            language: LanguageInfo(code: "es"),
            words: [LanguageWord(id: "scarf", group: "clothes", t: "una bufanda", en: "a scarf"),
                    LanguageWord(id: "hops", group: "actions", t: "salta", en: "hops")],
            phrases: [LanguageSentence(id: "wears", t: "{animal} lleva {clothes}.", en: "{animal} is wearing {clothes}."),
                      LanguageSentence(id: "does", t: "{animal} {action}.", en: "{animal} {action}."),
                      LanguageSentence(id: "here", t: "{animal} está aquí.", en: "{animal} is here.")])
        let frog = Animal(id: "golden", common: "Golden frog", move: "hop")
        let name = LanguageAnimalName(t: "la rana dorada", en: "the golden frog")
        // In the cold the animals wear a scarf.
        XCTAssertEqual(LanguageTodaySection.phrase(for: frog, name: name, mood: .cold, pack: pack)?.t, "La rana dorada lleva una bufanda.")
        XCTAssertEqual(LanguageTodaySection.phrase(for: frog, name: name, mood: .cold, pack: pack)?.en, "The golden frog is wearing a scarf.")
        // No sun hat word in this pack, and nothing is worn on a cloudy day: say how it moves.
        XCTAssertEqual(LanguageTodaySection.phrase(for: frog, name: name, mood: .sunny, pack: pack)?.t, "La rana dorada salta.")
        XCTAssertEqual(LanguageTodaySection.phrase(for: frog, name: name, mood: .cloudy, pack: pack)?.t, "La rana dorada salta.")
        // A way of moving with no word falls back to "is here".
        let walker = Animal(id: "panda", common: "Panda", move: "walk")
        XCTAssertEqual(LanguageTodaySection.phrase(for: walker, name: name, mood: nil, pack: pack)?.t, "La rana dorada está aquí.")
        XCTAssertNil(LanguageTodaySection.phrase(for: walker, name: name, mood: nil, pack: LanguagePack(language: LanguageInfo(code: "es"))))
    }

    /// Hebrew: an action word beside a feminine animal takes its feminine form; clothes and masculine animals do not change.
    func testFeminineAnimalsTakeTheFeminineActionWord() throws {
        let json = #"""
        {
          "about": "A note for editors.",
          "language": { "code": "he", "en": "Hebrew", "own": "עברית", "dir": "rtl", "voices": ["he-IL", "he"] },
          "animals": {
            "frog": { "t": "צפרדע", "tr": "tsfardea", "en": "the frog", "g": "f" },
            "bat": { "t": "עטלף", "tr": "atalef", "en": "the bat", "g": "m" },
            "plain": { "t": "חיה", "en": "the animal" }
          },
          "words": [
            { "id": "hops", "group": "actions", "t": "קופץ", "tr": "kofets", "say": "ko-FETS", "tf": "קופצת", "trf": "kofetset", "sayf": "ko-FE-tset", "en": "hops" },
            { "id": "scarf", "group": "clothes", "t": "צעיף", "tr": "tsaif", "en": "a scarf", "sure": false }
          ],
          "phrases": [
            { "id": "wears", "t": "{animal} עם {clothes}.", "tr": "{animal} im {clothes}.", "en": "{animal} is wearing {clothes}." },
            { "id": "does", "t": "{animal} {action}.", "tr": "{animal} {action}.", "en": "{animal} {action}." }
          ]
        }
        """#
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json.utf8), code: "he"))
        XCTAssertEqual(pack.about, "A note for editors.")
        let frog = try XCTUnwrap(pack.animals["frog"])
        let bat = try XCTUnwrap(pack.animals["bat"])
        let plain = try XCTUnwrap(pack.animals["plain"])
        XCTAssertEqual(frog.g, "f")
        XCTAssertEqual(plain.g, "")
        let hops = try XCTUnwrap(pack.word(id: "hops"))
        XCTAssertEqual(hops.tf, "קופצת")
        XCTAssertEqual(hops.form(gender: "f").t, "קופצת")
        XCTAssertEqual(hops.form(gender: "f").tr, "kofetset")
        XCTAssertEqual(hops.form(gender: "f").say, "ko-FE-tset")
        XCTAssertEqual(hops.form(gender: "m").t, "קופץ")
        XCTAssertEqual(hops.form(gender: "").t, "קופץ")
        // A word with one form keeps it; "sure" is read when it is there.
        let scarf = try XCTUnwrap(pack.word(id: "scarf"))
        XCTAssertEqual(scarf.form(gender: "f").t, "צעיף")
        XCTAssertEqual(scarf.sure, false)
        XCTAssertNil(hops.sure)

        let hopper = Animal(id: "frog", common: "Frog", move: "hop")
        let feminine = LanguageTodaySection.phrase(for: hopper, name: frog, mood: .cloudy, pack: pack)
        XCTAssertEqual(feminine?.t, "צפרדע קופצת.")
        XCTAssertEqual(feminine?.tr, "Tsfardea kofetset.")
        XCTAssertEqual(feminine?.en, "The frog hops.")
        XCTAssertEqual(LanguageTodaySection.phrase(for: hopper, name: bat, mood: .cloudy, pack: pack)?.t, "עטלף קופץ.")
        XCTAssertEqual(LanguageTodaySection.phrase(for: hopper, name: plain, mood: .cloudy, pack: pack)?.t, "חיה קופץ.")
        // Clothes do not change with the animal.
        XCTAssertEqual(LanguageTodaySection.phrase(for: hopper, name: frog, mood: .cold, pack: pack)?.t, "צפרדע עם צעיף.")
    }

    /// Names are stored in small letters with their article; a sentence that starts with one gets a capital.
    func testASentenceStartingWithAnAnimalGetsACapital() {
        XCTAssertEqual(LanguagePack.fill("{animal} está aquí.", values: ["animal": "la rana dorada"]), "La rana dorada está aquí.")
        XCTAssertEqual(LanguagePack.fill("{animal} est ici.", values: ["animal": "l'alala"]), "L'alala est ici.")
        XCTAssertEqual(LanguagePack.fill("{animal} здесь.", values: ["animal": "золотая лягушка"]), "Золотая лягушка здесь.")
        XCTAssertEqual(LanguagePack.fill("{animal} is here.", values: ["animal": "the golden frog"]), "The golden frog is here.")
        // Hebrew has no capitals: nothing changes.
        XCTAssertEqual(LanguagePack.fill("{animal} כאן.", values: ["animal": "צפרדע"]), "צפרדע כאן.")
        // A name in the middle of a sentence stays as it is.
        XCTAssertEqual(LanguagePack.fill("Aquí está {animal}.", values: ["animal": "la rana dorada"]), "Aquí está la rana dorada.")
    }

    func testAlmostLineIsOnlyForNamingWords() throws {
        let pack = try samplePack()
        let hello = LanguageWord(id: "hi", group: "hello", t: "приве́т", en: "hello")
        let runs = LanguageWord(id: "runs", group: "actions", t: "бежи́т", en: "runs")
        // "It is hello" reads badly: a near miss just shows the right word and what it means.
        XCTAssertEqual(pack.matchReply(correct: false, answer: hello).t, "приве́т")
        XCTAssertEqual(pack.matchReply(correct: false, answer: hello).en, "приве́т means hello.")
        XCTAssertEqual(pack.matchReply(correct: false, answer: runs).t, "бежи́т")
        // A right answer is praised whatever kind of word it is.
        XCTAssertEqual(pack.matchReply(correct: true, answer: hello).t, "Молодец!")
        XCTAssertTrue(LanguagePack.isNamingWord(LanguageWord(id: "sun", group: "weather")))
        XCTAssertFalse(LanguagePack.isNamingWord(runs))
    }

    func testWordsThatDifferOnlyByAStressMarkCountOnce() {
        let list = [LanguageWord(id: "a", t: "за\u{0301}мок", en: "castle", icon: "dots:1"), LanguageWord(id: "b", t: "замок", en: "lock", icon: "dots:2"),
                    LanguageWord(id: "c", t: "дом", en: "house", icon: "dots:3")]
        XCTAssertNil(LanguagePack.matchQuestion(from: list, seed: 3))
        XCTAssertNotNil(LanguagePack.matchQuestion(from: list + [LanguageWord(id: "d", t: "лес", en: "forest", icon: "dots:4")], seed: 3))
    }

    // MARK: Word cards

    func testWordGroups() throws {
        let pack = try samplePack()
        // A group with no words is left out; words whose group is not listed are gathered at the end.
        XCTAssertEqual(pack.wordGroups.map(\.id), ["weather", ""])
        XCTAssertEqual(pack.words(in: pack.wordGroups[0]).map(\.id), ["sun", "moon", "rain"])
        XCTAssertEqual(pack.words(in: pack.wordGroups[1]).map(\.id), ["tree"])
        XCTAssertEqual(pack.wordGroups[1].en, "More words")
    }

    func testWordIcons() {
        // Weather signs and word pictures are both drawn in code, from the one table in LanguagePics.
        XCTAssertEqual(LanguageIcon.parse("wx:sun"), .pic("sun"))
        XCTAssertEqual(LanguageIcon.parse("wx:cold"), .pic("cold"))
        XCTAssertEqual(LanguageIcon.parse("pic:leaf"), .pic("leaf"))
        XCTAssertEqual(LanguageIcon.parse("pic:sun"), .pic("sun"))
        XCTAssertEqual(LanguageIcon.parse("animal:golden:6"), .animal(id: "golden", cell: 6))
        XCTAssertEqual(LanguageIcon.parse("animal:panda-red"), .animal(id: "panda-red", cell: 0))
        XCTAssertEqual(LanguageIcon.parse("animal:golden:99"), .animal(id: "golden", cell: 9))
        XCTAssertEqual(LanguageIcon.parse("land:choco"), .land("choco"))
        XCTAssertEqual(LanguageIcon.parse("swatch:#f08a24"), .swatch(0xF08A24))
        XCTAssertEqual(LanguageIcon.parse("dots:3"), .dots(3))
        for odd in ["", "wx:volcano", "wx:leaf", "wx:sun:3", "pic:volcano", "pic:", "swatch:#12", "swatch:#zzzzzz", "dots:0", "dots:many", "sun", "emoji:x", "wx:"] {
            XCTAssertEqual(LanguageIcon.parse(odd), .letter, odd)
        }
        XCTAssertEqual(LanguageWordTile.letter(for: LanguageWord(id: "sun", t: "el sol")), "S")
        XCTAssertEqual(LanguageWordTile.letter(for: LanguageWord(id: "x", t: "¡!")), "?")
    }

    // MARK: Match it

    func testMatchQuestionIsTheSameForASeed() {
        let list = words(12)
        for seed: UInt64 in [0, 1, 2, 99, 123_456_789, UInt64.max] {
            let first = LanguagePack.matchQuestion(from: list, seed: seed)
            XCTAssertNotNil(first)
            XCTAssertEqual(first, LanguagePack.matchQuestion(from: list, seed: seed))
        }
        // Different seeds do not all ask the same word.
        let answers = Set((0..<40).compactMap { LanguagePack.matchQuestion(from: list, seed: UInt64($0))?.answer.id })
        XCTAssertGreaterThan(answers.count, 3)
    }

    func testMatchQuestionHasThreeDifferentChoicesWithTheAnswer() {
        // Repeated ids, repeated meanings, repeated words, repeated pictures and empty ones must never give two
        // choices alike, and a word with no picture (it would show as a letter) is never a choice.
        var list = words(5)
        list.append(LanguageWord(id: "w0", t: "otra", en: "another", icon: "swatch:#000001"))
        list.append(LanguageWord(id: "same-meaning", t: "distinta", en: "Word 1", icon: "swatch:#000002"))
        list.append(LanguageWord(id: "same-word", t: "PALABRA 2", en: "something else", icon: "swatch:#000003"))
        list.append(LanguageWord(id: "no-meaning", t: "vacía", en: " ", icon: "swatch:#000004"))
        list.append(LanguageWord(id: "no-word", t: "", en: "nothing", icon: "swatch:#000005"))
        list.append(LanguageWord(id: "same-picture", t: "dibujo", en: "a drawing", icon: "dots:1"))
        list.append(LanguageWord(id: "no-picture", t: "letra", en: "a letter"))
        list.append(LanguageWord(id: "bad-picture", t: "nada", en: "nothing at all", icon: "pic:no-such-picture"))
        for seed in 0..<300 {
            guard let question = LanguagePack.matchQuestion(from: list, seed: UInt64(seed)) else {
                return XCTFail("no question for seed \(seed)")
            }
            XCTAssertEqual(question.choices.count, 3)
            XCTAssertEqual(Set(question.choices.map(\.id)).count, 3)
            XCTAssertEqual(Set(question.choices.map { $0.en.lowercased() }).count, 3)
            XCTAssertEqual(Set(question.choices.map { $0.t.lowercased() }).count, 3)
            XCTAssertTrue(question.choices.contains(question.answer))
            XCTAssertFalse(question.choices.contains { $0.en.trimmingCharacters(in: .whitespaces).isEmpty || $0.t.isEmpty })
            XCTAssertTrue(question.choices.allSatisfy(LanguagePack.hasPicture))
            XCTAssertEqual(Set(question.choices.map(\.icon)).count, 3)
            XCTAssertFalse(question.choices.contains { ["same-picture", "no-picture", "bad-picture"].contains($0.id) })
        }
        // The answer is not always in the same place.
        let places = Set((0..<60).compactMap { seed -> Int? in
            guard let question = LanguagePack.matchQuestion(from: list, seed: UInt64(seed)) else { return nil }
            return question.choices.firstIndex(of: question.answer)
        })
        XCTAssertEqual(places, [0, 1, 2])
    }

    func testMatchQuestionNeedsThreeWordsAndCanAvoidARepeat() {
        XCTAssertNil(LanguagePack.matchQuestion(from: [], seed: 1))
        XCTAssertNil(LanguagePack.matchQuestion(from: words(2), seed: 1))
        XCTAssertNotNil(LanguagePack.matchQuestion(from: words(3), seed: 1))
        // Two words that mean the same count once.
        XCTAssertNil(LanguagePack.matchQuestion(from: words(2) + [LanguageWord(id: "x", t: "equis", en: "word 0", icon: "dots:9")], seed: 1))
        // A third word with no picture, or with a picture another word already has, does not make a game.
        XCTAssertNil(LanguagePack.matchQuestion(from: words(2) + [LanguageWord(id: "x", t: "equis", en: "ex")], seed: 1))
        XCTAssertNil(LanguagePack.matchQuestion(from: words(2) + [LanguageWord(id: "x", t: "equis", en: "ex", icon: "dots:1")], seed: 1))
        XCTAssertNotNil(LanguagePack.matchQuestion(from: words(2) + [LanguageWord(id: "x", t: "equis", en: "ex", icon: "pic:leaf")], seed: 1))
        // The screen can also leave out a word whose picture file is not in the app.
        XCTAssertNil(LanguagePack.matchQuestion(from: words(3), seed: 1, hasPicture: { $0.id != "w1" }))
        let list = words(4)
        for seed in 0..<100 {
            let question = LanguagePack.matchQuestion(from: list, seed: UInt64(seed), avoiding: "w2")
            XCTAssertNotEqual(question?.answer.id, "w2")
            XCTAssertEqual(question?.choices.count, 3)
        }
    }

    func testMatchReplies() throws {
        let pack = try samplePack()
        let sun = try XCTUnwrap(pack.word(id: "sun"))
        XCTAssertEqual(pack.matchReply(correct: true, answer: sun).t, "Молодец!")
        XCTAssertEqual(pack.matchReply(correct: true, answer: sun).en, "Well done!")
        // A wrong tap is told the right word, kindly.
        XCTAssertEqual(pack.matchReply(correct: false, answer: sun).t, "Почти! Это со́лнце.")
        XCTAssertEqual(pack.matchReply(correct: false, answer: sun).en, "Almost! It is the sun.")
        // A phrase the translators are not yet sure of is not used: the answer comes in English.
        let unsure = LanguagePack(language: LanguageInfo(code: "bzj"), words: words(3),
                                  phrases: [LanguageSentence(id: "almost", t: "Nayli! Da {word}.", en: "Almost! It is {word}.", sure: false),
                                            LanguageSentence(id: "yes", t: "Yu du gud!", en: "Well done!", sure: true)])
        XCTAssertNil(unsure.matchReply(correct: false, answer: sun).t)
        XCTAssertEqual(unsure.matchReply(correct: true, answer: sun).t, "Yu du gud!")
        // A file with no such phrases still answers, in English.
        let bare = LanguagePack(language: LanguageInfo(code: "bzj"), words: words(3))
        XCTAssertNil(bare.matchReply(correct: false, answer: sun).t)
        XCTAssertEqual(bare.matchReply(correct: false, answer: sun).en, "Almost! со́лнце means the sun.")
        XCTAssertEqual(bare.matchReply(correct: true, answer: sun).en, "Well done! со́лнце means the sun.")
    }

    // MARK: My words

    private func scratchDefaults(_ name: String) -> (UserDefaults, () -> Void) {
        let suite = "LanguageAnimalsTests." + name
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, { defaults.removePersistentDomain(forName: suite) })
    }

    func testMyWordsAreKeptForEachLanguage() {
        let (defaults, cleanUp) = scratchDefaults("words")
        defer { cleanUp() }
        let store = LanguageWordsStore(defaults: defaults)
        XCTAssertEqual(store.words(for: "es"), [])
        XCTAssertEqual(store.add(LanguageWordsStore.wordKey("sun"), for: "es"), ["w:sun"])
        XCTAssertEqual(store.add(LanguageWordsStore.animalKey("golden"), for: "es"), ["w:sun", "a:golden"])
        // The same word is kept once, and nothing empty is kept.
        XCTAssertEqual(store.add("w:sun", for: "es"), ["w:sun", "a:golden"])
        XCTAssertEqual(store.add("", for: "es"), ["w:sun", "a:golden"])
        XCTAssertEqual(store.add("w:sun", for: ""), [])
        store.add("w:moon", for: "he")
        // A new store on the same defaults reads what was saved.
        let again = LanguageWordsStore(defaults: defaults)
        XCTAssertEqual(again.words(for: "es"), ["w:sun", "a:golden"])
        XCTAssertEqual(again.words(for: "he"), ["w:moon"])
        XCTAssertEqual(again.words(for: "fr"), [])
    }

    func testClearingMyWords() {
        let (defaults, cleanUp) = scratchDefaults("clear")
        defer { cleanUp() }
        let store = LanguageWordsStore(defaults: defaults)
        store.setChosenLanguage("he")
        store.add("w:sun", for: "es")
        store.add("w:moon", for: "he")
        store.add("w:star", for: "xx")
        store.clear("es")
        XCTAssertEqual(store.words(for: "es"), [])
        XCTAssertEqual(store.words(for: "he"), ["w:moon"])
        store.clearAll()
        XCTAssertEqual(store.words(for: "he"), [])
        // A language the app does not list is cleared too.
        XCTAssertEqual(store.words(for: "xx"), [])
        // The chosen language is a setting, not a word: it stays.
        XCTAssertEqual(store.chosenLanguage, "he")
    }

    func testChosenLanguageIsRemembered() {
        let (defaults, cleanUp) = scratchDefaults("language")
        defer { cleanUp() }
        XCTAssertNil(LanguageWordsStore(defaults: defaults).chosenLanguage)
        LanguageWordsStore(defaults: defaults).setChosenLanguage("pt")
        XCTAssertEqual(LanguageWordsStore(defaults: defaults).chosenLanguage, "pt")
    }
    // MARK: The newer languages' writing systems (LangScript in Core/LanguagePack.swift)

    func testLettersAreWhatAReaderSeesAsOneLetter() {
        XCTAssertEqual(LangScript.graphemes("क्षमा"), ["क्ष", "मा"])
        XCTAssertEqual(LangScript.graphemes("बिल्ली"), ["बि", "ल्ली"])
        XCTAssertEqual(LangScript.graphemes("పిల్లి"), ["పి", "ల్లి"])
        XCTAssertEqual(LangScript.graphemes("قِطَّة"), ["قِ", "طَّ", "ة"])
        XCTAssertEqual(LangScript.graphemes("小猫"), ["小", "猫"])
        XCTAssertEqual(LangScript.graphemes("ねこ"), ["ね", "こ"])
        XCTAssertEqual(LangScript.graphemes("niño"), ["n", "i", "ñ", "o"])
        // Arabic and Hebrew letters are compared without their vowel marks; Devanagari keeps its vowel sign.
        XCTAssertEqual(LangScript.plainLetter("قِ"), "ق")
        XCTAssertEqual(LangScript.plainLetter("कि"), "कि")
        // Spelling tiles follow the same letters.
        XCTAssertEqual(LangSpell.splitLetters("बिल्ली").map { $0.t }, ["बि", "ल्ली"])
        XCTAssertEqual(LangSpell.splitLetters("قِطَّة").map { $0.plain }, ["ق", "ط", "ة"])
    }

    func testChineseAndJapaneseAreCutAtTheContentsOwnWords() {
        XCTAssertEqual(LangScript.words("小猫戴着帽子。", code: "zh", known: ["小猫", "帽子"]), ["小猫", "戴着", "帽子。"])
        XCTAssertEqual(LangScript.words("小猫戴着帽子。", code: "zh"), ["小猫戴着帽子。"])
        XCTAssertEqual(LangScript.words("ねこ が いる。", code: "ja"), ["ねこ", "が", "いる。"])
        XCTAssertEqual(LangScript.words("El gato lleva un sombrero.", code: "es", known: ["gato"]), ["El", "gato", "lleva", "un", "sombrero."])
        XCTAssertEqual(LangScript.joiner("zh"), "")
        XCTAssertEqual(LangScript.joiner("hi"), " ")
        // A pattern with two slots and no spaces fills both, one token for each slot, no spaces in the sentence.
        let entries = ["a:cat": LangEntry(key: "a:cat", t: "小猫", tr: "", en: "the kitten", say: "", icon: "", group: "animals"),
                       "w:hat": LangEntry(key: "w:hat", t: "帽子", tr: "", en: "a hat", say: "", icon: "", group: "clothes")]
        let filled = LangPicker.fill(t: "{animal}戴着{clothes}。", en: "{animal} wears {clothes}.",
                                     slots: ["animal": "a:cat", "clothes": "w:hat"], code: "zh") { entries[$0] }
        XCTAssertEqual(filled?.t, "小猫戴着帽子。")
        XCTAssertEqual(filled?.tokens.map { $0.t }, ["小猫", "戴着", "帽子。"])
        XCTAssertEqual(filled?.tokens.map { $0.key }, ["a:cat", nil, "w:hat"])
        // With no code given, a pattern in Chinese characters is read the same way.
        let guessed = LangPicker.fill(t: "{animal}戴着{clothes}。", en: "", slots: ["animal": "a:cat", "clothes": "w:hat"]) { entries[$0] }
        XCTAssertEqual(guessed?.tokens.count, 3)
    }

    func testDirectionVoicesAndOrderOfTheNewerLanguages() {
        for code in ["he", "ar", "arz", "ur"] {
            XCTAssertTrue(LanguagePack.isRightToLeft(dir: "", code: code), code)
        }
        for code in ["zh", "hi", "bn", "ja", "mr", "te", "tr", "pcm", "ha"] {
            XCTAssertFalse(LanguagePack.isRightToLeft(dir: "", code: code), code)
        }
        // Nigerian Pidgin, Egyptian Arabic and Hausa behave like Belize Kriol: never a voice, not even a near one.
        for code in ["bzj", "pcm", "arz", "ha"] {
            XCTAssertNil(LanguagePack.voiceCode(preferred: ["ar-EG", "en-NG"], languageCode: code, available: ["ar-EG", "ar-SA", "en-NG", "ha-NG", "pcm"]), code)
            XCTAssertEqual(LanguageInfo.builtIn(code).voices, [], code)
            XCTAssertEqual(LangPlusContext.voiceCodes(for: LanguagePack(language: LanguageInfo(code: code, voices: ["ar-SA"]))), [], code)
        }
        // A device without the voice falls back the same way: no voice at all.
        XCTAssertNil(LanguagePack.voiceCode(preferred: ["hi-IN", "hi"], languageCode: "hi", available: ["en-US"]))
        XCTAssertEqual(LanguagePack.voiceCode(preferred: LanguageInfo.builtIn("zh").voices, languageCode: "zh", available: ["zh-TW", "zh-CN"]), "zh-CN")
        let own = ["zh": "中文", "hi": "हिन्दी", "ar": "العربية", "bn": "বাংলা", "id": "Bahasa Indonesia", "ur": "اردو", "de": "Deutsch",
                   "ja": "日本語", "pcm": "Naijá", "arz": "مصرى", "mr": "मराठी", "vi": "Tiếng Việt", "te": "తెలుగు", "ha": "Hausa", "tr": "Türkçe"]
        for (code, name) in own { XCTAssertEqual(LanguageInfo.builtIn(code).own, name, code) }
        XCTAssertEqual(LanguageLibrary.defaultOrder, ["en", "zh", "hi", "es", "ar", "fr", "bn", "pt", "ru", "id", "ur", "de", "ja",
                                                      "pcm", "arz", "mr", "vi", "te", "ha", "tr", "it", "he", "bzj"])
        // The index decides the order, and a language whose file is not in the app is simply left out.
        let listed = LanguageLibrary.decodeIndex(Data(#"{"languages": ["en", "zh", "es", "xx", "bzj"]}"#.utf8))
        XCTAssertEqual(listed, ["en", "zh", "es", "xx", "bzj"])
        XCTAssertFalse(LanguageLibrary.packs.contains { $0.code == "xx" })
        let bundled = LanguageLibrary.packs.map { $0.code }
        XCTAssertEqual(bundled, LanguageLibrary.defaultOrder.filter { bundled.contains($0) }, "the chooser is in order of speakers")
    }
}
