import XCTest
import SwiftUI
@testable import WeatherFrog

/// Language Animals "plus", feature 6: Story Time. The story maker, the check on written stories, the
/// "seen once for each page" rule and the two end questions. Every test uses its own UserDefaults suite,
/// a clock it controls and a small made-up word list, and no voice, so nothing is ever spoken.
final class LangStoryTests: XCTestCase {

    private final class Clock {
        var now: Date
        init(_ now: Date) { self.now = now }
    }

    private var suiteName = ""
    private var defaults: UserDefaults!
    private var calendar = Calendar(identifier: .gregorian)
    private var clock: Clock!
    private var store: LangProgressStore!

    override func setUp() {
        super.setUp()
        suiteName = "LangStoryTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 12
        parts.day = 24
        parts.hour = 10
        clock = Clock(calendar.date(from: parts) ?? Date(timeIntervalSince1970: 0))
        let clock = self.clock!
        store = LangProgressStore(defaults: defaults, clock: { clock.now }, calendar: calendar)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        store = nil
        defaults = nil
        super.tearDown()
    }

    // MARK: A small made-up word list

    private let spanish = """
    {
      "language": { "code": "es", "en": "Spanish", "own": "Español", "dir": "ltr", "voices": ["es-MX"] },
      "animals": {
        "golden": { "t": "la rana dorada", "en": "the golden frog", "kind": "rana" },
        "panda-red": { "t": "el panda rojo", "en": "the red panda", "kind": "panda" }
      },
      "groups": [
        { "id": "clothes", "en": "Clothes" }, { "id": "actions", "en": "Actions" }, { "id": "colours", "en": "Colours" },
        { "id": "numbers", "en": "Numbers" }, { "id": "hello", "en": "Hello" }, { "id": "weather", "en": "Weather" }
      ],
      "words": [
        { "id": "sunhat", "group": "clothes", "t": "un sombrero", "en": "a sun hat", "icon": "animal:golden:6" },
        { "id": "leafumbrella", "group": "clothes", "t": "un paraguas", "en": "a leaf umbrella", "icon": "animal:golden:7" },
        { "id": "scarf", "group": "clothes", "t": "una bufanda", "en": "a scarf", "icon": "animal:golden:8" },
        { "id": "nightcap", "group": "clothes", "t": "un gorro", "en": "a nightcap", "icon": "animal:golden:9" },
        { "id": "hops", "group": "actions", "t": "salta", "en": "hops", "icon": "animal:golden:1" },
        { "id": "flies", "group": "actions", "t": "vuela", "en": "flies", "icon": "animal:panda-red:1" },
        { "id": "red", "group": "colours", "t": "rojo", "en": "red", "icon": "swatch:#ff0000" },
        { "id": "three", "group": "numbers", "t": "tres", "en": "three", "icon": "dots:3" },
        { "id": "hi", "group": "hello", "t": "hola", "en": "hello" },
        { "id": "bye", "group": "hello", "t": "adiós", "en": "goodbye" },
        { "id": "goodnight", "group": "hello", "t": "buenas noches", "en": "good night", "icon": "wx:moon" },
        { "id": "seeyou", "group": "hello", "t": "hasta luego", "en": "see you later" },
        { "id": "sun", "group": "weather", "t": "el sol", "en": "the sun", "icon": "wx:sun" }
      ],
      "moods": {
        "sunny": { "t": "Hace sol.", "en": "It is sunny.", "say": "A-se SOL" },
        "rainy": { "t": "Está lloviendo.", "en": "It is raining." },
        "snowy": { "t": "Está nevando.", "en": "It is snowing." },
        "clearNight": { "t": "La noche está despejada.", "en": "The night is clear." },
        "cloudy": { "t": "Está nublado.", "en": "It is cloudy." }
      },
      "phrases": [
        { "id": "wears", "t": "{animal} lleva {clothes}.", "en": "{animal} is wearing {clothes}." },
        { "id": "does", "t": "{animal} {action}.", "en": "{animal} {action}." },
        { "id": "here", "t": "{animal} está aquí.", "en": "{animal} is here." },
        { "id": "almost", "t": "¡Casi! Es {word}.", "en": "Almost! It is {word}." },
        { "id": "yes", "t": "¡Muy bien!", "en": "Well done!" }
      ]
    }
    """

    private let hebrew = """
    {
      "language": { "code": "he", "en": "Hebrew", "own": "עברית", "dir": "rtl", "voices": ["he-IL"] },
      "animals": {
        "golden": { "t": "הצפרדע", "tr": "ha-tsfardea", "en": "the frog", "g": "f" },
        "panda-red": { "t": "העטלף", "tr": "ha-atalef", "en": "the bat", "g": "m" }
      },
      "groups": [ { "id": "clothes", "en": "Clothes" }, { "id": "actions", "en": "Actions" } ],
      "words": [
        { "id": "sunhat", "group": "clothes", "t": "כובע שמש", "tr": "kova shemesh", "en": "a sun hat", "icon": "animal:golden:6" },
        { "id": "hops", "group": "actions", "t": "קופץ", "tr": "kofets", "tf": "קופצת", "trf": "kofetset", "en": "hops", "icon": "animal:golden:1" }
      ],
      "moods": { "sunny": { "t": "יש שמש.", "tr": "Yesh shemesh.", "en": "It is sunny." } },
      "phrases": [
        { "id": "wears", "t": "{animal} עם {clothes}.", "tr": "{animal} im {clothes}.", "en": "{animal} is wearing {clothes}." },
        { "id": "does", "t": "{animal} {action}.", "tr": "{animal} {action}.", "en": "{animal} {action}." },
        { "id": "here", "t": "{animal} כאן.", "tr": "{animal} kan.", "en": "{animal} is here." }
      ]
    }
    """

    /// How the made-up animals move (they need not be in the app's own list).
    private let moves: (String) -> String? = { ["golden": "w:hops", "panda-red": "w:flies"][$0] }

    private func context(_ json: String, plus: LangPlusContent? = nil, mood: String = "sunny", isDay: Bool = true,
                         animals: [String] = ["golden", "panda-red"]) throws -> LangPlusContext {
        let pack = try XCTUnwrap(LanguagePack.decode(Data(json.utf8)))
        return LangPlusContext(pack: pack, plus: plus, loadsPlus: false, store: store,
                               weather: LangWeatherNow(mood: mood, isDay: isDay, tempC: nil),
                               animalsToday: animals, animalOrder: ["golden", "panda-red"], voiceLookup: { _ in nil })
    }

    private func story(_ ctx: LangPlusContext) throws -> LangStoryBook {
        try XCTUnwrap(LangStory.build(ctx, moveOf: moves, random: { _ in 0 }))
    }

    // MARK: Today's story

    func testTodaysStoryForSunRainSnowAndNight() throws {
        let five = ["here", "mood", "wears", "does", "friend"]

        let sunny = try story(context(spanish))
        XCTAssertEqual(sunny.id, "today")
        XCTAssertEqual(sunny.titleEn, "Today's story")
        XCTAssertEqual(sunny.pages.map { $0.id }, five)
        XCTAssertEqual(sunny.pages.map { $0.t }, ["La rana dorada está aquí.", "Hace sol.", "La rana dorada lleva un sombrero.",
                                                  "La rana dorada salta.", "El panda rojo está aquí."])
        XCTAssertEqual(sunny.pages.map { $0.picture }, ["animal:golden:0", "wx:sun", "animal:golden:6", "animal:golden:1", "animal:panda-red:0"])
        XCTAssertEqual(sunny.keys, ["a:golden", "m:sunny", "w:sunhat", "w:hops", "a:panda-red"])
        XCTAssertEqual(sunny.pages.map { $0.words }, [["a:golden"], ["m:sunny"], ["a:golden", "w:sunhat"], ["a:golden", "w:hops"], ["a:panda-red"]])
        XCTAssertEqual(sunny.pages[0].en, "The golden frog is here.")
        XCTAssertEqual(sunny.pages[2].en, "The golden frog is wearing a sun hat.")
        XCTAssertEqual(sunny.pages[1].say, "A-se SOL")
        XCTAssertEqual(sunny.pages[2].lines[0].tokens.map { $0.t }, ["La", "rana", "dorada", "lleva", "un", "sombrero."])
        XCTAssertEqual(sunny.pages[2].lines[0].tokens.map { $0.key }, ["a:golden", "a:golden", "a:golden", nil, "w:sunhat", "w:sunhat"])

        let rainy = try story(context(spanish, mood: "rainy"))
        XCTAssertEqual(rainy.pages.map { $0.id }, five)
        XCTAssertEqual(rainy.pages[1].t, "Está lloviendo.")
        XCTAssertEqual(rainy.pages[2].t, "La rana dorada lleva un paraguas.")
        XCTAssertEqual(rainy.pages[1].picture, "wx:rain")
        XCTAssertEqual(rainy.pages[2].picture, "animal:golden:7")

        let snowy = try story(context(spanish, mood: "snowy"))
        XCTAssertEqual(snowy.pages.map { $0.id }, five)
        XCTAssertEqual(snowy.pages[1].t, "Está nevando.")
        XCTAssertEqual(snowy.pages[2].t, "La rana dorada lleva una bufanda.")
        XCTAssertEqual(snowy.pages[1].picture, "wx:snow")
        XCTAssertEqual(snowy.pages[2].picture, "animal:golden:8")

        let night = try story(context(spanish, mood: "clearNight", isDay: false))
        XCTAssertEqual(night.pages.map { $0.id }, five)
        XCTAssertEqual(night.pages[1].t, "La noche está despejada.")
        XCTAssertEqual(night.pages[2].t, "La rana dorada lleva un gorro.")
        XCTAssertEqual(night.pages[1].picture, "wx:moon")
        XCTAssertEqual(night.pages[2].picture, "animal:golden:9")

        // A cloudy day has nothing to wear, so there is no such page; the room for a new word goes to "hello".
        let cloudy = try story(context(spanish, mood: "cloudy"))
        XCTAssertEqual(cloudy.pages.map { $0.id }, ["here", "mood", "does", "friend"])
        XCTAssertEqual(cloudy.pages[0].t, "Hola. La rana dorada está aquí.")
        XCTAssertEqual(cloudy.pages[1].picture, "wx:cloud")
        XCTAssertEqual(cloudy.fresh, ["w:hops", "w:hi"])
        XCTAssertEqual(cloudy.pages[0].show, ["w:hi"])

        // With one animal there is no friend page; with none there is no story.
        XCTAssertEqual(try story(context(spanish, animals: ["golden"])).pages.map { $0.id }, ["here", "mood", "wears", "does"])
        XCTAssertNil(LangStory.build(try context(spanish, animals: []), moveOf: moves))
        XCTAssertNil(LangStory.build(try context(spanish, animals: ["nobody"]), moveOf: moves))
    }

    func testAStoryNeverHasMoreThanTwoNewWords() throws {
        let ctx = try context(spanish)
        func newOnes(_ book: LangStoryBook) -> [String] {
            book.keys.filter { $0.hasPrefix("w:") && store.item("es", $0).b == 0 }
        }

        var book = try story(ctx)
        XCTAssertEqual(book.fresh, ["w:sunhat", "w:hops"])
        XCTAssertEqual(newOnes(book), ["w:sunhat", "w:hops"])
        // A never-met word shows its picture without a tap.
        XCTAssertEqual(book.pages.map { $0.show }, [[], [], ["w:sunhat"], ["w:hops"], []])

        // "hola" is known already: it joins the story, and the two new words are still the hat and the hop.
        store.place("es", "w:hi")
        book = try story(ctx)
        XCTAssertEqual(book.pages.map { $0.id }, ["here", "mood", "wears", "does", "friend"])
        XCTAssertEqual(book.pages[0].t, "Hola. La rana dorada está aquí.")
        XCTAssertEqual(book.fresh, ["w:sunhat", "w:hops"])

        // Everything met: all six pages. A word that is ready to look at again is chosen before one that is not.
        for key in ["w:sunhat", "w:hops", "w:bye", "w:red"] { store.place("es", key) }
        store.record("es", "w:three", skill: .l, result: .seen)
        store.record("es", "w:seeyou", skill: .l, result: .seen)
        book = try story(ctx)
        XCTAssertEqual(book.pages.map { $0.id }, ["here", "mood", "wears", "does", "friend", "bye"])
        XCTAssertEqual(book.fresh, [])
        XCTAssertEqual(book.pages[4].t, "El panda rojo está aquí. Tres.")
        XCTAssertEqual(book.pages[4].show, ["w:three"])
        XCTAssertEqual(book.pages[5].t, "Hasta luego.")
        XCTAssertEqual(book.pages[5].picture, "animal:golden:0")

        // Then a well-known word comes before one that has only been met.
        store.reset("es")
        for key in ["w:sunhat", "w:hops", "w:hi", "w:three", "w:seeyou"] { store.place("es", key) }
        store.place("es", "w:red", box: 3)
        store.place("es", "w:bye", box: 4)
        book = try story(ctx)
        XCTAssertEqual(book.pages[4].t, "El panda rojo está aquí. Rojo.")
        XCTAssertEqual(book.pages[5].t, "Adiós.")

        // At night the goodbye is "good night", and the animal is asleep in the last picture.
        store.reset("es")
        for key in ["w:goodnight", "w:nightcap", "w:hops"] { store.place("es", key) }
        book = try story(context(spanish, mood: "clearNight", isDay: false))
        XCTAssertEqual(book.pages.last?.t, "Buenas noches.")
        XCTAssertEqual(book.pages.last?.picture, "animal:golden:5")
        XCTAssertLessThanOrEqual(newOnes(book).count, 2)

        // Many different days and records: never more than two never-met word cards.
        for mood in ["sunny", "rainy", "snowy", "clearNight", "cloudy"] {
            for known in [[], ["w:hi"], ["w:hi", "w:red"], ["w:sunhat", "w:hops", "w:hi", "w:red", "w:bye"]] {
                store.reset("es")
                for key in known { store.place("es", key) }
                let made = try story(context(spanish, mood: mood, isDay: mood != "clearNight"))
                XCTAssertLessThanOrEqual(newOnes(made).count, 2, "\(mood) \(known)")
                XCTAssertLessThanOrEqual(made.fresh.count, 2, "\(mood) \(known)")
            }
        }
    }

    func testNoActionAndMissingParts() throws {
        // No "does" page for an animal in the plus file's noAction list.
        var plus = LangPlusContent()
        plus.noAction = ["golden"]
        var book = try story(context(spanish, plus: plus))
        XCTAssertEqual(book.pages.map { $0.id }, ["here", "mood", "wears", "friend"])
        XCTAssertEqual(book.fresh, ["w:sunhat", "w:hi"])
        XCTAssertEqual(book.pages[0].t, "Hola. La rana dorada está aquí.")

        plus.noAction = ["panda-red"]
        book = try story(context(spanish, plus: plus))
        XCTAssertEqual(book.pages.map { $0.id }, ["here", "mood", "wears", "does", "friend"])

        // A pattern the translators are not sure of is never used to build a sentence.
        let unsure = spanish.replacingOccurrences(of: "\"id\": \"here\",", with: "\"id\": \"here\", \"sure\": false,")
        XCTAssertNotEqual(unsure, spanish)
        book = try story(context(unsure))
        XCTAssertEqual(book.pages.map { $0.id }, ["mood", "wears", "does"])

        // An animal the app does not know how to move has no "does" page either.
        let still = try XCTUnwrap(LangStory.build(try context(spanish), moveOf: { _ in nil }))
        XCTAssertEqual(still.pages.map { $0.id }, ["here", "mood", "wears", "friend"])

        // Fewer than three pages is not a story.
        let bare = spanish.replacingOccurrences(of: "\"id\": \"here\",", with: "\"id\": \"here\", \"sure\": false,")
            .replacingOccurrences(of: "\"id\": \"wears\",", with: "\"id\": \"wears\", \"sure\": false,")
            .replacingOccurrences(of: "\"id\": \"does\",", with: "\"id\": \"does\", \"sure\": false,")
        XCTAssertNil(LangStory.build(try context(bare, mood: "windy"), moveOf: moves))
    }

    func testTheFeatureDescribesItself() throws {
        let feature = LangStory.feature
        XCTAssertEqual(feature.id, "story")
        XCTAssertEqual(feature.title, "Story time")
        XCTAssertEqual(feature.order, 6)
        XCTAssertNotEqual(LanguageIcon.parse(feature.icon), .letter)
        XCTAssertNil(feature.makeRound)
        // With no animals today and no written story there is nothing to tell.
        XCTAssertFalse(feature.available(try context(spanish, animals: [])))
        // A written story is enough.
        var plus = LangPlusContent()
        plus.stories = [LangPlusStory(id: "one", title: LangPlusLine(t: "Uno", en: "One"), pages: [LangPlusPage(t: "Hola.", en: "Hello.")])]
        XCTAssertTrue(feature.available(try context(spanish, plus: plus, animals: [])))
    }

    // MARK: Hebrew

    func testHebrewKeepsReadingOrderAndTheFeminineAction() throws {
        let ctx = try context(hebrew)
        let book = try XCTUnwrap(LangStory.build(ctx, moveOf: { _ in "w:hops" }))
        XCTAssertEqual(book.pages.map { $0.id }, ["here", "mood", "wears", "does", "friend"])

        // Beside a feminine animal the action takes its feminine form.
        let does = book.pages[3]
        XCTAssertEqual(does.t, "הצפרדע קופצת.")
        XCTAssertEqual(does.tr, "Ha-tsfardea kofetset.")
        XCTAssertEqual(does.lines[0].tokens.map { $0.t }, ["הצפרדע", "קופצת."])
        XCTAssertEqual(does.lines[0].tokens.map { $0.key }, ["a:golden", "w:hops"])

        // The words are kept in reading (logical) order; the screen lays them out from the right.
        let wears = book.pages[2]
        XCTAssertEqual(wears.lines[0].tokens.map { $0.t }, ["הצפרדע", "עם", "כובע", "שמש."])
        XCTAssertEqual(wears.tr, "Ha-tsfardea im kova shemesh.")
        let rows = LangStory.rows(wears)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].words.map { $0.id }, [0, 1, 2, 3])
        XCTAssertEqual(rows[0].words.map { $0.token.t }, ["הצפרדע", "עם", "כובע", "שמש."])
        XCTAssertEqual(rows[0].tr, "Ha-tsfardea im kova shemesh.")
        XCTAssertTrue(ctx.isRightToLeft)
        XCTAssertEqual(book.pages[0].tr, "Ha-tsfardea kan.")

        // A masculine animal keeps the usual form.
        let other = try XCTUnwrap(LangStory.build(try context(hebrew, animals: ["panda-red", "golden"]), moveOf: { _ in "w:hops" }))
        XCTAssertEqual(other.pages[3].t, "העטלף קופץ.")
        XCTAssertEqual(other.pages[3].tr, "Ha-atalef kofets.")
    }

    // MARK: Written stories

    func testWrittenStoriesMayOnlyUseWordsTheLanguageHas() throws {
        let good = LangPlusStory(id: "rainyday", title: LangPlusLine(t: "Un día de lluvia", en: "A rainy day"), pages: [
            LangPlusPage(t: "La rana lleva un sombrero.", en: "The frog is wearing a sun hat.", say: "la RA-na YE-va un som-BRE-ro",
                         picture: "animal:golden:6", words: ["w:sunhat"]),
            LangPlusPage(t: "¡Adiós, sol!", en: "Goodbye, sun!", words: ["w:bye", "w:sun", "w:red"]),
        ])
        let badWord = LangPlusStory(id: "badword", pages: [LangPlusPage(t: "Hola.", words: ["w:nothing"])])
        let animalWord = LangPlusStory(id: "animalword", pages: [LangPlusPage(t: "Hola.", words: ["a:golden"])])
        let badPicture = LangPlusStory(id: "pic", pages: [LangPlusPage(t: "Hola.", picture: "photo.png")])
        let noID = LangPlusStory(id: "", pages: [LangPlusPage(t: "Hola.")])
        let noPages = LangPlusStory(id: "empty", pages: [])
        let blank = LangPlusStory(id: "blank", pages: [LangPlusPage(t: "   ")])
        let twice = LangPlusStory(id: "rainyday", pages: [LangPlusPage(t: "Otra vez.")])
        var plus = LangPlusContent()
        plus.stories = [good, badWord, animalWord, badPicture, noID, noPages, blank, twice]
        let ctx = try context(spanish, plus: plus)

        XCTAssertEqual(LangStory.problems(ctx, good), [])
        XCTAssertEqual(LangStory.problems(ctx, badWord), ["page 1 uses a word that is not in the language file: w:nothing"])
        XCTAssertEqual(LangStory.problems(ctx, animalWord), ["page 1 uses a word that is not in the language file: a:golden"])
        XCTAssertEqual(LangStory.problems(ctx, badPicture), ["page 1 has a picture the app does not have"])
        XCTAssertEqual(LangStory.problems(ctx, noID), ["the story has no id"])
        XCTAssertEqual(LangStory.problems(ctx, noPages), ["the story has no pages"])
        XCTAssertEqual(LangStory.problems(ctx, blank), ["page 1 has no words in the language"])

        // Only stories whose every word exists are shown, and an id only once.
        let books = LangStory.authored(ctx)
        XCTAssertEqual(books.map { $0.id }, ["rainyday"])
        let book = try XCTUnwrap(books.first)
        XCTAssertEqual(book.titleT, "Un día de lluvia")
        XCTAssertEqual(book.titleEn, "A rainy day")
        XCTAssertEqual(book.keys, ["w:sunhat", "w:bye", "w:sun", "w:red"])
        for page in book.pages {
            for key in page.words { XCTAssertNotNil(ctx.get(key), key) }
        }

        let first = book.pages[0]
        XCTAssertEqual(first.id, "p1")
        XCTAssertEqual(first.t, "La rana lleva un sombrero.")
        XCTAssertEqual(first.en, "The frog is wearing a sun hat.")
        XCTAssertEqual(first.say, "la RA-na YE-va un som-BRE-ro")
        XCTAssertEqual(first.picture, "animal:golden:6")
        XCTAssertEqual(first.lines[0].tokens.map { $0.key }, [nil, nil, nil, "w:sunhat", "w:sunhat"])
        XCTAssertEqual(first.show, ["w:sunhat"])

        // Words are found in the sentence, also without their "el"; one that is not there is still shown.
        let second = book.pages[1]
        XCTAssertEqual(second.lines[0].tokens.map { $0.key }, ["w:bye", "w:sun"])
        XCTAssertEqual(second.words, ["w:bye", "w:sun", "w:red"])
        XCTAssertEqual(second.show, ["w:red", "w:bye", "w:sun"])
        XCTAssertEqual(second.picture, "")

        XCTAssertTrue(LangStory.authored(try context(spanish)).isEmpty)
    }

    // MARK: Reading

    func testSeenIsSavedOnceForEachPageInOneReading() throws {
        let ctx = try context(spanish)
        let book = try story(ctx)
        let reader = LangStoryReader(ctx: ctx, book: book)
        func seen(_ key: String) -> Int { store.item("es", key).seen }

        // The first page saves its animal once; tapping a word says it and saves nothing more.
        XCTAssertEqual(reader.page.id, "here")
        XCTAssertTrue(reader.isFirst)
        XCTAssertEqual(seen("a:golden"), 1)
        XCTAssertEqual(reader.tap(0), "La rana dorada")
        XCTAssertEqual(reader.tap(0), "La rana dorada")
        XCTAssertEqual(reader.tap(1), "La rana dorada")
        XCTAssertEqual(reader.tappedKey, "a:golden")
        XCTAssertEqual(seen("a:golden"), 1)
        XCTAssertNil(reader.tap(99))

        reader.next()
        XCTAssertEqual(reader.page.id, "mood")
        XCTAssertNil(reader.tapped)
        XCTAssertEqual(seen("m:sunny"), 1)
        XCTAssertEqual(reader.tap(0), "Hace")               // a word of the sentence itself: said, not saved
        XCTAssertNil(reader.tappedKey)
        XCTAssertEqual(reader.tappedText, "Hace")

        reader.next()
        XCTAssertEqual(reader.page.id, "wears")
        XCTAssertEqual(seen("a:golden"), 2)
        XCTAssertEqual(seen("w:sunhat"), 1)
        XCTAssertEqual(reader.tap(4), "un sombrero.")
        XCTAssertEqual(seen("w:sunhat"), 1)

        // A page turned back to in the same reading is not saved twice.
        reader.back()
        reader.next()
        XCTAssertEqual(seen("m:sunny"), 1)
        XCTAssertEqual(seen("a:golden"), 2)
        XCTAssertEqual(seen("w:sunhat"), 1)

        reader.next()
        reader.next()
        XCTAssertTrue(reader.isLast)
        XCTAssertEqual(reader.page.id, "friend")
        reader.next()                                        // nothing after the last page
        XCTAssertEqual(reader.index, 4)
        XCTAssertEqual(seen("a:golden"), 3)
        XCTAssertEqual(seen("w:hops"), 1)
        XCTAssertEqual(seen("a:panda-red"), 1)
        XCTAssertEqual(seen("w:hi"), 0)
        // Looking is not answering: nothing was scored, and each item is in box 1.
        XCTAssertEqual(store.item("es", "a:golden").n, 0)
        XCTAssertEqual(["a:golden", "m:sunny", "w:sunhat", "w:hops", "a:panda-red"].map { store.item("es", $0).b }, [1, 1, 1, 1, 1])

        // "I'll read it myself" is offered once a word of the story is well known, and the choice is kept.
        XCTAssertFalse(reader.canReadAlone)
        store.place("es", "w:sunhat", box: 3)
        XCTAssertTrue(reader.canReadAlone)
        XCTAssertFalse(store.settingBool(LangStory.selfSetting))
        store.setSetting(LangStory.selfSetting, .bool(true))
        XCTAssertTrue(store.settingBool(LangStory.selfSetting))
    }

    func testTheTwoEndQuestionsAreScoredInTheOrdinaryWay() throws {
        let ctx = try context(spanish)
        let book = try story(ctx)
        let rounds = LangStory.questions(ctx, book)
        // Who was it (an animal), and what was it (a word card with a picture).
        XCTAssertEqual(rounds.map { $0.key }, ["a:golden", "w:sunhat"])

        let model = LangRunnerModel(ctx: ctx, rounds: rounds)
        model.answered(.right)
        XCTAssertEqual(store.item("es", "a:golden").n, 1)
        XCTAssertEqual(store.item("es", "a:golden").ok, 1)
        model.advance()
        model.answered(.wrong)
        XCTAssertEqual(store.item("es", "w:sunhat").n, 1)
        XCTAssertEqual(store.item("es", "w:sunhat").lapses, 1)

        // A story with nothing that has a picture and a partner to choose from has no questions.
        let empty = LangStoryBook(id: "x", pages: [], keys: ["w:hi", "m:sunny"], fresh: [])
        XCTAssertTrue(LangStory.questions(ctx, empty).isEmpty)
    }

    // MARK: Reading aloud

    func testSpokenTextAndWhereEachWordStarts() throws {
        let book = try story(context(spanish, mood: "cloudy"))
        let spoken = LangStory.spoken(book.pages[0])
        XCTAssertEqual(spoken.text, "Hola. La rana dorada está aquí.")
        XCTAssertEqual(spoken.starts, [0, 6, 9, 14, 21, 26])
        XCTAssertEqual([0, 5, 7, 20, 21, 26, 100, -1].map { LangStory.tokenIndex(starts: spoken.starts, at: $0) }, [0, 0, 1, 3, 4, 5, 5, -1])
        XCTAssertEqual(LangStory.tokenIndex(starts: [], at: 3), -1)

        // Stress marks are not given to the voice, and a full stop is not added twice.
        let page = LangStoryPage(id: "x", lines: [
            LangStoryLine(tokens: [LangToken(t: "приве\u{301}т", key: nil)]),
            LangStoryLine(tokens: [LangToken(t: "¡Hola!", key: nil)]),
        ])
        XCTAssertEqual(LangStory.spoken(page).text, "привет. ¡Hola!")
        XCTAssertEqual(LangStory.spoken(page).starts, [0, 8])

        XCTAssertEqual(LangStory.closed("Hola"), "Hola.")
        XCTAssertEqual(LangStory.closed("¡Hola!"), "¡Hola!")
        XCTAssertEqual(LangStory.closed("«Hola.»"), "«Hola.»")
        XCTAssertEqual(LangStory.closed("  "), "")
        XCTAssertEqual(LangStory.bare("¡Adiós,"), "adiós")
    }
}
