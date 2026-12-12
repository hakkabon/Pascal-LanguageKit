import Foundation
import IncrementalParsing
import LanguageTooling
@testable import PascalLanguage
import Testing

@Suite("Pascal record navigation")
struct PascalRecordNavigationTests {
    @Test func fieldsUseTheReceiversTypeAndSharedQueries() async throws {
        let source = """
        program Records;
        type Left = record Value, Other: integer end;
             Right = record Value: integer end;
        var a: Left; b: Right; Value: integer;
        begin a.vALue := b.Value; Value := a.Other end.
        """
        let snapshot = SourceSnapshot(text: source, revision: .init(1))
        let model = try await PascalLanguageSession().analyze(snapshot)
        #expect(model.parsing.accepted)
        #expect(model.semantics.symbols.filter { $0.kind == .field }.map(\.name) == ["Value", "Other", "Value"])
        let session = PascalProviderSession(documentURI: "file:///records.pas")
        let analysis = try await session.analyze(snapshot, change: nil)
        let map = SourceLineMap(source)
        let firstField = offset("Value, Other", in: source)
        let secondField = offset("Value: integer", in: source)
        let leftUse = offset("a.vALue", in: source) + 2
        let rightUse = offset("b.Value", in: source) + 2
        #expect(try await session.definition(at: map.position(of: leftUse)) ==
            .init(uri: "file:///records.pas", range: map.toolingRange(.init(location: firstField, length: 5))))
        #expect(try await session.definition(at: map.position(of: rightUse))?.range.start == map.position(of: secondField))
        #expect(try await session.hover(at: map.position(of: leftUse))?.contents == "field Value")
        #expect(try await session.references(at: map.position(of: leftUse)).count == 2)
        #expect(model.semantics.references.first { $0.range.location == leftUse }?.role == .write)
        #expect(model.semantics.references.first { $0.range.location == rightUse }?.role == .read)
        #expect(analysis.tokens.first { $0.range.location == leftUse }?.classification == "field")
        #expect(analysis.tokens.first { $0.range.location == firstField }?.modifiers == ["declaration"])
        let completion = try await session.completions(at: map.position(of: leftUse))
        #expect(completion.map(\.label) == ["Other", "Value"])
        let lexical = try await session.completions(at: map.position(of: offset("Value := a.Other", in: source)))
        #expect(!lexical.contains { $0.label == "Other" }) // Members do not leak into lexical scope.
        let encoded = try await session.semanticTokens()
        let fieldType = try #require(ToolingSemanticTokenType.allCases.firstIndex(of: .field))
        #expect(stride(from: 3, to: encoded.data.count, by: 5).filter { encoded.data[$0] == fieldType }.count == 6)
    }

    @Test func aliasesInlineNestedRecordsAndParametersNeedNoNewParser() async throws {
        let source = """
        program Nested;
        type Leaf = record Value: integer end; Alias = Leaf;
        var outer: record Child: Alias; Inline: record Value: integer end end;
        procedure Use(var a,b: Alias);
        begin a.Value := b.Value end;
        begin outer.Child.Value := outer.Inline.Value end.
        """
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        let index = result.semantics.toolingIndex
        let leaf = offset("Value: integer", in: source)
        let inline = offset("Value: integer", in: source, backwards: true)
        for needle in ["a.Value", "b.Value", "Child.Value"] {
            let use = offset(needle, in: source) + needle.utf16.count - 5
            #expect(index.symbol(at: use)?.declarationRange.location == leaf)
        }
        #expect(index.symbol(at: offset("Inline.Value", in: source) + 7)?.declarationRange.location == inline)
    }

    @Test func localTypeShadowingUsesDeclarationSiteNotUseSite() async throws {
        let source = """
        program Shadow;
        type Item = record Value: integer end; Alias = Item;
        var global: Alias;
        procedure P;
        type Item = record Value: integer end;
        var local: Item;
        begin global.Value := local.Value end;
        begin end.
        """
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        let index = result.semantics.toolingIndex
        #expect(index.symbol(at: offset("global.Value", in: source) + 7)?.declarationRange.location == offset("Value: integer", in: source))
        #expect(index.symbol(at: offset("local.Value", in: source) + 6)?.declarationRange.location == offset("Value: integer", in: source, backwards: true))
    }

    @Test(arguments: [
        "type R = record Known: integer end; var x: R; Missing: integer; begin x.Missing := 1 end.",
        "type A = B; B = A; var x: A; Value: integer; begin x.Value := 1 end.",
        "type R = record Value, Value: integer end; var x: R; begin x.Value := 1 end.",
        "type R = record Value: integer end; var x: array[1..2] of R; begin x^.Value := 1 end.",
        "type R = record Value: integer end; var x: ^R; begin x[1].Value := 1 end."
    ])
    func unresolvedOrUnsupportedSelectorsNeverGuessADeclaration(body: String) async throws {
        let source = "program Unsupported; " + body
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        let field = (source as NSString).range(of: ".", options: .backwards,
            range: NSRange(location: 0, length: source.utf16.count - 1)).location + 1
        #expect(result.semantics.toolingIndex.symbol(at: field) == nil)
    }

    @Test func incrementalTypeChangeAndUnicodeRelocationMatchFreshAnalysis() async throws {
        let source = "program Edits; type Left = record Value: integer end; Right = record Value: integer end; var x: Left; begin x.Value := 1 end."
        let session = PascalLanguageSession()
        var snapshot = SourceSnapshot(text: source, revision: .init(1))
        let before = try await session.analyze(snapshot)
        let old = try #require(before.semantics.toolingIndex.symbol(at: offset("x.Value", in: source) + 2))
        for edit in [SourceEdit(baseRevision: .init(1), range: .init(location: offset("x: Left", in: source) + 3, length: 4), replacement: "Right"),
                     SourceEdit(baseRevision: .init(2), range: .init(location: 0, length: 0), replacement: "{😀 notes}\n")] {
            let change = try edit.applying(to: snapshot)
            snapshot = change.after
            let incremental = try await session.analyze(snapshot, change: change)
            let fresh = try await PascalLanguageSession().analyze(snapshot)
            #expect(incremental.parsing.accepted)
            let use = offset("x.Value", in: snapshot.text) + 2
            let target = try #require(incremental.semantics.toolingIndex.symbol(at: use))
            #expect(target.id != old.id)
            #expect(target.declarationRange.location == offset("Value: integer", in: snapshot.text, backwards: true))
            for reference in incremental.semantics.references {
                #expect(incremental.semantics.toolingIndex.symbol(at: reference.range.location)?.declarationRange ==
                    fresh.semantics.toolingIndex.symbol(at: reference.range.location)?.declarationRange)
            }
            #expect(incremental.semantics.semanticTokens == fresh.semantics.semanticTokens)
        }
    }

    @Test func recoveredInputKeepsMappedBindingsButRenamedFieldsDoNotKeepStaleTargets() async throws {
        let source = "program Broken; type R = record Value: integer end; var x: R; begin x.Value := 1 end."
        let session = PascalProviderSession()
        let before = SourceSnapshot(text: source, revision: .init(1))
        _ = try await session.analyze(before, change: nil)
        let use = offset("x.Value", in: source) + 2
        #expect(try await session.definition(at: SourceLineMap(source).position(of: use)) != nil)
        let change = try SourceEdit(baseRevision: before.revision,
            range: .init(location: source.utf16.count - 1, length: 1), replacement: "").applying(to: before)
        let analysis = try await session.analyze(change.after, change: change)
        #expect(!analysis.diagnostics.isEmpty)
        #expect(try await session.definition(at: SourceLineMap(change.after.text).position(of: use)) != nil)
        let rename = try SourceEdit(baseRevision: change.after.revision,
            range: .init(location: offset("Value: integer", in: source), length: 5),
            replacement: "Other").applying(to: change.after)
        _ = try await session.analyze(rename.after, change: rename)
        #expect(try await session.definition(at: SourceLineMap(rename.after.text).position(of: use)) == nil)
    }

    @Test func fieldSyntaxCanChangeInTheGrammarWithoutChangingProjectionCode() async throws {
        // An isolated dialect exercise: only the record-section separator
        // changes. A token-pattern parser would need another syntax branch.
        let original = PascalLanguageKit.bundled.artifact.source
        let rule = "record_section      = field_names COLON type ;"
        #expect(original.contains(rule))
        let kit = try PascalLanguageKit.compile(source: original.replacingOccurrences(
            of: rule, with: "record_section      = field_names EQUAL type ;"), revision: 2)
        let source = "program Dialect; type R = record Value = integer end; var x: R; begin x.Value := 1 end."
        let session = PascalProviderSession(languageKit: kit)
        let analysis = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        #expect(analysis.diagnostics.isEmpty)
        let map = SourceLineMap(source)
        let definition = try await session.definition(at: map.position(of: offset("x.Value", in: source) + 2))
        #expect(definition?.range.start == map.position(of: offset("Value =", in: source)))
    }

    @Test func variantArmsAreExcludedWithoutHidingFixedFields() async throws {
        let source = "program Variants; type R = record Fixed: integer; case Tag: integer of 1: (Value: integer) end; var x: R; begin x.Fixed := x.Value end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        let index = result.semantics.toolingIndex
        #expect(index.symbol(at: offset("x.Fixed", in: source) + 2)?.declarationRange.location == offset("Fixed:", in: source))
        #expect(index.symbol(at: offset("x.Value", in: source) + 2) == nil)
    }

    private func offset(_ needle: String, in source: String, backwards: Bool = false) -> Int {
        (source as NSString).range(of: needle, options: backwards ? .backwards : []).location
    }
}
