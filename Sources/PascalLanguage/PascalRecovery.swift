import Foundation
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
        guard result.recovered, result.recoveryEdits.count == issues.count else {
            edits = []
            return
        }
        // Earley's generalized recovery emits one diagnostic per edit, in
        // script order. Its diagnostic ranges refer to the original source.
        // Script token indices refer to an evolving repaired stream and must
        // not be looked up in the original token array after earlier repairs.
        edits = zip(result.recoveryEdits, issues).compactMap { repair, issue in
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
