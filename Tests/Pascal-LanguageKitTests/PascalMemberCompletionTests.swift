import Foundation
import IncrementalParsing
import LanguageTooling
@testable import PascalLanguage
import Testing

struct PascalMemberCompletionTests {
    private let declarations = """
    program Members;
    type TItem = record Value: integer; Next: ^TItem end;
         TOther = record Wrong: integer end;
         TAlias = TItem; PItem = ^TAlias;
         TItems = array[1..2] of TAlias;
         TGrid = array[1..2,1..2] of TAlias;
    var item: TItem; other: TOther; node: PItem; items: TItems;
        grid: TGrid; i,j,Value: integer;
    """

    @Test(arguments: ["item.", "item.Va", "items[i].", "node^.",
        "grid[i,j].", "grid[i][j].", "item.Next^."])
    func unfinishedSelectorsUseOnlyTheirReceiver(access: String) async throws {
        let source = declarations + "\nbegin " + access
        let items = try await complete(source)
        #expect(items.map(\.label) == ["Next", "Value"])
        #expect(items.allSatisfy { $0.kind == .field })
    }

    @Test(arguments: ["missing.", "items.", "node.", "item^.",
        "grid[i].", "items[i,j].", "Value."])
    func invalidReceiversNeverFallBackToGlobals(access: String) async throws {
        #expect(try await complete(declarations + "\nbegin " + access).isEmpty)
    }

    @Test(arguments: ["node^.Children[i,j+]^. ", "node^.Children[i][j+]^. ",
                      "node^.Children[i,]^. ", "node^.Children[i][]^. "])
    func unfinishedIndexOperandPreservesMemberCompletion(access: String) async throws {
        let source = """
        program M;
        type Leaf = record Value: integer end;
             Parent = record Children: array[1..2,1..2] of ^Leaf end;
        var node: ^Parent; i,j: integer;
        begin \(access)
        """
        #expect(try await complete(source).map(\.label) == ["Value"])
    }

    @Test(arguments: ["node^.Children[i,j^.", "node^.Children[i][j^.",
                      "node^.Children[i,j^.p", "node^.Children[i][j^.Part.",
                      "node^.Children[i,j+^.", "node^.Children[i][j+^.",
                      "node^.Children[i,^.", "node^.Children[i][^.Part.",
                      "node^.Children[i+,j^.", "node^.Children[i+][j^.",
                      "node^.Children[i+,j^.Part.", "node^.Children[i+][j^.Part.",
                      "node^.Children[i+,j+^.", "node^.Children[i+][j+^.",
                      "node^.Children[i+,j+^.Part.", "node^.Children[i+][j+^.Part."])
    func missingIndexBracketPreservesChainedCompletion(access: String) async throws {
        let source = """
        program M;
        type Detail = record Value: integer end;
             Leaf = record Part: Detail end;
             Parent = record Children: array[1..2,1..2] of ^Leaf end;
        var node: ^Parent; i,j: integer;
        begin \(access)
        """
        let expected = access.hasSuffix(".Part.") ? "Value" : "Part"
        #expect(try await complete(source).map(\.label) == [expected])
    }

    @Test func completeDocumentAndMidIdentifierCaretUseTheSamePolicy() async throws {
        let source = declarations + "\nbegin item.Value := other.Wrong end."
        let offset = (source as NSString).range(of: "item.Value").location + "item.Va".count
        #expect(try await complete(source, offset: offset).map(\.label) == ["Next", "Value"])
    }

    @Test func parametersAndShadowedTypesResolveAtTheirDeclarations() async throws {
        let source = declarations + """
        
        procedure Use(p: PItem);
        type TItem = record Local: integer end;
        begin p^.
        """
        #expect(try await complete(source).map(\.label) == ["Next", "Value"])
    }

    @Test func noMemberContextKeepsOrdinaryCompletion() async throws {
        let items = try await complete(declarations + "\nbegin ")
        #expect(items.contains { $0.label == "item" })
        #expect(items.contains { $0.kind == .keyword })
    }

    @Test func unicodeAndCommentsDoNotBecomeReceiverSyntax() async throws {
        let source = declarations + "\n{ 😀 } begin items[i] { comment } . { gap } Va"
        #expect(try await complete(source).map(\.label) == ["Next", "Value"])
    }

    @Test(arguments: ["item.", "item.Va"])
    func unfinishedDocumentNeedsNoRecoveryWitness(access: String) async throws {
        let source = "program M; type R = record Value: integer end; var item: R; begin " + access
        let session = PascalProviderSession()
        _ = try await session.analyze(.init(text: source, revision: .init(1)), change: nil)
        let items = try await session.completions(at: SourceLineMap(source).position(of: source.utf16.count))
        #expect(items.map(\.label) == ["Value"])
    }

    @Test func changingATypeAndRelocatingSourceMatchFreshCompletion() async throws {
        let source = "program M; type L = record Left: integer end; R = record Right: integer end; "
            + "A = array[1..2] of L; var items: A; begin items[1].Left := 1 end."
        let session = PascalProviderSession()
        var snapshot = SourceSnapshot(text: source, revision: .init(1))
        _ = try await session.analyze(snapshot, change: nil)
        var position = SourceLineMap(source).position(of: (source as NSString).range(of: ".Left").location + 1)
        #expect(try await session.completions(at: position).map(\.label) == ["Left"])
        for edit in [
            SourceEdit(baseRevision: .init(1), range: .init(location: (source as NSString).range(of: "of L").location + 3, length: 1), replacement: "R"),
            SourceEdit(baseRevision: .init(2), range: .init(location: 0, length: 0), replacement: "{😀}\n")
        ] {
            let change = try edit.applying(to: snapshot)
            snapshot = change.after
            _ = try await session.analyze(snapshot, change: change)
            position = SourceLineMap(snapshot.text).position(of: (snapshot.text as NSString).range(of: ".Left").location + 1)
            let incremental = try await session.completions(at: position)
            let fresh = PascalProviderSession()
            _ = try await fresh.analyze(snapshot, change: nil)
            #expect(incremental == (try await fresh.completions(at: position)))
            #expect(incremental.map(\.label) == ["Right"])
        }
    }

    @Test func lexicalErrorsBeforeTheReceiverPreventGuessedMembers() async throws {
        let source = "program M; type R = record Value: integer end; var item: R; begin @ item."
        #expect(try await complete(source).isEmpty)
    }

    private func complete(_ source: String, offset: Int? = nil) async throws -> [ToolingCompletionItem] {
        let session = PascalProviderSession()
        // Close the unrelated suffix to avoid making every type-policy case
        // run the bounded whole-document recovery search. Separate cases above
        // exercise genuinely unfinished documents through the same provider.
        let closed = source.hasSuffix("end.") ? source
            : source + (source.hasSuffix(".") || source.hasSuffix(" ") ? "Placeholder" : "") + " := 1 end."
        _ = try await session.analyze(.init(text: closed, revision: .init(1)), change: nil)
        return try await session.completions(at: SourceLineMap(source).position(of: offset ?? (source as NSString).length))
    }
}
