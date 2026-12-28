import Foundation
import IncrementalParsing
import LanguageTooling
import Testing
@testable import PascalLanguage

struct PascalGrammarCompletionTests {
    @Test(arguments: [
        ("", ["program"], ["begin", "var", "end"]),
        ("program Demo; ", ["const", "type", "var", "begin"], ["then", "else", "do"]),
        ("program Demo; type T = ", ["array", "record", "set", "file"], ["begin", "then"]),
        ("program Demo; type T = array[1..2] ", ["of"], ["begin", "array"]),
        ("program Demo; begin if 1 = 1 ", ["then"], ["program", "var", "begin"]),
        ("program Demo; begin while 1 = 1 ", ["do"], ["program", "var", "begin"]),
        ("program Demo; begin ", ["if", "while", "case", "end"], ["program", "var", "type"])
    ])
    func keywordsFollowGrammarBoundary(context: (String, [String], [String])) async throws {
        let labels = try await complete(context.0).map(\.label)
        for required in context.1 { #expect(labels.contains(required)) }
        for excluded in context.2 { #expect(!labels.contains(excluded)) }
    }

    @Test func caretPositionUsesOnlyThePrefixAndPreservesScopeFiltering() async throws {
        let source = "{😀} program Demo; var count: integer; begin count := 1 end."
        let session = PascalProviderSession()
        _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        let map = SourceLineMap(source)
        let use = (source as NSString).range(of: "count :=").location
        let atStatement = try await session.completions(at: map.position(of: use))
        #expect(atStatement.contains { $0.label == "count" })
        #expect(atStatement.contains { $0.label == "if" })
        let afterProgram = try await session.completions(at: map.position(of: source.utf16.count))
        #expect(afterProgram.isEmpty)
        let start = try await session.completions(at: map.position(of: 0))
        #expect(start.map(\.label) == ["program"])
    }

    @Test func partialKeywordsUseTheReplacementBoundary() async throws {
        for word in ["be", "BEGIN"] {
            let items = try await complete("program Demo; " + word)
            #expect(items.contains { $0.label == "begin" })
            #expect(!items.contains { $0.label == "if" })
        }
    }

    @Test func customKeywordLookupPreservesDefinitionOrderAndCaretCompletion() async throws {
        let bundled = PascalLanguageKit.bundled.artifact
        let kit = try PascalLanguageKit.compile(source: bundled.source
            .replacingOccurrences(of: "insensitive(\"begin\")", with: "insensitive(\"BeGiN\")")
            .replacingOccurrences(of: #"\bBEGIN\b"#, with: "START_BLOCK", options: .regularExpression))
        let definitions = kit.artifact.tokenDefinitions
        #expect(definitions.map(\.name) == bundled.tokenDefinitions.map {
            $0.name == "BEGIN" ? "START_BLOCK" : $0.name
        })
        for definition in definitions {
            #expect(kit.artifact.definition(named: definition.name) == definition)
        }
        #expect(kit.artifact.definition(named: "BEGIN") == nil)
        let source = "program Demo; BEGIN"
        let session = PascalProviderSession(languageKit: kit)
        _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        let items = try await session.completions(at: SourceLineMap(source).position(of: source.utf16.count))
        #expect(items.contains { $0.label == "BeGiN" && $0.insertText == "BeGiN" })
        #expect(!items.contains { $0.label == "if" })
    }

    @Test func commentsStringsAndEarlierErrorsDoNotSuggestCode() async throws {
        for (source, needle) in [
            ("program Demo; { comment here } begin end.", "comment "),
            ("program Demo; const s = 'hello world'; begin end.", "hello "),
            ("program Demo; begin + garbage ", "garbage ")
        ] {
            let offset = NSMaxRange((source as NSString).range(of: needle))
            #expect(try await complete(source, at: offset).isEmpty)
        }
    }

    @Test func editedCompletionMatchesFreshSession() async throws {
        let session = PascalProviderSession()
        var snapshot = SourceSnapshot(text: "program Demo; begin while 1 = 1 ", revision: .init(1))
        _ = try await session.analyze(snapshot, change: nil)
        let range = (snapshot.text as NSString).range(of: "while")
        let change = try SourceEdit(baseRevision: snapshot.revision,
            range: .init(location: range.location, length: range.length), replacement: "if").applying(to: snapshot)
        snapshot = change.after
        _ = try await session.analyze(snapshot, change: change)
        let position = SourceLineMap(snapshot.text).position(of: snapshot.text.utf16.count)
        let edited = try await session.completions(at: position)
        #expect(edited == (try await complete(snapshot.text)))
        #expect(edited.contains { $0.label == "then" })
        #expect(!edited.contains { $0.label == "do" })
    }

    private func complete(_ source: String, at offset: Int? = nil) async throws -> [ToolingCompletionItem] {
        let session = PascalProviderSession()
        _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        return try await session.completions(at: SourceLineMap(source).position(of: offset ?? source.utf16.count))
    }
}
