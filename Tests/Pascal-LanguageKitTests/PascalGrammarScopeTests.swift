import Foundation
import IncrementalParsing
import LanguageTooling
@testable import PascalLanguage
import Testing

struct PascalGrammarScopeTests {
    @Test func renamedKeywordTerminalsNeedNoScopeImplementationChanges() async throws {
        var grammar = PascalLanguageKit.bundled.artifact.source
        for name in ["PROGRAM", "PROCEDURE", "FUNCTION", "CONST", "TYPE", "VAR", "BEGIN", "END"] {
            grammar = grammar.replacingOccurrences(of: name, with: "ROLE_" + name)
        }
        let kit = try PascalLanguageKit.compile(source: grammar)
        let source = "program Demo; const Step = 1; type T = integer; var outer: T; "
            + "procedure P(var value: T); var local: T; begin local := value + Step end; "
            + "function F(n: T): T; begin F := n end; begin outer := F(1); P(outer) end."
        let analysis = try await PascalLanguageSession(languageKit: kit).analyze(.init(text: source, revision: .init(1)))
        #expect(analysis.parsing.accepted)
        #expect(analysis.semantics.symbols.map(\.name) == ["Demo", "Step", "T", "outer", "P", "value", "local", "F", "n"])
        #expect(analysis.semantics.scopes.count == 3)
        let index = analysis.semantics.toolingIndex
        let use = (source as NSString).range(of: "value + Step").location
        #expect(index.symbol(at: use)?.kind == .parameter)
        #expect(index.symbol(at: use)?.declarationRange.location == (source as NSString).range(of: "value:").location)
    }

    @Test(arguments: ["program Demo; procedure P(value", "program Demo; procedure P(value: integer"])
    func incompleteParameterNamesComeFromCompletedGrammarRoles(source: String) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(!result.parsing.accepted)
        #expect(result.semantics.toolingIndex.visibleSymbols(at: source.utf16.count).contains { $0.name == "value" && $0.kind == .parameter })
    }

    @Test func unfinishedNestedRoutinesKeepTheirLexicalParents() async throws {
        let source = "program Demo; procedure Outer(value: integer); var local: integer; "
            + "procedure Inner(delta: integer); begin local := delta"
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(!result.parsing.accepted)
        let index = result.semantics.toolingIndex
        let visible = index.visibleSymbols(at: source.utf16.count)
        #expect(visible.contains { $0.name == "value" })
        #expect(visible.contains { $0.name == "delta" })
        #expect(visible.contains { $0.name == "local" })
        let use = (source as NSString).range(of: "local :=").location
        #expect(index.symbol(at: use)?.declarationRange.location == (source as NSString).range(of: "local:").location)
    }

    @Test(arguments: [false, true])
    func higherOrderSignatureNamesNeverLeakIntoTheEnclosingRoutine(incomplete: Bool) async throws {
        let source = incomplete
            ? "program Demo; procedure P(procedure Q(hidden: integer"
            : "program Demo; var hidden: integer; procedure P(procedure Q(hidden: integer); visible: integer); begin Q(visible) end; begin end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        if !incomplete { #expect(result.parsing.accepted) }
        #expect(result.semantics.symbols.filter { $0.kind == .parameter }.map(\.name) == (incomplete ? ["Q"] : ["Q", "visible"]))
    }

    @Test func recoveryClosesTheRoutineScopeBeforeTheMainProgram() async throws {
        let source = "program Demo; procedure P; var local: integer; begin local := 1; begin local := 2 end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.recovered)
        let outside = (source as NSString).range(of: "local := 2").location
        #expect(result.semantics.toolingIndex.symbol(at: outside) == nil)
        #expect(!result.semantics.toolingIndex.visibleSymbols(at: outside).contains { $0.name == "local" })
    }

    @Test func duplicateDiagnosticsFollowSourceOrderAcrossDeclarationKinds() async throws {
        let source = "program Demo; var P: integer; procedure P; begin end; begin end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        #expect(result.semantics.diagnostics.count == 1)
        #expect(result.semantics.diagnostics.first?.range.location == (source as NSString).range(of: "P; begin").location)
    }

    @Test(arguments: [
        ("program Demo; const Count", ["Count"], PascalSymbolKind.constant),
        ("program Demo; type Choice", ["Choice"], .type),
        ("program Demo; var left,right", ["left", "right"], .variable)
    ])
    func incompleteDeclarationNamesStayAvailableBeforeTheirTypeOrValue(
        source: String, names: [String], kind: PascalSymbolKind
    ) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(!result.parsing.accepted)
        #expect(result.semantics.symbols.filter { $0.kind == kind }.map(\.name) == names)
    }

    @Test(arguments: ["record One", "(One,Two"])
    func incompleteMemberDeclarationsNeverBindToEquallyNamedOuterConstants(shape: String) async throws {
        let source = "program Demo; const One = 1; type R = " + shape
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(!result.parsing.accepted)
        let one = try #require(result.semantics.symbols.first { $0.name == "One" })
        #expect(result.semantics.references.filter { $0.symbolID == one.id }.isEmpty)
    }

    @Test func unfinishedProgramFileNamesRemainOutsideTheSemanticSlice() async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: "program Demo(Demo", revision: .init(1)))
        #expect(result.semantics.symbols.map(\.name) == ["Demo"])
        #expect(result.semantics.references.isEmpty)
    }

    @Test func lexicalErrorRetainsOrdinaryScopesFromTheRecognizedPrefix() async throws {
        let source = "program Demo; procedure P(value: integer); begin @ value"
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(!result.parsing.accepted && !result.parsing.recovered)
        #expect(!result.lexing.lexed.diagnostics.isEmpty)
        #expect(result.semantics.toolingIndex.visibleSymbols(at: source.utf16.count).contains {
            $0.name == "value" && $0.kind == .parameter
        })
        #expect(result.semantics.symbols.map(\.name) == ["Demo", "P", "value"])
    }

    @Test func rejectedPrefixDoesNotInventDeclarationsBeyondItsSyntaxError() async throws {
        let source = "program Demo; + + + var phantom: integer; begin end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(!result.parsing.accepted && !result.parsing.recovered)
        #expect(result.semantics.symbols.map(\.name) == ["Demo"])
    }
}
