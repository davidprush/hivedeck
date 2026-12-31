import AppKit
import Foundation
import Testing
@testable import HiveDeckUI

/// Settings code concealment (Scintora interface standard, phase 2).
@MainActor
@Suite("Settings code concealment", .serialized)
struct MaskedCodeTests {
    func freshPasteboard() -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("masked-code-test-\(UUID().uuidString)"))
        pb.clearContents()
        return pb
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
        try await Task.sleep(nanoseconds: 900_000_000)
        #expect(!m.isRevealed)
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
        try await Task.sleep(nanoseconds: 900_000_000)
        #expect(pb.string(forType: .string) == nil)

        // Something copied afterwards is left alone.
        let pb2 = freshPasteboard()
        let m2 = MaskedCodeModel(pasteboard: pb2, clipboardDelay: 0.3)
        m2.copy("123456")
        pb2.clearContents()
        pb2.setString("later copy", forType: .string)
        try await Task.sleep(nanoseconds: 900_000_000)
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
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(pb.string(forType: .string) == nil)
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
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(pb.string(forType: .string) == nil)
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
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(pb.string(forType: .string) == "later copy")

        let pb2 = freshPasteboard()
        do {
            let m = MaskedCodeModel(pasteboard: pb2, clipboardDelay: 600)
            m.copy("123456")
        }
        pb2.clearContents()
        pb2.setString("later copy", forType: .string)
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: NSApp)
        try await Task.sleep(nanoseconds: 300_000_000)
        #expect(pb2.string(forType: .string) == "later copy")

        // Same text copied again later is still a newer item (change count differs), so it stays.
        let pb3 = freshPasteboard()
        do {
            let m = MaskedCodeModel(pasteboard: pb3, clipboardDelay: 0.4)
            m.copy("123456")
        }
        pb3.clearContents()
        pb3.setString("123456", forType: .string)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        #expect(pb3.string(forType: .string) == "123456")
    }
}
