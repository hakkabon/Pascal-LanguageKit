import Foundation
import IncrementalParsing
import LanguageTooling
@testable import PascalLanguage
import Testing

struct PascalAuthoringTrialTests {
    @Test(arguments: ["program Demo begin end.", "program Demo; begin f(1 end.", "program Demo; begin",
        "program Demo; var xs: array[1..2] of integer; begin xs[1 := 2 end."])
    func literalRepairsAreLinkedAndCanBeAppliedWithoutPascalKnowledge(source: String) async throws {
        let session = PascalProviderSession(documentURI: "file:///trial.pas")
        var snapshot = SourceSnapshot(text: "{😀} " + source, revision: .init(1))
        var analysis = try await session.analyze(snapshot, change: nil)
        for _ in 0..<3 {
            if analysis.diagnostics.isEmpty { break }
            let fix = try #require(analysis.recoveryEdits.first)
            #expect(analysis.diagnostics.contains { $0.id == fix.diagnosticID })
            let replacement: String
            switch fix.action {
            case .replace(_, _, let text): replacement = text
            case .delete: replacement = ""
            default: Issue.record("The consumer should not need a Pascal terminal-name table"); return
            }
            let change = try SourceEdit(baseRevision: snapshot.revision,
                range: fix.range, replacement: replacement).applying(to: snapshot)
            snapshot = change.after
            analysis = try await session.analyze(snapshot, change: change)
        }
        #expect(analysis.diagnostics.isEmpty)
        #expect(snapshot.text.hasPrefix("{😀} "))
        #expect(PascalParser().parse(source: snapshot.text,
            lexed: PascalLexer().tokenize(snapshot)).accepted)
    }

    @Test func multiStepRecoveryUsesDiagnosticCoordinatesNotMutatedTokenIndices() {
        let result = PascalParseResult(accepted: false, recovered: true, diagnostics: [
            .init(severity: .warning, message: "Missing separator", range: .init(location: 2, length: 0)),
            .init(severity: .warning, message: "Unexpected name", range: .init(location: 2, length: 1))],
            recoveryEdits: [.insert(terminal: "SEMICOLON", atToken: 1),
                            .delete(terminal: "IDENTIFIER", atToken: 2)],
            metrics: .init(configurationCount: 0, forestNodeCount: 0, recoverySearchStates: 0,
                           evidence: .init(strategy: .full)))
        let projected = PascalRecoveryProjection(result, source: "a b", languageKit: .bundled)
        #expect(projected.edits.count == 2)
        #expect(projected.edits[1].action == .delete(terminal: "IDENTIFIER", range: .init(location: 2, length: 1)))
        #expect(Set(projected.edits.compactMap(\.diagnosticID)).count == 2)
    }

    @Test func renamedGrammarTerminalStillParticipatesInRecovery() throws {
        let kit = try PascalLanguageKit.compile(source: PascalLanguageKit.bundled.artifact.source
            .replacingOccurrences(of: "RIGHT_PAREN", with: "CLOSE_GROUP"))
        let source = "program Demo; begin f(1 end."
        let tokens = PascalLexer(languageKit: kit).tokenize(.init(text: source, revision: .init(1)))
        let result = PascalParser(languageKit: kit).parse(source: source, lexed: tokens)
        #expect(result.recovered)
        #expect(result.recoveryEdits.count == 1)
        #expect(result.recoveryEdits.contains { if case .insert("CLOSE_GROUP", _) = $0 { true } else { false } })
    }

    @Test func keywordRepairUsesTheGrammarSpelling() async throws {
        let kit = try PascalLanguageKit.compile(source: PascalLanguageKit.bundled.artifact.source
            .replacingOccurrences(of: "insensitive(\"end\")", with: "insensitive(\"END\")"))
        let session = PascalProviderSession(languageKit: kit)
        let result = try await session.analyze(.init(text: "program Demo; begin", revision: .init(1)), change: nil)
        #expect(result.recoveryEdits.contains {
            if case .replace("END", _, let text) = $0.action { text == " END" } else { false }
        })
    }

    @Test func emptyArgumentListDialectNeedsGrammarEditsOnly() async throws {
        // A deliberately isolated dialect exercise; the bundled Pascal core is
        // unchanged. Two EBNF fragments change, no Swift parser/lexer code does.
        let base = PascalLanguageKit.bundled
        let fragment = "LEFT_PAREN actual_parameter_list RIGHT_PAREN"
        #expect(base.artifact.source.components(separatedBy: fragment).count == 3)
        let kit = try PascalLanguageKit.compile(source: base.artifact.source.replacingOccurrences(
            of: fragment, with: "LEFT_PAREN [ actual_parameter_list ] RIGHT_PAREN"), revision: 2)
        let source = "program Dialect; procedure Tick; begin end; begin Tick() end."
        let snapshot = SourceSnapshot(text: source, revision: .init(1))
        #expect(!PascalParser().parse(source: source, lexed: PascalLexer().tokenize(snapshot)).accepted)
        #expect(PascalParser(languageKit: kit).parse(source: source,
            lexed: PascalLexer(languageKit: kit).tokenize(snapshot)).accepted)
        let session = PascalProviderSession(languageKit: kit, documentURI: "file:///dialect.pas")
        let analysis = try await session.analyze(snapshot, change: nil)
        #expect(analysis.diagnostics.isEmpty)
        let use = (source as NSString).range(of: "Tick()")
        let definition = try await session.definition(at: SourceLineMap(source).position(of: use.location))
        #expect(definition?.uri == "file:///dialect.pas")
        #expect(definition?.range.start.character == (source as NSString).range(of: "Tick;").location)
    }
}
