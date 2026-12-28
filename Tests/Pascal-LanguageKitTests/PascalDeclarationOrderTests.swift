import Grammar
import Foundation
import IncrementalParsing
import Testing
@testable import PascalLanguage

struct PascalDeclarationOrderTests {
    @Test func terminalLabelsKeepRawNamesAndNonStringDescriptions() {
        #expect(pascalTerminalName(Terminal(string: "STORAGE")) == "STORAGE")
        let alternatives = Terminal(list: ["one", "two"])
        #expect(pascalTerminalName(alternatives) == alternatives.description)
    }

    @Test(arguments: [
        ("program D; procedure P; begin end; var x: integer; begin end.", "var", "precede procedure and function"),
        ("program D; procedure P; begin end; type T = integer; begin end.", "type", "precede procedure and function"),
        ("program D; procedure P; begin end; const C = 1; begin end.", "const", "precede procedure and function"),
        ("program D; var x: integer; type T = integer; begin end.", "type", "precede the var section"),
        ("program D; type T = integer; const C = 1; begin end.", "const", "precede the type section"),
        ("program D; var x: integer; var y: integer; begin end.", "var", "single var section"),
        ("program D; type T = integer; type U = integer; begin end.", "type", "single type section"),
        ("program D; const A = 1; const B = 2; begin end.", "const", "single const section"),
        ("program D; begin var x: integer; end.", "var", "before begin"),
        ("program D; begin type T = integer; end.", "type", "before begin"),
        ("program D; begin const C = 1; end.", "const", "before begin"),
        ("program D; procedure Outer; var local: integer; procedure Inner; begin end; type T = integer; begin end; begin end.", "type", "precede procedure and function")
    ])
    func misplacedSectionIsExplainedWithoutRepairSearch(example: (String, String, String)) async throws {
        let source = "{😀} " + example.0
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        let issue = try #require(result.parsing.diagnostics.first)
        #expect(issue.id.hasPrefix("pascal.declarationOrder."))
        #expect(issue.message.contains(example.2))
        let expected = (source as NSString).range(of: example.1 + " ", options: .backwards)
        #expect(issue.range.location == expected.location)
        #expect(issue.range.length == example.1.utf16.count)
        let expectedNames = issue.expected.map(\.rawValue)
        #expect(expectedNames == expectedNames.sorted())
        #expect(result.parsing.metrics.recoverySearchStates == 0)
        #expect(result.parsing.recoveryEdits.isEmpty)
        #expect(!result.parsing.recovered)
        #expect(result.parsing.declarationForest != nil)
    }

    @Test(arguments: [
        "program D; var outer: integer; procedure P; const C = 1; type T = integer; var inner: T; begin inner := C end; begin end.",
        "program D; procedure P(var x: integer); begin x := 1 end; var y: integer; begin end."
    ])
    func nestedSectionsAreNotConfusedWithTheirOuterScope(source: String) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        if source.contains("var y") {
            #expect(result.parsing.diagnostics.first?.message.contains("precede procedure and function") == true)
            #expect(result.parsing.metrics.recoverySearchStates == 0)
        } else {
            let accepted = result.parsing.accepted
            #expect(accepted)
        }
    }

    @Test(arguments: [
        "program D; var", "program D; type", "program D; const",
        "program D; var x: integer begin end.",
        "program D; var x: integer type T = integer; begin end.",
        "program D; procedure P(var var x: integer); begin end; begin end.",
        "program D; type R = record var x: integer end; begin end."
    ])
    func incompleteDeclarationsAndMissingSeparatorsKeepOrdinaryRecovery(source: String) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.diagnostics.allSatisfy { !$0.id.hasPrefix("pascal.declarationOrder.") })
        #expect(result.parsing.metrics.recoverySearchStates > 0)
    }

    @Test func grammarOrderRemainsTheAuthority() async throws {
        let kit = try PascalLanguageKit.compile(source: PascalLanguageKit.bundled.artifact.source
            .replacingOccurrences(of: "[ variable_decl_part ]\n                      { procedure_or_function_declaration }",
                                  with: "{ procedure_or_function_declaration } [ variable_decl_part ]"))
        let result = try await PascalLanguageSession(languageKit: kit).analyze(.init(
            text: "program D; procedure P; begin end; var x: integer; begin end.", revision: .init(1)))
        let accepted = result.parsing.accepted
        #expect(accepted)
    }

    @Test func renamedSectionTerminalUsesGrammarRoles() async throws {
        let kit = try PascalLanguageKit.compile(source: PascalLanguageKit.bundled.artifact.source
            .replacingOccurrences(of: "VAR", with: "STORAGE"))
        let result = try await PascalLanguageSession(languageKit: kit).analyze(.init(
            text: "program D; procedure P; begin end; var x: integer; begin end.", revision: .init(1)))
        #expect(result.parsing.diagnostics.first?.message.contains("Variable declarations must precede") == true)
        #expect(result.parsing.metrics.recoverySearchStates == 0)
    }

    @Test func correctingTheOrderClearsTheDiagnosticAndMatchesFreshAnalysis() async throws {
        let bad = "program D; procedure P; begin end; var x: integer; begin x := 1 end."
        let good = "program D; var x: integer; procedure P; begin end; begin x := 1 end."
        let session = PascalLanguageSession()
        let snapshot = SourceSnapshot(text: bad, revision: .init(1))
        _ = try await session.analyze(snapshot)
        let change = try SourceEdit(baseRevision: snapshot.revision,
            range: .init(location: 0, length: bad.utf16.count), replacement: good).applying(to: snapshot)
        let edited = try await session.analyze(change.after, change: change)
        let fresh = try await PascalLanguageSession().analyze(change.after)
        let accepted = edited.parsing.accepted
        #expect(accepted)
        #expect(edited.parsing.diagnostics.isEmpty)
        #expect(edited.semantics.symbols.map(\.declarationRange) == fresh.semantics.symbols.map(\.declarationRange))
        #expect(edited.semantics.references.map(\.range) == fresh.semantics.references.map(\.range))
    }
}
