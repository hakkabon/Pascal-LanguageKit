import Foundation
import LanguageTooling
import Earley_Parser
import Parser
import Grammar
import IncrementalParsing

/// Project engine recovery once at the kit boundary. Hosts receive concrete
/// text edits and diagnostic links; they do not need Pascal token-name tables.
struct PascalRecoveryProjection {
    let diagnostics: [LanguageProviderDiagnostic]
    let edits: [LanguageProviderRecoveryEdit]

    init(_ result: PascalParseResult, source: String, languageKit: PascalLanguageKit,
         lastToken: PascalToken? = nil) {
        let finalPeriodAnchor = Self.finalPeriodAnchor(for: result, source: source,
                                                      languageKit: languageKit, lastToken: lastToken)
        let issues = result.diagnostics.enumerated().map { ordinal, diagnostic in
            LanguageProviderDiagnostic(id: "pascal.syntax.\(ordinal)",
                severity: result.recovered ? .warning : .error,
                message: diagnostic.message, range: ordinal == 0 ? finalPeriodAnchor ?? diagnostic.range : diagnostic.range,
                expected: diagnostic.expected.map { kind in
                    guard let definition = languageKit.artifact.definition(named: kind.rawValue) else { return kind.rawValue }
                    return definition.matcher.authoredSpelling ?? kind.rawValue.lowercased()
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
            guard let bounds = range.stringRange(in: source, boundaryPolicy: .foundation) else { return nil }
            let action: LanguageProviderRecoveryAction
            switch repair {
            case .insert(let terminal, _):
                guard let spelling = languageKit.artifact.definition(named: terminal)?
                    .matcher.authoredSpelling else { return nil }
                let text = RecoveryEditSpacing.padded(spelling,
                    left: source[..<bounds.lowerBound].last,
                    right: source[bounds.upperBound...].first)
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

    /// A single proven program terminator belongs next to its authored “end”,
    /// before any trailing whitespace or comment. Keep the diagnostic and
    /// concrete edit at the same source position.
    private static func finalPeriodAnchor(for result: PascalParseResult, source: String,
                                          languageKit: PascalLanguageKit, lastToken: PascalToken?) -> SourceRange? {
        guard result.recovered, result.recoveryEdits.count == 1, result.diagnostics.count == 1,
              case .insert(let terminal, _) = result.recoveryEdits[0],
              languageKit.artifact.definition(named: terminal)?.matcher.authoredSpelling == ".",
              result.diagnostics[0].range == SourceRange(location: source.utf16.count, length: 0),
              let lastToken, lastToken.lexeme.lowercased() == "end" else { return nil }
        return SourceRange(location: lastToken.range.upperBound, length: 0)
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
        "procedure_or_function_declaration", "procedure_introduction", "function_introduction",
        "compound_statement"])

    struct Issue {
        let diagnostic: PascalDiagnostic
        let firstRoutine: SourceRange?
    }

    static func sectionRule(for kind: PascalTokenKind, artifact: PascalGrammarArtifact) -> String? {
        sections.first { section in artifact.productions.contains {
            $0.lhs == section.rule && $0.rhs.first == .terminal(kind.rawValue)
        } }?.rule
    }

    static func diagnostic(_ boundary: EarleyParseBoundary, tokens: [PascalToken],
                           artifact: PascalGrammarArtifact) -> Issue? {
        guard tokens.indices.contains(boundary.tokenIndex) else { return nil }
        let token = tokens[boundary.tokenIndex]
        guard !boundary.expected.contains(Terminal(string: token.kind.rawValue)),
              let section = sections.first(where: {
                  $0.rule == sectionRule(for: token.kind, artifact: artifact)
              }) else { return nil }
        let message: String
        var firstRoutine: SourceRange?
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
                    && $0.rule != "compound_statement" && $0.rule != "procedure_introduction"
                    && $0.rule != "function_introduction" }).max(by: { $0.start < $1.start })
            else { return nil }
            if previous.rule == section.rule {
                message = "Keep \(section.title.lowercased()) declarations in a single \(section.keyword) section in this block."
            } else {
                let prior = sections.first { $0.rule == previous.rule }.map { "the \($0.keyword) section" }
                    ?? "procedure and function declarations"
                message = "\(section.title) declarations must precede \(prior) in this block."
                if section.keyword == "var", previous.rule == "procedure_or_function_declaration",
                   let routine = boundary.contexts.filter({
                       $0.rule == "procedure_or_function_declaration" && $0.completed
                           && $0.start >= part.start && $0.end <= part.end
                   }).min(by: { $0.start < $1.start }),
                   let intro = boundary.contexts.first(where: {
                       ($0.rule == "procedure_introduction" || $0.rule == "function_introduction")
                           && $0.completed && $0.start == routine.start && $0.end <= routine.end
                   }), intro.end > intro.start, tokens.indices.contains(intro.start),
                   tokens.indices.contains(intro.end - 1) {
                    firstRoutine = .init(tokens[intro.start].range.lowerBound, tokens[intro.end - 1].range.upperBound)
                }
            }
        }
        let diagnostic = PascalDiagnostic(id: "pascal.declarationOrder.\(token.id)", severity: .error,
            message: message, range: token.range,
            expected: boundary.expected.map {
                PascalTokenKind(rawValue: pascalTerminalName($0))
            }.sorted { $0.rawValue < $1.rawValue })
        return .init(diagnostic: diagnostic, firstRoutine: firstRoutine)
    }
}

/// Continue only around complete authored sections. The shared engine owns
/// fragment recognition, skip views, forest merging and original coordinates.
/// A bounded number of islands avoids a new speculative recovery search.
struct PascalDeclarationContinuation {
    static func analyze(parser: Earley_Parser.EarleyParser, stream: PascalTokenStream,
                        boundary: EarleyParseBoundary, issue: PascalDeclarationOrder.Issue,
                        artifact: PascalGrammarArtifact) throws
        -> (forest: ParseForestSnapshot, diagnostics: [PascalDiagnostic], islands: [EarleySyntaxFragment], columns: Int, repair: (edit: PascalRecoveryEdit, diagnosticIndex: Int)?,
            firstRoutines: [Int: SourceRange]) {
        let rules = PascalDeclarationIndex.fragmentRules.union(PascalDeclarationOrder.rules)
            .union(["variable", "type_definition", "variable_declaration"])
        var forest = try parser.availableSyntax(stream: stream, rules: PascalDeclarationIndex.fragmentRules)
        var diagnostics = [issue.diagnostic]
        var firstRoutines: [Int: SourceRange] = [:]
        firstRoutines[0] = issue.firstRoutine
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
                firstRoutines[diagnostics.count] = next.firstRoutine
                diagnostics.append(next.diagnostic)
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
        return (forest, diagnostics, islands, current.tokenIndex + 1, repair, firstRoutines)
    }
}
