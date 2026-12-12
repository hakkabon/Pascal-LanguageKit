import IncrementalParsing
import Parser

/// Shared access for Pascal's two semantic projections. Grammar intermediates
/// stay transparent; local ambiguity is rejected without enumerating trees.
struct PascalSyntax {
    let byID: [String: ParseForestNode]
    let children: [String: [String]]
    let sourceMap: ParseRecoverySourceMap?
    let tokens: [PascalToken]

    init(forest: ParseForestSnapshot, sourceMap: ParseRecoverySourceMap?, tokens: [PascalToken]) {
        byID = Dictionary(uniqueKeysWithValues: forest.nodes.map { ($0.id, $0) })
        children = Dictionary(grouping: forest.edges, by: \.parent).mapValues { $0.map(\.child) }
        self.sourceMap = sourceMap
        self.tokens = tokens
    }
    // Synthetic punctuation may shape syntax, but only original tokens supply
    // names and stable identities. Both projections use this same convention.
    func originalIndex(_ index: Int) -> Int? {
        if let sourceMap { return sourceMap.originalTokenIndex(at: index) }
        return tokens.indices.contains(index) ? index : nil
    }
    func token(_ index: Int) -> PascalToken? {
        guard let original = originalIndex(index), tokens.indices.contains(original) else { return nil }
        return tokens[original]
    }
    func range(_ node: ParseForestNode) -> SourceRange? {
        if let sourceMap {
            return sourceMap.sourceRange(leftExtent: node.leftExtent, rightExtent: node.rightExtent)
        }
        guard let first = token(node.leftExtent), let last = token(node.rightExtent - 1) else { return nil }
        return .init(first.range.location, last.range.upperBound)
    }
    func originalExtent(_ node: ParseForestNode) -> Range<Int>? {
        if let sourceMap {
            return sourceMap.originalTokenExtent(leftExtent: node.leftExtent, rightExtent: node.rightExtent)
        }
        guard node.leftExtent >= 0, node.rightExtent >= node.leftExtent, node.rightExtent <= tokens.count else { return nil }
        return node.leftExtent..<node.rightExtent
    }
    func nodes(_ label: String) -> [ParseForestNode] {
        byID.values.filter { $0.kind == .symbol && $0.label == label }
            .sorted { ($0.leftExtent, $0.rightExtent) < ($1.leftExtent, $1.rightExtent) }
    }
    func parts(_ root: ParseForestNode, stoppingAt labels: Set<String>) -> [ParseForestNode] {
        var pending = children[root.id, default: []]
        guard pending.filter({ byID[$0]?.kind == .packed }).count <= 1 else { return [] }
        var visited: Set<String> = []
        var result: [ParseForestNode] = []
        while let id = pending.popLast() {
            guard visited.insert(id).inserted, let node = byID[id] else { continue }
            let next = children[id, default: []]
            if next.filter({ byID[$0]?.kind == .packed }).count > 1 { return [] }
            if node.kind == .symbol, let label = node.label, labels.contains(label) { result.append(node) }
            else { pending.append(contentsOf: next) }
        }
        return result.sorted { ($0.leftExtent, $0.rightExtent) < ($1.leftExtent, $1.rightExtent) }
    }
}
