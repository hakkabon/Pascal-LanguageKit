import Foundation
import IncrementalParsing
import LanguageTooling
import Testing
@testable import PascalLanguage

/// A finite edit/fresh campaign over the user's reported programs. Timings are
/// observations, never CI pass/fail limits. Compare public meaning and ranges,
/// not session-local token/symbol identities or engine work counters.
@Suite(.serialized)
struct PascalCorrectnessCampaignTests {
    struct Case: Sendable {
        let file: String
        let name: String
        let needle: String
        let replacement: String
    }
    static let cases: [Case] = [
        .init(file: "DataTypesDemo", name: "record-colon", needle: "ID: integer;", replacement: "ID integer;"),
        .init(file: "DataTypesDemo", name: "final-end", needle: "end.", replacement: "."),
        .init(file: "FixedArrayDemo", name: "array-bracket", needle: "array[-2..2]", replacement: "array[-2..2"),
        .init(file: "FixedArrayDemo", name: "header-semicolon", needle: "program FixedArrayDemo;", replacement: "program FixedArrayDemo"),
        .init(file: "SubroutinesDemoCorrected", name: "parameter-colon", needle: "procedure Swap(var A, B: integer);", replacement: "procedure Swap(var A, B integer);"),
        .init(file: "SubroutinesDemoCorrected", name: "call-parenthesis", needle: "Factorial(5)", replacement: "Factorial(5"),
        .init(file: "ControlFlowDemo", name: "case-of", needle: "case Grade of", replacement: "case Grade"),
        .init(file: "ControlFlowDemo", name: "for-do", needle: "for i := 1 to 10 do", replacement: "for i := 1 to 10")
    ]

    @Test(arguments: cases)
    func reportedProgramsSurviveErrorAndRestoration(example: Case) async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Regression/" + example.file + ".pas")
        let text = "{😀}\n" + (try String(contentsOf: url, encoding: .utf8))
        let session = PascalLanguageSession()
        let initial = SourceSnapshot(text: text, revision: .init(1))
        let before = try await session.analyze(initial)
        #expect(before.sourceSnapshot == initial)
        #expect(before.parsing.accepted)
        let range = (text as NSString).range(of: example.needle, options: .backwards)
        try #require(range.location != NSNotFound, "Missing campaign anchor: \(example.name)")
        let change = try SourceEdit(baseRevision: initial.revision,
            range: .init(location: range.location, length: range.length), replacement: example.replacement).applying(to: initial)
        let clock = ContinuousClock()
        var start = clock.now
        let edited = try await session.analyze(change.after, change: change)
        let editTime = start.duration(to: clock.now)
        start = clock.now
        let fresh = try await PascalLanguageSession().analyze(change.after)
        let freshTime = start.duration(to: clock.now)
        equivalent(edited, fresh)
        #expect(edited.sourceSnapshot == change.after)
        #expect(!edited.parsing.accepted)
        let recovered = edited.parsing.recovered
        #expect(recovered)
        #expect(!edited.parsing.diagnostics.isEmpty)
        #expect(edited.parsing.metrics.recoverySearchStates <= 2_000)
        for issue in edited.parsing.diagnostics + edited.semantics.diagnostics {
            #expect(issue.range.location >= 0 && issue.range.upperBound <= change.after.text.utf16.count)
            #expect(Range(NSRange(location: issue.range.location, length: issue.range.length), in: change.after.text) != nil)
        }
        let restore = try SourceEdit(baseRevision: change.after.revision,
            range: .init(location: range.location, length: example.replacement.utf16.count),
            replacement: example.needle).applying(to: change.after)
        start = clock.now
        let restored = try await session.analyze(restore.after, change: restore)
        let restoreTime = start.duration(to: clock.now)
        let restoredFresh = try await PascalLanguageSession().analyze(restore.after)
        equivalent(restored, restoredFresh)
        #expect(restore.after.text == text)
        #expect(restored.parsing.accepted && restored.parsing.diagnostics.isEmpty)
        #expect(restored.semantics.diagnostics.isEmpty)
        #expect(bindings(restored) == bindings(before))
        print("PASCAL-CAMPAIGN \(example.file).\(example.name) edit=\(editTime) fresh=\(freshTime) restore=\(restoreTime) states=\(edited.parsing.metrics.recoverySearchStates)")
    }

    @Test func pastedFixedArrayMissingIndexBracketUsesOneProvenRepair() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Regression/FixedArrayDemo.pas")
        let valid = try String(contentsOf: url, encoding: .utf8)
        let source = valid.replacingOccurrences(of: "Temps[-2] :=", with: "Temps[-2 :=")
        try #require(source != valid)
        let initial = SourceSnapshot(text: "program Demo;\nbegin\nend.", revision: .init(1))
        let change = try SourceEdit(baseRevision: initial.revision,
            range: .init(location: 0, length: initial.utf16Count), replacement: source).applying(to: initial)
        let session = PascalLanguageSession()
        _ = try await session.analyze(initial)
        let clock = ContinuousClock()
        let start = clock.now
        let pasted = try await session.analyze(change.after, change: change)
        print("PASCAL-FIXED-ARRAY paste=\(start.duration(to: clock.now)) states=\(pasted.parsing.metrics.recoverySearchStates)")
        let fresh = try await PascalLanguageSession().analyze(change.after)
        equivalent(pasted, fresh)
        #expect(pasted.parsing.recovered)
        #expect(pasted.parsing.metrics.recoverySearchStates == 1)
        let diagnostic = try #require(pasted.parsing.diagnostics.first)
        #expect(diagnostic.expected.map(\.rawValue) == ["RIGHT_BRACKET"])
        let assignment = (source as NSString).range(of: ":=")
        #expect(diagnostic.range == .init(location: assignment.location, length: 0))

        let projection = PascalRecoveryProjection(pasted.parsing, source: source, languageKit: .bundled)
        let repair = try #require(projection.edits.first)
        #expect(projection.edits.count == 1)
        #expect(repair.diagnosticID == projection.diagnostics.first?.id)
        guard case .replace(_, let range, let spelling) = repair.action,
              let bounds = range.stringRange(in: source, boundaryPolicy: .foundation) else {
            Issue.record("Expected a concrete bracket insertion")
            return
        }
        var repaired = source
        repaired.replaceSubrange(bounds, with: spelling)
        let clean = try await PascalLanguageSession().analyze(.init(text: repaired, revision: .init(3)))
        #expect(clean.parsing.accepted)
        #expect(clean.parsing.diagnostics.isEmpty)

        // A second syntax error cannot be hidden by the one-edit proof.
        let twoErrors = source.replacingOccurrences(of: "Temps[-1] :=", with: "Temps[-1 :=")
        try #require(twoErrors != source)
        let fallback = try await PascalLanguageSession().analyze(.init(text: twoErrors, revision: .init(4)))
        #expect(!fallback.parsing.accepted)
        #expect(fallback.parsing.metrics.recoverySearchStates > 1)
    }

    @Test func providerQueriesMatchFreshThroughBrokenAndRestoredRecords() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Regression/DataTypesDemo.pas")
        let source = "{😀}\n" + (try String(contentsOf: url, encoding: .utf8))
        var snapshot = SourceSnapshot(text: source, revision: .init(1))
        let provider = PascalProviderSession(documentURI: "file:///DataTypesDemo.pas")
        var change: SourceChange?
        var previousTokens: [LanguageProviderToken]?
        var previousEncoded: ToolingSemanticTokensResult?
        for step in 0..<3 {
            if step > 0 {
                let colon = (snapshot.text as NSString).range(of: step == 1 ? "ID:" : "ID integer").location + 2
                try #require(colon >= 2 && colon < snapshot.text.utf16.count)
                change = try SourceEdit(baseRevision: snapshot.revision,
                    range: .init(location: colon, length: step == 1 ? 1 : 0),
                    replacement: step == 1 ? "" : ":").applying(to: snapshot)
                snapshot = try #require(change).after
            }
            let warmAnalysis = try await provider.analyze(snapshot, change: change)
            let fresh = PascalProviderSession(documentURI: "file:///DataTypesDemo.pas")
            let freshAnalysis = try await fresh.analyze(snapshot, change: nil)
            let use = (snapshot.text as NSString).range(of: "Student.ID").location
            try #require(use != NSNotFound)
            let position = SourceLineMap(snapshot.text).position(of: use + "Student.".utf16.count)
            let completions = try await provider.completions(at: position)
            #expect(completions == (try await fresh.completions(at: position)))
            #expect(try await provider.definition(at: position) == fresh.definition(at: position))
            #expect(try await provider.hover(at: position) == fresh.hover(at: position))
            let encoded = try await provider.semanticTokens()
            #expect(warmAnalysis.tokens == freshAnalysis.tokens)
            #expect(encoded == (try await fresh.semanticTokens()))
            if let previousTokens, let previousEncoded {
                #expect(warmAnalysis.tokens != previousTokens)
                #expect(encoded.data != previousEncoded.data)
            }
            previousTokens = warmAnalysis.tokens
            previousEncoded = encoded
            let inspection = try await provider.inspectSyntax()
            let freshInspection = try await fresh.inspectSyntax()
            #expect(inspection?.revision == freshInspection?.revision)
            #expect(inspection?.coverage == freshInspection?.coverage)
            #expect(inspection?.rows.map(\.range) == freshInspection?.rows.map(\.range))
            if let inspection { #expect(inspection.revision == snapshot.revision) }
            if step != 1 { #expect(completions.contains { $0.label == "ID" }) }
        }
        #expect(snapshot.text == source)
    }

    @Test func sameRevisionWithDifferentBaseTextFallsBackThenReuseResumes() async throws {
        let initial = SourceSnapshot(text: "{\u{e9}} program Demo; var x: integer; begin x := 1 end.",
                                     revision: .init(1))
        let other = SourceSnapshot(text: "{e\u{301}} program Demo; var x: integer; begin x := 1 end.",
                                   revision: initial.revision)
        let session = PascalLanguageSession()
        _ = try await session.analyze(initial)

        func replaceNumber(in snapshot: SourceSnapshot, from: String, to: String) throws -> SourceChange {
            let range = (snapshot.text as NSString).range(of: from)
            try #require(range.location != NSNotFound)
            return try SourceEdit(baseRevision: snapshot.revision,
                range: .init(location: range.location, length: range.length),
                replacement: to).applying(to: snapshot)
        }

        #expect(initial == other)
        let mismatched = try replaceNumber(in: other, from: "1", to: "2")
        let result = try await session.analyze(mismatched.after, change: mismatched)
        let fresh = try await PascalLanguageSession().analyze(mismatched.after)
        #expect(result.parsing.accepted)
        #expect(!result.lexing.metrics.incremental)
        #expect(!result.semantics.reuseMetrics.incremental)
        equivalent(result, fresh)

        let valid = try replaceNumber(in: mismatched.after, from: "2", to: "3")
        let reused = try await session.analyze(valid.after, change: valid)
        #expect(reused.lexing.metrics.incremental)
        #expect(reused.parsing.metrics.evidence.measurements.first { $0.dimension == .chartColumns }?.reused ?? 0 > 0)
        #expect(reused.semantics.reuseMetrics.reusedReferenceCount > 0)
        equivalent(reused, try await PascalLanguageSession().analyze(valid.after))
    }

    private func equivalent(_ edited: PascalAnalysis, _ fresh: PascalAnalysis) {
        #expect(edited.lexing.lexed.tokens.map(\.kind) == fresh.lexing.lexed.tokens.map(\.kind))
        #expect(edited.lexing.lexed.tokens.map(\.range) == fresh.lexing.lexed.tokens.map(\.range))
        #expect(edited.lexing.lexed.tokens.map(\.lexeme) == fresh.lexing.lexed.tokens.map(\.lexeme))
        #expect(edited.parsing.diagnostics.map(\.severity) == fresh.parsing.diagnostics.map(\.severity))
        #expect(edited.parsing.accepted == fresh.parsing.accepted)
        #expect(edited.parsing.recovered == fresh.parsing.recovered)
        #expect(edited.parsing.diagnostics.map(\.message) == fresh.parsing.diagnostics.map(\.message))
        #expect(edited.parsing.diagnostics.map(\.range) == fresh.parsing.diagnostics.map(\.range))
        #expect(edited.parsing.diagnostics.map(\.expected) == fresh.parsing.diagnostics.map(\.expected))
        #expect(edited.parsing.recoveryEdits == fresh.parsing.recoveryEdits)
        #expect(edited.semantics.diagnostics.map(\.message) == fresh.semantics.diagnostics.map(\.message))
        #expect(edited.semantics.diagnostics.map(\.range) == fresh.semantics.diagnostics.map(\.range))
        #expect(edited.semantics.symbols.map { "\($0.kind):\($0.name):\($0.declarationRange)" }.sorted()
            == fresh.semantics.symbols.map { "\($0.kind):\($0.name):\($0.declarationRange)" }.sorted())
        #expect(bindings(edited) == bindings(fresh))
        #expect(edited.semantics.semanticTokens == fresh.semantics.semanticTokens)
    }

    private func bindings(_ analysis: PascalAnalysis) -> [String] {
        let symbols = Dictionary(uniqueKeysWithValues: analysis.semantics.symbols.map { ($0.id, $0) })
        for reference in analysis.semantics.references {
            #expect(symbols[reference.symbolID] != nil)
        }
        return analysis.semantics.references.map {
            "\($0.range):\($0.role):\(symbols[$0.symbolID]?.name ?? "<missing>"):\(String(describing: symbols[$0.symbolID]?.declarationRange))"
        }.sorted()
    }
}
