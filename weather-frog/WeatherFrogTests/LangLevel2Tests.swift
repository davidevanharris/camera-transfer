import XCTest
@testable import WeatherFrog

final class LangLevel2Tests: XCTestCase {
    private var langFolder: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("web/data/lang")
    }

    private func level2Codes() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: langFolder.path)) ?? []
        return names.filter { $0.hasSuffix(".level2.json") }.map { String($0.dropLast(".level2.json".count)) }.sorted()
    }

    private func level2(_ code: String) -> LangLevel2? {
        guard let data = try? Data(contentsOf: langFolder.appendingPathComponent("\(code).level2.json")) else { return nil }
        return LangLevel2.decode(data)
    }

    private func pack(_ code: String) -> LanguagePack? {
        guard let data = try? Data(contentsOf: langFolder.appendingPathComponent("\(code).json")) else { return nil }
        return LanguagePack.decode(data, code: code)
    }

    private func template() -> LangLevel2? {
        guard let data = try? Data(contentsOf: langFolder.appendingPathComponent("level2-template.json")) else { return nil }
        return LangLevel2.decode(data)
    }

    // MARK: Decoding

    func testEveryLevel2FileDecodes() throws {
        let codes = level2Codes()
        XCTAssertFalse(codes.isEmpty, "no level 2 files found")
        for code in codes {
            let file = try XCTUnwrap(level2(code), code)
            XCTAssertEqual(file.code, code)
            XCTAssertEqual(file.units.count, 12, code)
            XCTAssertGreaterThan(file.words.count, 200, code)
            XCTAssertEqual(file.phrases.count, 34, code)
            XCTAssertFalse(file.stories.isEmpty, code)
            XCTAssertFalse(file.chants.isEmpty, code)
            XCTAssertFalse(file.conversation.isEmpty, code)
            XCTAssertFalse(file.facts.isEmpty, code)
        }
    }

    func testDamagedFileIsTolerated() throws {
        let text = #"{"code":"xx","words":[{"id":"a","t":"one"}, 7, {"id":"b","t":"two","f":{"t":"twa"}}],"units":"nope","phrases":[{"id":"p","slots":{"animal":3}}]}"#
        let file = try XCTUnwrap(LangLevel2.decode(Data(text.utf8)))
        XCTAssertEqual(file.words.map { $0.id }, ["a", "b"])
        XCTAssertEqual(file.word("b")?.text.tf, "twa")
        XCTAssertTrue(file.units.isEmpty)
        XCTAssertEqual(file.phrases.count, 1)
        XCTAssertNil(LangLevel2.decode(Data("[]".utf8)))
    }

    func testIndexListsLevel2() {
        let data = Data(#"{"languages":["en","es"],"level2":["es","es"," ","bad/code","fr"]}"#.utf8)
        XCTAssertEqual(LangLevel2.indexCodes(data), ["es", "fr"])
        XCTAssertEqual(LangLevel2.indexCodes(Data(#"{"languages":["en"]}"#.utf8)), [])
        // The web index lists every file that is there.
        if let web = try? Data(contentsOf: langFolder.appendingPathComponent("index.json")) {
            let listed = Set(LangLevel2.indexCodes(web))
            for code in level2Codes() { XCTAssertTrue(listed.contains(code), "\(code) missing from index level2") }
        }
    }

    // MARK: Units

    func testUnitOrderMatchesTemplate() throws {
        let master = try XCTUnwrap(template())
        let order = master.units.map { $0.id }
        XCTAssertEqual(order.first, "u01-hello")
        XCTAssertEqual(order.count, 12)
        for code in level2Codes() {
            XCTAssertEqual(try XCTUnwrap(level2(code)).orderedUnits.map { $0.id }, order, code)
        }
    }

    func testUnitsOpenInOrder() throws {
        let units = try XCTUnwrap(template()).units
        XCTAssertEqual(LangUnits.openUnits(units, explored: [], level: nil), [units[0].id])
        XCTAssertEqual(LangUnits.openUnits(units, explored: [units[0].id], level: .starting), [units[0].id, units[1].id])
        XCTAssertEqual(LangUnits.openUnits(units, explored: [], level: .someWords).count, 4)
        XCTAssertEqual(LangUnits.openUnits(units, explored: [], level: .aLot).count, 8)
        XCTAssertFalse(LangUnits.openUnits(units, explored: [], level: .aLot).contains(units[11].id))
    }

    func testExploredNeedsWordsAndOneStoryPart() {
        let all = Set(LangUnitPart.allCases)
        XCTAssertFalse(LangUnits.isExplored(visited: [.words], available: all))
        XCTAssertFalse(LangUnits.isExplored(visited: [.story], available: all))
        XCTAssertTrue(LangUnits.isExplored(visited: [.words, .chant], available: all))
        XCTAssertTrue(LangUnits.isExplored(visited: [.words], available: [.words, .phrases]))
    }

    // MARK: Merging

    func testMergeKeepsLevel1AndIdsUnique() throws {
        for code in level2Codes() {
            guard let base = pack(code), let file = level2(code) else { continue }
            let merged = file.merged(into: base)
            XCTAssertEqual(Array(merged.words.prefix(base.words.count)), base.words, code)
            XCTAssertEqual(Set(merged.words.map { $0.id }).count, merged.words.count, code)
            XCTAssertGreaterThan(merged.words.count, base.words.count, code)
            XCTAssertEqual(Set(merged.groups.map { $0.id }).count, merged.groups.count, code)
            XCTAssertTrue(merged.words.allSatisfy { !$0.t.isEmpty }, code)
            for word in file.words where word.text.skip {
                if base.word(id: word.id) == nil { XCTAssertNil(merged.word(id: word.id), "\(code) \(word.id)") }
            }
            // Same picture, never rivals.
            if merged.word(id: "thunder") != nil, merged.word(id: "lightning") != nil {
                XCTAssertTrue(merged.mustNotMeet("thunder", "lightning"), code)
            }
        }
    }

    func testMergeLevel1WinsAnIdAndSkipsAreLeftOut() throws {
        let base = LanguagePack(language: LanguageInfo(code: "xx", en: "Test"),
                                words: [LanguageWord(id: "sun", group: "weather", t: "SUN1", en: "the sun", icon: "wx:sun")])
        let text = #"{"code":"xx","words":[{"id":"sun","group":"sky","t":"SUN2","en":"the sun"},{"id":"day","group":"time","t":"DAY","en":"the day","icon":"wx:sun"},{"id":"spring","group":"time","t":"","skip":true},{"id":"maybe","group":"time","t":"MAYBE","en":"maybe","sure":false}],"groups":[{"id":"time","en":"Time"}]}"#
        let file = try XCTUnwrap(LangLevel2.decode(Data(text.utf8)))
        let merged = file.merged(into: base)
        XCTAssertEqual(merged.word(id: "sun")?.t, "SUN1")
        XCTAssertEqual(merged.words.filter { $0.id == "sun" }.count, 1)
        XCTAssertNil(merged.word(id: "spring"))
        XCTAssertEqual(merged.word(id: "maybe")?.sure, false)
        XCTAssertTrue(merged.mustNotMeet("day", "sun"))
        XCTAssertTrue(merged.groups.contains { $0.id == "time" })
    }

    func testLanguageWithoutLevel2StillWorks() {
        let base = LanguagePack(language: LanguageInfo(code: "zz", en: "Nothing"),
                                words: [LanguageWord(id: "sun", group: "weather", t: "sol", en: "the sun", icon: "wx:sun")])
        XCTAssertNil(LangLevel2.load(code: "zz"))
        XCTAssertEqual(LangLevel2.merged(base), base)
        let ctx = LangPlusContext(pack: base, loadsPlus: false, voiceLookup: { _ in nil })
        XCTAssertFalse(LangUnits.feature.available(ctx))
        XCTAssertNotNil(ctx.get("w:sun"))
    }

    // MARK: The filler

    func testFillerSpanishRules() throws {
        let base = try XCTUnwrap(pack("es"))
        let file = try XCTUnwrap(level2("es"))
        // Facts only.
        let eats = LangFiller.fill("eatsfood", values: ["animal": "golden", "food": "insect"], level2: file, pack: base)
        XCTAssertNotNil(eats)
        XCTAssertNil(LangFiller.fill("eatsfood", values: ["animal": "golden", "food": "bamboo"], level2: file, pack: base))
        // Colour agrees with a feminine animal.
        let colour = try XCTUnwrap(LangFiller.fill("iscolour", values: ["animal": "golden", "colour": "yellow"], level2: file, pack: base))
        XCTAssertTrue(colour.t.contains("amarilla"), colour.t)
        XCTAssertFalse(colour.t.contains("{"))
        XCTAssertEqual(colour.en.first, "T")
        // Authored and live phrases are never filled from free values.
        XCTAssertNil(LangFiller.fill("feels", values: ["animal": "golden", "feeling": "happy"], level2: file, pack: base))
        XCTAssertNil(LangFiller.fill("todayweather", values: ["weather": "issunny"], level2: file, pack: base))
        // Live: from the real weather only.
        let rain = LangFiller.live("todayweather", level2: file, pack: base, weather: LangWeatherNow(mood: "rainy"))
        XCTAssertNotNil(rain)
        XCTAssertNil(LangFiller.live("todayweather", level2: file, pack: base, weather: LangWeatherNow(mood: "clearNight")))
        XCTAssertNotNil(LangFiller.live("todayis", level2: file, pack: base, weather: LangWeatherNow()))
        // "not" lists.
        XCTAssertNil(LangFiller.fill("ican", values: ["activity": "hangs"], level2: file, pack: base))
        // Sensible clothes only.
        XCTAssertNil(LangFiller.fill("whenwear", values: ["weather": "iscold", "clothes": "sunhat"], level2: file, pack: base))
        XCTAssertNotNil(LangFiller.fill("whenwear", values: ["weather": "iscold", "clothes": "scarf"], level2: file, pack: base))
        // No repeats, no missing or extra slots, nouns only where asked.
        XCTAssertNil(LangFiller.fill("and", values: ["animal": "golden", "animal2": "golden"], level2: file, pack: base))
        XCTAssertNil(LangFiller.fill("and", values: ["animal": "golden"], level2: file, pack: base))
        XCTAssertNil(LangFiller.fill("whois", values: ["animal": "golden", "x": "y"], level2: file, pack: base))
        XCTAssertNil(LangFiller.fill("whatis", values: ["thing": "issunny"], level2: file, pack: base))
        XCTAssertNotNil(LangFiller.fill("whatis", values: ["thing": "sun"], level2: file, pack: base))
        // A word outside the slot's groups is refused.
        XCTAssertNil(LangFiller.fill("lookbody", values: ["body": "sun"], level2: file, pack: base))
        // Unknown animal or word.
        XCTAssertNil(LangFiller.fill("whois", values: ["animal": "unicorn"], level2: file, pack: base))
    }

    func testFillerRussianUsesObjectForms() throws {
        let base = try XCTUnwrap(pack("ru"))
        let file = try XCTUnwrap(level2("ru"))
        let sentence = try XCTUnwrap(LangFiller.fill("isee", values: ["animal": "golden"], level2: file, pack: base))
        let obj = try XCTUnwrap(file.animalForms["golden"]?.obj?.t)
        XCTAssertTrue(sentence.t.lowercased().contains(obj.lowercased()), sentence.t)
        XCTAssertFalse(sentence.tr.isEmpty)
    }

    func testFillerNeverLeavesGapsInAnyLanguage() throws {
        for code in level2Codes() {
            guard let base = pack(code), let file = level2(code) else { continue }
            for unit in file.units {
                for id in unit.phrases {
                    let made = LangFiller.examples(id, unit: unit, level2: file, pack: base, weather: LangWeatherNow(mood: "sunny"))
                    for sentence in made {
                        XCTAssertFalse(sentence.t.contains("{") || sentence.t.contains("}"), "\(code) \(id): \(sentence.t)")
                        XCTAssertFalse(sentence.en.contains("{"), "\(code) \(id): \(sentence.en)")
                        XCTAssertFalse(sentence.t.isEmpty)
                    }
                    if let phrase = file.phrase(id), phrase.fill == "authored" { XCTAssertTrue(made.isEmpty) }
                }
            }
            // Every "facts" sentence it makes is backed by the records.
            for animal in file.facts.keys {
                for food in file.facts[animal]?["eats"] ?? [] {
                    _ = LangFiller.fill("eatsfood", values: ["animal": animal, "food": food], level2: file, pack: base)
                }
                let notFood = base.words.first { $0.group == "weather" }?.id ?? "sun"
                XCTAssertNil(LangFiller.fill("eatsfood", values: ["animal": animal, "food": notFood], level2: file, pack: base))
            }
        }
    }

    func testFillerRefusesUnsurePatterns() throws {
        let base = LanguagePack(language: LanguageInfo(code: "xx"),
                                animals: ["golden": LanguageAnimalName(t: "frog", en: "the frog")])
        let text = #"{"code":"xx","phrases":[{"id":"whois","en":"Who is it? {animal}.","t":"Who? {animal}.","sure":false,"slots":{"animal":{"from":"animals","form":"t"}},"fill":"any"},{"id":"whereis","en":"Where is {animal}?","t":"Where {animal}?","slots":{"animal":{"from":"animals","form":"t"}},"fill":"any"},{"id":"favourite","en":"My favourite animal is {animal}.","t":"","skip":true,"slots":{"animal":{"from":"animals","form":"t"}},"fill":"any"}]}"#
        let file = try XCTUnwrap(LangLevel2.decode(Data(text.utf8)))
        XCTAssertNil(LangFiller.fill("whois", values: ["animal": "golden"], level2: file, pack: base))
        XCTAssertNil(LangFiller.fill("favourite", values: ["animal": "golden"], level2: file, pack: base))
        XCTAssertEqual(LangFiller.fill("whereis", values: ["animal": "golden"], level2: file, pack: base)?.t, "Where frog?")
    }
}
