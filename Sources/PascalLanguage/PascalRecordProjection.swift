import IncrementalParsing
import LanguageTooling
import Parser

/// A semantic projection, not another Pascal parser. Rule names and token
/// extents come from Earley's accepted forest; no punctuation scanning is used
/// to reconstruct declarations or selector boundaries. Unsupported type shapes
/// deliberately produce no binding rather than guessing an equally named field.
struct PascalRecordProjection {
    private enum Shape {
        case record(String)
        case named(Int)
    }
    private(set) var symbols: [PascalSymbol] = []
    private(set) var scopes: [ToolingScope] = []
    private(set) var references: [PascalSymbolReference] = []

    init(forest: ParseForestSnapshot?, sourceMap: ParseRecoverySourceMap? = nil,
         tokens: [PascalToken], declarations: PascalDeclarationIndex) {
        guard let forest else { return }
        // Forest extents index the repaired stream. Only surviving original
        // tokens may supply names and stable identities; synthetic punctuation
        // can shape the parse but cannot become a declaration or reference.
        func originalIndex(_ index: Int) -> Int? {
            if let sourceMap { return sourceMap.originalTokenIndex(at: index) }
            return tokens.indices.contains(index) ? index : nil
        }
        func token(_ index: Int) -> PascalToken? {
            guard let original = originalIndex(index), tokens.indices.contains(original) else { return nil }
            return tokens[original]
        }
        func sourceRange(_ node: ParseForestNode) -> SourceRange? {
            if let sourceMap {
                return sourceMap.sourceRange(leftExtent: node.leftExtent, rightExtent: node.rightExtent)
            }
            guard let first = token(node.leftExtent), let last = token(node.rightExtent - 1) else { return nil }
            return .init(first.range.location, last.range.upperBound)
        }
        let syntax = RecordSyntax(forest)
        let lookup = ToolingSemanticIndex(symbols: declarations.symbols.map {
            .init(id: .init($0.id), name: $0.name, kind: $0.kind.toolingKind,
                  declarationRange: $0.declarationRange, scopeID: $0.scopeID)
        }, references: [], scopes: declarations.scopes)
        let declared = Dictionary(uniqueKeysWithValues: declarations.symbols.map { ($0.declarationRange.location, $0) })
        var types: [String: Shape] = [:]
        var members: [String: [PascalSymbol]] = [:]

        func shape(_ node: ParseForestNode) -> Shape? {
            let roots = syntax.parts(node, stoppingAt: ["record_type", "type_identifier", "array_type",
                "pointer_type", "set_type", "file_type", "enumerated_type", "subrange_type"])
            guard roots.count == 1, let root = roots.first else { return nil }
            if root.label == "record_type", let token = token(root.leftExtent) { return .record(token.id) }
            if root.label == "type_identifier", let index = originalIndex(root.leftExtent) { return .named(index) }
            return nil // Arrays, pointers and variant selection are separate trials.
        }
        for record in syntax.nodes("record_type") {
            guard let recordToken = token(record.leftExtent), let range = sourceRange(record) else { continue }
            let identity = recordToken.id
            let scopeID = ToolingScopeID("pascal:record:\(identity)")
            // Stop at each section: nested record fields belong to their own
            // record. Variant arms are deliberately excluded, never merged.
            for section in syntax.parts(record, stoppingAt: ["record_section", "variant_part"])
                where section.label == "record_section" {
                let parts = syntax.parts(section, stoppingAt: ["identifier_list", "type"])
                guard let list = parts.first(where: { $0.label == "identifier_list" }),
                      let type = parts.first(where: { $0.label == "type" }) else { continue }
                for name in syntax.parts(list, stoppingAt: ["identifier"]) {
                    guard let token = token(name.leftExtent) else { continue }
                    let field = PascalSymbol(id: "pascal-symbol:\(token.id)", name: token.lexeme,
                        kind: .field, declarationRange: token.range, scopeID: scopeID)
                    symbols.append(field)
                    members[identity, default: []].append(field)
                    types[field.id] = shape(type)
                }
            }
            // Member scopes live only over their declarations. Executable
            // lookups use the receiver's type, never ordinary lexical scope.
            scopes.append(.init(id: scopeID, parentID: nil,
                range: range,
                symbolIDs: members[identity, default: []].map { .init($0.id) }))
        }
        for rule in ["type_definition", "variable_declaration", "formal_parameter_section"] {
            for declaration in syntax.nodes(rule) {
                // Higher-order routine parameters contain nested signatures;
                // they are not value parameters and must not acquire their type.
                if rule == "formal_parameter_section",
                   ["PROCEDURE", "FUNCTION"].contains(token(declaration.leftExtent)?.kind.rawValue ?? "") { continue }
                let parts = syntax.parts(declaration, stoppingAt: ["identifier", "identifier_list", "type", "type_identifier"])
                guard let type = parts.first(where: { $0.label == "type" || $0.label == "type_identifier" }) else { continue }
                let valueShape = type.label == "type_identifier"
                    ? originalIndex(type.leftExtent).map(Shape.named) : shape(type)
                let names = parts.flatMap { part -> [ParseForestNode] in
                    if part.label == "identifier" { return [part] }
                    return part.label == "identifier_list" ? syntax.parts(part, stoppingAt: ["identifier"]) : []
                }
                for name in names {
                    if let name = token(name.leftExtent), let symbol = declared[name.range.location] {
                        types[symbol.id] = valueShape
                    }
                }
            }
        }
        func visible(_ tokenIndex: Int) -> ToolingSymbol? {
            let token = tokens[tokenIndex]
            return lookup.visibleSymbols(at: token.range.location).first {
                $0.name.lowercased() == token.lexeme.lowercased()
            }
        }
        func recordType(_ initial: Shape?) -> String? {
            var current = initial
            var visited: Set<String> = []
            while let value = current {
                switch value {
                case .record(let identity): return identity
                case .named(let index):
                    // Resolve at the type annotation, not the field access:
                    // a routine-local type must not retarget a global alias.
                    guard let symbol = visible(index), symbol.kind == .type,
                          visited.insert(symbol.id.rawValue).inserted else { return nil }
                    current = types[symbol.id.rawValue]
                }
            }
            return nil
        }
        var bindings: [Int: Set<String>] = [:]
        for variable in syntax.nodes("variable") {
            let parts = syntax.parts(variable, stoppingAt: ["identifier", "component_selector"])
            guard let base = parts.first, base.label == "identifier", let baseIndex = originalIndex(base.leftExtent),
                  let symbol = visible(baseIndex),
                  symbol.kind == .variable || symbol.kind == .parameter else { continue }
            var current = types[symbol.id.rawValue]
            for selector in parts.dropFirst() {
                // An array selector has expression children; a field selector
                // has an identifier. Let the grammar distinguish them, even
                // when its PERIOD token was inserted by recovery.
                guard let name = syntax.parts(selector, stoppingAt: ["identifier", "expression"]).first,
                      name.label == "identifier", let nameIndex = originalIndex(name.leftExtent),
                      let owner = recordType(current) else { break }
                let matches = members[owner, default: []].filter {
                    $0.name.lowercased() == tokens[nameIndex].lexeme.lowercased()
                }
                guard matches.count == 1, let field = matches.first else { break }
                bindings[nameIndex, default: []].insert(field.id)
                current = types[field.id]
            }
        }
        // A packed forest can contain alternatives. Publish a reference only
        // when all projected bindings for its token agree; never pick a branch.
        references = bindings.keys.sorted().compactMap { index in
            guard let candidates = bindings[index], candidates.count == 1, let id = candidates.first else { return nil }
            let role: ToolingReferenceRole = index + 1 < tokens.count && tokens[index + 1].kind.rawValue == "ASSIGN" ? .write : .read
            return .init(tokenID: tokens[index].id, symbolID: id, range: tokens[index].range, role: role)
        }
        symbols.sort { $0.declarationRange.location < $1.declarationRange.location }
    }
}

/// Read only the rule boundaries needed by this projection. Intermediate and
/// packed nodes stay transparent, including Grammar's generated EBNF helpers.
/// Local ambiguity is rejected; the forest is never expanded into all trees.
private struct RecordSyntax {
    let byID: [String: ParseForestNode]
    let children: [String: [String]]
    init(_ forest: ParseForestSnapshot) {
        byID = Dictionary(uniqueKeysWithValues: forest.nodes.map { ($0.id, $0) })
        children = Dictionary(grouping: forest.edges, by: \.parent).mapValues { $0.map(\.child) }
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
