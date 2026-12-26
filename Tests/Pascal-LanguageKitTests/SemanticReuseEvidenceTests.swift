import IncrementalParsing
import Testing
@testable import PascalLanguage

@Test(arguments: [false, true])
func semanticReuseProjectionKeepsPublishedEvidence(incremental: Bool) {
    let removed = 0
    let metrics = PascalSemanticReuseMetrics(
        incremental: incremental, reusedSymbolCount: incremental ? 2 : 0,
        rebuiltSymbolCount: 3, reusedReferenceCount: incremental ? 5 : 0,
        rebuiltReferenceCount: 4)
    let expected = IncrementalExecutionEvidence(
        strategy: incremental ? .incremental : .full,
        measurements: [.init(dimension: .semanticNodes,
                             reused: incremental ? 7 : 0, rebuilt: 7, removed: removed,
                             strategy: incremental ? "stable-pascal-binding-index" : "full-pascal-binding-index")])
    #expect(metrics.evidence == expected)
}
