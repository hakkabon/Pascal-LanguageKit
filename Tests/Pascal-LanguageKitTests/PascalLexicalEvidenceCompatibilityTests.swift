// No Lexer import: the kit's public evidence facade remains sufficient.
import PascalLanguage
import Testing

struct PascalLexicalEvidenceCompatibilityTests {
    @Test func existingResultEvidenceDelegatesToLexer() {
        var tokenizer = PascalIncrementalTokenizer()
        // Infer the canonical snapshot type through the kit API.
        let result = tokenizer.tokenize(.init(text: "", revision: .init(1)))
        #expect(result.evidence == result.metrics.incrementalEvidence)
        #expect(result.evidence.strategy == .full)
        #expect(result.evidence.measurements.count == 1)
        #expect(result.evidence.measurements.first?.dimension == .tokens)
        #expect(result.evidence.measurements.first?.reused == 0)
        #expect(result.evidence.measurements.first?.rebuilt == 1)
        #expect(result.evidence.measurements.first?.strategy == "full-tokenization")
    }
}
