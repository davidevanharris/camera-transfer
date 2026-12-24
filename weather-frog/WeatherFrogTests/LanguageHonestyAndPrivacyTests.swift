import XCTest
@testable import WeatherFrog

/// Language Animals said honestly (Core/LanguageHonesty.swift): the "not yet checked by speakers" line and the
/// dotted mark on unsure words. And the words of "Privacy and your child" (Core/PrivacyPage.swift).
final class LanguageHonestyAndPrivacyTests: XCTestCase {
    private func file(reviewed: String?) -> Data {
        let line = reviewed.map { "\"reviewed\": \($0)," } ?? ""
        let json = """
        {
          "version": 1,
          \(line)
          "language": { "code": "bzj", "en": "Belize Kriol", "own": "Bileez Kriol", "dir": "ltr", "voices": [] },
          "animals": {
            "golden": { "t": "di goal spring chikin", "en": "the golden frog", "say": "dee GOAL spring CHIK-in", "sure": false },
            "sihek": { "t": "di kingfisha", "en": "the kingfisher", "sure": true }
          },
          "words": [
            { "id": "sun", "group": "weather", "t": "di son", "en": "the sun", "sure": true },
            { "id": "scarf", "group": "clothes", "t": "wahn skaaf", "en": "a scarf", "sure": false },
            { "id": "moon", "group": "weather", "t": "di moon", "en": "the moon" },
            { "id": "hat", "group": "clothes", "t": "wahn hat", "en": "a hat", "sure": "no" }
          ],
          "moods": { "sunny": { "t": "Ih soni.", "en": "It is sunny." } }
        }
        """
        return Data(json.utf8)
    }

    // MARK: "reviewed"

    func testAFileThatDoesNotSayIsNotReviewed() throws {
        let pack = try XCTUnwrap(LanguagePack.decode(file(reviewed: nil)))
        XCTAssertFalse(pack.reviewed)
        XCTAssertEqual(pack.notCheckedNotice,
                       "These words have not yet been checked by speakers of Belize Kriol. Tell a grown-up if something looks wrong.")
    }

    func testReviewedIsReadFromTheFile() throws {
        XCTAssertFalse(try XCTUnwrap(LanguagePack.decode(file(reviewed: "false"))).reviewed)
        let read = try XCTUnwrap(LanguagePack.decode(file(reviewed: "true")))
        XCTAssertTrue(read.reviewed)
        XCTAssertNil(read.notCheckedNotice)
        // Anything that is not a plain true counts as not reviewed, and never stops the file from loading.
        XCTAssertFalse(try XCTUnwrap(LanguagePack.decode(file(reviewed: "\"yes\""))).reviewed)
        XCTAssertFalse(try XCTUnwrap(LanguagePack.decode(file(reviewed: "1"))).reviewed)
    }

    func testAPackMadeInCodeIsNotReviewedUnlessItSaysSo() {
        XCTAssertFalse(LanguagePack(language: LanguageInfo(code: "es", en: "Spanish")).reviewed)
        let spanish = LanguagePack(language: LanguageInfo(code: "es", en: "Spanish"), reviewed: true)
        XCTAssertTrue(spanish.reviewed)
        XCTAssertNil(spanish.notCheckedNotice)
        XCTAssertEqual(LanguagePack.notCheckedNotice(languageName: "Spanish"),
                       "These words have not yet been checked by speakers of Spanish. Tell a grown-up if something looks wrong.")
    }

    /// Every language in the app says so until its file is marked as read by speakers, and names itself in the line.
    func testBundledLanguagesShowTheLineUntilReviewed() {
        for pack in LanguageLibrary.packs {
            if pack.reviewed {
                XCTAssertNil(pack.notCheckedNotice, pack.code)
            } else {
                XCTAssertEqual(pack.notCheckedNotice, LanguagePack.notCheckedNotice(languageName: pack.language.en), pack.code)
                XCTAssertTrue(pack.notCheckedNotice?.contains(pack.language.en) ?? false, pack.code)
            }
        }
    }

    // MARK: "sure"

    func testOnlyAPlainFalseMarksAWordAsStillBeingChecked() throws {
        let pack = try XCTUnwrap(LanguagePack.decode(file(reviewed: nil)))
        XCTAssertEqual(pack.word(id: "sun")?.isStillBeingChecked, false)
        XCTAssertEqual(pack.word(id: "scarf")?.isStillBeingChecked, true)
        // A word that does not say, or says something that is not true or false, is not marked.
        XCTAssertEqual(pack.word(id: "moon")?.isStillBeingChecked, false)
        XCTAssertEqual(pack.word(id: "hat")?.isStillBeingChecked, false)
        XCTAssertEqual(pack.animals["golden"]?.isStillBeingChecked, true)
        XCTAssertEqual(pack.animals["sihek"]?.isStillBeingChecked, false)
        XCTAssertEqual(LanguagePack.stillBeingCheckedLabel, "still being checked")
    }

    /// The Belize Kriol file in the app marks its unsure words; the other first languages mark none. (The newer
    /// languages may mark words "sure": false until speakers have checked them, as Kriol does.)
    func testOnlyKriolHasWordsStillBeingChecked() {
        for pack in LanguageLibrary.packs where ["en", "es", "fr", "pt", "ru", "it", "he"].contains(pack.code) {
            XCTAssertEqual(pack.words.filter(\.isStillBeingChecked).map(\.id), [], pack.code)
        }
    }

    // MARK: Privacy and your child

    func testPrivacyPageSaysWhatTheAppDoes() {
        let text = PrivacyPage.allText
        XCTAssertEqual(PrivacyPage.title, "Privacy and your child")
        for needed in ["It has no accounts, no ads and no tracking.",
                       "What is kept on this device", "What the app asks the internet for",
                       "Open-Meteo", "US National Weather Service", "RainViewer", "Apple", "Wikimedia Commons",
                       "latitude and longitude", "rounded to about 1 kilometre",
                       "only for places in or near the United States",
                       "The microphone is off.", "until a grown-up turns speaking practice on",
                       "Your child's voice is checked on this device. It is never saved and never sent anywhere.",
                       "Words are spoken by the voices that are already on this device."] {
            XCTAssertTrue(text.contains(needed), "the page should say: \(needed)")
        }
    }

    func testPrivacyPageHasNoLinksAndClaimsNoCertificate() {
        let text = PrivacyPage.allText.lowercased()
        for word in ["http", "www.", "coppa", "gdpr", "certif", "compliant", "compliance", "approved", "kidsafe", "guarantee"] {
            XCTAssertFalse(text.contains(word), "the page must not contain \"\(word)\"")
        }
        // Each part has a heading (the opening paragraph alone has none) and something to read.
        XCTAssertEqual(PrivacyPage.parts.filter { $0.heading.isEmpty }.count, 1)
        XCTAssertEqual(Set(PrivacyPage.parts.map(\.id)).count, PrivacyPage.parts.count)
        for part in PrivacyPage.parts {
            XCTAssertFalse(part.paragraphs.isEmpty && part.points.isEmpty, part.heading)
        }
    }

    /// What the page promises about the microphone and about rounding is what the code does.
    func testPrivacyPromisesMatchTheCode() {
        // The microphone setting starts off.
        XCTAssertFalse(LangSettings().mic)
        // "Rounded to about 1 kilometre": two decimals.
        XCTAssertEqual(WatchPlaceContext.rounded(45.515234), 45.52, accuracy: 0.000001)
        // Warnings are asked for only in or near the United States.
        XCTAssertTrue(WeatherService.couldBeInUS(latitude: 45.5, longitude: -122.7))
        XCTAssertFalse(WeatherService.couldBeInUS(latitude: 38.7, longitude: -9.1))
    }
}
