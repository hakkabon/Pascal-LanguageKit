import Grammar
import Foundation
import IncrementalParsing
import LanguageTooling
import PascalConformance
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
            .replacingOccurrences(of: "RIGHT_PAREN", with: "CLOSE_GROUP")
            .replacingOccurrences(of: #"insensitive("end")"#, with: #"insensitive("EnD")"#))
        let parser = PascalParser(languageKit: kit)
        #expect(parser.recoveryInsertionCandidates == [
            "SEMICOLON", "PERIOD", "END", "THEN", "DO", "OF",
            "CLOSE_GROUP", "RIGHT_BRACKET", "COMMA", "COLON",
        ].map { Terminal(string: $0) })
        let source = "program Demo; begin f(1 end."
        let tokens = PascalLexer(languageKit: kit).tokenize(.init(text: source, revision: .init(1)))
        let result = parser.parse(source: source, lexed: tokens)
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

    @Test func bundledEmptyParameterListsReuseProviderQueries() async throws {
        let source = "{😀} " + PascalConformanceCorpus.emptyParameters
        let snapshot = SourceSnapshot(text: source, revision: .init(1))
        let result = try await PascalLanguageSession().analyze(snapshot)
        #expect(result.parsing.accepted)
        #expect(!result.parsing.recovered)
        #expect(result.semantics.symbols.filter { $0.kind == .parameter }.isEmpty)
        let session = PascalProviderSession(documentURI: "file:///empty-parameters.pas")
        let analysis = try await session.analyze(snapshot, change: nil)
        #expect(analysis.diagnostics.isEmpty)
        #expect(analysis.recoveryEdits.isEmpty)
        let text = source as NSString
        let map = SourceLineMap(source)
        for name in ["Tick", "Answer"] {
            let use = text.range(of: name + "()", options: .backwards).location
            let definition = try await session.definition(at: map.position(of: use))
            #expect(definition?.uri == "file:///empty-parameters.pas")
            #expect(definition?.range.start == map.position(of: text.range(of: name).location))
            #expect(result.semantics.references.first { $0.range.location == use }?.role == .call)
            #expect(try await session.completions(at: map.position(of: use)).contains { $0.label == name })
        }
    }
}
