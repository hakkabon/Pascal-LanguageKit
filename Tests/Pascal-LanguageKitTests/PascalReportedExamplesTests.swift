import Foundation
import IncrementalParsing
import Testing
@testable import PascalLanguage

struct PascalReportedExamplesTests {
    @Test(arguments: ["DataTypesDemo", "FixedArrayDemo", "SubroutinesDemo", "SubroutinesDemoCorrected"])
    func reportedProgram(name: String) async throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Examples/Regression/" + name + ".pas")
        let source = try String(contentsOf: url, encoding: .utf8)
        let clock = ContinuousClock()
        let start = clock.now
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        print("PASCAL-REPORT \(name): \(start.duration(to: clock.now)), accepted=\(result.parsing.accepted), recoveryStates=\(result.parsing.metrics.recoverySearchStates), issues=\(result.parsing.diagnostics)")
        let accepted = result.parsing.accepted
        if name == "SubroutinesDemo" {
            #expect(!accepted)
            #expect(!result.parsing.recovered)
            #expect(result.parsing.metrics.recoverySearchStates == 0)
            #expect(result.parsing.diagnostics.first?.message.contains("precede procedure and function") == true)
            let range = try #require(result.parsing.diagnostics.first?.range)
            #expect(range.location == (source as NSString).range(of: "var\n  X, Y").location)
            #expect(result.parsing.diagnostics.first?.expected.map(\.rawValue).sorted() == ["BEGIN", "FUNCTION", "PROCEDURE"])
            let provider = PascalProviderSession()
            let analysis = try await provider.analyze(.init(text: source, revision: .init(1)), change: nil)
            #expect(analysis.diagnostics.first?.expected == ["begin", "function", "procedure"])
            #expect(analysis.recoveryEdits.isEmpty)
            let related = await provider.diagnosticFirstRoutines(revision: analysis.revision)
            let header = try #require(related["pascal.syntax.0"])
            let original = (source as NSString).range(of: "procedure Swap")
            #expect(header == .init(location: original.location, length: original.length))
            #expect(await provider.diagnosticFirstRoutines(revision: .init(2)).isEmpty)
        } else {
            #expect(accepted)
            #expect(result.parsing.diagnostics.isEmpty)
            #expect(result.parsing.metrics.recoverySearchStates == 0)
        }
    }
}


struct PascalFormattedArgumentTests {
    @Test(arguments: [
        "program D; type S = string[50]; var s: S; p: ^string; begin writeln(s:10) end.",
        "program D; var x: real; begin writeln(x:0:2, 1:3, 'x') end.",
        "program D; var a: array[-2..2] of real; begin a[-2] := 1.5 end."
    ])
    func grammarSupportsStringTypesFormattedOutputAndNegativeBounds(source: String) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        let accepted = result.parsing.accepted
        #expect(accepted)
        #expect(result.parsing.metrics.recoverySearchStates == 0)
    }

    @Test(arguments: [
        "program D; begin writeln(1:) end.",
        "program D; begin writeln(1:2:) end.",
        "program D; var s: string[]; begin end."
    ])
    func formatAndLengthExpressionsCannotBeEmpty(source: String) async throws {
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        let accepted = result.parsing.accepted
        #expect(!accepted)
        #expect(!result.parsing.diagnostics.isEmpty)
    }
}
