import Grammar
import IncrementalParsing
import LanguageTooling
import Parser

public struct PascalProvider: LanguageToolingProvider {
    public let descriptor = LanguageProviderDescriptor(
        id: "pascal",
        displayName: "Pascal",
        fileExtensions: ["pas", "p"],
        distribution: .externalLanguageKit,
        capabilities: [
            .syntaxHighlighting, .incrementalAnalysis, .diagnostics, .recovery,
            .semantics,
        ])

    public init() {}

    public func makeToolingSession() -> any LanguageToolingSession {
        PascalProviderSession()
    }

    public func makeToolingSession(
        documentURI: String
    ) -> any LanguageToolingSession {
        PascalProviderSession(documentURI: documentURI)
    }
}
public actor PascalProviderSession: LanguageToolingSession, ParseSyntaxInspectionSession {
    private let languageKit: PascalLanguageKit
    private let session: PascalLanguageSession
    private let analyzeSnapshot: @Sendable (SourceSnapshot, SourceChange?) async throws -> PascalAnalysis
    private let beforeCompletionPublication: (@Sendable () async -> Void)?
    private var generation = 0
    private var current: (analysis: PascalAnalysis, tokens: [LanguageProviderToken])?
    private var currentInspection: ParseSyntaxInspection?
    private let documentURI: String

    public init(languageKit: PascalLanguageKit = .bundled,
                documentURI: String = "language-document://pascal") {
        self.init(languageKit: languageKit, documentURI: documentURI,
                  session: PascalLanguageSession(languageKit: languageKit))
    }

    init(languageKit: PascalLanguageKit, documentURI: String, session: PascalLanguageSession,
         analyzeSnapshot: (@Sendable (SourceSnapshot, SourceChange?) async throws -> PascalAnalysis)? = nil,
         beforeCompletionPublication: (@Sendable () async -> Void)? = nil) {
        self.languageKit = languageKit
        self.session = session
        self.beforeCompletionPublication = beforeCompletionPublication
        self.analyzeSnapshot = analyzeSnapshot ?? { snapshot, change in
            try await session.analyze(snapshot, change: change)
        }
        self.documentURI = documentURI
    }

    public func analyze(
        _ snapshot: SourceSnapshot,
        change: SourceChange?
    ) async throws -> LanguageProviderAnalysis {
        if let change, !change.after.isByteExactMatch(to: snapshot) {
            throw LanguageProviderError.inconsistentChange
        }
        // Actor continuations can resume out of order after analysis completes.
        generation += 1
        let ticket = generation
        current = nil
        currentInspection = nil
        let analysis = try await analyzeSnapshot(snapshot, change)
        guard ticket == generation else { throw CancellationError() }
        guard analysis.sourceSnapshot.isByteExactMatch(to: snapshot) else {
            throw LanguageProviderError.inconsistentChange
        }
        let tokens = providerTokens(analysis.lexing.lexed.elements, semantics: analysis.semantics)
        current = (analysis, tokens)
        let recovery = PascalRecoveryProjection(analysis.parsing, source: analysis.sourceSnapshot.text,
                                                languageKit: languageKit,
                                                lastToken: analysis.lexing.lexed.tokens.last { !$0.isEndOfInput })
        return LanguageProviderAnalysis(
            languageID: "pascal",
            revision: analysis.revision,
            artifact: languageKit.artifact.incrementalIdentity,
            tokens: tokens,
            diagnostics: recovery.diagnostics + analysis.semantics.diagnostics.map {
                LanguageProviderDiagnostic(severity: .error, message: $0.message, range: $0.range)
            },
            recoveryEdits: recovery.edits,
            operations: [
                .init(operation: "lexing", evidence: analysis.lexing.evidence),
                .init(operation: "parsing", evidence: analysis.parsing.metrics.evidence),
                .init(operation: "semantics", evidence: analysis.semantics.reuseMetrics.evidence),
            ])
    }

    /// Related routine headers keyed by the diagnostic IDs from this revision.
    public func diagnosticFirstRoutines(revision: SourceRevision) -> [String: SourceRange] {
        guard let analysis = current?.analysis, analysis.revision == revision else { return [:] }
        return Dictionary(uniqueKeysWithValues: analysis.parsing.diagnosticFirstRoutines.map { index, range in
            ("pascal.syntax.\(index)", range)
        })
    }

    /// Inspect the same analysis used by diagnostics and bindings. Projection
    /// is lazy and cached per revision; there is no inspector-specific parse.
    public func inspectSyntax() throws -> ParseSyntaxInspection? {
        guard let analysis = current?.analysis else {
            throw LanguageToolingError.documentNotAnalyzed
        }
        if let currentInspection { return currentInspection }
        let parse = analysis.parsing
        guard let forest = parse.semanticForest ?? parse.declarationForest else { return nil }
        let tokens = analysis.lexing.lexed.tokens.filter { !$0.isEndOfInput }
        let map = try parse.semanticSourceMap ?? ParseRecoverySourceMap(
            originalTokenRanges: tokens.map(\.range),
            endOfInputOffset: analysis.sourceSnapshot.utf16Count)
        let view = ParseSyntaxInspection(forest: forest, sourceMap: map, revision: analysis.revision,
            coverage: parse.accepted ? .complete : parse.recovered ? .recovered : .partial,
            transparentNonterminals: languageKit.artifact.generatedNonterminals,
            tokenText: { tokens.indices.contains($0) ? tokens[$0].lexeme : nil })
        currentInspection = view
        return view
    }

    public func completions(
        at position: ToolingPosition
    ) async throws -> [ToolingCompletionItem] {
        guard let analysis = current?.analysis else {
            throw LanguageToolingError.documentNotAnalyzed
        }
        let ticket = generation
        let source = analysis.sourceSnapshot.text
        guard let offset = SourceLineMap(source).offset(of: position) else {
            throw LanguageToolingError.invalidPosition(position)
        }
        // This is only caret context detection. Native grammar extents resolve
        // the receiver; an unknown receiver must never fall back to globals.
        var before = analysis.lexing.lexed.tokens.filter { !$0.isEndOfInput && $0.range.location < offset }
        if let last = before.last, offset <= last.range.upperBound,
           last.kind.rawValue == "IDENTIFIER" || languageKit.artifact.definition(named: last.kind.rawValue)?.role == .keyword {
            before.removeLast()
        }
        // Comments, strings and lexical failures are not code completion sites.
        // Whitespace trivia remains a valid boundary between grammar tokens.
        if analysis.lexing.lexed.elements.contains(where: { element in
            guard element.range.location < offset, offset < element.range.upperBound else { return false }
            switch element.kind {
            case .trivia: return !element.lexeme.allSatisfy(\.isWhitespace)
            case .token(let kind): return kind.rawValue == "STRING_LITERAL"
            case .invalid: return true
            }
        }) { return [] }
        if let dot = before.last, dot.kind.rawValue == "PERIOD",
           before.dropLast().last?.kind.rawValue != "END" {
            guard !analysis.lexing.lexed.diagnostics.contains(where: { $0.range.location <= dot.range.location }) else { return [] }
            let members = try await session.memberCompletions(source: source,
                tokens: analysis.lexing.lexed.tokens, dot: dot.range.location,
                fragments: analysis.parsing.continuationFragments)
            if let beforeCompletionPublication { await beforeCompletionPublication() }
            guard ticket == generation else { throw CancellationError() }
            return members.map {
                    ToolingCompletionItem(label: $0.name, kind: .field,
                        detail: "Pascal record field", insertText: $0.name)
                }.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        }
        // Grammar reachability filters syntax; the existing semantic index
        // still owns scope and visibility. Do not maintain a Pascal keyword
        // table or infer syntax from neighboring token names in this adapter.
        guard !analysis.lexing.lexed.diagnostics.contains(where: { $0.range.location < offset }) else { return [] }
        let expected = try await session.expectedTerminals(source: source, tokens: before,
            fragments: analysis.parsing.continuationFragments)
        if let beforeCompletionPublication { await beforeCompletionPublication() }
        guard ticket == generation else { throw CancellationError() }
        let keywords = languageKit.artifact.tokenDefinitions
            .filter { $0.role == .keyword && expected.contains($0.name) }
            .map {
                let spelling = $0.matcher.authoredSpelling ?? $0.name.lowercased()
                return OrdinaryCompletions.keyword(spelling, detail: "Pascal keyword")
            }
        let symbols = expected.contains("IDENTIFIER")
            ? analysis.semantics.toolingIndex.visibleSymbols(at: offset) : []
        return OrdinaryCompletions.finalize(keywords + symbols.map(OrdinaryCompletions.symbol))
    }

    public func definition(at position: ToolingPosition) async throws -> ToolingLocation? {
        try documentQueries().definition(at: position)
    }

    public func hover(at position: ToolingPosition) async throws -> ToolingHover? {
        try documentQueries().hover(at: position, preferReferenceRange: false)
    }

    public func references(at position: ToolingPosition) async throws -> [ToolingLocation] {
        try documentQueries().references(at: position)
    }

    public func prepareRename(at position: ToolingPosition) async throws -> ToolingRenameTarget? {
        let (analysis, map, offset) = try renameContext(at: position)
        let index = analysis.semantics.toolingIndex
        guard let symbol = index.symbol(at: offset) else { return nil }
        let range = index.reference(at: offset)?.range ?? symbol.declarationRange
        return .init(range: map.toolingRange(range), placeholder: symbol.name)
    }

    public func rename(at position: ToolingPosition, to newName: String) async throws -> [ToolingTextEdit] {
        let (analysis, _, offset) = try renameContext(at: position)
        let ticket = generation
        let edits = try await PascalSemanticRename.edits(
            analysis: analysis, offset: offset, newName: newName, languageKit: languageKit)
        guard ticket == generation else { throw CancellationError() }
        return edits
    }

    private func renameContext(at position: ToolingPosition) throws -> (PascalAnalysis, SourceLineMap, Int) {
        guard let analysis = current?.analysis else {
            throw LanguageToolingError.documentNotAnalyzed
        }
        let map = SourceLineMap(analysis.sourceSnapshot.text)
        guard let offset = map.offset(of: position) else {
            throw LanguageToolingError.invalidPosition(position)
        }
        return (analysis, map, offset)
    }

    private func documentQueries() throws -> DocumentSemanticQueries {
        guard let analysis = current?.analysis else {
            throw LanguageToolingError.documentNotAnalyzed
        }
        return DocumentSemanticQueries(index: analysis.semantics.toolingIndex,
                                       source: analysis.sourceSnapshot.text, uri: documentURI)
    }

    public func semanticTokens() async throws -> ToolingSemanticTokensResult {
        guard let current else {
            throw LanguageToolingError.documentNotAnalyzed
        }
        let analysis = current.analysis
        // Use one classification path for both consumer APIs. The shared encoder handles
        // multiline comments/strings, CRLF and UTF-16 widths; Pascal supplies
        // the same semantic overrides used by editor highlighting.
        return SemanticTokenEncoder.encode(
            current.tokens,
            source: analysis.sourceSnapshot.text,
            resultID: "pascal:\(analysis.revision.rawValue)")
    }

    private func providerTokens(
        _ elements: [PascalLexicalElement],
        semantics: PascalSemanticModel
    ) -> [LanguageProviderToken] {
        let semanticByRange = Dictionary(uniqueKeysWithValues:
            semantics.semanticTokens.map { ($0.range, $0) })
        return elements.compactMap { element -> LanguageProviderToken? in
            let classification: String
            switch element.kind {
            case .invalid:
                classification = "invalid"
            case .trivia(let name):
                guard name != "WHITESPACE" else { return nil }
                classification = "comment"
            case .token(let kind):
                let range = element.range
                if let semantic = semanticByRange[range] {
                    return LanguageProviderToken(
                        range: range,
                        classification: semantic.kind.toolingKind.rawValue,
                        modifiers: semantic.isDeclaration ? ["declaration"] : [])
                }
                guard let definition = languageKit.artifact.definition(
                    named: kind.rawValue) else { return nil }
                switch definition.role {
                case .keyword: classification = "keyword"
                case .symbol: classification = "operator"
                case .trivia: classification = "comment"
                case .token:
                    switch kind.rawValue {
                    case "IDENTIFIER": classification = "identifier"
                    case "STRING_LITERAL": classification = "string"
                    case "UNSIGNED_INTEGER", "UNSIGNED_REAL": classification = "number"
                    default: classification = "token"
                    }
                }
            }
            return LanguageProviderToken(
                range: element.range,
                classification: classification)
        }
    }

}
