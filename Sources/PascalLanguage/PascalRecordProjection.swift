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
        let syntax = PascalSyntax(forest: forest, sourceMap: sourceMap, tokens: tokens)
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
            if root.label == "record_type", let token = syntax.token(root.leftExtent) { return .record(token.id) }
            if root.label == "type_identifier", let index = syntax.originalIndex(root.leftExtent) { return .named(index) }
            return nil // Arrays, pointers and variant selection are separate trials.
        }
        for record in syntax.nodes("record_type") {
            guard let recordToken = syntax.token(record.leftExtent), let range = syntax.range(record) else { continue }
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
                    guard let token = syntax.token(name.leftExtent) else { continue }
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
                   !syntax.parts(declaration, stoppingAt: ["routine_parameter_name"]).isEmpty { continue }
                let parts = syntax.parts(declaration, stoppingAt: ["identifier", "identifier_list", "type", "type_identifier"])
                guard let type = parts.first(where: { $0.label == "type" || $0.label == "type_identifier" }) else { continue }
                let valueShape = type.label == "type_identifier"
                    ? syntax.originalIndex(type.leftExtent).map(Shape.named) : shape(type)
                let names = parts.flatMap { part -> [ParseForestNode] in
                    if part.label == "identifier" { return [part] }
                    return part.label == "identifier_list" ? syntax.parts(part, stoppingAt: ["identifier"]) : []
                }
                for name in names {
                    if let name = syntax.token(name.leftExtent), let symbol = declared[name.range.location] {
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
            guard let base = parts.first, base.label == "identifier", let baseIndex = syntax.originalIndex(base.leftExtent),
                  let symbol = visible(baseIndex),
                  symbol.kind == .variable || symbol.kind == .parameter else { continue }
            var current = types[symbol.id.rawValue]
            for selector in parts.dropFirst() {
                // An array selector has expression children; a field selector
                // has an identifier. Let the grammar distinguish them, even
                // when its PERIOD token was inserted by recovery.
                guard let name = syntax.parts(selector, stoppingAt: ["identifier", "expression"]).first,
                      name.label == "identifier", let nameIndex = syntax.originalIndex(name.leftExtent),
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
