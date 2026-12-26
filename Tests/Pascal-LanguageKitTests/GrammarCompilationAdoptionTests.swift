import Testing
@testable import PascalLanguage

struct GrammarCompilationAdoptionTests {
    @Test func preservesLegacyFingerprintBytes() throws {
        #expect(PascalLanguageKit.bundled.artifact.fingerprint == "282414eb8f9ef51e")
        let source = "(* café 😀 *)\r\nlexical { symbol VALUE = \"x\"; }\r\nStart ::= VALUE;\r\n"
        let kit = try PascalLanguageKit.compile(source: source)
        #expect(kit.artifact.fingerprint == "60ba8a416c4c0116")
        try kit.requireArtifact(kit.artifact.incrementalIdentity)
    }

    @Test func retainsArtifactAndLanguageBindingPolicy() throws {
        let original = PascalLanguageKit.bundled.artifact
        let compiled = try PascalLanguageKit.compile(source: original.source)
        #expect(compiled.artifact == original)
        do {
            _ = try PascalLanguageKit.compile(source: "lexical { token UNUSED = /[a-z]+/; symbol USED = \"x\"; } Start ::= USED;")
            Issue.record("Unused significant tokens must remain a Pascal compilation error")
        } catch let error as PascalLanguageKitError {
            #expect(error == .unusedSignificantTokens(["UNUSED"]))
        }
    }

    @Test func rejectsRecoveredGrammarThroughExistingKitError() {
        #expect(throws: PascalLanguageKitError.self) {
            try PascalLanguageKit.compile(source: "Start ::= ( ;")
        }
    }
}
