import IncrementalParsing
import LanguageTooling

enum PascalSemanticRename {
    static func edits(analysis: PascalAnalysis, offset: Int, newName: String,
                      languageKit: PascalLanguageKit) async throws -> [ToolingTextEdit] {
        let index = analysis.semantics.toolingIndex
        guard let symbol = index.symbol(at: offset) else {
            throw ToolingRenameError("No bound Pascal symbol at this position.")
        }
        guard analysis.parsing.diagnostics.isEmpty, analysis.semantics.diagnostics.isEmpty else {
            throw ToolingRenameError("Resolve Pascal syntax and binding errors before renaming.")
        }
        let lexical = PascalLexer(languageKit: languageKit).tokenize(.init(text: newName))
        let tokens = lexical.tokens.filter { !$0.isEndOfInput }
        guard lexical.diagnostics.isEmpty, tokens.count == 1,
              tokens[0].kind.rawValue == "IDENTIFIER", tokens[0].lexeme == newName else {
            throw ToolingRenameError("Enter a Pascal identifier that is not a reserved word.")
        }

        let edits = index.renameEdits(symbolID: symbol.id, to: newName)
            .sorted { $0.range.location < $1.range.location }
        let baseline = SourceSnapshot(text: analysis.sourceSnapshot.text)
        let change = try SourceEditBatch(baseRevision: baseline.revision,
            replacements: edits.reversed().map { .init(range: $0.range, replacement: $0.replacement) })
            .applying(to: baseline)
        let preview = try await PascalLanguageSession(languageKit: languageKit).analyze(change.after)
        let updated = preview.semantics.toolingIndex
        guard preview.parsing.diagnostics.isEmpty, preview.semantics.diagnostics.isEmpty,
              updated.references.count == index.references.count else {
            throw ToolingRenameError("The new name conflicts with an existing declaration or binding.")
        }

        // Compare mapped declaration locations because a fresh parse assigns new IDs.
        // Check untouched references too: a rename can capture a different symbol's use.
        let updatedReferences = Dictionary(updated.references.map { ($0.range.location, $0) },
                                           uniquingKeysWith: { first, _ in first })
        for reference in index.references {
            guard let previousSymbol = index.symbol(id: reference.symbolID),
                  let mapped = updatedReferences[change.newOffset(forOldOffset: reference.range.location)],
                  let updatedSymbol = updated.symbol(id: mapped.symbolID),
                  updatedSymbol.declarationRange.location ==
                    change.newOffset(forOldOffset: previousSymbol.declarationRange.location) else {
                throw ToolingRenameError("The new name would change an existing Pascal binding.")
            }
        }
        return edits
    }
}
