import Foundation
import IncrementalParsing
import LanguageTooling
@testable import PascalLanguage
import Testing

struct PascalAuthoringSurfaceTests {
    @Test func multilineCommentsRemainVisibleInSemanticTokensWithCRLFAndUnicode() async throws {
        let source = "program Demo;\r\n{ first 😀\r\n second }\r\nvar x: integer;\r\nbegin x := 1 end."
        let session = PascalProviderSession()
        let analysis = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(analysis.diagnostics.isEmpty)
        #expect(analysis.tokens.filter { $0.classification == "comment" }.count == 1)
        let encoded = try await session.semanticTokens()
        let commentType = try #require(ToolingSemanticTokenType.allCases.firstIndex(of: .comment))
        var line = 0, column = 0
        var commentLocations: [[Int]] = []
        // Decode the public LSP representation, not Pascal's classification
        // helper: the old separate path silently discarded multiline comments.
        for i in stride(from: 0, to: encoded.data.count, by: 5) {
            let deltaLine = encoded.data[i]
            line += deltaLine
            column = deltaLine == 0 ? column + encoded.data[i + 1] : encoded.data[i + 1]
            if encoded.data[i + 3] == commentType {
                commentLocations.append([line, column, encoded.data[i + 2]])
            }
        }
        #expect(commentLocations == [[1, 0, "{ first 😀".utf16.count], [2, 0, " second }".utf16.count]])
    }

    @Test func liveAndRecoveryPathsKeepOneCustomGrammarAcrossRequests() throws {
        let kit = try PascalLanguageKit.compile(source: PascalLanguageKit.bundled.artifact.source
            .replacingOccurrences(of: "insensitive(\"program\")", with: "insensitive(\"module\")"))
        let parser = PascalParser(languageKit: kit)
        let lexer = PascalLexer(languageKit: kit)
        let cases: [(String, Bool, Bool)] = [
            ("module Demo; begin end.", true, false),
            ("module Demo; begin end", false, true),
            ("module Demo begin end.", false, true),
            ("module", false, false),
            ("module Other; begin end.", true, false)
        ]
        for (index, entry) in cases.enumerated() {
            let snapshot = SourceSnapshot(text: entry.0, revision: .init(UInt64(index + 1)))
            let result = parser.parse(source: entry.0, lexed: lexer.tokenize(snapshot))
            #expect(result.accepted == entry.1)
            #expect(result.recovered == entry.2)
        }
    }
}
