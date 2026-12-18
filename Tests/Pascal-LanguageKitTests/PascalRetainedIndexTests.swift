import IncrementalParsing
import LanguageTooling
import PascalConformance
import PascalLanguage
import Testing

@Suite("Pascal retained semantic index")
struct PascalRetainedIndexTests {
    @Test func retainedIndexIncludesFinalBindingsAndScopes() async throws {
        let analysis = try await PascalLanguageSession().analyze(
            .init(text: PascalConformanceCorpus.scopedTooling, revision: .init(1)))
        let model = analysis.semantics
        #expect(analysis.parsing.accepted)
        #expect(model.diagnostics.isEmpty)
        let index = model.toolingIndex
        #expect(index.symbols.map { $0.id.rawValue } == model.symbols.map(\.id))
        #expect(index.scopes == model.scopes)
        #expect(index.references.count == model.references.count)
        for reference in model.references {
            #expect(index.symbol(at: reference.range.location)?.id.rawValue == reference.symbolID)
            #expect(index.references.contains { $0.symbolID.rawValue == reference.symbolID
                && $0.range == reference.range && $0.role == reference.role })
        }
    }

    @Test func laterAnalysisCannotChangeARetainedIndex() async throws {
        let session = PascalLanguageSession()
        let first = try await session.analyze(.init(
            text: "program Demo; var x: integer; begin x := 1 end.", revision: .init(1)))
        let saved = first.semantics.toolingIndex
        let second = try await session.analyze(.init(
            text: "\nprogram Demo; var y: integer; begin y := 1 end.", revision: .init(2)))
        #expect(first.semantics.toolingIndex == saved)
        #expect(saved.symbols.contains { $0.name == "x" })
        #expect(!saved.symbols.contains { $0.name == "y" })
        #expect(second.semantics.toolingIndex.symbols.contains { $0.name == "y" })
        #expect(!second.semantics.toolingIndex.symbols.contains { $0.name == "x" })
        #expect(saved.references != second.semantics.toolingIndex.references)
    }
}
