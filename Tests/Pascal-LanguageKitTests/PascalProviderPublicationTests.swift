import IncrementalParsing
import LanguageTooling
import Testing
@testable import PascalLanguage

@Test func supersededPascalAnalysisCannotOverwriteNewerPublication() async throws {
    let gate = AnalysisGate()
    let kit = PascalLanguageKit.bundled
    let backend = PascalLanguageSession(languageKit: kit)
    let uri = "file:///Demo.pas"
    let provider = PascalProviderSession(languageKit: kit, documentURI: uri, session: backend) { snapshot, change in
        let analysis = try await backend.analyze(snapshot, change: change)
        if snapshot.revision == .init(1) { await gate.pause() }
        return analysis
    }
    let old = SourceSnapshot(text: "program Demo; var x: integer; begin x := 1 end.", revision: .init(1))
    let new = SourceSnapshot(text: "program Demo;\nvar total: integer; begin total := 2 end.", revision: .init(2))
    let pending = Task { try await provider.analyze(old, change: nil) }
    await gate.waitUntilPaused()
    do {
        let published = try await provider.analyze(new, change: nil)
        #expect(published.revision == new.revision)
        let beforeRelease = try await provider.inspectSyntax()
        #expect(beforeRelease?.revision == new.revision)
    } catch {
        await gate.resume()
        _ = await pending.result
        throw error
    }
    await gate.resume()
    await #expect(throws: CancellationError.self) { try await pending.value }

    let fresh = PascalProviderSession(documentURI: uri)
    _ = try await fresh.analyze(new, change: nil)
    let use = ToolingPosition(line: 1, character: 26)
    let target = try await provider.definition(at: use)
    #expect(target?.range.start == .init(line: 1, character: 4))
    #expect(target == (try await fresh.definition(at: use)))
    #expect(try await provider.semanticTokens() == fresh.semanticTokens())
    #expect(try await provider.inspectSyntax()?.revision == new.revision)
}

private actor AnalysisGate {
    private var paused: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?

    func pause() async {
        await withCheckedContinuation { continuation in
            paused = continuation
            observer?.resume()
            observer = nil
        }
    }

    func waitUntilPaused() async {
        if paused != nil { return }
        await withCheckedContinuation { observer = $0 }
    }

    func resume() {
        paused?.resume()
        paused = nil
    }
}
