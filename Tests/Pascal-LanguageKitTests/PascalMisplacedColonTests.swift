import Foundation
import IncrementalParsing
import LanguageTooling
import Testing
@testable import PascalLanguage

/// The colon is a local punctuation repair, never acceptance of the order
/// error or permission to project semantics through an invented declaration.
struct PascalMisplacedColonTests {
    private let source = "{😀} program D; procedure P; begin end; var count integer; begin count := 1 end."

    @Test func missingColonHasItsOwnLinkedFixWhileOrderRemainsInvalid() async throws {
        let session = PascalProviderSession()
        let snapshot = SourceSnapshot(text: source, revision: .init(1))
        let analysis = try await session.analyze(snapshot, change: nil)
        #expect(analysis.diagnostics.count == 2)
        #expect(analysis.diagnostics[0].message.contains("Variable declarations must precede"))
        let issue = try #require(analysis.diagnostics.last)
        #expect(issue.message == "Missing ':' in variable declaration.")
        #expect(issue.expected == [":"])
        let offset = (source as NSString).range(of: "integer").location
        #expect(issue.range == .init(location: offset, length: 0))
        let edit = try #require(analysis.recoveryEdits.only)
        #expect(edit.diagnosticID == issue.id)
        guard case .replace(_, let range, let text) = edit.action else {
            Issue.record("Expected a concrete colon insertion"); return
        }
        #expect(range == issue.range && text == ":")
        let change = try SourceEdit(baseRevision: snapshot.revision, range: range, replacement: text).applying(to: snapshot)
        let continued = try await session.analyze(change.after, change: change)
        #expect(continued.diagnostics.count == 1)
        #expect(continued.diagnostics[0].message.contains("Variable declarations must precede"))
        #expect(continued.recoveryEdits.isEmpty)
        let use = (change.after.text as NSString).range(of: "count :=").location
        #expect(try await session.definition(at: SourceLineMap(change.after.text).position(of: use)) != nil)
        let fresh = try await PascalProviderSession().analyze(change.after, change: nil)
        #expect(continued.diagnostics == fresh.diagnostics)
        let result = try await PascalLanguageSession().analyze(snapshot)
        #expect(!result.parsing.accepted && !result.parsing.recovered)
        #expect(!result.semantics.symbols.contains { $0.name == "count" })
        #expect(result.parsing.metrics.recoverySearchStates == 0)
    }

    @Test(arguments: [
        "var count integer; unfinished: begin count := 1 end.",
        "var count; begin end.",
        "var count integer begin end.",
        "var count: record Value integer end; begin end.",
        "var count integer; other integer; begin end."
    ])
    func incompleteOrDifferentSitesNeverGetASpeculativeColon(section: String) async throws {
        let source = "program D; procedure P; begin end; " + section
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.diagnostics.count == 1)
        #expect(result.parsing.recoveryEdits.isEmpty)
        #expect(!result.parsing.accepted && !result.parsing.recovered)
    }

    @Test func grammarThatOmitsTheColonNeverGetsAnInventedRepair() async throws {
        let kit = try PascalLanguageKit.compile(source: PascalLanguageKit.bundled.artifact.source
            .replacingOccurrences(of: "variable_names COLON type", with: "variable_names type"))
        let result = try await PascalLanguageSession(languageKit: kit).analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.diagnostics.count == 1)
        #expect(result.parsing.recoveryEdits.isEmpty)
        #expect(result.semantics.symbols.contains { $0.name == "count" })
    }

    @Test func laterSectionsAndRenamedTerminalsKeepOriginalCoordinates() async throws {
        let grammar = PascalLanguageKit.bundled.artifact.source.replacingOccurrences(of: "COLON", with: "DECL_SEPARATOR")
        let kit = try PascalLanguageKit.compile(source: grammar)
        let source = "{😀} program D; procedure P; begin end; const K = 1; var x,y integer; begin x := K end."
        let result = try await PascalLanguageSession(languageKit: kit).analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.diagnostics.count == 3)
        #expect(result.parsing.recoveryDiagnosticIndices == [2])
        #expect(result.parsing.diagnostics.last?.range.location == (source as NSString).range(of: "integer").location)
        guard case .insert(let name, _) = try #require(result.parsing.recoveryEdits.only) else {
            Issue.record("Expected one local insertion"); return
        }
        #expect(name == "DECL_SEPARATOR")
    }
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
