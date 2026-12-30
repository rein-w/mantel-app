// Units the way people type them: fractions in front of a unit, "12 ft by 10 ft", 5'10,
// "how many cm in 2 inches", and a clear message when a conversion names a unit Abacus does not know.
import Foundation
import AbacusData

extension Parser {
    // MARK: Fractions

    /// Denominators people use for a fraction above one: "3/2 cups", "5/4 inch".
    private static let commonDenominators: Set<Double> = [2, 3, 4, 5, 6, 8, 10, 12, 16, 32, 64]

    /// "1/2 cup", "1 1/2 inches": the fraction in front of a unit is one number. nil, with nothing
    /// taken, when no unit follows or when it could as well be a division ("100/2 h").
    func parseFractionOfUnit() -> Value? {
        var i = pos
        func isWhole(_ k: Int) -> Bool { k < toks.count && toks[k].kind == .number && toks[k].isInt && toks[k].digitCount <= 3 }
        guard isWhole(i), i == 0 || !(toks[i - 1].kind == .symbol && ["/", "÷", "^"].contains(toks[i - 1].text)) else { return nil }
        var whole = 0.0
        if isWhole(i + 1), toks[i + 1].spaceBefore { whole = toks[i].value; i += 1 }
        guard isSymbol(i + 1, "/"), !toks[i + 1].spaceBefore, isWhole(i + 2), !toks[i + 2].spaceBefore else { return nil }
        let top = toks[i].value, bottom = toks[i + 2].value
        guard top > 0, bottom > 1, top < bottom || (i == pos && top < 2 * bottom && Parser.commonDenominators.contains(bottom)),
              i + 3 < toks.count, toks[i + 3].kind == .word, matchVariable(at: i + 3) == nil, matchAmountUnit(at: i + 3) != nil else { return nil }
        flags.fractions.append(i + 1)
        while pos < i + 3 { take(.number) }
        flags.literalAtom = true
        return .number(whole + top / bottom)
    }

    // MARK: Joining

    /// "12 ft by 10 ft" is an area, and "2 m by 3 m by 4 m" a volume.
    func joinBy(_ a: Quantity) throws -> Value? {
        guard isExtent(a.unit), startsValue(at: pos + 1) else { return nil }
        take(.op)
        let right: Value
        do { right = try parseFactor() } catch is ParseFail { return nil }
        guard case .quantity(let b) = right, isExtent(b.unit) else { return nil }
        return .quantity(try calc.mulQ(a, b, invert: false))
    }

    private func isExtent(_ unit: Unit) -> Bool { unit.dims == Dims(length: 1) || unit.dims == Dims(length: 2) }

    /// The unit left out of "5'10" (inches) and "1h30" (minutes); `i` is the bare number.
    func impliedUnit(ofNumberAt i: Int) -> Unit? {
        guard i > 0, i == pos - 1, toks[i].kind == .number, toks[i].isInt, !toks[i].spaceBefore, toks[i - 1].kind == .word else { return nil }
        if toks[i - 1].text == "′" { return toks[i].value < 12 ? Unit(Std.inch) : nil }
        return ["h", "hr", "hrs"].contains(toks[i - 1].lower) && toks[i].digitCount == 2 && toks[i].value < 60 ? Unit(Std.minute) : nil
    }

    // MARK: Units in an amount

    /// "how many cm in 2 inches", "miles in 10 km", "how many feet in a mile".
    func parseUnitsInAmount() throws -> Value? {
        let isQuestion = pos > 0 && (isWord(pos - 1, "many") || isWord(pos - 1, "much"))
        guard isQuestion || pos == lineStart, toks[pos...].prefix(6).contains(where: { $0.lower == "in" }),
              let m = matchUnitOrCurrency(at: pos) else { return nil }
        // "days in 2028" and "days in 6 weeks" are counted on the calendar (see parseCount).
        if m.unit.singleAtom?.dims == Dims(time: 1) { return nil }
        var i = pos + m.count
        if isQuestion, isWord(i, "are") { i += isWord(i + 1, "there") ? 2 : 1 }
        guard isWord(i, "in"), i + 1 < toks.count else { return nil }
        let s = save()
        take(m.count, .unit)
        while pos <= i { take(.keyword) }
        var amount: Value
        if isQuestion, isWord(pos, "a") || isWord(pos, "an") || isWord(pos, "one"), let one = matchUnitOrCurrency(at: pos + 1) {
            take(.number)
            take(one.count, .unit)
            amount = .quantity(Quantity(value: 1, unit: one.unit))
        } else {
            guard startsValue(at: pos) else { restore(s); return nil }
            amount = try parseBitOr()
        }
        // "Miles in 10 km race" is a title.
        guard case .quantity(let q) = amount, !q.unit.isNone, isQuestion || endsLine(pos) else { restore(s); return nil }
        if !isQuestion, !q.unit.measuresSame(as: m.unit) { restore(s); return nil }
        amount = .quantity(try calc.convert(q, to: m.unit))
        return amount
    }

    /// True when only punctuation, tags and quotes are left from token `i` on.
    func endsLine(_ i: Int) -> Bool {
        toks[min(i, toks.count)...].allSatisfy { t in
            t.kind == .tag || t.kind == .quoted || (t.kind == .symbol && !Parser.sumSymbols.contains(t.text) && !Parser.structuralSymbols.contains(t.text))
        }
    }

    // MARK: Unknown targets

    /// Words after "in" or "to" that say where, when or how, not what to convert to.
    private static let ordinaryTargets: Set<String> = [
        "total", "all", "full", "cash", "bed", "water", "rain", "snow", "traffic", "transit", "bulk", "stock", "storage", "hand",
        "front", "half", "order", "fridge", "freezer", "reverse", "advance", "length", "width", "height", "depth", "weight", "size",
        "area", "volume", "diameter", "radius", "general", "practice", "theory", "part", "parts", "pieces", "bags", "boxes", "bottles",
        "together", "one", "between", "here", "there", "it", "them", "this", "that", "town", "metro", "place", "person", "space",
        "darkness", "sand", "soil", "air", "oil", "circumference", "capacity", "elevation", "altitude", "distance", "speed", "red", "green",
        "blue", "black", "white", "bag", "box", "bottle", "piece", "can", "cans", "tin", "jar", "bin", "tank", "pot", "pan", "bowl", "tray",
        "car", "van", "truck", "boot", "backpack", "luggage", "suitcase", "carton", "crate", "shed", "garage", "kitchen", "pantry",
        "oven", "pool", "garden", "yard", "gym", "class", "training", "march", "may", "spring", "summer", "autumn", "winter", "my", "our", "your", "his", "her", "their", "the", "a", "an", "each", "every", "some", "go",
    ]

    /// "5 km in smoots": showing "5 km" would look like the answer. The word must read as a unit, so
    /// "$50 in cash", "3 km to school" and "2 h in traffic" keep their figures. The conversion word was
    /// just taken; `from` is where the value in front of it ended.
    func rejectUnknownTarget(_ left: Value, wordsFrom from: Int) throws {
        guard case .quantity(let q) = left, !q.unit.isNone, from == pos - 1, let t = peek(), t.kind == .word,
              t.text.allSatisfy(\.isLetter), endsLine(pos + 1) || (isSymbol(pos + 1, ")") && toks[pos + 1].spaceBefore == false) else { return }
        if readsAsUnit(t, for: q.unit, link: toks[pos - 1], valueEnd: pos - 2) { throw EvalError("Don't know the unit '\(t.text)'") }
    }

    private func readsAsUnit(_ t: Token, for unit: Unit, link: Token, valueEnd: Int) -> Bool {
        if Parser.ordinaryTargets.contains(t.lower) { return false }
        let isMoney = unit.currencySplit != nil
        /// "to" also leads to a place or a person: "$20 to Bob". An arrow does not.
        let isTo = link.text.lowercased() == "to"
        // "$100 in XYZ", "100 USD to XYZ"
        if isMoney, t.text.count == 3, t.text == t.text.uppercased() { return !isTo || toks[valueEnd].kind == .word }
        guard t.text == t.lower else { return false }
        // "lbz", "kmm": no word is spelled without a vowel.
        if t.text.count <= 4, !t.lower.contains(where: "aeiouy".contains) { return true }
        // "kilometrs", "minuts"
        if isNearMiss(t.lower, of: unit) { return true }
        // "5 km in smoots" and nothing else on the line.
        return !isTo && !isMoney && unit.dims != Dims(time: 1) && flags.prose == 0 && !hasLabel
    }

    /// One letter away from the name of a unit of the same kind.
    private func isNearMiss(_ word: String, of unit: Unit) -> Bool {
        guard word.count >= 5 || (word.count == 4 && unit.currencySplit != nil) else { return false }
        if unit.currencySplit != nil {
            return ["euro", "euros", "dollar", "dollars", "rupee", "rupees", "pound", "pounds", "franc", "francs"].contains {
                Parser.differByOneLetter(word, $0) || Parser.isJumbled(word, $0)
            }
        }
        return UnitTable.shared.longNames(measuring: unit.dims).contains { Parser.differByOneLetter(word, $0) }
    }

    /// True when one letter was left out, added, changed or swapped with the next.
    static func differByOneLetter(_ a: String, _ b: String) -> Bool {
        let x = Array(a.unicodeScalars), y = Array(b.unicodeScalars)
        guard abs(x.count - y.count) <= 1, x != y else { return false }
        var i = 0
        while i < min(x.count, y.count), x[i] == y[i] { i += 1 }
        if x.count == y.count {
            if x[(i + 1)...] == y[(i + 1)...] { return true }
            return i + 1 < x.count && x[i] == y[i + 1] && x[i + 1] == y[i] && x[(i + 2)...] == y[(i + 2)...]
        }
        return x.count > y.count ? x[(i + 1)...] == y[i...] : x[i...] == y[(i + 1)...]
    }

    /// "erus" for "euros": the same first letter, then the rest in any order with at most one left out.
    private static func isJumbled(_ word: String, _ name: String) -> Bool {
        guard word.first == name.first, (0...1).contains(name.count - word.count) else { return false }
        var letters = Array(name)
        for c in word {
            guard let i = letters.firstIndex(of: c) else { return false }
            letters.remove(at: i)
        }
        return true
    }

    /// "70 kg in st and lb": one answer has one unit.
    func rejectSecondTarget() throws {
        guard isWord(pos, "and"), pos > 0, toks[pos - 1].kind == .word, let second = matchUnitOrCurrency(at: pos + 1),
              endsLine(pos + 1 + second.count) else { return }
        throw EvalError("Convert to one unit at a time")
    }
}
