import IncrementalParsing
import PascalLanguage
import Testing

@Test(arguments: ["", "\n", "\r\n\r\n", " { trailing comment }\n"])
func pascalMissingFinalPeriodStaysBesideEnd(trailingTrivia: String) async throws {
    let body = "program Demo;\nbegin\nend"
    let source = body + trailingTrivia
    let session = PascalProviderSession()
    let analysis = try await session.analyze(.init(text: source), change: nil)
    let diagnostic = try #require(analysis.diagnostics.first)
    let repair = try #require(analysis.recoveryEdits.first)
    let anchor = SourceRange(location: body.utf16.count, length: 0)

    #expect(analysis.diagnostics.count == 1)
    #expect(analysis.recoveryEdits.count == 1)
    #expect(diagnostic.range == anchor)
    #expect(repair.diagnosticID == diagnostic.id)
    #expect(repair.range == anchor)
    #expect(repair.action == .replace(terminal: "PERIOD", range: anchor, with: "."))

    let bounds = try #require(anchor.stringRange(in: source, boundaryPolicy: .foundation))
    var repaired = source
    repaired.replaceSubrange(bounds, with: ".")
    #expect(repaired == body + "." + trailingTrivia)
    let clean = try await PascalProviderSession().analyze(.init(text: repaired), change: nil)
    #expect(clean.diagnostics.isEmpty)
}
