import IncrementalParsing
import LanguageTooling
import Parser

/// A semantic projection, not another Pascal parser. Rule names and token
/// extents come from Earley's native forests; no punctuation scanning is used
/// to reconstruct declarations or selector boundaries. Unsupported type shapes
/// deliberately produce no binding rather than guessing an equally named field.
struct PascalRecordProjection {
    private indirect enum Shape {
        case record(String)
        case named(Int)
        case array(element: Shape, dimensions: Int)
        case pointer(Shape)
    }
    private(set) var symbols: [PascalSymbol] = []
    private(set) var scopes: [ToolingScope] = []
    private(set) var references: [PascalSymbolReference] = []
    private(set) var diagnostics: [PascalDiagnostic] = []

    private(set) var memberCandidates: [Int: [PascalSymbol]] = [:]

    init(forest: ParseForestSnapshot?, sourceMap: ParseRecoverySourceMap? = nil,
         tokens: [PascalToken], declarations: PascalDeclarationIndex, allowDiagnostics: Bool = true) {
        guard let forest else { return }
        let syntax = PascalSyntax(forest: forest, sourceMap: sourceMap, tokens: tokens)
        let lookup = ToolingSemanticIndex(symbols: declarations.symbols.map {
            .init(id: .init($0.id), name: $0.name, kind: $0.kind.toolingKind,
                  declarationRange: $0.declarationRange, scopeID: $0.scopeID)
        }, references: [], scopes: declarations.scopes)
        let declared = Dictionary(uniqueKeysWithValues: declarations.symbols.map { ($0.declarationRange.location, $0) })
        var types: [String: Shape] = [:]
        var members: [String: [PascalSymbol]] = [:]
        var variantRecords: Set<String> = []

        func shape(_ node: ParseForestNode) -> Shape? {
            let roots = syntax.parts(node, stoppingAt: ["record_type", "type_identifier", "array_type",
                "pointer_type", "set_type", "file_type", "enumerated_type", "subrange_type"])
            guard roots.count == 1, let root = roots.first else { return nil }
            if root.label == "record_type", let token = syntax.token(root.leftExtent) { return .record(token.id) }
            if root.label == "type_identifier", let index = syntax.originalIndex(root.leftExtent) { return .named(index) }
            if root.label == "pointer_type",
               let name = syntax.parts(root, stoppingAt: ["type_identifier"]).first,
               let index = syntax.originalIndex(name.leftExtent) { return .pointer(.named(index)) }
            if root.label == "array_type" {
                // Stop at the element type so its own array dimensions are not
                // counted as dimensions of the containing array.
                let parts = syntax.parts(root, stoppingAt: ["simple_type", "type"])
                let dimensions = parts.filter { $0.label == "simple_type" }.count
                guard dimensions > 0, let element = parts.first(where: { $0.label == "type" }),
                      let value = shape(element) else { return nil }
                return .array(element: value, dimensions: dimensions)
            }
            return nil // Sets, files, variants and other type policy stay outside this trial.
        }
        for record in syntax.nodes("record_type") {
            guard let recordToken = syntax.token(record.leftExtent), let range = syntax.range(record) else { continue }
            let identity = recordToken.id
            if !syntax.parts(record, stoppingAt: ["variant_part"]).isEmpty { variantRecords.insert(identity) }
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
        func resolved(_ initial: Shape?) -> Shape? {
            var current = initial
            var visited: Set<String> = []
            while let value = current {
                switch value {
                case .named(let index):
                    // Resolve at the type annotation, not the field access:
                    // a routine-local type must not retarget a global alias.
                    guard let symbol = visible(index), symbol.kind == .type,
                          visited.insert(symbol.id.rawValue).inserted else { return nil }
                    current = types[symbol.id.rawValue]
                default: return value
                }
            }
            return nil
        }
        // Key by the authored dot, not by a guessed receiver text range. Prefix
        // forests can contain several witnesses; retain only agreed candidates.
        func offer(_ shape: Shape?, at index: Int) {
            guard tokens.indices.contains(index), tokens[index].kind.rawValue == "PERIOD" else { return }
            let fields: [PascalSymbol]
            if case .record(let owner)? = resolved(shape) { fields = members[owner, default: []] }
            else { fields = [] }
            let location = tokens[index].range.location
            if let previous = memberCandidates[location] {
                memberCandidates[location] = previous.filter { fields.contains($0) }
            } else { memberCandidates[location] = fields }
        }
        // Negative evidence needs a stronger gate than navigation. Repairs,
        // ambiguous forests and duplicate declarations can hide a real member;
        // do not turn those uncertain cases into cascading semantic errors.
        let canDiagnose = allowDiagnostics && sourceMap == nil && forest.ambiguityNodes.isEmpty && declarations.diagnostics.isEmpty
        var missingFields: Set<Int> = []
        var bindings: [Int: Set<String>] = [:]
        for variable in syntax.nodes("variable") {
            let parts = syntax.parts(variable, stoppingAt: ["identifier", "component_selector"])
            guard let base = parts.first, base.label == "identifier", let baseIndex = syntax.originalIndex(base.leftExtent),
                  let symbol = visible(baseIndex),
                  symbol.kind == .variable || symbol.kind == .parameter else { continue }
            var current = types[symbol.id.rawValue]
            var valid = true
            selectors: for selector in parts.dropFirst() {
                let roles = syntax.parts(selector, stoppingAt: [
                    "field_selector", "index_selector", "dereference_selector"])
                guard roles.count == 1, let role = roles.first else { valid = false; break }
                switch role.label {
                case "field_selector":
                    if let dot = syntax.originalIndex(role.leftExtent) { offer(current, at: dot) }
                    guard let name = syntax.parts(role, stoppingAt: ["identifier"]).first,
                          let nameIndex = syntax.originalIndex(name.leftExtent),
                          case .record(let owner)? = resolved(current) else { valid = false; break selectors }
                    let matches = members[owner, default: []].filter {
                        $0.name.lowercased() == tokens[nameIndex].lexeme.lowercased()
                    }
                    if canDiagnose, matches.isEmpty, !variantRecords.contains(owner) { missingFields.insert(nameIndex) }
                    guard matches.count == 1, let field = matches.first else { valid = false; break selectors }
                    bindings[nameIndex, default: []].insert(field.id)
                    current = types[field.id]
                case "index_selector":
                    let indices = syntax.parts(role, stoppingAt: ["expression"])
                    guard !indices.isEmpty else { valid = false; break selectors }
                    // Consume one dimension per authored expression. This also
                    // handles nested arrays and mixed [i,j]/[i][j] access. Bounds
                    // and index-expression types are not checked here.
                    for _ in indices {
                        guard case .array(let element, let dimensions)? = resolved(current) else { valid = false; break selectors }
                        current = dimensions == 1 ? element : .array(element: element, dimensions: dimensions - 1)
                    }
                case "dereference_selector":
                    guard case .pointer(let target)? = resolved(current) else { valid = false; break selectors }
                    // Leave named targets lazy: recursive record pointers are
                    // followed only as many times as explicit selectors request.
                    current = target
                default: valid = false; break selectors
                }
            }
            // A completed variable is a native receiver witness even when the
            // next selector is unfinished and no complete program exists yet.
            if valid, let last = syntax.originalIndex(variable.rightExtent - 1) {
                offer(current, at: last + 1)
            }
        }

        // A packed forest can contain alternatives. Publish a reference only
        // when all projected bindings for its token agree; never pick a branch.
        references = bindings.keys.sorted().compactMap { index in
            guard let candidates = bindings[index], candidates.count == 1, let id = candidates.first else { return nil }
            let role: ToolingReferenceRole = index + 1 < tokens.count && tokens[index + 1].kind.rawValue == "ASSIGN" ? .write : .read
            return .init(tokenID: tokens[index].id, symbolID: id, range: tokens[index].range, role: role)
        }
        // Multiple native witnesses may visit a selector; emit one issue at
        // its original token, and stop at the first unknown link in a chain.
        diagnostics = missingFields.sorted().filter { bindings[$0] == nil }.map {
            .init(severity: .error, message: "Unknown Pascal record field '\(tokens[$0].lexeme)'.",
                  range: tokens[$0].range)
        }
        symbols.sort { $0.declarationRange.location < $1.declarationRange.location }
    }
}
