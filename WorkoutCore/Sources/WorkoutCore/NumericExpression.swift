import Foundation

public enum NumericExpressionState: Equatable, Sendable {
    case valid(Double)
    case incomplete
    case invalid

    public var value: Double? {
        guard case .valid(let value) = self else { return nil }
        return value
    }
}

/// A small numeric expression parser shared by live and historical
/// workout fields. It distinguishes unfinished typing from malformed
/// input and supports plate math with +, −, ×, ÷, and parentheses.
public enum NumericExpression {
    public static func parse(_ text: String) -> NumericExpressionState {
        var parser = Parser(text)
        do {
            let value = try parser.expression()
            try parser.finish()
            return value.isFinite ? .valid(value) : .invalid
        } catch Parser.Failure.incomplete {
            return .incomplete
        } catch {
            return .invalid
        }
    }

    private struct Parser {
        enum Failure: Error { case incomplete, invalid }

        private let characters: [Character]
        private var index = 0

        init(_ text: String) {
            characters = Array(
                text.replacingOccurrences(of: ",", with: "")
                    .replacingOccurrences(of: "−", with: "-")
                    .replacingOccurrences(of: "×", with: "*")
                    .replacingOccurrences(of: "÷", with: "/")
            )
        }

        mutating func expression() throws -> Double {
            skipWhitespace()
            guard index < characters.count else { throw Failure.incomplete }
            var value = try term()
            while let operation = consume("+") ?? consume("-") {
                let rhs = try term()
                value = operation == "+" ? value + rhs : value - rhs
            }
            return value
        }

        mutating func finish() throws {
            skipWhitespace()
            guard index == characters.count else { throw Failure.invalid }
        }

        private mutating func term() throws -> Double {
            var value = try factor()
            while let operation = consume("*") ?? consume("/") {
                let rhs = try factor()
                if operation == "/", rhs == 0 { throw Failure.invalid }
                value = operation == "*" ? value * rhs : value / rhs
            }
            return value
        }

        private mutating func factor() throws -> Double {
            skipWhitespace()
            if consume("+") != nil { return try factor() }
            if consume("-") != nil { return -(try factor()) }
            if consume("(") != nil {
                let value = try expression()
                guard consume(")") != nil else {
                    skipWhitespace()
                    throw index == characters.count ? Failure.incomplete : Failure.invalid
                }
                return value
            }
            return try number()
        }

        private mutating func number() throws -> Double {
            skipWhitespace()
            let start = index
            var sawDigit = false
            var sawDecimal = false
            while index < characters.count {
                let character = characters[index]
                if character.isNumber {
                    sawDigit = true
                    index += 1
                } else if character == ".", !sawDecimal {
                    sawDecimal = true
                    index += 1
                } else {
                    break
                }
            }
            guard sawDigit else {
                throw index == characters.count ? Failure.incomplete : Failure.invalid
            }
            let token = String(characters[start..<index])
            guard let value = Double(token) else { throw Failure.invalid }
            return value
        }

        private mutating func consume(_ character: Character) -> Character? {
            skipWhitespace()
            guard index < characters.count, characters[index] == character else { return nil }
            index += 1
            return character
        }

        private mutating func skipWhitespace() {
            while index < characters.count, characters[index].isWhitespace { index += 1 }
        }
    }
}
