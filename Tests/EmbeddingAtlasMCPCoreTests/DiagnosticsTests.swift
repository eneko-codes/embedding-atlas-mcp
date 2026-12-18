import Foundation
import Testing

@testable import EmbeddingAtlasMCPCore

@Suite("Diagnostics")
struct DiagnosticsTests {

    @Test("An enum error is reported by case, never by its payload")
    func enumPayloadStaysOut() {
        let kind = Diagnostics.kind(of: ToolError.viewFailed("row text: private words"))
        #expect(kind == "ToolError.viewFailed")
        #expect(Diagnostics.kind(of: ToolError.noTab) == "ToolError.noTab")
    }

    @Test("A non-enum error is reduced to domain and code, dropping its description")
    func foundationErrorHasNoDescription() {
        let error = NSError(
            domain: "TestDomain", code: 7, userInfo: [NSLocalizedDescriptionKey: "could not read private words"])
        #expect(Diagnostics.kind(of: error) == "TestDomain#7")
    }

    @Test("A tool name that is not a plain identifier cannot reach the log")
    func toolNameIsSanitised() {
        #expect(Diagnostics.toolName("atlas_call") == "atlas_call")
        #expect(Diagnostics.toolName("evil\nfatal forged line") == "invalid")
        #expect(Diagnostics.toolName("") == "invalid")
        #expect(Diagnostics.toolName(String(repeating: "a", count: 65)) == "invalid")
    }

    @Test("Every line names the process that wrote it, so two instances can be told apart")
    func lineCarriesProcessID() {
        let first = Diagnostics.line("info", "started", processID: 4242)
        let second = Diagnostics.line("info", "started", processID: 4243)
        #expect(first.contains("[4242] started\n"))
        #expect(first != second)
    }
}
