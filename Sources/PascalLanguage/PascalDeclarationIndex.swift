import IncrementalParsing
import LanguageTooling
import Parser

/// Binding policy over named grammar roles, including completed source islands
/// in unfinished documents. No token cursor reconstructs declaration syntax.
struct PascalDeclarationIndex {
    static let fragmentRules: Set<String> = [
        "program_introduction", "procedure_introduction", "function_introduction",
        "procedure_declaration", "function_declaration", "constant_name", "type_name",
        "variable_names", "field_names", "enumerator_names", "parameter_names", "routine_parameter_name",
        "formal_parameter_section", "formal_parameter_list", "program_file_names", "record_type", "enumerated_type", "component_selector"
    ]
    private struct Scope {
        let id: ToolingScopeID
        let start: Int
        let end: Int
        func contains(_ offset: Int) -> Bool { offset >= start && offset < end }
    }
    let symbols: [PascalSymbol]
    let excludedReferences: Set<Int>
    let diagnostics: [PascalDiagnostic]
    let scopes: [ToolingScope]

    init(tokens: [PascalToken], forest: ParseForestSnapshot?, sourceMap: ParseRecoverySourceMap?) {
        let file = Scope(id: .init("pascal:file"), start: 0, end: Int.max)
        let syntax = PascalSyntax(forest: forest ?? .init(nodes: [], edges: [], roots: [], ambiguityNodes: []),
                                  sourceMap: sourceMap, tokens: tokens)
        var scopeRecords = [file]
        var routines: [(Int, PascalSymbolKind)] = []
        var seenRoutines: Set<String> = []
        for (intro, declaration, kind) in [
            ("procedure_introduction", "procedure_declaration", PascalSymbolKind.procedure),
            ("function_introduction", "function_declaration", PascalSymbolKind.function)
        ] {
            for node in syntax.nodes(intro) {
                guard let name = syntax.parts(node, stoppingAt: ["identifier"]).first,
                      let index = syntax.originalIndex(name.leftExtent),
                      seenRoutines.insert(tokens[index].id).inserted else { continue }
                let token = tokens[index]
                let bodies = syntax.nodes(declaration).filter { $0.leftExtent == node.leftExtent }
                // One complete body gives an exact boundary. Otherwise a real
                // introduction opens a provisional scope through document EOF.
                let end = bodies.count == 1 ? syntax.range(bodies[0])?.upperBound ?? Int.max : Int.max
                scopeRecords.append(.init(id: .init("pascal:scope:\(token.id)"), start: token.range.upperBound, end: end))
                routines.append((index, kind))
            }
        }
        func owner(at offset: Int) -> ToolingScopeID {
            scopeRecords.filter { $0.contains(offset) }
                .min { ($0.end - $0.start) < ($1.end - $1.start) }?.id ?? file.id
        }
        var projected: [PascalSymbol] = []
        var excluded: Set<Int> = []
        var issues: [PascalDiagnostic] = []
        var declared: Set<Int> = []
        func declare(_ index: Int, _ kind: PascalSymbolKind) {
            guard declared.insert(index).inserted else { return }
            let token = tokens[index], scope = owner(at: token.range.location)
            projected.append(.init(id: "pascal-symbol:\(token.id)", name: token.lexeme,
                kind: kind, declarationRange: token.range, scopeID: scope))
            excluded.insert(index)
        }
        func declareNames(_ node: ParseForestNode, _ kind: PascalSymbolKind) {
            for name in syntax.parts(node, stoppingAt: ["identifier", "type", "constant"]) where name.label == "identifier" {
                if let index = syntax.originalIndex(name.leftExtent) { declare(index, kind) }
            }
        }
        for (index, kind) in routines { declare(index, kind) }
        for (rule, kind) in [("program_introduction", PascalSymbolKind.program),
                             ("constant_name", .constant), ("type_name", .type),
                             ("variable_names", .variable)] {
            for node in syntax.nodes(rule) { declareNames(node, kind) }
        }
        // Higher-order signature-local names must not become parameters of the
        // enclosing routine. A complete section supplies its boundary; an
        // unfinished signature conservatively hides later provisional names.
        var opaque: [Range<Int>] = []
        for name in syntax.nodes("routine_parameter_name") {
            guard let token = syntax.token(name.leftExtent),
                  !opaque.contains(where: { $0.contains(token.range.location) }) else { continue }
            let section = syntax.nodes("formal_parameter_section").filter {
                $0.leftExtent <= name.leftExtent && $0.rightExtent >= name.rightExtent
            }.max { ($0.rightExtent - $0.leftExtent) < ($1.rightExtent - $1.leftExtent) }
            // Prefix islands can include a short optional-signature branch.
            // Trust its end only after the enclosing parameter list completed.
            let bounded = syntax.nodes("formal_parameter_list").contains {
                $0.leftExtent <= name.leftExtent && $0.rightExtent >= name.rightExtent
            }
            let end = (bounded ? section.flatMap(syntax.range)?.upperBound : nil)
                ?? scopeRecords.first { $0.id == owner(at: token.range.location) }?.end ?? Int.max
            opaque.append(token.range.location..<end)
            if let index = syntax.originalIndex(name.leftExtent) { declare(index, .parameter) }
        }
        for node in syntax.nodes("parameter_names") {
            guard let start = syntax.range(node)?.location,
                  !opaque.contains(where: { $0.contains(start) }) else { continue }
            declareNames(node, .parameter)
        }
        for rule in ["record_type", "enumerated_type", "field_names", "enumerator_names", "program_file_names"] {
            for node in syntax.nodes(rule) {
                if let extent = syntax.originalExtent(node) { excluded.formUnion(extent) }
            }
        }
        for (index, token) in tokens.enumerated() where opaque.contains(where: { $0.contains(token.range.location) }) {
            excluded.insert(index)
        }
        for selector in syntax.nodes("component_selector") {
            for name in syntax.parts(selector, stoppingAt: ["identifier", "expression"]) where name.label == "identifier" {
                if let index = syntax.originalIndex(name.leftExtent) { excluded.insert(index) }
            }
        }
        let ordered = projected.sorted { $0.declarationRange.location < $1.declarationRange.location }
        var names: [ToolingScopeID: Set<String>] = [:]
        for symbol in ordered where !names[symbol.scopeID, default: []].insert(symbol.name.lowercased()).inserted {
            issues.append(.init(severity: .error, message: "Duplicate Pascal declaration '\(symbol.name)'.",
                                range: symbol.declarationRange))
        }
        symbols = ordered
        excludedReferences = excluded
        diagnostics = issues
        scopes = scopeRecords.sorted { ($0.start, $0.end) < ($1.start, $1.end) }.map { scope in
            .init(id: scope.id, parentID: scope.id == file.id ? nil : owner(at: scope.start - 1),
                  range: .init(scope.start, scope.end),
                  symbolIDs: ordered.filter { $0.scopeID == scope.id }.map { .init($0.id) })
        }
    }
}
