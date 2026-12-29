import Foundation
import IncrementalParsing
import LanguageTooling
import PascalLanguage
import Testing

struct PascalRenameTests {
    @Test func renamesCaseInsensitiveUsesAfterUnicodeComment() async throws {
        let source = "{😀} program Demo; var Count: Integer; begin count := COUNT end."
        let session = PascalProviderSession()
        _ = try await session.analyze(.init(text: source), change: nil)
        let position = SourceLineMap(source).position(of: (source as NSString).range(of: "COUNT").location)
        let target = try await session.prepareRename(at: position)
        #expect(target?.placeholder == "Count")
        let edits = try await session.rename(at: position, to: "total")
        let original = source as NSString
        #expect(edits.map { original.substring(with: NSRange(location: $0.range.location, length: $0.range.length)) }
                == ["Count", "count", "COUNT"])
        #expect(edits.allSatisfy { $0.replacement == "total" })
    }

    @Test func rejectsKeywordAndCaptureByNestedDeclaration() async throws {
        let source = """
        program Demo;
        var outer: Integer;
        procedure Work;
        var inner: Integer;
        begin inner := outer end;
        begin outer := 1 end.
        """
        let session = PascalProviderSession()
        _ = try await session.analyze(.init(text: source), change: nil)
        let position = SourceLineMap(source).position(of: (source as NSString).range(of: "outer").location)
        await #expect(throws: ToolingRenameError.self) { try await session.rename(at: position, to: "BEGIN") }
        await #expect(throws: ToolingRenameError.self) { try await session.rename(at: position, to: "inner") }
    }
}
