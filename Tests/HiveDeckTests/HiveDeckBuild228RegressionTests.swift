import Foundation
import Testing
@testable import HiveDeckCore
@testable import HiveDeckMLX
@testable import HiveDeckUI

@Suite("HiveDeck Build 228 Regression Tests")
struct HiveDeckBuild228RegressionTests {
    @Test func pairingRetriesSkipWrongCodesAndTimeouts() {
        #expect(!PairingRetryPolicy.shouldRetry(PairingTextError("Pairing rejected: Invalid 6-digit pairing code"), attempt: 1, elapsed: 0.1))
        #expect(!PairingRetryPolicy.shouldRetry(PairingTextError("Pairing code must be exactly 6 numeric digits."), attempt: 1, elapsed: 0.1))
        #expect(!PairingRetryPolicy.shouldRetry(PairingTextError("Peer handshake timed out."), attempt: 1, elapsed: 0.1))
        #expect(PairingRetryPolicy.shouldRetry(PairingTextError("Connection failed: Connection refused"), attempt: 1, elapsed: 0.2))
        #expect(!PairingRetryPolicy.shouldRetry(PairingTextError("Connection failed: Connection refused"), attempt: 6, elapsed: 0.2))
        #expect(!PairingRetryPolicy.shouldRetry(PairingTextError("Connection failed: Connection refused"), attempt: 2, elapsed: 2.1))
    }

    @Test func contextPickerUsesRecommendedContextIncluding16K() {
        let sixteen = MLXModelDescriptor.curatedCatalog.filter { $0.recommendedContextTokens == 16384 }
        #expect(sixteen.count >= 3)
        let source = try! String(contentsOfFile: "Sources/HiveDeckUI/ModelsAdvisorView.swift", encoding: .utf8)
        #expect(source.contains("vm.advisorContextOverrideTokens ?? vm.selectedModelDescriptor.recommendedContextTokens"))
    }

    @Test func ttftPillDoesNotRepeatLabel() {
        let metrics = ChatTurnMetrics(decodeTokPerSec: 240, prefillTokPerSec: 100, tokensGenerated: 32, prefixCacheHitRate: 0, deviceName: "GPU", ttftMs: 295)
        #expect(HiveDeckChatView.pillTTFT(metrics) == "295 ms")
        #expect(!HiveDeckChatView.pillTTFT(metrics).contains("TTFT"))
    }

    @Test func exclusiveOutputRefusesDanglingSymlinkAndExistingFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("hivedeck-b228-(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let dangling = dir.appendingPathComponent("dangling.json")
        try FileManager.default.createSymbolicLink(atPath: dangling.path, withDestinationPath: dir.appendingPathComponent("missing.json").path)
        #expect(!RealTurnOutputPolicy.canWrite(to: dangling.path))
        #expect(!RealTurnOutputPolicy.writeExclusive(Data("nope".utf8), to: dangling.path))
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("missing.json").path))

        let fresh = dir.appendingPathComponent("fresh.json")
        #expect(RealTurnOutputPolicy.writeExclusive(Data("ok".utf8), to: fresh.path))
        #expect(!RealTurnOutputPolicy.writeExclusive(Data("again".utf8), to: fresh.path))
        #expect(try String(contentsOf: fresh, encoding: .utf8) == "ok")
    }

    @Test func missingCachedModelIsDetected() {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("hivedeck-b228-home-(UUID().uuidString)")
        #expect(!RealTurnOutputPolicy.cachedModelExists("mlx-community/does-not-exist-4bit", environment: [:], home: home))
    }
}

private struct PairingTextError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}
