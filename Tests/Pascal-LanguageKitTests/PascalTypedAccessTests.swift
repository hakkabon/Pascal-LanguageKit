import Foundation
import IncrementalParsing
import LanguageTooling
@testable import PascalLanguage
import Testing

struct PascalTypedAccessTests {
    @Test func arraysPointersAndMixedChainsUseTheExistingProviderQueries() async throws {
        let source = """
        program Access;
        type TItem = record Value: integer end;
             TAlias = TItem; PItem = ^TAlias;
             TItems = array[1..2] of TAlias;
             TGrid = array[1..2,1..3] of TAlias;
             TNested = array[1..2] of array[1..3] of TAlias;
             TPointers = array[1..2] of PItem; PItems = ^TItems;
        var items: TItems; grid: TGrid; nested: TNested;
            node: PItem; pointers: TPointers; ptrToItems: PItems;
            i,j,Value: integer;
            box: record Items: TItems; Link: PItem end;
        procedure Use(var a: TItems; p: PItem);
        begin a[i].Value := p^.Value end;
        begin
          items[i].Value := node^.Value;
          grid[i,j].Value := grid[i][j].Value;
          nested[i,j].Value := nested[i][j].Value;
          pointers[i]^.Value := ptrToItems^[i].Value;
          box.Items[i].Value := box.Link^.Value;
          Use(items,node)
        end.
        """
        let snapshot = SourceSnapshot(text: source, revision: .init(1))
        let session = PascalProviderSession(documentURI: "file:///access.pas")
        let analysis = try await session.analyze(snapshot, change: nil)
        #expect(analysis.diagnostics.isEmpty)
        let map = SourceLineMap(source)
        let declaration = (source as NSString).range(of: "Value: integer").location
        let uses = occurrences(of: ".Value", in: source).map { $0 + 1 }
        #expect(uses.count == 12)
        for use in uses {
            let definition = try await session.definition(at: map.position(of: use))
            #expect(definition?.uri == "file:///access.pas")
            #expect(definition?.range.start == map.position(of: declaration))
            #expect(try await session.hover(at: map.position(of: use))?.contents == "field Value")
            #expect(analysis.tokens.first { $0.range.location == use }?.classification == "field")
        }
        #expect(try await session.references(at: map.position(of: uses[0])).count == uses.count + 1)
        let model = try await PascalLanguageSession().analyze(snapshot).semantics
        let indexUse = (source as NSString).range(of: "items[i]").location + 6
        #expect(model.toolingIndex.symbol(at: indexUse)?.name == "i")
        #expect(model.toolingIndex.symbol(at: uses[0])?.kind == .field)
    }

    @Test func forwardRecursivePointerTargetsAreLazyAndAliasesUseDeclarationScope() async throws {
        let source = """
        program Links;
        type PNode = ^TNode;
             TNode = record Value: integer; Next: PNode end;
        var head: PNode;
        procedure P;
        type TNode = record Value: integer end;
        var local: ^TNode;
        begin head^.Next^.Value := local^.Value end;
        begin head^.Value := head^.Next^.Next^.Value end.
        """
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        #expect(result.semantics.diagnostics.isEmpty)
        let values = occurrences(of: "Value: integer", in: source)
        for use in occurrences(of: ".Value", in: source) {
            let local = use == (source as NSString).range(of: "local^.Value").location + 6
            #expect(result.semantics.toolingIndex.symbol(at: use + 1)?.declarationRange.location == values[local ? 1 : 0])
        }
    }

    @Test(arguments: [
        "items.Value", "items^.Value", "items[1,2,3].Value", "grid[1].Value",
        "node.Value", "node[1].Value", "node^^.Value", "scalar^.Value",
        "scalar[1].Value", "cycle^.Value"
    ])
    func wrongSelectorKindsOrArityNeverGuessAField(access: String) async throws {
        let source = "program Wrong; type T = record Value: integer end; P = ^T; "
            + "A = array[1..2] of T; G = array[1..2,1..2] of T; C = ^C; "
            + "var items: A; grid: G; node: P; scalar,Value: integer; cycle: C; begin " + access + " := 1 end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        let use = (source as NSString).range(of: access).location + access.utf16.count - 5
        #expect(result.semantics.toolingIndex.symbol(at: use) == nil)
    }

    @Test func changingTheElementTypeRebindsAndMatchesFreshAnalysis() async throws {
        let source = "program Edits; type L = record Value: integer end; R = record Value: integer end; "
            + "A = array[1..2] of L; var items: A; begin items[1].Value := 1 end."
        let session = PascalLanguageSession()
        var snapshot = SourceSnapshot(text: source, revision: .init(1))
        let before = try await session.analyze(snapshot)
        let use = (source as NSString).range(of: ".Value").location + 1
        let old = try #require(before.semantics.toolingIndex.symbol(at: use))
        for edit in [
            SourceEdit(baseRevision: .init(1), range: .init(location: (source as NSString).range(of: "of L").location + 3, length: 1), replacement: "R"),
            SourceEdit(baseRevision: .init(2), range: .init(location: 0, length: 0), replacement: "{😀}\n")
        ] {
            let change = try edit.applying(to: snapshot)
            snapshot = change.after
            let incremental = try await session.analyze(snapshot, change: change)
            let fresh = try await PascalLanguageSession().analyze(snapshot)
            #expect(incremental.parsing.accepted)
            let offset = (snapshot.text as NSString).range(of: ".Value").location + 1
            let target = try #require(incremental.semantics.toolingIndex.symbol(at: offset))
            #expect(target.id != old.id)
            #expect(target.declarationRange.location == occurrences(of: "Value: integer", in: snapshot.text)[1])
            #expect(incremental.semantics.semanticTokens == fresh.semantics.semanticTokens)
            for reference in incremental.semantics.references {
                #expect(incremental.semantics.toolingIndex.symbol(at: reference.range.location)?.declarationRange ==
                    fresh.semantics.toolingIndex.symbol(at: reference.range.location)?.declarationRange)
            }
        }
    }

    @Test(arguments: [false, true])
    func recoveredSelectorsKeepOriginalUTF16Targets(pointer: Bool) async throws {
        let source = pointer
            ? "{😀} program D; type T = record Value: integer end; var node: ^T; begin node^.Value := 1 end"
            : "{😀} program D; type T = record Value: integer end; var items: array[1..2] of T; begin items[1.Value := 1 end."
        let result = try await PascalLanguageSession().analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.recovered)
        let use = (source as NSString).range(of: ".Value").location + 1
        #expect(result.semantics.toolingIndex.symbol(at: use)?.declarationRange.location == (source as NSString).range(of: "Value: integer").location)
    }

    @Test func selectorTerminalNamesCanChangeWithoutProjectionChanges() async throws {
        var grammar = PascalLanguageKit.bundled.artifact.source
        for name in ["LEFT_BRACKET", "RIGHT_BRACKET", "CARET"] {
            grammar = grammar.replacingOccurrences(of: name, with: "ROLE_" + name)
        }
        let kit = try PascalLanguageKit.compile(source: grammar)
        let source = "program D; type T = record Value: integer end; var items: array[1..2] of ^T; begin items[1]^.Value := 1 end."
        let result = try await PascalLanguageSession(languageKit: kit).analyze(.init(text: source, revision: .init(1)))
        #expect(result.parsing.accepted)
        let use = (source as NSString).range(of: ".Value").location + 1
        #expect(result.semantics.toolingIndex.symbol(at: use)?.kind == .field)
    }

    private func occurrences(of needle: String, in source: String) -> [Int] {
        let text = source as NSString
        var locations: [Int] = []
        var start = 0
        while start < text.length {
            let range = text.range(of: needle, range: NSRange(location: start, length: text.length - start))
            guard range.location != NSNotFound else { break }
            locations.append(range.location)
            start = NSMaxRange(range)
        }
        return locations
    }
}
