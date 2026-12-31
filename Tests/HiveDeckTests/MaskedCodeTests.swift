import AppKit
import Foundation
import Testing
@testable import HiveDeckUI

/// Settings code concealment (Scintora interface standard, phase 2).
/// Serialized: the clipboard registry and the quit notification are shared by these tests.
@MainActor
@Suite("Settings code concealment", .serialized)
struct MaskedCodeTests {
    init() {
        MaskedCodeClipboard.shared.resetForTesting()
    }

    func freshPasteboard() -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("masked-code-test-\(UUID().uuidString)"))
        pb.clearContents()
        return pb
    }

    /// Polls until the condition holds or the deadline passes. Returns whether it held.
    func waitUntil(timeout: TimeInterval = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    @Test("A Settings code is masked by default, and VoiceOver reads hidden")
    func maskedByDefault() {
        let m = MaskedCodeModel(pasteboard: freshPasteboard())
        #expect(!m.isRevealed)
        #expect(!m.isConfirming)
        #expect(m.displayText(for: "123456") == "\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}")
        #expect(!m.displayText(for: "123456").contains("1"))
        #expect(m.accessibilityValue(for: "123456") == "hidden")
    }

    @Test("Reveal only opens the confirmation; the code shows only after Show, and Cancel keeps it masked")
    func revealOnlyAfterConfirm() {
        let m = MaskedCodeModel(pasteboard: freshPasteboard())
        m.confirmReveal()
        #expect(!m.isRevealed)
        m.requestReveal()
        #expect(m.isConfirming)
        #expect(!m.isRevealed)
        #expect(m.accessibilityValue(for: "123456") == "hidden")
        m.cancelReveal()
        #expect(!m.isConfirming)
        #expect(!m.isRevealed)
        m.requestReveal()
        m.confirmReveal()
        #expect(m.isRevealed)
        #expect(!m.isConfirming)
        #expect(m.displayText(for: "123456") == "123456")
        #expect(m.accessibilityValue(for: "123456") != "hidden")
    }

    @Test("A revealed code hides again after the 30 second timer")
    func autoHideAfterTimer() async throws {
        #expect(MaskedCodeModel.revealSeconds == 30)
        let m = MaskedCodeModel(pasteboard: freshPasteboard(), revealDuration: 0.3)
        m.requestReveal()
        m.confirmReveal()
        #expect(m.isRevealed)
        #expect(await waitUntil { !m.isRevealed })
        #expect(m.displayText(for: "123456") != "123456")
    }

    @Test("A revealed code hides at once on window focus loss, page change, or quit")
    func autoHideOnFocusLossPageChangeQuit() {
        let m = MaskedCodeModel(pasteboard: freshPasteboard())
        m.requestReveal(); m.confirmReveal()
        #expect(m.isRevealed)
        m.windowLostFocus()
        #expect(!m.isRevealed)

        m.requestReveal(); m.confirmReveal()
        #expect(m.isRevealed)
        m.pageChanged()
        #expect(!m.isRevealed)

        m.requestReveal(); m.confirmReveal()
        #expect(m.isRevealed)
        m.willQuit()
        #expect(!m.isRevealed)

        // Focus loss while the confirmation is open closes it, so a later Show cannot reveal.
        m.requestReveal()
        m.windowLostFocus()
        #expect(!m.isConfirming)
        m.confirmReveal()
        #expect(!m.isRevealed)
    }

    @Test("Copy works while masked, marks the clipboard concealed, and clears it after 60 seconds if still ours")
    func copyConcealedAndCleared() async throws {
        #expect(MaskedCodeModel.clipboardSeconds == 60)
        let pb = freshPasteboard()
        let m = MaskedCodeModel(pasteboard: pb, clipboardDelay: 0.3)
        m.copy("123456")
        #expect(!m.isRevealed)
        #expect(pb.string(forType: .string) == "123456")
        #expect(pb.types?.contains(MaskedCodeModel.concealedType) == true)
        #expect(await waitUntil { pb.string(forType: .string) == nil })

        // Something copied afterwards is left alone.
        let pb2 = freshPasteboard()
        let m2 = MaskedCodeModel(pasteboard: pb2, clipboardDelay: 0.3)
        m2.copy("123456")
        pb2.clearContents()
        pb2.setString("later copy", forType: .string)
        _ = await waitUntil(timeout: 2) { MaskedCodeClipboard.shared.pendingCount == 0 }
        #expect(pb2.string(forType: .string) == "later copy")
    }

    @Test("A copied code is cleared after the delay even if the Settings view and its model are gone")
    func clipboardClearedAfterModelReleased() async throws {
        let pb = freshPasteboard()
        weak var weakModel: MaskedCodeModel?
        do {
            let m = MaskedCodeModel(pasteboard: pb, clipboardDelay: 0.4)
            weakModel = m
            m.copy("123456")
        }
        #expect(weakModel == nil)
        #expect(pb.string(forType: .string) == "123456")
        #expect(await waitUntil { pb.string(forType: .string) == nil })
    }

    @Test("Quitting clears a pending copied code that is still ours, even after the model is gone")
    func clipboardClearedOnQuit() async throws {
        let pb = freshPasteboard()
        do {
            let m = MaskedCodeModel(pasteboard: pb, clipboardDelay: 600)
            m.copy("123456")
        }
        #expect(pb.string(forType: .string) == "123456")
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
        #expect(await waitUntil { pb.string(forType: .string) == nil })
    }

    @Test("After the model is gone, a newer clipboard item is left alone by the timer and by quit")
    func newerClipboardItemLeftAlone() async throws {
        let pb = freshPasteboard()
        do {
            let m = MaskedCodeModel(pasteboard: pb, clipboardDelay: 0.4)
            m.copy("123456")
        }
        pb.clearContents()
        pb.setString("later copy", forType: .string)
        _ = await waitUntil(timeout: 3) { MaskedCodeClipboard.shared.pendingCount == 0 }
        #expect(pb.string(forType: .string) == "later copy")

        let pb2 = freshPasteboard()
        do {
            let m = MaskedCodeModel(pasteboard: pb2, clipboardDelay: 600)
            m.copy("123456")
        }
        pb2.clearContents()
        pb2.setString("later copy", forType: .string)
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
        #expect(pb2.string(forType: .string) == "later copy")

        // Same text copied again later is still a newer item (change count differs), so it stays.
        let pb3 = freshPasteboard()
        do {
            let m = MaskedCodeModel(pasteboard: pb3, clipboardDelay: 0.4)
            m.copy("123456")
        }
        pb3.clearContents()
        pb3.setString("123456", forType: .string)
        _ = await waitUntil(timeout: 3) { MaskedCodeClipboard.shared.pendingCount == 0 }
        #expect(pb3.string(forType: .string) == "123456")
    }

    @Test("The cleanup timer fires close to its delay even while the concurrency pool is busy")
    func cleanupTimerIsPunctualUnderLoad() async throws {
        let pb = freshPasteboard()
        let m = MaskedCodeModel(pasteboard: pb, clipboardDelay: 0.5)
        let start = Date()
        m.copy("123456")
        // Occupy Swift concurrency worker threads with blocking sleeps while the timer runs.
        // Do not await them here: waiting would include the load itself in the elapsed time.
        let blockers = (0..<64).map { _ in
            Task.detached { blockWorkerThread(seconds: 1.5) }
        }
        // Watch the pasteboard from a background thread, so a delayed Task.sleep cannot hide a punctual clear.
        let clearedAt: Date? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let deadline = start.addingTimeInterval(8)
                while Date() < deadline {
                    if pb.string(forType: .string) == nil {
                        continuation.resume(returning: Date())
                        return
                    }
                    Thread.sleep(forTimeInterval: 0.02)
                }
                continuation.resume(returning: nil)
            }
        }
        #expect(clearedAt != nil)
        if let clearedAt {
            #expect(clearedAt.timeIntervalSince(start) < 3)
        }
        // Let the blocking tasks finish so they cannot slow down later tests.
        for blocker in blockers {
            await blocker.value
        }
    }
}

/// Blocks the calling thread on purpose, to occupy Swift concurrency worker threads.
private func blockWorkerThread(seconds: Double) {
    Thread.sleep(forTimeInterval: seconds)
}
