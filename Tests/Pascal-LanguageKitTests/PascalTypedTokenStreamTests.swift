import Foundation
import Testing
@testable import PascalLanguage

struct PascalTypedTokenStreamTests {
    @Test func preservesPascalTerminalNamesAndSourceRanges() throws {
        let source = "{😀}\r\nprogram P; begin end."
        let lexed = PascalLexer().tokenize(.init(text: source, revision: .init(1)))
        let stream = try PascalTokenStream(source: source, tokens: lexed.tokens)
        #expect(stream.source == source)
        #expect(stream.tokens == lexed.tokens.filter { !$0.isEndOfInput })
        let terminals = try (0..<stream.count).map { try stream.terminal(at: $0) }
        #expect(terminals.map { item in
            if case .string(let name) = item.terminal { return name }
            return "unexpected"
        } == stream.tokens.map { $0.kind.rawValue })
        #expect(terminals.map { NSRange($0.range, in: source).location } == stream.tokens.map { $0.range.location })
        #expect(terminals.map { String(source[$0.range]) } == ["program", "P", ";", "begin", "end", "."])
    }

    @Test func preservesEagerInvalidTokenPolicyAndEmptyInput() throws {
        let bad = PascalLexer().tokenize(.init(text: "?", revision: .init(1)))
        #expect(throws: (any Error).self) { try PascalTokenStream(source: "?", tokens: bad.tokens) }
        let empty = PascalLexer().tokenize(.init(text: "", revision: .init(1)))
        #expect(try PascalTokenStream(source: "", tokens: empty.tokens).count == 0)
    }

    @Test func rejectsAnEarlierMalformedSpanEvenWhenTheLastEndFits() {
        let tokens = [
            PascalToken(id: "bad", kind: .init(rawValue: "IDENTIFIER"), lexeme: "bad",
                        range: .init(0, 1), line: 1, column: 1, isEndOfInput: false),
            PascalToken(id: "x", kind: .init(rawValue: "IDENTIFIER"), lexeme: "x",
                        range: .init(2, 3), line: 1, column: 3, isEndOfInput: false)]
        #expect(throws: (any Error).self) { try PascalTokenStream(source: "😀x", tokens: tokens) }
    }
}
