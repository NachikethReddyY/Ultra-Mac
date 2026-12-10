import Foundation

public enum VersionCompare {
    /// Splits on any non-alphanumeric; numeric parts compare as numbers, text parts
    /// case-insensitively; missing parts count as 0. "1.10" > "1.9", "2.0" == "2", "1.0b2" < "1.0".
    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = tokens(lhs)
        let right = tokens(rhs)
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : .number("")
            let b = index < right.count ? right[index] : .number("")
            let order = compare(a, b)
            if order != .orderedSame { return order }
        }
        return .orderedSame
    }

    /// Numbers keep their digits without leading zeros (so "0" is the empty number, equal to a missing part).
    private enum Token {
        case text(String)
        case number(String)
    }

    private static func tokens(_ string: String) -> [Token] {
        var result: [Token] = []
        var run = ""
        var runIsNumber = false
        func flush() {
            guard !run.isEmpty else { return }
            result.append(runIsNumber ? .number(String(run.drop(while: { $0 == "0" }))) : .text(run))
            run = ""
        }
        for character in string {
            let isNumber = character.isASCII && character.isNumber
            guard isNumber || character.isLetter else {
                flush()
                continue
            }
            if !run.isEmpty && isNumber != runIsNumber { flush() }
            run.append(character)
            runIsNumber = isNumber
        }
        flush()
        return result
    }

    private static func compare(_ a: Token, _ b: Token) -> ComparisonResult {
        switch (a, b) {
        case let (.number(x), .number(y)):
            if x.count != y.count { return x.count < y.count ? .orderedAscending : .orderedDescending }
            if x == y { return .orderedSame }
            return x < y ? .orderedAscending : .orderedDescending
        case let (.text(x), .text(y)):
            return x.caseInsensitiveCompare(y)
        case (.text, .number):
            return .orderedAscending
        case (.number, .text):
            return .orderedDescending
        }
    }
}
