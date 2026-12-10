import Foundation

/// A small calculator for the Calculator widget: + − × ÷ ^ %, brackets and decimals.
/// Hand-written because NSExpression raises an uncatchable exception on bad input.
public enum Calc {
    /// The value of `text`, or nil when it isn't a complete, finite sum.
    public static func evaluate(_ text: String) -> Double? {
        guard text.count <= 256 else { return nil }   // bounds the parser's recursion
        var p = Parser(chars: Array(text.replacingOccurrences(of: ",", with: "")))
        guard let value = p.expression(), p.atEnd, value.isFinite else { return nil }
        return value
    }

    /// `12`, `0.5`, `1e+21`: no trailing zeros, at most 10 decimal places.
    public static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        let f = NumberFormatter()
        f.numberStyle = abs(value) >= 1e15 || abs(value) < 1e-6 ? .scientific : .decimal
        f.maximumFractionDigits = 10
        f.usesGroupingSeparator = false
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: value as NSNumber) ?? String(value)
    }

    private struct Parser {
        let chars: [Character]
        var i = 0
        var depth = 0

        var atEnd: Bool { mutating get { skipSpaces(); return i == chars.count } }

        mutating func skipSpaces() { while i < chars.count, chars[i].isWhitespace { i += 1 } }
        mutating func take(_ options: Set<Character>) -> Character? {
            skipSpaces()
            guard i < chars.count, options.contains(chars[i]) else { return nil }
            defer { i += 1 }
            return chars[i]
        }

        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while let op = take(["+", "-", "−"]) {
                guard let rhs = term() else { return nil }
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }
        mutating func term() -> Double? {
            guard var value = factor() else { return nil }
            while let op = take(["*", "×", "x", "/", "÷"]) {
                guard let rhs = factor() else { return nil }
                if "/÷".contains(op) { guard rhs != 0 else { return nil }; value /= rhs } else { value *= rhs }
            }
            return value
        }
        mutating func factor() -> Double? {
            if let sign = take(["+", "-", "−"]) { return factor().map { sign == "+" ? $0 : -$0 } }
            guard var value = primary() else { return nil }
            if take(["%"]) != nil { value /= 100 }
            if take(["^"]) != nil {
                guard let exponent = factor() else { return nil }
                value = pow(value, exponent)
            }
            return value
        }
        mutating func primary() -> Double? {
            if take(["("]) != nil {
                depth += 1
                guard depth < 64, let value = expression(), take([")"]) != nil else { return nil }
                depth -= 1
                return value
            }
            skipSpaces()
            let start = i
            while i < chars.count, chars[i].isNumber || chars[i] == "." { i += 1 }
            return i > start ? Double(String(chars[start..<i])) : nil
        }
    }
}
