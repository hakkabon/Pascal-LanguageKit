import Foundation
import Earley_Parser
import Parser
import Grammar
import IncrementalParsing

/// Project engine recovery once at the kit boundary. Hosts receive concrete
/// text edits and diagnostic links; they do not need Pascal token-name tables.
struct PascalRecoveryProjection {
    let diagnostics: [LanguageProviderDiagnostic]
    let edits: [LanguageProviderRecoveryEdit]

    init(_ result: PascalParseResult, source: String, languageKit: PascalLanguageKit) {
        let issues = result.diagnostics.enumerated().map { ordinal, diagnostic in
            LanguageProviderDiagnostic(id: "pascal.syntax.\(ordinal)",
                severity: result.recovered ? .warning : .error,
                message: diagnostic.message, range: diagnostic.range,
                expected: diagnostic.expected.map { kind in
                    guard let definition = languageKit.artifact.definition(named: kind.rawValue) else { return kind.rawValue }
                    switch definition.matcher {
                    case .literal(let text), .caseInsensitiveLiteral(let text): return text
                    default: return kind.rawValue.lowercased()
                    }
                })
        }
        diagnostics = issues
        let links = result.recovered ? Array(issues.indices) : result.recoveryDiagnosticIndices
        guard result.recoveryEdits.count == links.count,
              links.allSatisfy({ issues.indices.contains($0) }) else {
            edits = []
            return
        }
        // Generalized recovery links one diagnostic per edit in script order;
        // a focused proof explicitly links only its repairable subset. Both
        // paths use diagnostic ranges in the original source.
        // Script token indices refer to an evolving repaired stream and must
        // not be looked up in the original token array after earlier repairs.
        edits = zip(result.recoveryEdits, links).compactMap { repair, index in
            let issue = issues[index]
            let range = issue.range
            guard range.location >= 0, range.upperBound <= source.utf16.count,
                  let bounds = Range(NSRange(location: range.location, length: range.length), in: source)
            else { return nil }
            let action: LanguageProviderRecoveryAction
            switch repair {
            case .insert(let terminal, _):
                guard let definition = languageKit.artifact.definition(named: terminal) else { return nil }
                let spelling: String
                switch definition.matcher {
                case .literal(let value), .caseInsensitiveLiteral(let value): spelling = value
                default: return nil // A regex category cannot invent a safe source spelling.
                }
                var text = spelling
                if spelling.first.map(Self.isWord) == true,
                   source[..<bounds.lowerBound].last.map(Self.isWord) == true { text = " " + text }
                if spelling.last.map(Self.isWord) == true,
                   source[bounds.upperBound...].first.map(Self.isWord) == true { text += " " }
                // A zero-width replacement is a concrete insertion in the
                // existing provider contract. It carries spacing too, so every
                // host can apply the same fix without guessing Pascal syntax.
                action = .replace(terminal: terminal, range: range, with: text)
            case .delete(let terminal, _):
                guard range.length > 0 else { return nil }
                action = .delete(terminal: terminal, range: range)
            }
            return .init(action: action, expected: [repair.terminalName], diagnosticID: issue.id)
        }
    }

    private static func isWord(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}

private extension PascalRecoveryEdit {
    var terminalName: String {
        switch self { case .insert(let name, _), .delete(let name, _): name }
    }
}


/// Pascal explanations over native rule evidence, not a declaration scanner.
/// The grammar decides whether the section is legal; this policy runs only at
/// the first failure and leaves missing punctuation/unfinished headers alone.
struct PascalDeclarationOrder {
    private static let sections = [
        (rule: "constant_def_part", keyword: "const", title: "Constant"),
        (rule: "type_def_part", keyword: "type", title: "Type"),
        (rule: "variable_decl_part", keyword: "var", title: "Variable")
    ]
    static let rules = Set(sections.map(\.rule) + ["declaration_part",
        "procedure_or_function_declaration", "compound_statement"])

    static func sectionRule(for kind: PascalTokenKind, artifact: PascalGrammarArtifact) -> String? {
        sections.first { section in artifact.productions.contains {
            $0.lhs == section.rule && $0.rhs.first == .terminal(kind.rawValue)
        } }?.rule
    }

    static func diagnostic(_ boundary: EarleyParseBoundary, tokens: [PascalToken],
                           artifact: PascalGrammarArtifact) -> PascalDiagnostic? {
        guard tokens.indices.contains(boundary.tokenIndex) else { return nil }
        let token = tokens[boundary.tokenIndex]
        guard !boundary.expected.contains(Terminal(string: token.kind.rawValue)),
              let section = sections.first(where: {
                  $0.rule == sectionRule(for: token.kind, artifact: artifact)
              }) else { return nil }
        let message: String
        if boundary.contexts.contains(where: { $0.rule == "compound_statement"
            && !$0.completed && $0.start < boundary.tokenIndex }) {
            message = "\(section.title) declarations must appear before begin, not inside a statement block."
        } else {
            // Restrict evidence to the innermost declaration part ending here.
            // Completed sections inside an earlier nested routine cannot make
            // an outer section look like a duplicate.
            guard let part = boundary.contexts.filter({ $0.rule == "declaration_part"
                && $0.completed && $0.end == boundary.tokenIndex && $0.start < $0.end })
                .max(by: { $0.start < $1.start }),
                let previous = boundary.contexts.filter({ $0.completed && $0.start >= part.start
                    && $0.end == boundary.tokenIndex && $0.rule != "declaration_part"
                    && $0.rule != "compound_statement" }).max(by: { $0.start < $1.start })
            else { return nil }
            if previous.rule == section.rule {
                message = "Keep \(section.title.lowercased()) declarations in a single \(section.keyword) section in this block."
            } else {
                let prior = sections.first { $0.rule == previous.rule }.map { "the \($0.keyword) section" }
                    ?? "procedure and function declarations"
                message = "\(section.title) declarations must precede \(prior) in this block."
            }
        }
        return .init(id: "pascal.declarationOrder.\(token.id)", severity: .error,
            message: message, range: token.range,
            expected: boundary.expected.map { terminal in
                if case .string(let name) = terminal { return PascalTokenKind(rawValue: name) }
                return PascalTokenKind(rawValue: terminal.description)
            }.sorted { $0.rawValue < $1.rawValue })
    }
}

/// Continue only around complete authored sections. The shared engine owns
/// fragment recognition, skip views, forest merging and original coordinates.
/// A bounded number of islands avoids a new speculative recovery search.
struct PascalDeclarationContinuation {
    static func analyze(parser: Earley_Parser.EarleyParser, stream: PascalTokenStream,
                        boundary: EarleyParseBoundary, issue: PascalDiagnostic,
                        artifact: PascalGrammarArtifact) throws
        -> (forest: ParseForestSnapshot, diagnostics: [PascalDiagnostic], islands: [EarleySyntaxFragment], columns: Int, repair: (edit: PascalRecoveryEdit, diagnosticIndex: Int)?) {
        let rules = PascalDeclarationIndex.fragmentRules.union(PascalDeclarationOrder.rules)
            .union(["variable", "type_definition", "variable_declaration"])
        var forest = try parser.availableSyntax(stream: stream, rules: PascalDeclarationIndex.fragmentRules)
        var diagnostics = [issue]
        var islands: [EarleySyntaxFragment] = []
        var repair: (edit: PascalRecoveryEdit, diagnosticIndex: Int)?
        var current = boundary
        var tokens = stream.tokens
        var sourceMap: ParseRecoverySourceMap?
        for _ in 0..<8 {
            guard tokens.indices.contains(current.tokenIndex),
                  let rule = PascalDeclarationOrder.sectionRule(for: tokens[current.tokenIndex].kind, artifact: artifact),
                  let originalIndex = sourceMap == nil ? current.tokenIndex : sourceMap?.originalTokenIndex(at: current.tokenIndex)
            else { break }
            guard let island = try parser.syntaxFragment(stream: stream, at: originalIndex, rule: rule) else {
                // Limit this policy to a missing colon in a variable section.
                // Resolve authored spelling, not a hard-coded terminal name.
                // The engine must prove the entire repaired section first;
                // until the user applies it, retain only earlier real islands.
                if rule == "variable_decl_part", let colon = artifact.tokenDefinitions.first(where: {
                    if case .literal(":") = $0.matcher { return true }; return false
                }), let proof = try parser.syntaxInsertion(stream: stream, at: originalIndex,
                    rule: rule, terminal: Terminal(string: colon.name), following: "variable_names") {
                    repair = (.insert(terminal: colon.name, atToken: proof.tokenIndex), diagnostics.count)
                    diagnostics.append(.init(severity: .error, message: "Missing ':' in variable declaration.",
                        range: proof.range, expected: [.init(rawValue: colon.name)]))
                }
                break
            }
            islands.append(island)
            let view = try parser.continueSyntax(stream: stream, past: islands, rules: rules)
            forest = view.originalForest
            current = view.recognitionBoundary
            sourceMap = view.recognitionSourceMap
            tokens = view.recognitionSourceMap.tokens.compactMap { $0.originalTokenIndex.map { stream.tokens[$0] } }
            if view.recognitionCompleted { break }
            if let next = PascalDeclarationOrder.diagnostic(current, tokens: tokens, artifact: artifact) {
                diagnostics.append(next)
            } else {
                let token = tokens.indices.contains(current.tokenIndex) ? tokens[current.tokenIndex] : nil
                diagnostics.append(.init(severity: .error,
                    message: token == nil ? "Unexpected end of input after misplaced declaration section."
                        : "Unexpected token after misplaced declaration section.",
                    range: token?.range ?? .init(location: stream.source.utf16.count, length: 0),
                    expected: artifact.tokenDefinitions.filter {
                        current.expected.contains(Terminal(string: $0.name))
                    }.map { PascalTokenKind(rawValue: $0.name) }))
                break
            }
        }
        return (forest, diagnostics, islands, current.tokenIndex + 1, repair)
    }
}
