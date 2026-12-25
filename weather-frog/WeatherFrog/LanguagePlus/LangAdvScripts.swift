import Foundation

/// Levels 3 to 6 in the scripts added with zh, hi, ar, bn, id, ur, de, ja, pcm, arz, mr, vi, te, ha and tr:
/// the answer rules of the framework's `answerRules.normalise` and `answerRules.byLanguage`, the reader's words
/// in text written without spaces (the text's own `tok`, else the longest known words), and the desk's character
/// count. The same rules as the web's js/langplus/adv/core.js. Pure functions; nothing here touches the screen.
struct LangAdvPiece: Equatable {
    var text: String
    /// Offset in characters (as Swift counts them) from the start of the paragraph.
    var start: Int
    var isWord: Bool
}

extension LangAdvanced {
    /// Languages whose study track stops at level 4 (the framework's `languages.<code>.why` says why).
    static let stopAtFour: Set<String> = ["bzj", "pcm", "arz"]
    static let arabicScript: Set<String> = ["ar", "arz", "ur"]
    /// Scripts whose marks are letters or carry meaning (vowel signs, viramas, Japanese voicing marks): the
    /// accent-blind match takes off only Latin combining marks there, never every mark as Foundation's folding does.
    static let markedScripts: Set<String> = ["zh", "ja", "hi", "mr", "bn", "te", "ar", "arz", "ur"]

    /// The note shown with a "helped" answer (the framework's `answerRules.helpedNote`, without the full stop).
    static func helpedNote(_ code: String) -> String {
        switch code {
        case "vi": return "Check the tone marks"
        case "tr", "de": return "Check the special letters"
        case "ha": return "Check the hooked letters"
        case "ar": return "Check the hamza and the letter shapes"
        case "arz", "ur": return "Check the letter shapes"
        case "ja": return "Check: hiragana or katakana"
        case "hi", "mr": return "Check the nasal mark"
        default: return accentNote
        }
    }
    static let helpedNotes: Set<String> = [accentNote, "Check the tone marks", "Check the special letters", "Check the hooked letters",
                                           "Check the hamza and the letter shapes", "Check the letter shapes", "Check: hiragana or katakana",
                                           "Check the nasal mark"]

    private static let digitZeros: [UInt32] = [0x0660, 0x06F0, 0x0966, 0x09E6, 0x0C66, 0xFF10]

    private static func isArabicMark(_ v: UInt32) -> Bool {
        (0x0610...0x061A).contains(v) || (0x064B...0x065F).contains(v) || v == 0x0670 || v == 0x0640
            || (0x06D6...0x06DC).contains(v) || (0x06DF...0x06E8).contains(v) || (0x06EA...0x06ED).contains(v)
    }

    /// Width, digits, joiners and Arabic-script marks; runs inside `normalise` before lower-casing.
    static func scriptRules(_ text: String, code: String) -> String {
        var s = text
        if LangScript.noSpaces(code) || arabicScript.contains(code) { s = s.precomposedStringWithCompatibilityMapping }
        var out = String.UnicodeScalarView()
        for u in s.unicodeScalars {
            let v = u.value
            if v == 0x200B || v == 0x200C || v == 0x200D || v == 0x2060 || v == 0xFEFF { continue }
            if let zero = digitZeros.first(where: { v >= $0 && v <= $0 + 9 }) {
                out.append(Unicode.Scalar(UInt8(0x30 + v - zero)))
                continue
            }
            if arabicScript.contains(code) && isArabicMark(v) { continue }
            if code == "ur" {
                if v == 0x064A || v == 0x0649 { out.append("\u{06CC}"); continue }
                if v == 0x0643 { out.append("\u{06A9}"); continue }
                if v == 0x0647 { out.append("\u{06C1}"); continue }
            }
            if code == "arz" {
                if v == 0x0622 || v == 0x0623 || v == 0x0625 || v == 0x0671 { out.append("\u{0627}"); continue }
                if v == 0x0649 { out.append("\u{064A}"); continue }
            }
            out.append(u)
        }
        var r = String(out)
        if code == "hi" || code == "mr" {
            var plain = String.UnicodeScalarView()
            for u in r.decomposedStringWithCanonicalMapping.unicodeScalars where u.value != 0x093C { plain.append(u) }
            r = String(plain).precomposedStringWithCanonicalMapping
        }
        if code == "tr" { r = r.replacingOccurrences(of: "I", with: "ı").replacingOccurrences(of: "İ", with: "i") }
        return r
    }

    /// The accent-blind key for "helped" and for search, per language. Latin-script languages keep Foundation's
    /// folding; marked scripts lose only Latin combining marks. Then each language's slips: Turkish ı, Vietnamese đ,
    /// Hausa hooked letters, Arabic hamza seats and ة, katakana read as hiragana, chandrabindu as anusvara.
    static func fold(_ text: String, code: String) -> String {
        var s: String
        if markedScripts.contains(code) {
            var kept = String.UnicodeScalarView()
            for u in text.decomposedStringWithCanonicalMapping.unicodeScalars where !(0x0300...0x036F).contains(u.value) { kept.append(u) }
            s = String(kept).precomposedStringWithCanonicalMapping.lowercased()
        } else {
            s = fold(text)
        }
        switch code {
        case "tr": s = s.replacingOccurrences(of: "ı", with: "i")
        case "vi": s = s.replacingOccurrences(of: "đ", with: "d")
        case "ha":
            for (a, b) in [("ɓ", "b"), ("ɗ", "d"), ("ƙ", "k"), ("ƴ", "y")] { s = s.replacingOccurrences(of: a, with: b) }
        case "ar":
            var out = String.UnicodeScalarView()
            for u in s.unicodeScalars {
                switch u.value {
                case 0x0622, 0x0623, 0x0625, 0x0671: out.append("\u{0627}")
                case 0x0649: out.append("\u{064A}")
                case 0x0629: out.append("\u{0647}")
                default: out.append(u)
                }
            }
            s = String(out)
        case "arz": s = s.replacingOccurrences(of: "\u{0629}", with: "\u{0647}")
        case "ja":
            var out = String.UnicodeScalarView()
            for u in s.unicodeScalars {
                if (0x30A1...0x30F6).contains(u.value), let h = Unicode.Scalar(u.value - 0x60) { out.append(h) } else { out.append(u) }
            }
            s = String(out)
        case "hi", "mr": s = s.replacingOccurrences(of: "\u{0901}", with: "\u{0902}")
        default: break
        }
        return s
    }

    /// German: ss for ß and ae, oe, ue for ä, ö, ü (compared as slips, "helped").
    static func germanSpelled(_ text: String) -> String {
        var s = text
        for (a, b) in [("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")] { s = s.replacingOccurrences(of: a, with: b) }
        return s
    }

    /// Vietnamese: the tone mark moved to one fixed place in each syllable, so hoà and hòa (old and new style)
    /// compare the same. Only for comparing; never shown.
    static func viTones(_ text: String) -> String {
        let tones: Set<UInt32> = [0x0300, 0x0301, 0x0303, 0x0309, 0x0323]
        let vowels = Set("aăâeêioôơuưy")
        var out = ""
        var syllable = ""
        func flush() {
            guard !syllable.isEmpty else { return }
            defer { syllable = "" }
            var tone: Unicode.Scalar?
            var base = String.UnicodeScalarView()
            for u in syllable.decomposedStringWithCanonicalMapping.unicodeScalars {
                if tones.contains(u.value) { if tone == nil { tone = u } } else { base.append(u) }
            }
            guard let mark = tone else { out += syllable; return }
            let letters = Array(String(base).precomposedStringWithCanonicalMapping)
            guard let first = letters.firstIndex(where: { vowels.contains($0) }) else { out += syllable; return }
            var last = first
            while last + 1 < letters.count, vowels.contains(letters[last + 1]) { last += 1 }
            var built = ""
            for (i, ch) in letters.enumerated() {
                built.append(ch)
                if i == last { built.unicodeScalars.append(mark) }
            }
            out += built.precomposedStringWithCanonicalMapping
        }
        for ch in text {
            if ch.isLetter || ch.unicodeScalars.allSatisfy({ $0.properties.generalCategory == .nonspacingMark }) { syllable.append(ch) } else { flush(); out.append(ch) }
        }
        flush()
        return out
    }

    /// The pieces of a paragraph written without spaces: the text's own `tok` when its pieces join to the
    /// paragraph exactly, else the longest words `known` accepts (up to eight characters), else one character.
    static func spacelessPieces(_ paragraph: String, tok: [String]?, known: (String) -> Bool) -> [LangAdvPiece] {
        func wordy(_ s: String) -> Bool { s.contains(where: { $0.isLetter || $0.isNumber }) }
        var out: [LangAdvPiece] = []
        if let tok = tok, !tok.isEmpty, tok.joined() == paragraph {
            var at = 0
            for piece in tok where !piece.isEmpty {
                out.append(LangAdvPiece(text: piece, start: at, isWord: wordy(piece)))
                at += piece.count
            }
            return out
        }
        let chars = Array(paragraph)
        var i = 0
        while i < chars.count {
            var length = 1
            if chars[i].isLetter || chars[i].isNumber {
                var n = min(8, chars.count - i)
                while n >= 2 {
                    // A word never takes in punctuation (the lookup ignores marks, so "森林。" would pass as "森林").
                    if chars[i..<(i + n)].allSatisfy({ $0.isLetter || $0.isNumber }), known(String(chars[i..<(i + n)])) { length = n; break }
                    n -= 1
                }
            }
            let text = String(chars[i..<(i + length)])
            out.append(LangAdvPiece(text: text, start: i, isWord: wordy(text)))
            i += length
        }
        return out
    }

    /// The pieces of a reader paragraph in Chinese or Japanese, with the word index as the known words.
    static func readerPieces(_ text: LangAdvText, paragraph: Int, index: LangAdvWordIndex, code: String) -> [LangAdvPiece] {
        guard text.body.indices.contains(paragraph) else { return [] }
        let tok = text.tok.indices.contains(paragraph) ? text.tok[paragraph] : nil
        return spacelessPieces(text.body[paragraph], tok: tok, known: { index.lookup($0, code: code) != nil })
    }

    /// A tap in Chinese or Japanese: the piece under the tap, then runs of up to four pieces that hold it, longest
    /// first, looked up in the word index.
    static func spacelessGloss(_ text: LangAdvText, paragraph: Int, offset: Int, index: LangAdvWordIndex, code: String) -> LangAdvGlossHit? {
        guard text.body.indices.contains(paragraph) else { return nil }
        let chars = Array(text.body[paragraph])
        let words = readerPieces(text, paragraph: paragraph, index: index, code: code).filter { $0.isWord }
        guard let i = words.firstIndex(where: { $0.start <= offset && offset < $0.start + $0.text.count }) else { return nil }
        for length in stride(from: 4, through: 1, by: -1) {
            var s = max(0, i - length + 1)
            while s <= i && s + length <= words.count {
                let lo = words[s].start
                let hi = min(chars.count, words[s + length - 1].start + words[s + length - 1].text.count)
                let surface = String(chars[lo..<hi])
                if let ref = index.lookup(surface, code: code) {
                    return LangAdvGlossHit(surface: surface, en: ref.word.en, base: ref.word.t, wordKey: ref.key, say: ref.word.say)
                }
                s += 1
            }
        }
        return nil
    }

    /// Characters that count in Chinese and Japanese: letters and digits, not punctuation or spaces.
    static func charCount(_ text: String) -> Int { text.filter { $0.isLetter || $0.isNumber }.count }

    /// The desk's mirror in Chinese and Japanese: characters against `chars` (else `words`), listed words found
    /// anywhere in the draft, and the longest sentences in characters. No repeated-word list (no spaces to count by).
    static func spacelessMirror(_ draft: String, writing: LangAdvWriting?, code: String) -> LangAdvMirror {
        let flat = fold(normalise(draft, code: code), code: code)
        var used: [String] = []
        for word in writing?.lookWords ?? [] {
            let w = fold(normalise(word, code: code), code: code)
            if !w.isEmpty, !used.contains(word), flat.contains(w) { used.append(word) }
        }
        var sentences: [String] = []
        var current = ""
        for ch in draft {
            current.append(ch)
            if "。！？.!?…\n".contains(ch) {
                let s = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if charCount(s) > 0 { sentences.append(s) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if charCount(tail) > 0 { sentences.append(tail) }
        let longest = sentences.enumerated().sorted { a, b in
            charCount(a.element) != charCount(b.element) ? charCount(a.element) > charCount(b.element) : a.offset < b.offset
        }.prefix(3).map { $0.element }
        let range: [Int]
        if let w = writing, w.chars.count == 2 { range = w.chars } else if let w = writing, w.words.count == 2 { range = w.words } else { range = [] }
        return LangAdvMirror(words: charCount(draft), range: range, used: used, longest: Array(longest), repeated: [], unit: "chars")
    }

    /// The letter bank for the languages added with levels 3 to 6. A key that starts with ◌ types only its mark.
    static func scriptLetterBank(_ code: String) -> [String] {
        let lists: [String: String] = [
            "de": "ä ö ü ß Ä Ö Ü „ “", "tr": "ç ğ ı İ ö ş ü â Ç Ğ Ö Ş Ü", "vi": "ă â đ ê ô ơ ư Đ ◌̀ ◌́ ◌̉ ◌̃ ◌̣", "ha": "ɓ ɗ ƙ ƴ ʼ Ɓ Ɗ Ƙ",
            "ar": "ء آ أ ؤ إ ئ ا ب ة ت ث ج ح خ د ذ ر ز س ش ص ض ط ظ ع غ ف ق ك ل م ن ه و ى ي ◌َ ◌ُ ◌ِ ◌ّ ◌ْ ◌ً ◌ٌ ◌ٍ ؟ ، ؛",
            "arz": "ء آ أ إ ا ب ة ت ث ج ح خ د ذ ر ز س ش ص ض ط ظ ع غ ف ق ك ل م ن ه و ى ي ؟ ،",
            "ur": "ا آ ب پ ت ٹ ث ج چ ح خ د ڈ ذ ر ڑ ز ژ س ش ص ض ط ظ ع غ ف ق ک گ ل م ن ں و ہ ھ ء ی ے ۔ ؟ ،",
            "hi": "अ आ इ ई उ ऊ ऋ ए ऐ ओ औ क ख ग घ ङ च छ ज झ ञ ट ठ ड ढ ण त थ द ध न प फ ब भ म य र ल व श ष स ह ◌ा ◌ि ◌ी ◌ु ◌ू ◌ृ ◌े ◌ै ◌ो ◌ौ ◌ं ◌ँ ◌ः ◌् ◌़ ।",
            "mr": "अ आ इ ई उ ऊ ऋ ए ऐ ओ औ क ख ग घ ङ च छ ज झ ञ ट ठ ड ढ ण त थ द ध न प फ ब भ म य र ल व श ष स ह ळ ◌ा ◌ि ◌ी ◌ु ◌ू ◌ृ ◌े ◌ै ◌ो ◌ौ ◌ं ◌ँ ◌ः ◌्",
            "bn": "অ আ ই ঈ উ ঊ ঋ এ ঐ ও ঔ ক খ গ ঘ ঙ চ ছ জ ঝ ঞ ট ঠ ড ঢ ণ ত থ দ ধ ন প ফ ব ভ ম য র ল শ ষ স হ ড় ঢ় য় ৎ ◌া ◌ি ◌ী ◌ু ◌ূ ◌ৃ ◌ে ◌ৈ ◌ো ◌ৌ ◌ং ◌ঁ ◌ঃ ◌্ ।",
            "te": "అ ఆ ఇ ఈ ఉ ఊ ఋ ఎ ఏ ఐ ఒ ఓ ఔ క ఖ గ ఘ ఙ చ ఛ జ ఝ ఞ ట ఠ డ ఢ ణ త థ ద ధ న ప ఫ బ భ మ య ర ల వ శ ష స హ ళ ఱ ◌ా ◌ి ◌ీ ◌ు ◌ూ ◌ృ ◌ె ◌ే ◌ై ◌ొ ◌ో ◌ౌ ◌ం ◌ః ◌్",
        ]
        return (lists[code] ?? "").split(separator: " ").map(String.init)
    }

    /// What a bank key types: the key, or only its mark when it starts with ◌.
    static func bankInsert(_ key: String) -> String {
        key.unicodeScalars.first == "\u{25CC}" ?   // not hasPrefix: the circle and its mark are one character to Swift
             String(String.UnicodeScalarView(key.unicodeScalars.dropFirst())) : key
    }

    /// The line under the track for the languages that stop at level 4 (Kriol keeps its own line).
    static func stopAtFourLine(_ code: String) -> String {
        switch code {
        case "pcm": return "Nigerian Pidgin goes up to level 4. For reading and writing about science, carry on in English."
        case "arz": return "Egyptian Arabic goes up to level 4. For reading and writing about science, carry on in Modern Standard Arabic."
        case "bzj": return "For reading and writing about science, carry on in English."
        default: return ""
        }
    }
}
