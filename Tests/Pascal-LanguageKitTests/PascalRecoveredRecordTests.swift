import Foundation
import IncrementalParsing
import LanguageTooling
@testable import PascalLanguage
import Testing

struct PascalRecoveredRecordTests {
    private let valid = "program Demo; type R = record Value: integer end; var x: R; begin x.Value := 1 end."

    @Test(arguments: ["heading", "field colon", "EOF", "extra prefix token", "extra selector token", "record END"])
    func repairedForestsNavigateToOriginalSource(error: String) async throws {
        var source = "{😀 notes}\n" + valid
        switch error {
        case "heading": source = source.replacingOccurrences(of: "Demo;", with: "Demo")
        case "field colon": source = source.replacingOccurrences(of: "Value:", with: "Value")
        case "EOF": source.removeLast()
        case "record END": source = source.replacingOccurrences(of: "integer end;", with: "integer;")
        case "extra prefix token": source = source.replacingOccurrences(of: "type R", with: "+ type R")
        default: source = source.replacingOccurrences(of: "x.Value", with: "x.+Value")
        }
        let snapshot = SourceSnapshot(text: source, revision: .init(1))
        let analysis = try await PascalLanguageSession().analyze(snapshot)
        #expect(analysis.parsing.recovered)
        let use = (source as NSString).range(of: error == "extra selector token" ? "x.+Value" : "x.Value").location
            + (error == "extra selector token" ? 3 : 2)
        let declaration = (source as NSString).range(of: error == "field colon" ? "Value integer" : "Value: integer").location
        let session = PascalProviderSession(documentURI: "file:///broken.pas")
        let provider = try await session.analyze(snapshot, change: nil)
        #expect(!provider.diagnostics.isEmpty)
        let map = SourceLineMap(source)
        let definition = try await session.definition(at: map.position(of: use))
        #expect(definition?.uri == "file:///broken.pas")
        #expect(definition?.range.start == map.position(of: declaration))
        #expect(try await session.hover(at: map.position(of: use))?.contents == "field Value")
        #expect(try await session.references(at: map.position(of: use)).count == 2)
        // The ordinary repair workflow still clears the error; recovery
        // navigation neither changes source nor consumes its suggested fix.
        let repair = try #require(provider.recoveryEdits.first)
        let text: String
        switch repair.action {
        case .replace(_, _, let replacement): text = replacement
        case .delete: text = ""
        default: Issue.record("Expected a concrete Pascal repair"); return
        }
        let change = try SourceEdit(baseRevision: snapshot.revision, range: repair.range,
            replacement: text).applying(to: snapshot)
        let repaired = try await session.analyze(change.after, change: change)
        #expect(repaired.diagnostics.isEmpty)
        let newUse = (change.after.text as NSString).range(of: "Value :=").location
        #expect(try await session.definition(at: SourceLineMap(change.after.text).position(of: newUse)) != nil)
    }

    @Test func freshAndIncrementalRecoveryAgreeThroughBreakRepairAndRelocation() async throws {
        let session = PascalLanguageSession()
        var snapshot = SourceSnapshot(text: valid, revision: .init(1))
        _ = try await session.analyze(snapshot)
        let edits = [
            SourceEdit(baseRevision: .init(1), range: .init(location: valid.utf16.count - 1, length: 1), replacement: ""),
            SourceEdit(baseRevision: .init(2), range: .init(location: 0, length: 0), replacement: "{😀}\n"),
            SourceEdit(baseRevision: .init(3), range: .init(location: valid.utf16.count - 1 + "{😀}\n".utf16.count, length: 0), replacement: ".")
        ]
        for edit in edits {
            let change = try edit.applying(to: snapshot)
            snapshot = change.after
            let incremental = try await session.analyze(snapshot, change: change)
            let fresh = try await PascalLanguageSession().analyze(snapshot)
            #expect(incremental.parsing.accepted || incremental.parsing.recovered)
            for reference in incremental.semantics.references {
                #expect(incremental.semantics.toolingIndex.symbol(at: reference.range.location)?.declarationRange ==
                    fresh.semantics.toolingIndex.symbol(at: reference.range.location)?.declarationRange)
            }
            #expect(incremental.semantics.semanticTokens == fresh.semantics.semanticTokens)
            let use = (snapshot.text as NSString).range(of: "x.Value").location + 2
            #expect(incremental.semantics.toolingIndex.symbol(at: use)?.kind == .field)
        }
    }

    @Test func lexicalFailureStillClearsBindingsWithoutInventingSourceTokens() async throws {
        let session = PascalProviderSession()
        let before = SourceSnapshot(text: valid, revision: .init(1))
        _ = try await session.analyze(before, change: nil)
        let change = try SourceEdit(baseRevision: before.revision,
            range: .init(location: 0, length: 0), replacement: "@ ").applying(to: before)
        let result = try await session.analyze(change.after, change: change)
        #expect(!result.diagnostics.isEmpty)
        let use = (change.after.text as NSString).range(of: "x.Value").location + 2
        #expect(try await session.definition(at: SourceLineMap(change.after.text).position(of: use)) == nil)
    }
}
