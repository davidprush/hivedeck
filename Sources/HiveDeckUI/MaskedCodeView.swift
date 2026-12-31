import SwiftUI
import AppKit
import Combine

// Copied into this app for the Scintora interface standard, phase 2 (Settings code concealment).
// Self-contained: no package dependency.

/// Rules for a connection or pairing code shown in Settings.
/// Masked by default. Reveal asks "Show this code?" first. A revealed code hides again
/// after 30 seconds, and at once on window focus loss, page or tab change, or quit.
/// Copy works while masked; the clipboard item is marked concealed and cleared after 60 seconds
/// if it is still the copy this control made.
@MainActor
public final class MaskedCodeModel: ObservableObject {
    public static let revealSeconds: TimeInterval = 30
    public static let clipboardSeconds: TimeInterval = 60
    public static let concealedType = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")
    public static let maskCharacter = "\u{2022}"

    @Published public private(set) var isRevealed = false
    @Published public var isConfirming = false

    public let revealDuration: TimeInterval
    public let clipboardDelay: TimeInterval
    private let pasteboard: NSPasteboard
    private var hideTask: Task<Void, Never>?

    public init(pasteboard: NSPasteboard = .general,
                revealDuration: TimeInterval = MaskedCodeModel.revealSeconds,
                clipboardDelay: TimeInterval = MaskedCodeModel.clipboardSeconds) {
        self.pasteboard = pasteboard
        self.revealDuration = revealDuration
        self.clipboardDelay = clipboardDelay
    }

    /// The Reveal button. Only opens the confirmation; the code stays masked.
    public func requestReveal() {
        guard !isRevealed else { return }
        isConfirming = true
    }

    /// Cancel in the confirmation. The code stays masked.
    public func cancelReveal() {
        isConfirming = false
    }

    /// Show in the confirmation. Reveals only if the confirmation is open.
    public func confirmReveal() {
        guard isConfirming else { return }
        isConfirming = false
        isRevealed = true
        hideTask?.cancel()
        let delay = revealDuration
        hideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    /// Masks the code again and closes any open confirmation.
    public func hide() {
        hideTask?.cancel()
        hideTask = nil
        isConfirming = false
        isRevealed = false
    }

    public func windowLostFocus() { hide() }
    public func pageChanged() { hide() }
    public func willQuit() { hide() }

    /// What the screen shows for the code.
    public func displayText(for code: String) -> String {
        isRevealed ? code : String(repeating: Self.maskCharacter, count: max(code.count, 6))
    }

    /// What VoiceOver reads for the code.
    public func accessibilityValue(for code: String) -> String {
        isRevealed ? code.map(String.init).joined(separator: " ") : "hidden"
    }

    /// Copies the code even while it is masked, marked as concealed for clipboard managers.
    @discardableResult
    public func copy(_ code: String) -> Bool {
        pasteboard.clearContents()
        pasteboard.declareTypes([.string, Self.concealedType], owner: nil)
        let ok = pasteboard.setString(code, forType: .string)
        pasteboard.setString("", forType: Self.concealedType)
        MaskedCodeClipboard.shared.schedule(pasteboard: pasteboard, changeCount: pasteboard.changeCount,
                                            text: code, delay: clipboardDelay)
        return ok
    }

    /// Clears the clipboard only if nothing else has been copied since.
    public func clearClipboardIfStillOurs() {
        MaskedCodeClipboard.shared.clearAllPending()
    }
}

/// Pending concealed copies, kept outside any view or model so cleanup still runs
/// after the Settings view (and its @StateObject model) is removed, for example on a tab change.
/// Each entry remembers the pasteboard, its change count and the copied text, and clears the
/// pasteboard only while both still match, so a newer clipboard item is left alone.
@MainActor
public final class MaskedCodeClipboard {
    public static let shared = MaskedCodeClipboard()

    struct Pending {
        let pasteboard: NSPasteboard
        let changeCount: Int
        let text: String
        var timer: DispatchSourceTimer?
    }

    private var pending: [UUID: Pending] = [:]
    private var quitObserver: NSObjectProtocol?
    private static let timerQueue = DispatchQueue(label: "masked-code-clipboard-timer", qos: .utility)

    public var pendingCount: Int { pending.count }

    /// Registers the quit observer once, for the life of the process.
    func observeQuit() {
        guard quitObserver == nil else { return }
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in
            if Thread.isMainThread {
                MainActor.assumeIsolated { MaskedCodeClipboard.shared.clearAllPending() }
            } else {
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated { MaskedCodeClipboard.shared.clearAllPending() }
                }
            }
        }
    }

    /// The delay runs on a dispatch timer on a background queue, not on a Swift concurrency task.
    /// Under heavy load, Task.sleep continuations were measured resuming seconds late (a 0.4 s delay
    /// took up to 2.7 s), which delayed the clear. The clear itself runs on the main queue.
    func schedule(pasteboard: NSPasteboard, changeCount: Int, text: String, delay: TimeInterval) {
        observeQuit()
        let id = UUID()
        pending[id] = Pending(pasteboard: pasteboard, changeCount: changeCount, text: text, timer: nil)
        let timer = DispatchSource.makeTimerSource(flags: [], queue: Self.timerQueue)
        timer.schedule(deadline: .now() + max(0, delay), leeway: .milliseconds(50))
        // @Sendable keeps this handler off the main actor: it runs on the timer's background queue.
        let handler: @Sendable () -> Void = {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { MaskedCodeClipboard.shared.fire(id) }
            }
        }
        timer.setEventHandler(handler: handler)
        pending[id]?.timer = timer
        timer.resume()
    }

    private func fire(_ id: UUID) {
        guard let p = pending.removeValue(forKey: id) else { return }
        p.timer?.cancel()
        Self.clearIfStillOurs(pasteboard: p.pasteboard, changeCount: p.changeCount, text: p.text)
    }

    static func clearIfStillOurs(pasteboard: NSPasteboard, changeCount: Int, text: String) {
        guard pasteboard.changeCount == changeCount,
              pasteboard.string(forType: .string) == text else { return }
        pasteboard.clearContents()
    }

    /// Quit: clear every pending copy that is still ours, right away.
    public func clearAllPending() {
        let entries = pending
        pending.removeAll()
        for (_, p) in entries {
            p.timer?.cancel()
            Self.clearIfStillOurs(pasteboard: p.pasteboard, changeCount: p.changeCount, text: p.text)
        }
    }

    /// Test support: forget pending copies and cancel their timers without touching any pasteboard.
    func resetForTesting() {
        for (_, p) in pending { p.timer?.cancel() }
        pending.removeAll()
    }
}

public enum MaskedCodeStyle {
    /// One line of text, as OpsDeck shows its code.
    case plain
    /// One box per digit, as HiveDeck shows its code.
    case digitBoxes
}

/// A Settings code that stays hidden until the user confirms Reveal.
public struct MaskedCodeView: View {
    let code: String
    let style: MaskedCodeStyle
    let fontSize: CGFloat
    let fontDesign: Font.Design
    let textColor: Color
    let buttonColor: Color
    let boxFill: Color
    let boxStroke: Color
    let boxStrokeWidth: CGFloat
    let boxHeight: CGFloat
    let boxSpacing: CGFloat
    let compact: Bool

    @StateObject private var model: MaskedCodeModel
    @State private var hostWindow: NSWindow?
    @State private var copiedNote = false

    public init(code: String,
                style: MaskedCodeStyle = .plain,
                fontSize: CGFloat,
                fontDesign: Font.Design = .monospaced,
                textColor: Color,
                buttonColor: Color,
                boxFill: Color = .clear,
                boxStroke: Color = .clear,
                boxStrokeWidth: CGFloat = 1,
                boxHeight: CGFloat = 38,
                boxSpacing: CGFloat = 7,
                compact: Bool = false,
                model: MaskedCodeModel? = nil) {
        self.code = code
        self.style = style
        self.fontSize = fontSize
        self.fontDesign = fontDesign
        self.textColor = textColor
        self.buttonColor = buttonColor
        self.boxFill = boxFill
        self.boxStroke = boxStroke
        self.boxStrokeWidth = boxStrokeWidth
        self.boxHeight = boxHeight
        self.boxSpacing = boxSpacing
        self.compact = compact
        _model = StateObject(wrappedValue: model ?? MaskedCodeModel())
    }

    public var body: some View {
        Group {
            switch style {
            case .plain:
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    codeText
                    controls
                }
            case .digitBoxes:
                VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                    boxes
                    controls
                }
            }
        }
        .background(MaskedCodeWindowReader { hostWindow = $0 })
        .confirmationDialog("Show this code?", isPresented: $model.isConfirming, titleVisibility: .visible) {
            Button("Show") { model.confirmReveal() }
            Button("Cancel", role: .cancel) { model.cancelReveal() }
        } message: {
            Text("The code hides again after 30 seconds, or when this window loses focus.")
        }
        .onChange(of: code) { _, _ in model.hide() }
        .onDisappear { model.pageChanged() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
            guard model.isRevealed || model.isConfirming else { return }
            guard let lost = note.object as? NSWindow else { return }
            // A confirmation sheet taking key focus is not the user leaving the window.
            if lost.isSheet { return }
            if let host = hostWindow, lost !== host, lost.sheetParent !== host { return }
            if NSApp.keyWindow?.sheetParent === hostWindow, hostWindow != nil { return }
            model.windowLostFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            model.windowLostFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            model.willQuit()
        }
    }

    private var codeText: some View {
        Text(model.displayText(for: code))
            .font(.system(size: fontSize, weight: .bold, design: fontDesign))
            .foregroundStyle(textColor)
            .lineLimit(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Pairing code")
            .accessibilityValue(model.accessibilityValue(for: code))
    }

    private var boxes: some View {
        HStack(spacing: boxSpacing) {
            ForEach(Array(model.displayText(for: code).enumerated()), id: \.offset) { _, ch in
                Text(String(ch))
                    .font(.system(size: fontSize, weight: .bold, design: fontDesign))
                    .foregroundStyle(textColor)
                    .frame(maxWidth: .infinity, minHeight: boxHeight)
                    .background(boxFill, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(boxStroke, lineWidth: boxStrokeWidth))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pairing code")
        .accessibilityValue(model.accessibilityValue(for: code))
    }

    private var controls: some View {
        HStack(spacing: 8) {
            if model.isRevealed {
                smallButton("Hide") { model.hide() }
            } else {
                smallButton("Reveal\u{2026}") { model.requestReveal() }
            }
            smallButton(copiedNote ? "Copied" : "Copy") {
                model.copy(code)
                copiedNote = true
                Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copiedNote = false }
            }
            .accessibilityHint("Copies the code without showing it")
        }
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 10 : 11, weight: .semibold))
                .foregroundStyle(buttonColor)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
    }
}

/// Finds the NSWindow that hosts this SwiftUI view, so focus loss is judged per window.
struct MaskedCodeWindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        DispatchQueue.main.async { onWindow(v.window) }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(v.window) }
    }
}
