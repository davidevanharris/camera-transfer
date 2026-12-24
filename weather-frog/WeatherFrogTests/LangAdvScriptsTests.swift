import XCTest
@testable import WeatherFrog

// Language Animals levels 3 to 6 in the scripts added with zh, hi, ar, bn, id, ur, de, ja, pcm, arz, mr, vi, te,
// ha and tr (WeatherFrog/LanguagePlus/LangAdvScripts.swift). The same cases as web/tests/test_langplus_adv_scripts.py.
final class LangAdvScriptsTests: XCTestCase {
    private func result(_ accept: [String], _ given: String, _ code: String) -> LangAdvResult {
        let drill = LangAdvDrill.translate(LangAdvTranslate(id: "t", prompt: "x", accept: accept))
        return LangAdvanced.checkAnswer(drill, given: .text(given), code: code).result
    }

    func testLevelsStopAtFour() {
        XCTAssertEqual(LangAdvanced.offeredLevels(band: "gr", code: "pcm", framework: nil), [1, 2, 3, 4])
        XCTAssertEqual(LangAdvanced.offeredLevels(band: "gr", code: "arz", framework: nil), [1, 2, 3, 4])
        XCTAssertEqual(LangAdvanced.offeredLevels(band: "gr", code: "zh", framework: nil), [1, 2, 3, 4, 5, 6])
    }

    func testAnswerRules() {
        let cases: [([String], String, String, LangAdvResult)] = [
            (["我们去森林。"], "我们 去 森林", "zh", .right),
            (["ＡＢＣ１２"], "abc12", "ja", .right),
            (["カメ"], "かめ", "ja", .helped),
            (["が"], "か", "ja", .judge),
            (["كَتَبَ"], "كتب", "ar", .right),
            (["مدرسة"], "مدرسه", "ar", .helped),
            (["أكل"], "اكل", "ar", .helped),
            (["أكل"], "اكل", "arz", .right),
            (["کتاب"], "كتاب", "ur", .right),
            (["٣"], "3", "ar", .right),
            (["ज़रूरी"], "जरूरी", "hi", .right),
            (["किताब"], "कीताब", "hi", .judge),
            (["hòa bình"], "hoà bình", "vi", .right),
            (["Việt Nam"], "viet nam", "vi", .helped),
            (["İstanbul"], "istanbul", "tr", .right),
            (["ılık"], "ilik", "tr", .helped),
            (["die Straße"], "die strasse", "de", .helped),
            (["Müll"], "muell", "de", .helped),
            (["ɗan"], "dan", "ha", .helped),
            (["ƙasa"], "ƙasa", "ha", .right),
        ]
        for (accept, given, code, want) in cases {
            XCTAssertEqual(result(accept, given, code), want, "\(code): \(given) against \(accept)")
        }
        let note = LangAdvanced.checkAnswer(.translate(LangAdvTranslate(id: "t", prompt: "x", accept: ["đi"])), given: .text("di"), code: "vi").note
        XCTAssertEqual(note, "Check the tone marks")
        XCTAssertEqual(LangAdvanced.normalise("IŞIK", code: "tr"), "ışık")
        XCTAssertEqual(LangAdvanced.normalise("ما اسمك؟", code: "ar"), "ما اسمك")
        XCTAssertEqual(LangAdvanced.normalise("यह घर है।", code: "hi"), "यह घर है")
        XCTAssertEqual(LangAdvanced.normalise("یہ گھر ہے۔", code: "ur"), "یہ گھر ہے")
    }

    func testSpacelessPieces() {
        let known: Set<String> = ["我们", "森林"]
        let own = LangAdvanced.spacelessPieces("我们去森林。", tok: ["我们", "去", "森林", "。"], known: { _ in false })
        XCTAssertEqual(own.filter(\.isWord).map(\.text), ["我们", "去", "森林"])
        XCTAssertEqual(own.map(\.start), [0, 2, 3, 5])
        let cut = LangAdvanced.spacelessPieces("我们去森林。", tok: nil, known: { known.contains($0) })
        XCTAssertEqual(cut.filter(\.isWord).map(\.text), ["我们", "去", "森林"])
        let bad = LangAdvanced.spacelessPieces("我们去森林。", tok: ["我们", "去"], known: { $0 == "森林" })
        XCTAssertEqual(bad.filter(\.isWord).map(\.text), ["我", "们", "去", "森林"])
    }

    func testSpacelessGloss() {
        var forest = LangAdvWord(id: "w1", t: "森林", en: "forest")
        forest.kana = ""
        var index = LangAdvWordIndex()
        let ref = LangAdvWordRef(level: 3, word: forest, key: "v3:w1")
        index.byText[LangAdvanced.fold(LangAdvanced.normalise("森林", code: "zh"), code: "zh")] = ref
        index.byID["w1"] = ref
        let text = LangAdvText(id: "x", body: ["我们去森林。"])
        let hit = LangAdvanced.glossAt(text, paragraph: 0, offset: 4, index: index, code: "zh")
        XCTAssertEqual(hit?.surface, "森林")
        XCTAssertEqual(hit?.en, "forest")
    }

    func testMirrorCountsCharacters() {
        let writing = LangAdvWriting(id: "w", lookWords: ["森林"])
        var w = writing
        w.chars = [5, 20]
        let m = LangAdvanced.mirror("森林很大。我们去森林。", writing: w, code: "zh")
        XCTAssertEqual(m.words, 9)
        XCTAssertEqual(m.unit, "chars")
        XCTAssertEqual(m.range, [5, 20])
        XCTAssertEqual(m.used, ["森林"])
    }

    func testLabelsBankAndReorder() {
        XCTAssertEqual(LangAdvanced.formLabel("past.3nm"), "past, she or it")
        XCTAssertEqual(LangAdvanced.formLabel("mw"), "measure word")
        XCTAssertEqual(LangAdvanced.formLabel("gen.s"), "genitive singular")
        XCTAssertTrue(LangAdvanced.notAsked.contains("group"))
        XCTAssertEqual(LangAdvanced.bankInsert("◌̀"), "\u{0300}")
        XCTAssertEqual(LangAdvanced.bankInsert("ä"), "ä")
        XCTAssertFalse(LangAdvanced.letterBank("hi").isEmpty)
        let reorder = LangAdvDrill.reorder(LangAdvReorder(id: "r", tokens: ["我们", "去", "森林"], accept: [[0, 1, 2]]))
        XCTAssertEqual(LangAdvanced.checkAnswer(reorder, given: .order([0, 1, 2]), code: "zh").show, "我们去森林")
    }
}
