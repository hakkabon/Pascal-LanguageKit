import Foundation
import IncrementalParsing
import LanguageTooling
import Testing
@testable import PascalLanguage

struct PascalDeclarationContinuationTests {
    @Test func lateVariableRetainsBodyBindingsAndPartialSourceMappedInspection() async throws {
        let source = "{😀} program D; procedure P; begin end; var value: integer; begin value := 1 end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(!result.parsing.accepted && !result.parsing.recovered)
        #expect(result.parsing.diagnostics.count == 1)
        #expect(result.parsing.metrics.recoverySearchStates == 0)
        #expect(result.parsing.recoveryEdits.isEmpty)
        let declaration = (source as NSString).range(of: "value: integer")
        let use = (source as NSString).range(of: "value :=")
        #expect(result.semantics.toolingIndex.symbol(at: use.location)?.declarationRange.location == declaration.location)
        let provider = PascalProviderSession(documentURI: "file:///late-var.pas")
        let analysis = try await provider.analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(analysis.diagnostics.count == 1 && analysis.recoveryEdits.isEmpty)
        let map = SourceLineMap(source)
        #expect(try await provider.definition(at: map.position(of: use.location))?.range.start == map.position(of: declaration.location))
        let view = try #require(await provider.inspectSyntax())
        #expect(view.coverage == .partial)
        #expect(!view.rows.contains { $0.label == "program" || $0.missing })
        #expect(view.rows.contains { $0.label == "compound_statement" && $0.range.location > use.location - 10 })
        #expect(view.rows.allSatisfy { $0.range.upperBound <= source.utf16.count })
    }

    @Test func nestedAndOuterNamesKeepTheirCorrectOwnersAfterContinuation() async throws {
        let source = "program D; var value: integer; procedure Outer; procedure Inner; begin end; "
            + "var value: integer; begin value := 2 end; begin value := 1 end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        let text = source as NSString
        let index = result.semantics.toolingIndex
        #expect(index.symbol(at: text.range(of: "value := 2").location)?.declarationRange.location
            == text.range(of: "value: integer", options: .backwards).location)
        #expect(index.symbol(at: text.range(of: "value := 1").location)?.declarationRange.location
            == text.range(of: "value: integer").location)
        #expect(result.parsing.diagnostics.count == 1)
    }

    @Test func consecutiveMisplacedSectionsRemainVisibleWithoutSearch() async throws {
        let source = "program D; procedure P; begin end; var x: T; type T = integer; const C = 1; begin x := C end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.diagnostics.count == 3)
        #expect(result.parsing.metrics.recoverySearchStates == 0)
        #expect(result.parsing.recoveryEdits.isEmpty)
        #expect(Set(result.semantics.symbols.map(\.name)).isSuperset(of: ["x", "T", "C"]))
        #expect(result.semantics.toolingIndex.symbol(at: (source as NSString).range(of: "x :=").location)?.name == "x")
    }

    @Test func unfinishedSectionDoesNotGuessWhereTheBodyBegins() async throws {
        let source = "program D; procedure P; begin end; var x: integer; unfinished: begin x := 1 end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(!result.semantics.symbols.contains { $0.name == "x" })
        #expect(result.parsing.metrics.recoverySearchStates == 0)
        #expect(result.parsing.diagnostics.count == 1)
        #expect(result.parsing.metrics.evidence.measurements.first?.strategy == "native-declaration-boundary")
    }

    @Test func followingSyntaxErrorIsReportedAtItsOriginalSourceRange() async throws {
        let source = "{😀} program D; procedure P; begin end; var x: integer; begin x := ; end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.diagnostics.count == 2)
        let issue = try #require(result.parsing.diagnostics.last)
        #expect(issue.range.location == (source as NSString).range(of: "; end.").location)
        #expect(!issue.expected.isEmpty)
        #expect(result.parsing.metrics.recoverySearchStates == 0)
    }

    @Test func editedContinuationMatchesFreshBindingsAndClearsAfterCorrection() async throws {
        let source = "program D; procedure P; begin end; var value: integer; begin value := 1 end."
        let session = PascalLanguageSession()
        var snapshot = SourceSnapshot(text: source, revision: .init(1))
        _ = try await session.analyze(snapshot)
        for (needle, replacement) in [("1", "22"), ("program D", "{😀}\nprogram D")] {
            let range = (snapshot.text as NSString).range(of: needle)
            let change = try SourceEdit(baseRevision: snapshot.revision,
                range: .init(location: range.location, length: range.length), replacement: replacement).applying(to: snapshot)
            snapshot = change.after
            let edited = try await session.analyze(snapshot, change: change)
            let fresh = try await PascalLanguageSession().analyze(snapshot)
            #expect(edited.parsing.diagnostics.map(\.range) == fresh.parsing.diagnostics.map(\.range))
            #expect(edited.semantics.symbols.map(\.declarationRange) == fresh.semantics.symbols.map(\.declarationRange))
            #expect(edited.semantics.references.map(\.range) == fresh.semantics.references.map(\.range))
        }
        let good = "program D; var value: integer; procedure P; begin end; begin value := 22 end."
        let change = try SourceEdit(baseRevision: snapshot.revision,
            range: .init(location: 0, length: snapshot.text.utf16.count), replacement: good).applying(to: snapshot)
        let corrected = try await session.analyze(change.after, change: change)
        let accepted = corrected.parsing.accepted
        #expect(accepted)
        #expect(corrected.parsing.diagnostics.isEmpty)
    }

    // Query the original snapshot: continuation islands are recognition evidence,
    // never edits applied to the user's document.
    @Test(arguments: ["item.", "item.Va", "items[1].", "node^."])
    func continuedMemberCompletionUsesReceiverTypes(access: String) async throws {
        let source = "program D; type R = record Value: integer end; A = array[1..2] of R; "
            + "procedure P; begin end; var item: R; items: A; node: ^R; begin " + access
        let provider = PascalProviderSession()
        _ = try await provider.analyze(.init(text: source, revision: .init(1)), change: nil)
        let items = try await provider.completions(at: SourceLineMap(source).position(of: source.utf16.count))
        #expect(items.map(\.label) == ["Value"])
    }

    @Test func ordinaryCompletionUsesContinuedGrammarContext() async throws {
        let source = "program D; procedure P; begin end; var flag: boolean; begin if flag "
        let provider = PascalProviderSession()
        _ = try await provider.analyze(.init(text: source, revision: .init(1)), change: nil)
        let items = try await provider.completions(at: SourceLineMap(source).position(of: source.utf16.count))
        #expect(items.contains { $0.label.lowercased() == "then" })
        #expect(!items.contains { $0.label.lowercased() == "program" })
    }

    @Test func continuedFieldBindingsKeepLocationsButSuppressNegativeDiagnostics() async throws {
        let source = "{😀} program D; type R = record Value: integer end; procedure P; begin end; "
            + "var item: R; begin item.Value := item.Missing end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        let text = source as NSString
        #expect(result.semantics.toolingIndex.symbol(at: text.range(of: "Value :=").location)?.declarationRange.location
            == text.range(of: "Value: integer").location)
        #expect(result.semantics.diagnostics.isEmpty)
        #expect(result.parsing.diagnostics.count == 1)
    }

    @Test(arguments: ["missing.", "item^."])
    func continuedInvalidReceiversNeverFallBackToGlobals(access: String) async throws {
        let source = "program D; type R = record Value: integer end; procedure P; begin end; "
            + "var item: R; begin " + access
        let provider = PascalProviderSession()
        _ = try await provider.analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(try await provider.completions(at: SourceLineMap(source).position(of: source.utf16.count)).isEmpty)
    }

    @Test func queriesInsideAnIslandRemainConservative() async throws {
        let source = "program D; procedure P; begin end; var item: integer; begin item := 1 end."
        let provider = PascalProviderSession()
        _ = try await provider.analyze(.init(text: source, revision: .init(1)), change: nil)
        let caret = (source as NSString).range(of: "integer").location
        #expect(try await provider.completions(at: SourceLineMap(source).position(of: caret)).isEmpty)
    }

    @Test func fixingOrderRestoresNormalFieldDiagnostics() async throws {
        let bad = "program D; type R = record Value: integer end; procedure P; begin end; "
            + "var item: R; begin item.Missing := 1 end."
        let good = "program D; type R = record Value: integer end; var item: R; "
            + "procedure P; begin end; begin item.Missing := 1 end."
        let session = PascalLanguageSession()
        let before = SourceSnapshot(text: bad, revision: .init(1))
        let invalid = try await session.analyze(before)
        #expect(invalid.semantics.diagnostics.isEmpty)
        let change = try SourceEdit(baseRevision: before.revision,
            range: .init(location: 0, length: bad.utf16.count), replacement: good).applying(to: before)
        let corrected = try await session.analyze(change.after, change: change)
        let fresh = try await PascalLanguageSession().analyze(change.after)
        #expect(corrected.parsing.accepted)
        #expect(corrected.semantics.diagnostics == fresh.semantics.diagnostics)
        #expect(corrected.semantics.diagnostics.count == 1)
    }

    @Test func continuationWorkIsBoundedByTheIslandLimit() async throws {
        let source = "program D; procedure P; begin end; "
            + (0..<12).map { "var value\($0): integer; " }.joined() + "begin end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.metrics.recoverySearchStates == 0)
        #expect(result.semantics.symbols.filter { $0.kind == .variable }.count == 8)
        #expect(result.parsing.diagnostics.count == 9)
        #expect(!result.parsing.accepted && !result.parsing.recovered)
    }
}
