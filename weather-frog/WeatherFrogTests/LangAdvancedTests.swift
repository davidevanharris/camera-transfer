import XCTest
@testable import WeatherFrog

// Language Animals levels 3 to 6 (docs/language-advanced-spec.md, section 7): the engine, against the shared
// fixture web/tests/fixtures/langplus-advanced.json (also read by the web tests) and the real level files.
final class LangAdvancedTests: XCTestCase {
    private var repo: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private var fixture: [String: Any] {
        let url = repo.appendingPathComponent("web/tests/fixtures/langplus-advanced.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    private var expect: [String: Any] { fixture["expect"] as? [String: Any] ?? [:] }

    private var sample: LangLevelFile? {
        guard let level = fixture["level"],
              let data = try? JSONSerialization.data(withJSONObject: level) else { return nil }
        return LangAdvanced.decodeLevel(data, code: "es", level: 3, strict: false)
    }

    private var framework: LangAdvFramework? {
        guard let data = try? Data(contentsOf: repo.appendingPathComponent("web/data/lang/advanced-framework.json")) else { return nil }
        return LangAdvanced.decodeFramework(data)
    }

    private func drill(_ id: String) -> LangAdvDrill? {
        sample?.units.flatMap { $0.drills }.first { $0.id == id }
    }

    private func result(_ name: String) -> LangAdvResult? { LangAdvResult(rawValue: name) }

    // MARK: Fixture and framework

    func testFixtureAndFrameworkDecode() throws {
        let level = try XCTUnwrap(sample, "the shared fixture is missing or does not decode")
        XCTAssertEqual(level.units.count, 2)
        XCTAssertEqual(level.units[0].title.t, "Ayer en el sendero")
        XCTAssertEqual(level.units[0].grammar.first?.table?.rows.count, 3)
        XCTAssertNil(level.units[1].grammar.first?.table, "a null table is read as no table")
        // The unknown drill type is skipped, not fatal.
        XCTAssertEqual(level.units[0].drills.count, expect["drillCount"] as? Int)
        XCTAssertFalse(level.units[0].drills.contains { $0.id == "l3u01-d11" })
        XCTAssertEqual(level.units[0].texts.first?.questions.first?.answer, .index(0))
        XCTAssertEqual(level.units[0].texts.first?.questions[1].answer, .truth(true))
        XCTAssertEqual(level.units[0].texts.first?.questions[2].answer, .texts(["una rana", "rana"]))

        let fw = try XCTUnwrap(framework)
        XCTAssertEqual(fw.bands.map { $0.id }, ["u11", "s1", "s2", "ug", "gr"])
        XCTAssertEqual(fw.languages["bzj"]?.levels, [3, 4])
        XCTAssertEqual(fw.levels.map { $0.level }, [3, 4, 5, 6])
        XCTAssertFalse(fw.level(3)?.cando.isEmpty ?? true)
        XCTAssertFalse(fw.honesty.isEmpty)
        XCTAssertNotNil(fw.formKeys["es"]?["v"])
    }

    func testDamagedInputIsEmptyNotFatal() {
        XCTAssertNil(LangAdvanced.decodeLevel(Data("not json".utf8), code: "es", level: 3, strict: false))
        let odd = Data(#"{"version":1,"level":3,"code":"es","units":[{"id":"l3u01","words":[{"id":"x","forms":{"g":"m","anim":true,"n":3}}],"drills":[{"type":"cloze"},{"type":7}],"title":"Plain title"}]}"#.utf8)
        let file = LangAdvanced.decodeLevel(odd, code: "es", level: 3, strict: false)
        XCTAssertEqual(file?.units.first?.title.en, "Plain title")
        XCTAssertEqual(file?.units.first?.words.first?.forms["anim"], "true")
        XCTAssertEqual(file?.units.first?.drills.count, 1)
    }

    // MARK: Who sees what

    func testBandRules() {
        for case let row as [String: Any] in expect["offered"] as? [Any] ?? [] {
            let band = row["band"] as? String ?? ""
            let code = row["code"] as? String ?? ""
            let levels = LangAdvanced.offeredLevels(band: band, code: code, framework: framework)
            XCTAssertEqual(levels, row["levels"] as? [Int], "\(band) \(code)")
            XCTAssertEqual(LangAdvanced.trackOrder(band: band, levels: levels), row["track"] as? [Int], "\(band) \(code)")
            // The same with no framework file at all.
            XCTAssertEqual(LangAdvanced.offeredLevels(band: band, code: code, framework: nil), row["levels"] as? [Int])
        }
        for band in LangAdvanced.bandIDs + ["", "nonsense"] {
            for code in ["en", "es", "fr", "pt", "ru", "it", "he", "bzj", "xx"] {
                let levels = LangAdvanced.offeredLevels(band: band, code: code, framework: framework)
                if !LangAdvanced.olderBands.contains(band) { XCTAssertEqual(levels, [1, 2]) }
                if code == "bzj" { XCTAssertLessThanOrEqual(levels.max() ?? 0, 4) }
            }
        }
        XCTAssertTrue(LangAdvanced.studyLevels(band: "u11", code: "es", framework: framework).isEmpty)
    }

    func testSettingsShape() throws {
        let suite = "LangAdvancedTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LangProgressStore(defaults: defaults)
        XCTAssertEqual(store.learnerBand, "u11")
        XCTAssertFalse(store.isOlderLearner)
        store.setLearnerBand("s2", by: "card")
        XCTAssertEqual(store.learnerBand, "s2")
        XCTAssertTrue(store.isOlderLearner)
        XCTAssertEqual(store.settings.extra["learner"], .object(["band": .string("s2"), "by": .string("card")]))
        store.setAdvChoice("es", LangAdvChoice(level: 4, said: 4, placed: true))
        // Read back from the saved bytes, as the next launch would.
        let again = LangProgressStore(defaults: defaults)
        XCTAssertEqual(again.learnerBand, "s2")
        XCTAssertEqual(again.advChoice("es"), LangAdvChoice(level: 4, said: 4, placed: true))
        XCTAssertNil(again.advChoice("fr"))
        XCTAssertFalse(again.olderLineHidden)
        again.setOlderLineHidden(true)
        XCTAssertEqual(again.settings.extra["learnerLine"], .bool(false))
        XCTAssertTrue(again.olderLineHidden)
        again.clearLearnerBand()
        XCTAssertEqual(again.learnerBand, "u11")
        again.setLearnerBand("u11")
        XCTAssertNil(again.settings.extra["learner"])
    }

    // MARK: Answers

    func testNormalise() {
        for case let row as [String: Any] in expect["normalise"] as? [Any] ?? [] {
            let code = row["code"] as? String ?? ""
            XCTAssertEqual(LangAdvanced.normalise(row["in"] as? String ?? "", code: code), row["out"] as? String, code)
        }
    }

    func testChecksFromFixture() throws {
        let rows = expect["checks"] as? [Any] ?? []
        XCTAssertFalse(rows.isEmpty)
        for case let row as [String: Any] in rows {
            let id = row["drill"] as? String ?? ""
            let d = try XCTUnwrap(drill(id), id)
            let given: LangAdvAnswer
            if let index = row["index"] as? Int {
                given = .index(index)
            } else if let order = row["order"] as? [Int] {
                given = .order(order)
            } else {
                let texts = row["given"] as? [String] ?? []
                given = texts.count == 1 ? .text(texts[0]) : .texts(texts)
            }
            let check = LangAdvanced.checkAnswer(d, given: given, code: "es")
            XCTAssertEqual(check.result, result(row["result"] as? String ?? ""), "\(id) \(given)")
            if let at = row["firstDifference"] as? Int { XCTAssertEqual(check.firstDifference, at, id) }
        }
    }

    func testAccentSlipIsHelpedAndUnknownTranslationIsJudged() throws {
        let cloze = try XCTUnwrap(drill("l3u01-d1"))
        let slip = LangAdvanced.checkAnswer(cloze, given: .text("caminámos"), code: "es")
        XCTAssertEqual(slip.result, .helped)
        XCTAssertEqual(slip.note, LangAdvanced.accentNote)
        XCTAssertEqual(slip.show, "caminamos")
        let translate = try XCTUnwrap(drill("l3u01-d7"))
        let unknown = LangAdvanced.checkAnswer(translate, given: .text("Una rana fue vista por nosotros."), code: "es")
        XCTAssertEqual(unknown.result, .judge, "the app never says an unlisted translation is wrong")
        XCTAssertEqual(unknown.show, "Vimos una rana.")
        XCTAssertEqual(LangAdvResult.judge.stored, .wrong)
        let near = LangAdvanced.checkAnswer(translate, given: .text("Veímos una rana"), code: "es")
        XCTAssertEqual(near.result, .helped)
        XCTAssertEqual(near.note, "The past of 'ver' is vimos.")
        let match = try XCTUnwrap(drill("l3u01-d4"))
        XCTAssertEqual(LangAdvanced.checkAnswer(match, given: .pairs([0, 1, 2]), code: "es").result, .right)
        XCTAssertEqual(LangAdvanced.checkAnswer(match, given: .pairs([1, 0, 2]), code: "es").result, .wrong)
    }

    func testReadingQuestions() throws {
        let text = try XCTUnwrap(sample?.units[0].texts.first)
        XCTAssertEqual(LangAdvanced.checkQuestion(text.questions[0], given: .index(0), code: "es").result, .right)
        XCTAssertEqual(LangAdvanced.checkQuestion(text.questions[1], given: .index(1), code: "es").result, .right)
        XCTAssertEqual(LangAdvanced.checkQuestion(text.questions[1], given: .index(0), code: "es").result, .wrong)
        XCTAssertEqual(LangAdvanced.checkQuestion(text.questions[2], given: .text("Rana."), code: "es").result, .right)
        XCTAssertEqual(LangAdvanced.checkQuestion(text.questions[2], given: .text("un sapo"), code: "es").result, .judge)
    }

    // MARK: Generated drills and sets

    func testTableAndFormDrills() throws {
        let unit = try XCTUnwrap(sample?.units[0])
        let entry = try XCTUnwrap(unit.grammar.first)
        var rng = LangAdvRNG(seed: 7)
        let tables = LangAdvanced.tableDrills(entry, count: 3, hide: 2, rng: &rng)
        XCTAssertEqual(tables.count, 3)
        for case .table(let t) in tables {
            XCTAssertEqual(t.hide.count, 2)
            let answers = t.hide.compactMap { entry.table?.cell($0[0], $0[1])?.t }
            XCTAssertEqual(answers.count, 2)
            XCTAssertEqual(LangAdvanced.checkAnswer(.table(t), given: .texts(answers), code: "es").result, .right)
            XCTAssertEqual(LangAdvanced.checkAnswer(.table(t), given: .texts(["x", "y"]), code: "es").result, .wrong)
        }
        let walk = try XCTUnwrap(unit.words.first { $0.id == "caminar" })
        let forms = LangAdvanced.formDrills(walk, code: "es", framework: framework)
        XCTAssertEqual(forms.map { $0.id }.sorted(), ["caminar#f.pret.1s", "caminar#f.pret.3p"], "the infinitive equal to the word is not asked")
        let first = try XCTUnwrap(forms.first { $0.id == "caminar#f.pret.1s" })
        XCTAssertEqual(LangAdvanced.checkAnswer(first, given: .text("caminé"), code: "es").result, .right)
        XCTAssertEqual(LangAdvanced.checkAnswer(first, given: .text("camine"), code: "es").result, .helped)
        // A noun's gender is never asked.
        let trail = try XCTUnwrap(unit.words.first { $0.id == "sendero" })
        XCTAssertEqual(LangAdvanced.formDrills(trail, code: "es", framework: framework).map { $0.id }, ["sendero#f.pl"])
    }

    func testVoiceFallbacks() throws {
        let unit = try XCTUnwrap(sample?.units[0])
        var rng = LangAdvRNG(seed: 3)
        let quiet = LangAdvanced.buildSet(unit, size: 30, hasVoice: false, code: "es", framework: framework, rng: &rng)
        XCTAssertFalse(quiet.contains { $0.needsVoice }, "with no voice nothing needs one")
        XCTAssertFalse(quiet.contains { $0.type == "minpair" || $0.type == "dictation" })
        XCTAssertTrue(quiet.contains { $0.type == "lookcover" })
        XCTAssertTrue(quiet.contains { if case .listen(let d) = $0 { return d.asText } else { return false } })
        for case .table(let t) in quiet { XCTAssertNotNil(t.table); XCTAssertFalse(t.hide.isEmpty) }
        for case .forms(let f) in quiet { XCTAssertNotNil(f.resolved) }
        var rng2 = LangAdvRNG(seed: 3)
        let voiced = LangAdvanced.buildSet(unit, size: 30, hasVoice: true, code: "es", framework: framework, rng: &rng2)
        XCTAssertTrue(voiced.contains { $0.type == "minpair" })
        XCTAssertTrue(voiced.contains { $0.type == "dictation" })
        var rng3 = LangAdvRNG(seed: 3)
        XCTAssertEqual(LangAdvanced.buildSet(unit, size: 10, hasVoice: true, code: "es", rng: &rng3).count, 10)
        var rng4 = LangAdvRNG(seed: 3)
        let only = LangAdvanced.buildSet(unit, size: 10, kinds: ["cloze"], hasVoice: true, code: "es", rng: &rng4)
        XCTAssertEqual(Set(only.map { $0.type }), ["cloze"])
    }

    // MARK: Reader

    func testGloss() throws {
        let level = try XCTUnwrap(sample)
        let text = try XCTUnwrap(level.units[0].texts.first)
        let index = LangAdvanced.wordIndex([level])
        for case let row as [String: Any] in expect["gloss"] as? [Any] ?? [] {
            let hit = LangAdvanced.glossAt(text, paragraph: row["paragraph"] as? Int ?? 0, offset: row["offset"] as? Int ?? 0,
                                           index: index, code: "es")
            let wanted = row["en"] as? String
            XCTAssertEqual(hit?.en, wanted, "\(row)")
            if let base = row["base"] as? String { XCTAssertEqual(hit?.base, base) }
        }
        XCTAssertEqual(index.lookup("senderos", code: "es")?.word.id, "sendero", "forms without their article are found")
        XCTAssertEqual(index.lookup("caminé", code: "es")?.key, "v3:caminar")

        // Hebrew: a word with a one-letter prefix is found by its stem; points are ignored.
        var book = LangAdvWord(id: "book", t: "ספר", en: "book", pos: "n")
        book.nq = "סֵפֶר"
        let he = LangLevelFile(level: 3, code: "he", units: [LangAdvUnit(id: "l3u01", words: [book])])
        let heText = LangAdvText(id: "t", body: ["אני קורא בספר."])
        let heIndex = LangAdvanced.wordIndex([he])
        let tapped = try XCTUnwrap(Array("אני קורא בספר.").firstIndex(of: "ב"))
        XCTAssertEqual(LangAdvanced.glossAt(heText, paragraph: 0, offset: tapped, index: heIndex, code: "he")?.en, "book")
        XCTAssertEqual(heIndex.lookup("סֵפֶר", code: "he")?.word.id, "book")
        XCTAssertNil(LangAdvanced.glossAt(heText, paragraph: 4, offset: 0, index: heIndex, code: "he"))
    }

    // MARK: Grammar reference

    func testGrammarSearchIgnoresAccents() throws {
        let level = try XCTUnwrap(sample)
        for case let row as [String: Any] in expect["grammarSearch"] as? [Any] ?? [] {
            let hits = LangAdvanced.searchGrammar([level], framework: nil, query: row["query"] as? String ?? "", code: "es")
            XCTAssertEqual(hits.map { $0.pointID }, row["ids"] as? [String], "\(row)")
        }
        XCTAssertEqual(LangAdvanced.searchGrammar([level], framework: nil, query: "", code: "es").count, 2)
        XCTAssertTrue(LangAdvanced.searchGrammar([level], framework: nil, query: "zzzz", code: "es").isEmpty)
    }

    // MARK: Writing desk

    func testMirror() throws {
        let m = try XCTUnwrap(expect["mirror"] as? [String: Any])
        let writing = try XCTUnwrap(sample?.units[0].writing.first { $0.id == m["writing"] as? String })
        let mirror = LangAdvanced.mirror(m["draft"] as? String ?? "", writing: writing, code: "es")
        XCTAssertEqual(mirror.words, m["words"] as? Int)
        XCTAssertEqual(mirror.used, m["used"] as? [String])
        XCTAssertEqual(mirror.repeated, m["repeated"] as? [String])
        XCTAssertEqual(mirror.longest.first, m["longestFirst"] as? String)
        XCTAssertEqual(mirror.range, [20, 60])
        let empty = LangAdvanced.mirror("", writing: nil, code: "es")
        XCTAssertEqual(empty.words, 0)
        XCTAssertTrue(empty.used.isEmpty && empty.longest.isEmpty && empty.repeated.isEmpty)
    }

    // MARK: Level check

    func testPlacementStaircase() {
        for case let row as [String: Any] in expect["placement"] as? [Any] ?? [] {
            var state = LangAdvPlacementState(levels: row["levels"] as? [Int] ?? [], start: row["start"] as? Int ?? 3)
            var after: [Int] = []
            var doneAt: Int?
            for (i, right) in (row["answers"] as? [Bool] ?? []).enumerated() {
                state = LangAdvanced.stepPlacement(state, right: right)
                after.append(state.level)
                if state.done && doneAt == nil { doneAt = i + 1 }
            }
            XCTAssertEqual(after, row["levelsAfter"] as? [Int], "\(row)")
            XCTAssertEqual(doneAt, row["done"] as? Int)
            XCTAssertEqual(LangAdvanced.placementResult(state), row["result"] as? Int)
        }
        var long = LangAdvPlacementState(levels: [3, 4], start: 3)
        for i in 0..<30 { long = LangAdvanced.stepPlacement(long, right: i % 3 == 0) }
        XCTAssertTrue(long.done)
        XCTAssertLessThanOrEqual(long.asked, LangAdvanced.placementMost)
        XCTAssertEqual(LangAdvanced.placementLine(4), "Level 4 looks like a good place to start")
    }

    // MARK: Loader

    func testLoaderRefusesFilesThatFailTheChecks() throws {
        let level = try XCTUnwrap(fixture["level"])
        let data = try JSONSerialization.data(withJSONObject: level)
        XCTAssertNil(LangAdvanced.decodeLevel(data, code: "es", level: 3), "two units is not a level")
        var ten = try XCTUnwrap(sample)
        ten.units = (1...10).map { LangAdvUnit(id: String(format: "l3u%02d", $0)) }
        XCTAssertTrue(LangAdvanced.isValid(ten, code: "es", level: 3))
        XCTAssertFalse(LangAdvanced.isValid(ten, code: "fr", level: 3))
        XCTAssertFalse(LangAdvanced.isValid(ten, code: "es", level: 4))
        ten.units.swapAt(0, 1)
        XCTAssertFalse(LangAdvanced.isValid(ten, code: "es", level: 3), "units out of order")
        XCTAssertNil(LangAdvanced.loadLevel(code: "zz", level: 3), "a missing file is nil, not a crash")
    }

    func testRealLevelFilesLoadAndBuildSets() {
        let folder = repo.appendingPathComponent("web/data/lang")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter {
            $0.range(of: #"^[a-z]+\.level[3-6]\.json$"#, options: .regularExpression) != nil
        }
        for name in names.sorted() {
            let parts = name.split(separator: ".")
            let code = String(parts[0])
            let level = Int(parts[1].dropFirst("level".count)) ?? 0
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { continue }
            guard let file = LangAdvanced.decodeLevel(data, code: code, level: level) else {
                XCTFail("\(name) is refused by the loader")
                continue
            }
            if code == "bzj" { XCTAssertLessThanOrEqual(level, 4) }
            var rng = LangAdvRNG(seed: UInt64(level))
            let unit = file.units[0]
            let set = LangAdvanced.buildSet(unit, size: 10, hasVoice: code != "bzj", code: code, framework: framework, rng: &rng)
            XCTAssertFalse(set.isEmpty, "\(name): no practice set")
            if code == "bzj" { XCTAssertFalse(set.contains { $0.needsVoice }, name) }
            if let text = unit.texts.first, let para = text.body.first {
                let index = LangAdvanced.wordIndex([file])
                _ = LangAdvanced.glossAt(text, paragraph: 0, offset: max(0, para.count / 2), index: index, code: code)
            }
        }
    }

    // MARK: Saved record and honesty

    func testRecordKeepsDraftsAndUnknownFields() throws {
        let suite = "LangAdvancedTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data(#"{"v":1,"units":{"l4u03":{"read":["l4u03-t1"],"sets":2,"wrote":[],"later":1}},"drafts":{},"mine":["v4:cuenca"],"future":true}"#.utf8),
                     forKey: LangAdvStore.prefix + "es")
        let store = LangAdvStore(code: "es", defaults: defaults)
        XCTAssertEqual(store.unit("l4u03").sets, 2)
        XCTAssertEqual(store.record.mine, ["v4:cuenca"])
        store.saveDraft("l4u03-w1", unit: "l4u03", text: "Hola", ticks: [true, false], at: 1_798_100_000_000)
        store.markRead(unit: "l4u03", text: "l4u03-t2")
        store.finishedSet(unit: "l4u03")
        let again = LangAdvStore(code: "es", defaults: defaults)
        XCTAssertEqual(again.draft("l4u03-w1"), LangAdvDraft(text: "Hola", ticks: [true, false], at: 1_798_100_000_000))
        XCTAssertEqual(again.unit("l4u03").read, ["l4u03-t1", "l4u03-t2"])
        XCTAssertEqual(again.unit("l4u03").sets, 3)
        XCTAssertEqual(again.unit("l4u03").wrote, ["l4u03-w1"])
        XCTAssertEqual(again.record.extra["future"], .bool(true))
        XCTAssertEqual(again.unit("l4u03").extra["later"], .int(1))
        again.deleteDraft("l4u03-w1")
        XCTAssertNil(again.draft("l4u03-w1"))
        again.saveDraft("a", unit: "u", text: "x", ticks: [], at: 1)
        again.clearDrafts()
        XCTAssertTrue(LangAdvStore(code: "es", defaults: defaults).record.drafts.isEmpty)
    }

    func testNoScoreWordsOnTheScreens() throws {
        let source = try String(contentsOf: repo.appendingPathComponent("WeatherFrog/LanguagePlus/LangAdvancedViews.swift"), encoding: .utf8)
        let regex = try NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*""#)
        let literals = regex.matches(in: source, range: NSRange(source.startIndex..., in: source)).compactMap {
            Range($0.range, in: source).map { String(source[$0]).lowercased() }
        }
        XCTAssertFalse(literals.isEmpty)
        for literal in literals {
            for banned in ["score", "grade", "per cent", "percent", "streak", "timer", "http"] {
                XCTAssertFalse(literal.contains(banned), "\(literal) contains \(banned)")
            }
        }
    }
}
