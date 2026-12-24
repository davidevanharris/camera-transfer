import Foundation

// Language Animals, said honestly: until speakers of a language have read its words, the screen says so in one
// calm line, and a word the translators were not sure of carries a small dotted mark.
// A language file says it has been read with a top-level "reviewed": true (see LanguagePack.reviewed).

extension LanguagePack {
    /// The line shown for a language that speakers have not read yet.
    static func notCheckedNotice(languageName: String) -> String {
        "These words have not yet been checked by speakers of \(languageName). Tell a grown-up if something looks wrong."
    }

    /// The line to show under the language chooser, or nil once speakers have read this language.
    var notCheckedNotice: String? {
        reviewed ? nil : LanguagePack.notCheckedNotice(languageName: language.en)
    }

    /// What VoiceOver says for the dotted mark on a word the translators were not sure of.
    static let stillBeingCheckedLabel = "still being checked"
}

extension LanguageWord {
    /// True only when the file marks the word as not yet sure ("sure": false). A file that does not say is taken as sure.
    var isStillBeingChecked: Bool { sure == false }
}

extension LanguageAnimalName {
    /// True only when the file marks the name as not yet sure ("sure": false).
    var isStillBeingChecked: Bool { sure == false }
}
