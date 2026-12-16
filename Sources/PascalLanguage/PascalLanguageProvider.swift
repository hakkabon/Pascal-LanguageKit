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
    private var currentText: String?
    private var currentAnalysis: PascalAnalysis?
    private var currentInspection: ParseSyntaxInspection?
    private let documentURI: String

    public init(languageKit: PascalLanguageKit = .bundled,
                documentURI: String = "language-document://pascal") {
        self.languageKit = languageKit
        session = PascalLanguageSession(languageKit: languageKit)
        self.documentURI = documentURI
    }

    public func analyze(
        _ snapshot: SourceSnapshot,
        change: SourceChange?
    ) async throws -> LanguageProviderAnalysis {
        let analysis = try await session.analyze(snapshot, change: change)
        currentText = snapshot.text
        currentAnalysis = analysis
        currentInspection = nil
        let recovery = PascalRecoveryProjection(analysis.parsing, source: snapshot.text,
                                                languageKit: languageKit)
        return LanguageProviderAnalysis(
            languageID: "pascal",
            revision: snapshot.revision,
            artifact: languageKit.artifact.incrementalIdentity,
            tokens: providerTokens(
                analysis.lexing.lexed.elements,
                semantics: analysis.semantics),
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

    /// Inspect the same analysis used by diagnostics and bindings. Projection
    /// is lazy and cached per revision; there is no inspector-specific parse.
    public func inspectSyntax() throws -> ParseSyntaxInspection? {
        guard let analysis = currentAnalysis, let source = currentText else {
            throw LanguageToolingError.documentNotAnalyzed
        }
        if let currentInspection { return currentInspection }
        let parse = analysis.parsing
        guard let forest = parse.semanticForest ?? parse.declarationForest else { return nil }
        let tokens = analysis.lexing.lexed.tokens.filter { !$0.isEndOfInput }
        let map = try parse.semanticSourceMap ?? ParseRecoverySourceMap(
            originalTokenRanges: tokens.map(\.range),
            endOfInputOffset: source.utf16.count)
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
        guard let currentText else { throw LanguageToolingError.documentNotAnalyzed }
        guard SourceLineMap(currentText).offset(of: position) != nil else {
            throw LanguageToolingError.invalidPosition(position)
        }
        let (_, analysis, offset) = try toolingContext(at: position)
        // This is only caret context detection. Native grammar extents resolve
        // the receiver; an unknown receiver must never fall back to globals.
        var before = analysis.lexing.lexed.tokens.filter { !$0.isEndOfInput && $0.range.location < offset }
        let keywordNames = Set(languageKit.artifact.tokenDefinitions.filter { $0.role == .keyword }.map(\.name))
        if let last = before.last, offset <= last.range.upperBound,
           last.kind.rawValue == "IDENTIFIER" || keywordNames.contains(last.kind.rawValue) {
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
            return try await session.memberCompletions(source: currentText,
                tokens: analysis.lexing.lexed.tokens, dot: dot.range.location,
                fragments: analysis.parsing.continuationFragments).map {
                    ToolingCompletionItem(label: $0.name, kind: .field,
                        detail: "Pascal record field", insertText: $0.name)
                }.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        }
        // Grammar reachability filters syntax; the existing semantic index
        // still owns scope and visibility. Do not maintain a Pascal keyword
        // table or infer syntax from neighboring token names in this adapter.
        guard !analysis.lexing.lexed.diagnostics.contains(where: { $0.range.location < offset }) else { return [] }
        let expected = try await session.expectedTerminals(source: currentText, tokens: before,
            fragments: analysis.parsing.continuationFragments)
        let keywords = languageKit.artifact.tokenDefinitions
            .filter { $0.role == .keyword && expected.contains($0.name) }
            .map {
                let spelling: String
                switch $0.matcher {
                case .literal(let value), .caseInsensitiveLiteral(let value):
                    spelling = value
                default:
                    spelling = $0.name.lowercased()
                }
                return ToolingCompletionItem(
                    label: spelling,
                    kind: .keyword,
                    detail: "Pascal keyword",
                    insertText: spelling)
            }
            .toolingUniquedByID()
        let symbols = (expected.contains("IDENTIFIER")
            ? analysis.semantics.toolingIndex.visibleSymbols(at: offset) : []).map {
            ToolingCompletionItem(
                label: $0.name, kind: completionKind($0.kind),
                detail: $0.detail ?? $0.kind.rawValue,
                insertText: $0.name)
        }
        return (keywords + symbols).toolingUniquedByID().sorted {
            $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending
        }
    }

    public func definition(at position: ToolingPosition) async throws
        -> ToolingLocation? {
        let (text, analysis, offset) = try toolingContext(at: position)
        guard let symbol = analysis.semantics.toolingIndex.symbol(at: offset) else {
            return nil
        }
        return .init(
            uri: documentURI,
            range: SourceLineMap(text).toolingRange(symbol.declarationRange))
    }

    public func hover(at position: ToolingPosition) async throws -> ToolingHover? {
        let (text, analysis, offset) = try toolingContext(at: position)
        guard let symbol = analysis.semantics.toolingIndex.symbol(at: offset) else {
            return nil
        }
        return .init(
            contents: symbol.detail ?? "\(symbol.kind.rawValue) \(symbol.name)",
            range: SourceLineMap(text).toolingRange(symbol.declarationRange))
    }

    public func references(at position: ToolingPosition) async throws
        -> [ToolingLocation] {
        let (text, analysis, offset) = try toolingContext(at: position)
        let index = analysis.semantics.toolingIndex
        guard let symbol = index.symbol(at: offset) else { return [] }
        let map = SourceLineMap(text)
        return index.references(to: symbol.id).map {
            .init(uri: documentURI, range: map.toolingRange($0))
        }
    }

    public func semanticTokens() async throws -> ToolingSemanticTokensResult {
        guard let currentText, let currentAnalysis else {
            throw LanguageToolingError.documentNotAnalyzed
        }
        // Use one classification path for both consumer APIs. The shared encoder handles
        // multiline comments/strings, CRLF and UTF-16 widths; Pascal supplies
        // the same semantic overrides used by editor highlighting.
        return SemanticTokenEncoder.encode(
            providerTokens(currentAnalysis.lexing.lexed.elements, semantics: currentAnalysis.semantics),
            source: currentText,
            resultID: "pascal:\(currentAnalysis.revision.rawValue)")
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

    private func toolingContext(at position: ToolingPosition) throws
        -> (String, PascalAnalysis, Int) {
        guard let text = currentText, let analysis = currentAnalysis else {
            throw LanguageToolingError.documentNotAnalyzed
        }
        guard let offset = SourceLineMap(text).offset(of: position) else {
            throw LanguageToolingError.invalidPosition(position)
        }
        return (text, analysis, offset)
    }

    private func completionKind(_ kind: ToolingSymbolKind)
        -> ToolingCompletionKind {
        switch kind {
        case .constant: .constant
        case .variable, .parameter: .variable
        case .function: .function
        case .type: .type
        case .field: .field
        case .module: .module
        default: .variable
        }
    }
}
