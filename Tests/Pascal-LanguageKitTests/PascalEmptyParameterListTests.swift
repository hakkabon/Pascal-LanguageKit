import Foundation
import IncrementalParsing
import LanguageTooling
import PascalConformance
@testable import PascalLanguage
import Testing

struct PascalEmptyParameterListTests {
    @Test(arguments: [
        "program D; procedure Tick(); begin end; begin Tick end.",
        "program D; var x: integer; function Answer(): integer; begin Answer := 42 end; begin x := Answer end.",
        "program D; procedure P(x: integer; var y: integer); begin end; begin end."
    ])
    func emptyDeclarationsPreserveBareCallsAndNonemptyParameters(source: String) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        #expect(!result.parsing.recovered)
        #expect(result.semantics.diagnostics.isEmpty)
    }

    @Test func higherOrderEmptySignaturesKeepTheirEnclosingScope() async throws {
        let source = "program D; procedure Outer(procedure Callback(); function Value(): integer; visible: integer); begin Callback() end; begin end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        #expect(result.semantics.symbols.filter { $0.kind == .parameter }.map(\.name) == ["Callback", "Value", "visible"])
        let index = result.semantics.toolingIndex
        let use = (source as NSString).range(of: "Callback()", options: .backwards).location
        #expect(index.symbol(at: use)?.declarationRange.location == (source as NSString).range(of: "Callback").location)
        #expect(index.visibleSymbols(at: source.utf16.count - 4).allSatisfy { $0.kind != .parameter })
    }

    @Test(arguments: [
        "program D; begin P(,) end.",
        "program D; begin P(1,) end.",
        "program D; begin P(,1) end.",
        "program D; var x: integer; begin x := F(,) end.",
        "program D; var x: integer; begin x := F(1,) end.",
        "program D; procedure P(;); begin end; begin end.",
        "program D; procedure P(x: integer;); begin end; begin end.",
        "program D; function F(,): integer; begin F := 1 end; begin end."
    ])
    func emptyListsDoNotPermitStraySeparators(source: String) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        // A bounded repair may succeed; it must not count as clean acceptance.
        #expect(result.lexing.lexed.diagnostics.isEmpty)
        #expect(!result.parsing.accepted)
        #expect(!result.parsing.diagnostics.isEmpty)
    }

    @Test(arguments: [
        "{😀} program D; procedure Tick(); begin end; begin Tick( end.",
        "{😀} program D; procedure Tick(; begin end; begin Tick() end."
    ])
    func unfinishedListsHaveReplayableSourceMappedRepairs(source: String) async throws {
        let session = PascalProviderSession()
        var snapshot = SourceSnapshot(text: source, revision: .init(1))
        var analysis = try await session.analyze(snapshot, change: nil)
        #expect(!analysis.diagnostics.isEmpty)
        // Either inserting ')' or deleting an unnecessary '(' can be valid.
        // Assert the repair's effect, not one search-order-dependent script.
        for _ in 0..<3 {
            if analysis.diagnostics.isEmpty { break }
            let fix = try #require(analysis.recoveryEdits.first)
            #expect(fix.range.location >= 0 && fix.range.upperBound <= snapshot.text.utf16.count)
            #expect(analysis.diagnostics.contains { $0.id == fix.diagnosticID })
            let replacement: String
            switch fix.action {
            case .replace(_, _, let text): replacement = text
            case .delete: replacement = ""
            default: Issue.record("Expected a concrete Pascal repair"); return
            }
            let change = try SourceEdit(baseRevision: snapshot.revision,
                range: fix.range, replacement: replacement).applying(to: snapshot)
            snapshot = change.after
            analysis = try await session.analyze(snapshot, change: change)
        }
        #expect(analysis.diagnostics.isEmpty)
        #expect(snapshot.text.hasPrefix("{😀}"))
        #expect(try await PascalLanguageSession().analyze(snapshot).parsing.accepted)
    }

    @Test func liveEditsAcrossEmptyListsMatchFreshBindings() async throws {
        let source = "program D; procedure Tick(value: integer); begin end; begin Tick(1) end."
        let session = PascalLanguageSession()
        var snapshot = SourceSnapshot(text: source, revision: .init(1))
        _ = try await session.analyze(snapshot)
        // Remove the final formal and actual parameter, pass through an
        // unfinished call, then exercise bare-call compatibility and relocation.
        for (needle, replacement) in [
            ("value: integer", ""), ("Tick(1)", "Tick()"),
            ("Tick() end", "Tick( end"), ("Tick( end", "Tick() end"),
            ("Tick() end", "Tick end"), ("program D", "{😀}\nprogram D")
        ] {
            let range = (snapshot.text as NSString).range(of: needle, options: .backwards)
            #expect(range.location != NSNotFound)
            let change = try SourceEdit(baseRevision: snapshot.revision,
                range: .init(location: range.location, length: range.length), replacement: replacement).applying(to: snapshot)
            snapshot = change.after
            let edited = try await session.analyze(snapshot, change: change)
            let fresh = try await PascalLanguageSession().analyze(snapshot)
            #expect(edited.parsing.accepted == fresh.parsing.accepted)
            #expect(edited.parsing.recovered == fresh.parsing.recovered)
            #expect(edited.semantics.symbols.filter { $0.kind == .parameter }.isEmpty)
            #expect(edited.semantics.symbols.map(\.declarationRange) == fresh.semantics.symbols.map(\.declarationRange))
            #expect(edited.semantics.references.map(\.range) == fresh.semantics.references.map(\.range))
            #expect(edited.semantics.references.map(\.role) == fresh.semantics.references.map(\.role))
            let targets: (PascalAnalysis) -> [SourceRange?] = { analysis in
                let index = analysis.semantics.toolingIndex
                return analysis.semantics.references.map { index.symbol(at: $0.range.location)?.declarationRange }
            }
            #expect(targets(edited) == targets(fresh))
            #expect(edited.parsing.diagnostics.map(\.range) == fresh.parsing.diagnostics.map(\.range))
            #expect(edited.semantics.diagnostics.map(\.message) == fresh.semantics.diagnostics.map(\.message))
        }
    }
}
