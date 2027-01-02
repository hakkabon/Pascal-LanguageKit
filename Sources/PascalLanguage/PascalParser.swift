import Earley_Parser
import Foundation
import Grammar
import IncrementalParsing
import Lexer
import Parser

public struct PascalParseMetrics: Sendable, Equatable {
    public let configurationCount: Int
    public let forestNodeCount: Int
    public let recoverySearchStates: Int
    public let evidence: IncrementalExecutionEvidence
}

public enum PascalRecoveryEdit: Sendable, Equatable {
    case insert(terminal: String, atToken: Int)
    case delete(terminal: String, atToken: Int)
}

public struct PascalParseResult: Sendable, Equatable {
    /// `true` only for an input accepted without repair.
    public let accepted: Bool
    /// Whole-input recovery succeeded; a suggested local fix alone is insufficient.
    public let recovered: Bool
    public let diagnostics: [PascalDiagnostic]
    public let recoveryEdits: [PascalRecoveryEdit]
    public let metrics: PascalParseMetrics
    // Keep forest coordinates and their mapping together. Consumers query
    // shared semantics; repaired token indices never masquerade as source IDs.
    var semanticForest: ParseForestSnapshot? = nil
    var semanticSourceMap: ParseRecoverySourceMap? = nil
    // Completed original-source islands retain ordinary scopes when recovery
    // fails. Record queries additionally require proven continuation islands;
    // this forest alone never claims parse success.
    var declarationForest: ParseForestSnapshot? = nil
    // Immutable, grammar-proven islands belong to this analysis snapshot.
    // Queries reuse their source/grammar guards, never a mutable parser cache.
    var continuationFragments: [EarleySyntaxFragment] = []
    // A proven local fix can coexist with an unrepaired declaration-order error.
    // These indices link only those edits; recovered still describes the whole input.
    var recoveryDiagnosticIndices: [Int] = []
    var diagnosticFirstRoutines: [Int: SourceRange] = [:]
}

/// Generalized parser for the Pascal trial. Pascal's overlapping designators
/// and dangling-else shape are intentional; accepted edits use the ecosystem
/// Earley parser's live chart session, while malformed input is delegated to
/// its bounded clean recovery search.
public final class PascalParser: @unchecked Sendable {
    public let languageKit: PascalLanguageKit
    private let incrementalSession: EarleyIncrementalSession
    private let recoveryParser: Earley_Parser.EarleyParser
    let recoveryInsertionCandidates: [Terminal]

    public init(languageKit: PascalLanguageKit = .bundled) {
        self.languageKit = languageKit
        // Both execution paths consume this single lowered grammar. Keeping
        // engine configuration here avoids rebuilding a second copy per edit.
        let grammar = ecosystemGrammar(languageKit.artifact)
        incrementalSession = EarleyIncrementalSession(grammar: grammar)
        recoveryParser = Earley_Parser.EarleyParser(grammar: grammar)
        recoveryInsertionCandidates = pascalRecoveryCandidates(languageKit.artifact)
    }

    func expectedTerminals(source: String, tokens: [PascalToken],
                           fragments: [EarleySyntaxFragment] = []) throws -> Set<String> {
        guard let past = queryIslands(fragments, before: tokens.count) else { return [] }
        return try Set(recoveryParser.expectedTerminals(after:
            PascalTokenStream(source: source, tokens: tokens), past: past).map(pascalTerminalName))
    }

    /// Never remove a partial island at the caret or import declarations from
    /// after it. Token counts here refer to the original contiguous prefix.
    private func queryIslands(_ fragments: [EarleySyntaxFragment], before count: Int) -> [EarleySyntaxFragment]? {
        guard !fragments.contains(where: { $0.originalTokenRange.contains(count) }) else { return nil }
        return fragments.filter { $0.originalTokenRange.upperBound <= count }
    }

    /// Completion recognizes only the prefix through the authored dot. It does
    /// not edit the document or mutate the live chart. Declaration/type roles
    /// and selector semantics stay shared with the rest of analysis.
    func memberCompletions(source: String, tokens: [PascalToken], dot: Int,
                           fragments: [EarleySyntaxFragment] = []) throws -> [PascalSymbol] {
        let prefix = tokens.filter { !$0.isEndOfInput && $0.range.location <= dot }
        guard let past = queryIslands(fragments, before: prefix.count) else { return [] }
        let stream = try PascalTokenStream(source: source, tokens: prefix)
        let rules = PascalDeclarationIndex.fragmentRules.union(["type_definition", "variable_declaration", "variable"])
        let forest = past.isEmpty ? try recoveryParser.availableSyntax(stream: stream, rules: rules)
            : try recoveryParser.continueSyntax(stream: stream, past: past, rules: rules).originalForest
        let declarations = PascalDeclarationIndex(tokens: prefix, forest: forest, sourceMap: nil)
        let members = PascalRecordProjection(forest: forest, tokens: prefix,
            declarations: declarations).memberCandidates[dot] ?? []
        guard members.isEmpty, past.isEmpty,
              prefix.contains(where: { $0.kind.rawValue == "LEFT_BRACKET" }) else { return members }

        return try incompleteIndexMembers(in: stream, rules: rules, at: dot)
    }

    private func incompleteIndexMembers(in stream: PascalTokenStream, rules: Set<String>,
                                        at dot: Int) throws -> [PascalSymbol] {
        let boundary = try recoveryParser.parseBoundary(stream: stream, rules: [])
        let index = boundary.tokenIndex
        var tokens = stream.tokens
        var edits: [RecoveryEdit] = []
        let operand = "UNSIGNED_INTEGER"
        let close = "RIGHT_BRACKET"

        func insert(_ terminal: String, at index: Int) {
            let anchor = tokens[index]
            tokens.insert(.init(id: "completion-index-placeholder-\(edits.count)",
                kind: .init(rawValue: terminal), lexeme: "", range: .init(location: anchor.range.location, length: 0),
                line: anchor.line, column: anchor.column, isEndOfInput: false), at: index)
            edits.append(.insert(terminal: Terminal(string: terminal), atToken: index))
        }

        if tokens.indices.contains(index), boundary.expected.contains(Terminal(string: operand)),
           [close, "COMMA"].contains(tokens[index].kind.rawValue) {
            insert(operand, at: index)
        }

        // A caret inside an unclosed index can parse as part of its expression.
        // Ask the grammar about the prefix before the nearest authored ^. in
        // the view that already includes any earlier missing operand.
        if let caret = tokens.indices.dropLast().last(where: {
            tokens[$0].kind.rawValue == "CARET" && tokens[$0 + 1].kind.rawValue == "PERIOD"
        }) {
            let beforeCaret = try PascalTokenStream(source: stream.source, tokens: Array(tokens.prefix(caret)))
            let expected = try recoveryParser.expectedTerminals(after: beforeCaret)
            if expected.contains(Terminal(string: close)) {
                insert(close, at: caret)
            } else if expected.contains(Terminal(string: operand)) {
                // The final index can still need an operand after the earlier
                // insertion. This is the last operand the query may supply.
                insert(operand, at: caret)
                insert(close, at: caret + 1)
            }
        }

        guard !edits.isEmpty else { return [] }
        let original = stream.tokens
        let map = try ParseRecoverySourceMap(originalTokenRanges: original.map(\.range),
            endOfInputOffset: stream.source.utf16.count, edits: edits)
        let forest = try recoveryParser.availableSyntax(
            stream: PascalTokenStream(source: stream.source, tokens: tokens), rules: rules.union(["index_selector"]))
        let syntax = PascalSyntax(forest: forest, sourceMap: map, tokens: original)
        let indices = syntax.nodes("index_selector")
        // Each private insertion must belong to a completed index selector.
        // Successive brackets can put the two insertions in different selectors.
        for index in map.tokens.indices where map.tokens[index].originalTokenIndex == nil {
            guard indices.contains(where: { $0.leftExtent < index && index < $0.rightExtent }) else { return [] }
        }
        let declarations = PascalDeclarationIndex(tokens: original, forest: forest, sourceMap: map)
        return PascalRecordProjection(forest: forest, sourceMap: map, tokens: original,
            declarations: declarations).memberCandidates[dot] ?? []
    }

    public func parse(
        source: String,
        lexed: PascalLexResult,
        incrementalRequest: Bool = false
    ) -> PascalParseResult {
        guard lexed.diagnostics.isEmpty else {
            // Retain grammar evidence before a lexer error (for example an
            // unfinished string in a body), never declarations guessed after it.
            let boundary = lexed.diagnostics.map(\.range.location).min() ?? 0
            let prefix = lexed.tokens.prefix { !$0.isEndOfInput && $0.range.upperBound <= boundary }
            let fragments = try? recoveryParser.availableSyntax(
                stream: PascalTokenStream(source: source, tokens: Array(prefix)),
                rules: PascalDeclarationIndex.fragmentRules)
            return PascalParseResult(
                accepted: false,
                recovered: false,
                diagnostics: lexed.diagnostics,
                recoveryEdits: [],
                metrics: .init(
                    configurationCount: 0,
                    forestNodeCount: fragments?.nodes.count ?? 0,
                    recoverySearchStates: 0,
                    evidence: parserEvidence(
                        incrementalRequest: incrementalRequest,
                        rebuilt: 0)),
                declarationForest: fragments)
        }

        do {
            let stream = try PascalTokenStream(source: source, tokens: lexed.tokens)
            if let live = try? incrementalSession.parse(
                stream: stream,
                tokenIdentities: stream.tokens.map {
                    EarleyTokenIdentity($0.id)
                }), live.result.isSuccessful {
                let snapshot = try live.result.sppfGraph?.portableSnapshot()
                return PascalParseResult(
                    accepted: true,
                    recovered: false,
                    diagnostics: [],
                    recoveryEdits: [],
                    metrics: .init(
                        configurationCount: live.result.bsr.count,
                        forestNodeCount: snapshot?.nodes.count ?? 0,
                        recoverySearchStates: 0,
                        evidence: live.evidence),
                    semanticForest: snapshot)
            }
            incrementalSession.reset()
            let boundary = try recoveryParser.parseBoundary(stream: stream, rules: PascalDeclarationOrder.rules)
            if let issue = PascalDeclarationOrder.diagnostic(boundary, tokens: stream.tokens,
                                                            artifact: languageKit.artifact) {
                let continuation = try PascalDeclarationContinuation.analyze(parser: recoveryParser,
                    stream: stream, boundary: boundary, issue: issue, artifact: languageKit.artifact)
                return PascalParseResult(accepted: false, recovered: false,
                    diagnostics: continuation.diagnostics, recoveryEdits: continuation.repair.map { [$0.edit] } ?? [], metrics: .init(
                        configurationCount: 0, forestNodeCount: continuation.forest.nodes.count,
                        recoverySearchStates: 0, evidence: .init(
                            strategy: incrementalRequest ? .fallback : .full,
                            fallback: incrementalRequest ? .init(code: "pascal.declarationOrder",
                                detail: "Native grammar checked declaration islands; repair search skipped.") : nil,
                            measurements: [.init(dimension: .chartColumns, reused: 0,
                                rebuilt: continuation.columns, strategy: !continuation.islands.isEmpty
                                    ? "native-declaration-continuation" : "native-declaration-boundary")])),
                    declarationForest: continuation.forest, continuationFragments: continuation.islands,
                    recoveryDiagnosticIndices: continuation.repair.map { [$0.diagnosticIndex] } ?? [],
                    diagnosticFirstRoutines: continuation.firstRoutines)
            }
            let bracketRepair = try? recoverMissingIndexBracket(in: stream, at: boundary)
            let recovery = try bracketRepair ?? recoveryParser.parseRecovering(
                stream: stream,
                insertionCandidates: recoveryInsertionCandidates,
                policy: .init(maximumEditCost: 2, maximumExploredStates: 2_000))
            let result = recovery.parseResult
            let snapshot = try result?.sppfGraph?.portableSnapshot()
            let fragments = snapshot == nil ? try recoveryParser.availableSyntax(
                stream: stream, rules: PascalDeclarationIndex.fragmentRules) : nil
            return PascalParseResult(
                accepted: recovery.status == .accepted,
                recovered: recovery.status == .recovered,
                diagnostics: recovery.diagnostics.map {
                    pascalDiagnostic($0, source: source, tokens: stream.tokens)
                },
                recoveryEdits: recovery.recoveryEdits.map(pascalRecoveryEdit),
                metrics: .init(
                    configurationCount: result?.bsr.count ?? 0,
                    forestNodeCount: snapshot?.nodes.count ?? fragments?.nodes.count ?? 0,
                    recoverySearchStates: recovery.exploredStates,
                    evidence: parserEvidence(
                        incrementalRequest: incrementalRequest,
                        rebuilt: stream.count + 1)),
                semanticForest: snapshot,
                semanticSourceMap: recovery.sourceMap,
                declarationForest: fragments)
        } catch {
            return PascalParseResult(
                accepted: false,
                recovered: false,
                diagnostics: [PascalDiagnostic(
                    severity: .error,
                    message: "Input does not conform to the bundled Pascal grammar.",
                    range: SourceRange(
                        location: source.utf16.count, length: 0))],
                recoveryEdits: [],
                metrics: .init(
                    configurationCount: 0,
                    forestNodeCount: 0,
                    recoverySearchStates: 0,
                    evidence: parserEvidence(
                        incrementalRequest: incrementalRequest,
                        rebuilt: 0)))
        }
    }

    /// An assignment token cannot complete an index expression. If the live
    /// grammar expects its closing bracket here, try that single edit and
    /// require a successful whole-program parse before offering it.
    private func recoverMissingIndexBracket(in stream: PascalTokenStream,
                                            at boundary: EarleyParseBoundary) throws -> EarleyRecoveryResult? {
        let index = boundary.tokenIndex
        guard stream.tokens.indices.contains(index), stream.tokens[index].lexeme == ":=",
              let bracket = recoveryInsertionCandidates.first(where: {
                  languageKit.artifact.definition(named: pascalTerminalName($0))?.matcher.authoredSpelling == "]"
              }), boundary.expected.contains(bracket) else { return nil }

        let edit = RecoveryEdit.insert(terminal: bracket, atToken: index)
        let sourceMap = try ParseRecoverySourceMap(originalTokenRanges: stream.tokens.map(\.range),
            endOfInputOffset: stream.source.utf16.count, edits: [edit])
        let range = sourceMap.editRanges[0]
        let anchor = stream.tokens[index]
        var repaired = stream.tokens
        repaired.insert(.init(id: "recovery-index-bracket-\(index)", kind: .init(rawValue: pascalTerminalName(bracket)),
            lexeme: "", range: range, line: anchor.line, column: anchor.column, isEndOfInput: false), at: index)
        let result = try recoveryParser.parse(stream: PascalTokenStream(source: stream.source, tokens: repaired))
        guard result.isSuccessful else { return nil }

        let insertion = String.Index(utf16Offset: range.location, in: stream.source)
        let diagnostic = Parser.ParseDiagnostic(severity: .warning, reason: .missingToken,
            message: "Inserted missing \(bracket.description).", range: insertion..<insertion,
            expected: [bracket], tokenIndex: index, source: stream.source)
        return .init(status: .recovered, parseResult: result, diagnostics: [diagnostic],
            recoveryEdits: [edit], exploredStates: 1, reachedSearchLimit: false, sourceMap: sourceMap)
    }

    public func reset() {
        incrementalSession.reset()
    }
}

public struct PascalAnalysis: Sendable, Equatable {
    /// The exact source used to produce the ranges in this analysis.
    public let sourceSnapshot: SourceSnapshot
    public var revision: SourceRevision { sourceSnapshot.revision }
    public let lexing: PascalIncrementalLexResult
    public let parsing: PascalParseResult
    public let semantics: PascalSemanticModel
}

public actor PascalLanguageSession {
    private let parser: PascalParser
    private var tokenizer: PascalIncrementalTokenizer
    private var previousSnapshot: SourceSnapshot?
    private var semanticAnalyzer = PascalIncrementalSemanticAnalyzer()

    public init(languageKit: PascalLanguageKit = .bundled) {
        parser = PascalParser(languageKit: languageKit)
        tokenizer = PascalIncrementalTokenizer(languageKit: languageKit)
    }

    func expectedTerminals(source: String, tokens: [PascalToken],
                           fragments: [EarleySyntaxFragment] = []) throws -> Set<String> {
        try parser.expectedTerminals(source: source, tokens: tokens, fragments: fragments)
    }

    func memberCompletions(source: String, tokens: [PascalToken], dot: Int,
                           fragments: [EarleySyntaxFragment] = []) throws -> [PascalSymbol] {
        try parser.memberCompletions(source: source, tokens: tokens, dot: dot, fragments: fragments)
    }

    public func analyze(
        _ snapshot: SourceSnapshot,
        change: SourceChange? = nil
    ) throws -> PascalAnalysis {
        if let change, !change.after.isByteExactMatch(to: snapshot) {
            throw LanguageProviderError.inconsistentChange
        }
        let validatedChange: SourceChange?
        if let change, let previousSnapshot,
           change.before.isByteExactMatch(to: previousSnapshot) {
            validatedChange = change
        } else {
            validatedChange = nil
        }
        let incrementalRequest = validatedChange != nil
        let lexing = tokenizer.tokenize(snapshot, change: validatedChange)
        let parsing = parser.parse(
            source: snapshot.text,
            lexed: lexing.lexed,
            incrementalRequest: incrementalRequest)
        let semantics = semanticAnalyzer.analyze(
            revision: snapshot.revision, tokens: lexing.lexed.tokens,
            forest: parsing.semanticForest, sourceMap: parsing.semanticSourceMap,
            declarationForest: parsing.declarationForest,
            continuedRecords: !parsing.continuationFragments.isEmpty,
            reusingPrevious: incrementalRequest && lexing.metrics.incremental)
        previousSnapshot = snapshot
        return PascalAnalysis(
            sourceSnapshot: snapshot,
            lexing: lexing,
            parsing: parsing,
            semantics: semantics)
    }

    public func reset() {
        tokenizer.reset()
        parser.reset()
        semanticAnalyzer.reset()
        previousSnapshot = nil
    }
}

struct PascalTokenStream: TokenStream {
    let source: String
    let tokens: [PascalToken]
    private let stream: TypedTokenStream<PascalToken>

    init(source: String, tokens: [PascalToken]) throws {
        self.source = source
        self.tokens = tokens.filter { !$0.isEndOfInput }
        // Pascal rejects lexical failures before invoking the parser, as before.
        guard self.tokens.allSatisfy({ $0.kind != .invalid }) else {
            throw PascalParserAdapterError.invalidTokenStream
        }
        do {
            stream = try TypedTokenStream(source: source, tokens: self.tokens,
                range: { $0.range.lowerBound..<$0.range.upperBound },
                terminal: { Terminal(string: $0.kind.rawValue) })
        } catch {
            throw PascalParserAdapterError.invalidTokenStream
        }
    }

    var count: Int { stream.count }

    func terminal(at position: Int) throws
        -> (terminal: Terminal, range: Range<String.Index>) {
        try stream.terminal(at: position)
    }
}

private enum PascalParserAdapterError: Error {
    case invalidTokenStream
}

private func ecosystemGrammar(_ artifact: PascalGrammarArtifact) -> Grammar {
    artifact.tokenGrammar.runtimeGrammar()
}

/// Recovery preference is Pascal policy; terminal identities come from the
/// grammar. Keeping a second list of token names previously let RPAREN drift
/// away from the grammar's RIGHT_PAREN and silently weakened recovery.
private func pascalRecoveryCandidates(_ artifact: PascalGrammarArtifact) -> [Terminal] {
    [";", ".", "end", "then", "do", "of", ")", "]", ",", ":"].compactMap { spelling in
        artifact.tokenDefinitions.first { definition in
            switch definition.matcher {
            case .literal(let value): return value == spelling
            case .caseInsensitiveLiteral(let value): return value.lowercased() == spelling
            default: return false
            }
        }.map { Terminal(string: $0.name) }
    }
}

private func pascalRecoveryEdit(_ edit: RecoveryEdit) -> PascalRecoveryEdit {
    switch edit {
    case .insert(let terminal, let index):
        .insert(terminal: pascalTerminalName(terminal), atToken: index)
    case .delete(let terminal, let index):
        .delete(terminal: pascalTerminalName(terminal), atToken: index)
    case .skip(let terminals, let index):
        .delete(
            terminal: terminals.map(pascalTerminalName).joined(separator: " "),
            atToken: index)
    }
}

func pascalTerminalName(_ terminal: Terminal) -> String {
    if case .string(let name) = terminal { return name }
    return terminal.description
}

private func pascalDiagnostic(
    _ diagnostic: Parser.ParseDiagnostic,
    source: String,
    tokens: [PascalToken]
) -> PascalDiagnostic {
    let range: SourceRange
    if let explicitRange = diagnostic.utf16Range {
        range = explicitRange
    } else if let index = diagnostic.tokenIndex, tokens.indices.contains(index) {
        range = tokens[index].range
    } else {
        range = SourceRange(location: source.utf16.count, length: 0)
    }
    return PascalDiagnostic(
        severity: .error, message: diagnostic.message, range: range,
        expected: diagnostic.expected.map { PascalTokenKind(rawValue: pascalTerminalName($0)) })
}

private func parserEvidence(
    incrementalRequest: Bool,
    rebuilt: Int
) -> IncrementalExecutionEvidence {
    if incrementalRequest {
        return .init(
            strategy: .fallback,
            fallback: .init(
                code: "pascal.earley.cleanFallback",
                detail: "The live parse could not accept the input; diagnostics and generalized recovery used a clean search."),
            measurements: [.init(
                dimension: .chartColumns,
                reused: 0,
                rebuilt: rebuilt,
                strategy: "full-chart")])
    }
    return .init(
        strategy: .full,
        measurements: [.init(
            dimension: .chartColumns,
            reused: 0,
            rebuilt: rebuilt,
            strategy: "full-chart")])
}
