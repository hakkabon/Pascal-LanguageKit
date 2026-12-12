import Foundation
import IncrementalParsing
import LanguageTooling
@testable import PascalLanguage
import Testing

struct PascalMemberDiagnosticTests {
    private let header = """
    program Trial;
    type R = record Value: integer; Link: ^R end;
         A = array[1..2] of R; P = ^R;
    var item: R; items: A; node: P; i: integer;
    """

    @Test(arguments: ["item.Missing", "items[i].Missing", "node^.Missing", "item.Link^.Missing"])
    func unknownFieldUsesTheOriginalSelectorRange(access: String) async throws {
        let source = "{😀}\n" + header + "\nbegin " + access + " := 1 end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        let issue = try #require(result.semantics.diagnostics.first)
        #expect(result.semantics.diagnostics.count == 1)
        #expect(issue.message == "Unknown Pascal record field 'Missing'.")
        let range = (source as NSString).range(of: "Missing")
        #expect(issue.range == SourceRange(location: range.location, length: range.length))
        #expect(!result.semantics.references.contains { $0.range == issue.range })
    }

    @Test func firstMissingLinkProducesOneIssueWithoutGuessingLaterMembers() async throws {
        let source = header + "\nbegin item.Missing.AlsoMissing := 1 end."
        let model = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(model.semantics.diagnostics.map(\.message) == ["Unknown Pascal record field 'Missing'."])
    }

    @Test(arguments: ["item.vALue", "items[i].Value", "node^.Value", "item.Link^.Value"])
    func knownFieldsRemainCaseInsensitive(access: String) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: header + "\nbegin " + access + " := 1 end.", revision: .init(1)))
        #expect(result.parsing.accepted)
        #expect(result.semantics.diagnostics.isEmpty)
    }

    @Test(arguments: ["missing.Missing", "items.Missing", "node.Missing", "i.Missing", "items[i,i].Missing"])
    func unsupportedOrUnresolvedReceiverDoesNotClaimAMissingField(access: String) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: header + "\nbegin " + access + " := 1 end.", revision: .init(1)))
        #expect(result.parsing.accepted)
        #expect(result.semantics.diagnostics.isEmpty)
    }

    @Test func variantArmsAreNotNegativeEvidence() async throws {
        let source = "program V; type R = record Value: integer; case boolean of true: (Hidden: integer) end; var item: R; begin item.Hidden := 1 end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        #expect(result.semantics.diagnostics.isEmpty)
    }

    @Test func duplicateDeclarationsKeepOnlyTheirExistingDiagnostic() async throws {
        let source = header + "\nvar item: integer; begin item.Missing := 1 end."
        // Keep declaration syntax valid: append to the existing var section.
        let valid = source.replacingOccurrences(of: "\nvar item: integer", with: "\nitem: integer")
        let result = try await PascalLanguageSession().analyze(.init(text: valid, revision: .init(1)))
        #expect(result.parsing.accepted)
        #expect(result.semantics.diagnostics.count == 1)
        #expect(result.semantics.diagnostics.first?.message.contains("Duplicate") == true)
    }

    @Test func syntaxRecoveryKeepsNavigationButSuppressesNegativeEvidence() async throws {
        let source = header + "\nbegin item.Missing := item.Value end" // Missing final period.
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.recovered)
        #expect(result.semantics.diagnostics.isEmpty)
        let field = (source as NSString).range(of: "item.Value").location + 5
        #expect(result.semantics.toolingIndex.symbol(at: field)?.kind == .field)
    }

    @Test func ambiguousSyntaxSuppressesNegativeEvidence() async throws {
        let source = header + "\nbegin if i = 1 then if i = 2 then item.Missing := 1 else item.Value := 2 end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        // The dangling else is an actual native ambiguity, not a manufactured
        // diagnostic flag. Positive navigation may remain useful; absence does not.
        #expect(result.parsing.semanticForest?.ambiguityNodes.isEmpty == false)
        #expect(result.semantics.diagnostics.isEmpty)
    }

    @Test func fixingAFieldAndRelocatingSourceMatchFreshDiagnostics() async throws {
        let source = header + "\nbegin item.Missing := 1 end."
        let session = PascalProviderSession()
        var snapshot = SourceSnapshot(text: source, revision: .init(1))
        let first = try await session.analyze(snapshot, change: nil)
        #expect(first.diagnostics.count == 1)
        #expect(first.recoveryEdits.isEmpty) // No spelling guess becomes an automatic repair.
        for edit in [
            SourceEdit(baseRevision: .init(1), range: .init(location: 0, length: 0), replacement: "{😀}\n"),
            SourceEdit(baseRevision: .init(2), range: .init(location: (source as NSString).range(of: "Missing").location + 5, length: 7), replacement: "Value")
        ] {
            let change = try edit.applying(to: snapshot)
            snapshot = change.after
            let incremental = try await session.analyze(snapshot, change: change)
            let fresh = try await PascalProviderSession().analyze(snapshot, change: nil)
            #expect(incremental.diagnostics.map(\.message) == fresh.diagnostics.map(\.message))
            #expect(incremental.diagnostics.map(\.range) == fresh.diagnostics.map(\.range))
            #expect(incremental.recoveryEdits.isEmpty)
            #expect(incremental.diagnostics.count == (snapshot.revision.rawValue == 2 ? 1 : 0))
        }
    }
}
