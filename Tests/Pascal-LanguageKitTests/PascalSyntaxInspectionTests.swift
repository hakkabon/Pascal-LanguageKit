import Foundation
import IncrementalParsing
import LanguageTooling
import Parser
import Testing
@testable import PascalLanguage

struct PascalSyntaxInspectionTests {
    @Test func acceptedInspectionIsCachedAndUsesOriginalTokens() async throws {
        let source = "{😀} program D; procedure Tick( {empty} ); begin end; begin Tick() end."
        let session = PascalProviderSession()
        _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        let view = try #require(await session.inspectSyntax())
        #expect(view.coverage == .complete)
        #expect(view.rows.contains { $0.label == "program" })
        #expect(view.rows.contains { $0.lexeme == "Tick" })
        #expect(!view.rows.contains { PascalLanguageKit.bundled.artifact.generatedNonterminals.contains($0.label) })
        #expect(view.rows.contains { $0.label == "formal_parameter_list_content" && $0.range.length == 0 })
        #expect(view.rows.allSatisfy { $0.range.location >= 0 && $0.range.upperBound <= source.utf16.count })
        #expect(!view.rows.contains { $0.missing })
        #expect(try await session.inspectSyntax() == view)
    }
    @Test func repairedInsertionHasAnAnchorRatherThanInventedSourceText() async throws {
        let source = "{😀} program D; begin end"
        let session = PascalProviderSession()
        let analysis = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        let view = try #require(await session.inspectSyntax())
        #expect(!analysis.diagnostics.isEmpty)
        #expect(view.coverage == .recovered)
        #expect(view.rows.contains { $0.missing && $0.range.location == source.utf16.count && $0.range.length == 0 && $0.lexeme == nil })
    }
    @Test func failedRecoveryExposesOnlyCompletedFragments() async throws {
        let source = "program D; procedure P(value: integer); begin @"
        let session = PascalProviderSession()
        _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        let view = try #require(await session.inspectSyntax())
        #expect(view.coverage == .partial)
        #expect(!view.rows.isEmpty)
        #expect(!view.rows.contains { $0.missing })
    }
    @Test func changedRevisionInvalidatesInspectionAndMatchesFreshSyntax() async throws {
        let source = "program D; begin end."
        let before = SourceSnapshot(text: source, revision: .init(1))
        let change = try SourceEdit(baseRevision: before.revision,
            range: .init(location: 0, length: 0), replacement: "{😀}\n").applying(to: before)
        let session = PascalProviderSession()
        _ = try await session.analyze(before, change: nil)
        let old = try #require(await session.inspectSyntax())
        _ = try await session.analyze(change.after, change: change)
        let edited = try #require(await session.inspectSyntax())
        let fresh = PascalProviderSession()
        _ = try await fresh.analyze(change.after, change: nil)
        let clean = try #require(await fresh.inspectSyntax())
        #expect(edited.revision != old.revision)
        #expect(edited.rows.map(\.label) == clean.rows.map(\.label))
        #expect(edited.rows.map(\.range) == clean.rows.map(\.range))
        #expect(edited.rows.map(\.lexeme) == clean.rows.map(\.lexeme))
    }
}
