import Foundation
import IncrementalParsing
import LanguageTooling
import Testing
@testable import PascalLanguage

struct PascalCaseStatementTests {
    @Test func reportedControlFlowProgramParsesWithoutRepairs() async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Regression/ControlFlowDemo.pas")
        let source = try String(contentsOf: url, encoding: .utf8)
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        let accepted = result.parsing.accepted
        print("PASCAL-CASE accepted=\(accepted), issues=\(result.parsing.diagnostics)")
        #expect(accepted)
        #expect(result.parsing.metrics.recoverySearchStates == 0)
    }

    @Test(arguments: [
        "case grade of 'A': writeln('A') end",
        "case grade of 'A': writeln('A'); end",
        "case grade of 'A': writeln('A') else writeln('other') end",
        "case grade of 'A': writeln('A'); else writeln('other'); end",
        "case grade of 'A', 'B': writeln('AB'); else grade := 'C'; writeln(grade) end",
        "case grade of 'A': case grade of 'B': writeln('B') else writeln('inner') end; else writeln('outer') end"
    ])
    func labeledAndDefaultBranchesUseOrdinaryStatements(body: String) async throws {
        let source = "program D; var grade: char; begin " + body + " end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        let accepted = result.parsing.accepted
        #expect(accepted)
        #expect(result.parsing.diagnostics.isEmpty)
        #expect(result.parsing.metrics.recoverySearchStates == 0)
    }

    @Test func defaultBranchCompletionComesFromTheChangedGrammar() async throws {
        let source = "program D; var grade: char; begin case grade of 'A': writeln('A'); "
        let session = PascalProviderSession()
        _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        let items = try await session.completions(at: SourceLineMap(source).position(of: source.utf16.count))
        #expect(items.contains { $0.label == "else" })
        #expect(items.contains { $0.label == "end" })
    }

    @Test(arguments: [
        "case grade of 'A' writeln('A'); else writeln('other') end",
        "case grade of 'A': writeln('A'); else else writeln('other') end"
    ])
    func defaultBranchDoesNotPermitMissingLabelsOrRepeatedElse(body: String) async throws {
        let source = "program D; var grade: char; begin " + body + " end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        let accepted = result.parsing.accepted
        #expect(!accepted)
        #expect(!result.parsing.diagnostics.isEmpty)
    }
}
