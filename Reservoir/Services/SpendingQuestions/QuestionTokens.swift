import Foundation

/// One word or number of a question, with what the plain word list (`QuestionGrounding.words`)
/// loses: capital letters, a "$" before a number, a "%" after it, and the slashes of a date.
struct QuestionToken: Equatable, Sendable {
    /// Lower case, apostrophes dropped ("Joe's" is "joes"). A number keeps its digits, commas and point.
    var text: String
    var original: String
    var isNumber: Bool
    /// A "$" sits directly before it.
    var afterDollar = false
    /// A "%" sits directly after it.
    var beforePercent = false
    /// A word that ended in "'s" ("May's"); `stem` is the word without it.
    var isPossessive = false
    /// A comma sits between this and the word before it.
    var afterComma = false

    /// The word without a possessive "s".
    var stem: String { isPossessive ? String(text.dropLast()) : text }

    var isCapitalised: Bool { original.first?.isUppercase ?? false }

    /// "3", "15th": a day of the month as written, 1 to 31.
    var dayNumber: Int? {
        guard isNumber, !text.contains("/") else { return nil }
        let digits = text.prefix { $0.isNumber }
        let suffix = text.dropFirst(digits.count)
        guard digits.count <= 2, ["", "st", "nd", "rd", "th"].contains(String(suffix)),
              let value = Int(digits), (1...31).contains(value) else { return nil }
        return value
    }

    /// "3rd", "21st": written with an ordinal ending.
    var isOrdinal: Bool { dayNumber != nil && !text.allSatisfy(\.isNumber) }

    /// A four-digit year from 2000 to 2099 written on its own.
    var yearNumber: Int? {
        guard isNumber, text.count == 4, let value = Int(text), (2000...2099).contains(value) else { return nil }
        return value
    }

    /// "12/3" or "12/3/2025" as month, day and year (a two-digit year is 20xx); nil for anything else.
    var slashDate: (month: Int, day: Int, year: Int?)? {
        guard isNumber, text.contains("/") else { return nil }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 2 || parts.count == 3, !parts.contains(nil),
              let month = parts[0], let day = parts[1], (1...12).contains(month), (1...31).contains(day) else { return nil }
        guard parts.count == 3, let raw = parts[2] else { return (month, day, nil) }
        let year = raw < 100 ? 2000 + raw : raw
        return (2000...2099).contains(year) ? (month, day, year) : nil
    }
}

enum QuestionTokens {
    /// The question as words and numbers in order. Letters join across an apostrophe; a number
    /// keeps "1,500", "84.50", "12/3/2025" and a short ending ("3rd", "1.5k") in one piece.
    static func split(_ question: String) -> [QuestionToken] {
        let characters = Array(question)
        var tokens: [QuestionToken] = []
        var index = 0
        var sawComma = false
        func isApostrophe(_ character: Character) -> Bool { character == "'" || character == "\u{2019}" }
        while index < characters.count {
            let character = characters[index]
            if character.isLetter {
                var end = index
                var text = ""
                var possessive = false
                while end < characters.count {
                    let next = characters[end]
                    if next.isLetter {
                        text.append(next)
                    } else if isApostrophe(next), end + 1 < characters.count, characters[end + 1].isLetter {
                        // Joined across the apostrophe; "'s" at the end of a word makes it a possessive.
                        let after = end + 2 < characters.count ? characters[end + 2] : nil
                        possessive = characters[end + 1] == "s" && !(after?.isLetter ?? false)
                    } else {
                        break
                    }
                    end += 1
                }
                tokens.append(QuestionToken(text: text.lowercased(), original: text, isNumber: false, isPossessive: possessive, afterComma: sawComma))
                sawComma = false
                index = end
            } else if character.isNumber {
                var end = index
                while end < characters.count {
                    let next = characters[end]
                    let following = end + 1 < characters.count ? characters[end + 1] : nil
                    if next.isNumber {
                        end += 1
                    } else if next == ",", let following, following.isNumber, hasThreeDigits(characters, from: end + 1) {
                        end += 1
                    } else if (next == "." || next == "/"), let following, following.isNumber {
                        end += 1
                    } else {
                        break
                    }
                }
                var suffixEnd = end
                while suffixEnd < characters.count, suffixEnd - end < 3, characters[suffixEnd].isLetter { suffixEnd += 1 }
                let text = String(characters[index..<suffixEnd])
                tokens.append(QuestionToken(
                    text: text.lowercased(), original: text, isNumber: true,
                    afterDollar: index > 0 && characters[index - 1] == "$",
                    beforePercent: suffixEnd < characters.count && characters[suffixEnd] == "%",
                    afterComma: sawComma
                ))
                sawComma = false
                index = suffixEnd
            } else if character == "&" {
                tokens.append(QuestionToken(text: "&", original: "&", isNumber: false, afterComma: sawComma))
                sawComma = false
                index += 1
            } else {
                if character == "," { sawComma = true }
                index += 1
            }
        }
        return tokens
    }

    /// Whether three digits and then a non-digit follow `start`: the comma of "1,500" and not of "1,5000".
    private static func hasThreeDigits(_ characters: [Character], from start: Int) -> Bool {
        guard start + 2 < characters.count, characters[start..<start + 3].allSatisfy(\.isNumber) else { return false }
        return start + 3 >= characters.count || !characters[start + 3].isNumber
    }
}
