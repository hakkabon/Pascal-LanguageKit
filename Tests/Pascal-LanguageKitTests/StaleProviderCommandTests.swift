import IncrementalParsing
import LanguageTooling
import Testing
@testable import PascalLanguage

@Test(arguments: [false, true])
func interveningEditCancelsPascalCompletion(member: Bool) async throws {
    let gate = AnalysisGate()
    let provider = PascalProviderSession(languageKit: .bundled, documentURI: "file:///Demo.pas",
        session: PascalLanguageSession(), beforeCompletionPublication: { await gate.pause() })
    let source = member
        ? "program Demo; type T = record Value: integer end; var item: T; begin item."
        : "program Demo; begin "
    let offset = source.utf16.count
    let snapshot = IncrementalParsing.SourceSnapshot(text: source, revision: .init(1))
    let prefix = "{😀} "
    let change = try SourceEdit(baseRevision: snapshot.revision, range: .zero,
                                replacement: prefix).applying(to: snapshot)
    _ = try await provider.analyze(snapshot, change: nil)
    let position = SourceLineMap(source).position(of: offset)
    let pending = Task { try await provider.completions(at: position) }
    await gate.waitUntilPaused()
    do {
        _ = try await provider.analyze(change.after, change: change)
    } catch {
        await gate.resume()
        _ = await pending.result
        throw error
    }
    await gate.resume()
    await #expect(throws: CancellationError.self) { try await pending.value }

    let positionAfterEdit = SourceLineMap(change.after.text).position(of: offset + prefix.utf16.count)
    let result = try await provider.completions(at: positionAfterEdit)
    if member {
        #expect(result.map(\.label) == ["Value"])
    } else {
        #expect(result.contains { $0.label == "if" })
    }
}

private actor AnalysisGate {
    private var used = false
    private var paused: CheckedContinuation<Void, Never>?
    private var observer: CheckedContinuation<Void, Never>?

    func pause() async {
        guard !used else { return }
        used = true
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
