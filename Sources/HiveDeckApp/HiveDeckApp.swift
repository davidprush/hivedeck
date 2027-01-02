import SwiftUI
import AppKit
import HiveDeckCore
import HiveDeckMLX
import HiveDeckModelFit
import HiveDeckUI

@MainActor
final class HiveDeckAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var desiredSize: NSSize = NSSize(width: 1440, height: 960)
    var snapshotPath: String?
    var realTurnSnapshotPath: String?
    var realTurnModelID: String?
    var realTurnPrompt: String?
    var realTurnReportPath: String?
    var retina2x: Bool = false
    var vm: SwarmViewModel?
    private var mainWindow: NSWindow?
    private var chatPopoutWindow: NSWindow?
    private var appNapToken: NSObjectProtocol?
    private var realTurnTempDir: URL?

    static func run() -> Never {
        let app = NSApplication.shared
        let delegate = HiveDeckAppDelegate()
        delegate.configureFromArguments()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
        exit(0)
    }

    func configureFromArguments() {
        let args = ProcessInfo.processInfo.arguments
        var fixtureNodeCount = 4
        for flag in ["--fixture-nodes", "--nodes"] {
            if let idx = args.firstIndex(of: flag), idx + 1 < args.count, let n = Int(args[idx + 1]) {
                fixtureNodeCount = n
            }
        }
        var fixtureOfflineCount = 0
        if let idx = args.firstIndex(of: "--fixture-offline"), idx + 1 < args.count, let n = Int(args[idx + 1]) {
            fixtureOfflineCount = n
        }
        let fixtureLinkFallback = args.contains("--fixture-fallback")
        let fixtureOfflineDedupe = args.contains("--fixture-offline-dedupe")
        let fixtureFallbackLocalViewpoint = args.contains("--fixture-fallback-local")
        var v2Scenario: String? = nil
        if let idx = args.firstIndex(of: "--fixture-v2-scenario"), idx + 1 < args.count {
            v2Scenario = args[idx + 1].lowercased()
        }
        let useFixture = args.contains("--fixture") || args.contains("--fixture-nodes") || args.contains("--fixture-offline")
            || fixtureLinkFallback || fixtureOfflineDedupe || fixtureFallbackLocalViewpoint || v2Scenario != nil
        let openChatDrawer = args.contains("--chat-drawer")

        var initialTab: HiveDeckTab = .fleet
        if let idx = args.firstIndex(of: "--tab"), idx + 1 < args.count {
            let raw = args[idx + 1].uppercased()
            if let parsed = HiveDeckTab.from(rawOrLegacy: raw) {
                initialTab = parsed
            }
        }

        var initialTheme: HiveDeckThemeMode? = nil
        if let idx = args.firstIndex(of: "--theme"), idx + 1 < args.count {
            initialTheme = HiveDeckThemeMode(rawValue: args[idx + 1].lowercased())
        }

        var width: CGFloat = 1440
        var height: CGFloat = 960
        if let idx = args.firstIndex(of: "--width"), idx + 1 < args.count, let w = Double(args[idx + 1]) {
            width = CGFloat(w)
        }
        if let idx = args.firstIndex(of: "--height"), idx + 1 < args.count, let h = Double(args[idx + 1]) {
            height = CGFloat(h)
        }

        var snapPath: String? = nil
        if let idx = args.firstIndex(of: "--snapshot"), idx + 1 < args.count {
            snapPath = args[idx + 1]
        }
        var realSnapPath: String? = nil
        if let idx = args.firstIndex(of: "--snapshot-after-real-turn"), idx + 1 < args.count {
            realSnapPath = args[idx + 1]
        }
        var realModel: String? = nil
        if let idx = args.firstIndex(of: "--real-turn-model"), idx + 1 < args.count {
            realModel = args[idx + 1]
        }
        var realPrompt: String? = nil
        if let idx = args.firstIndex(of: "--real-turn-prompt"), idx + 1 < args.count {
            realPrompt = args[idx + 1]
        }
        var realReport: String? = nil
        if let idx = args.firstIndex(of: "--real-turn-report"), idx + 1 < args.count {
            realReport = args[idx + 1]
        }

        let isRealTurnMode = (realSnapPath != nil)
        let isolatedStore: FleetPersistenceStore?
        if isRealTurnMode {
            let tmpDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("hivedeck-real-turn-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            realTurnTempDir = tmpDir
            isolatedStore = FleetPersistenceStore(storeURL: tmpDir.appendingPathComponent("fleet.json"))
        } else {
            isolatedStore = nil
        }

        let model = SwarmViewModel(
            useFixtureSwarm: isRealTurnMode ? false : useFixture,
            initialTab: isRealTurnMode ? .chat : initialTab,
            initialTheme: initialTheme,
            openChatDrawer: openChatDrawer,
            fixtureNodeCount: fixtureNodeCount,
            fixtureOfflineCount: fixtureOfflineCount,
            fixtureLinkFallback: fixtureLinkFallback,
            fixtureOfflineDedupe: fixtureOfflineDedupe,
            fixtureFallbackLocalViewpoint: fixtureFallbackLocalViewpoint,
            fixtureLongNames: args.contains("--fixture-long-names"),
            fixtureNotice: args.contains("--fixture-notice"),
            fixtureV2Scenario: isRealTurnMode ? nil : v2Scenario,
            persistenceStore: isolatedStore ?? FleetPersistenceStore(),
            autoStartNetworking: !useFixture && !isRealTurnMode
        )

        if isRealTurnMode {
            let chosenModel = realModel ?? "mlx-community/Qwen2.5-0.5B-Instruct-4bit"
            model.selectModel(MLXModelDescriptor.descriptor(for: chosenModel))
            model.chatDraft = realPrompt ?? "Explain in two short sentences why Apple Silicon unified memory helps local MLX inference."
        }

        if let idx = args.firstIndex(of: "--sheet"), idx + 1 < args.count {
            switch args[idx + 1].lowercased() {
            case "pair-mac", "pair", "find":
                model.pairSheetStep = .find
                model.showPairingSheet = true
            case "pair-mac-compare", "compare":
                model.pairSheetStep = .compare
                model.showPairingSheet = true
            case "pair-mac-allow", "allow":
                model.pairSheetStep = .allow
                model.showPairingSheet = true
            default:
                break
            }
        }

        model.onOpenChatPopout = { [weak self] in
            self?.openChatPopoutWindow()
        }

        desiredSize = NSSize(width: width, height: height)
        snapshotPath = snapPath
        realTurnSnapshotPath = realSnapPath
        realTurnModelID = realModel
        realTurnPrompt = realPrompt
        realTurnReportPath = realReport
        retina2x = args.contains("--retina-2x")
        vm = model
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let headlessSnapshot = (snapshotPath != nil || realTurnSnapshotPath != nil)
        if !headlessSnapshot {
            appNapToken = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "HiveDeck swarm peer health & telemetry"
            )
        }
        NSApp.setActivationPolicy(.regular)
        if let vm {
            vm.followSystemAppearance()
            if !headlessSnapshot {
                HiveDeckMenuBar.install(on: NSApp, vm: vm)
            }
        }

        if let realOutPath = realTurnSnapshotPath, let vm {
            let reportExists = realTurnReportPath.map { !RealTurnOutputPolicy.canWrite(to: $0) } ?? false
            if !RealTurnOutputPolicy.canWrite(to: realOutPath) || reportExists {
                fputs("[HiveDeck] Real turn refused: output file already exists\n", stderr)
                RealTurnOutputPolicy.removeTemporaryDirectory(realTurnTempDir)
                realTurnTempDir = nil
                exit(2)
            }
            let hosting = NSHostingView(
                rootView: HiveDeckRootView(vm: vm, inlineSheetsForSnapshot: true)
                    .frame(width: desiredSize.width, height: desiredSize.height)
            )
            hosting.frame = NSRect(origin: .zero, size: desiredSize)
            let win = NSWindow(
                contentRect: NSRect(origin: .zero, size: desiredSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "HiveDeck"
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.isOpaque = false
            win.backgroundColor = .clear
            win.appearance = NSAppearance(named: vm.palette.isDark ? .darkAqua : .aqua)
            win.contentView = hosting
            win.center()
            win.makeKeyAndOrderFront(nil)
            hosting.layoutSubtreeIfNeeded()
            self.mainWindow = win

            let chosenDescriptor = vm.selectedModelDescriptor
            let localNode = vm.plan.visibleNodes.first(where: { $0.isLocal }) ?? vm.plan.visibleNodes.first
            let fitBefore = localNode.map { vm.modelFitResult(for: chosenDescriptor, node: $0) }

            let chosenModelID = chosenDescriptor.modelID
            if !RealTurnOutputPolicy.cachedModelExists(chosenModelID) {
                fputs("[HiveDeck] Real turn failed: model is not cached\n", stderr)
                RealTurnOutputPolicy.removeTemporaryDirectory(self.realTurnTempDir)
                self.realTurnTempDir = nil
                exit(3)
            }

            vm.sendChatMessage()

            Task { @MainActor in
                let deadline = Date().addingTimeInterval(120)
                while Date() < deadline {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    let done = !vm.isRunningInference && vm.chatMessages.contains(where: { $0.role == .assistant && $0.metrics != nil })
                    if done { break }
                }
                try? await Task.sleep(nanoseconds: 350_000_000)
                hosting.layoutSubtreeIfNeeded()

                let bounds = hosting.bounds
                if self.retina2x {
                    let pxW = Int(bounds.width * 2)
                    let pxH = Int(bounds.height * 2)
                    if let rep = NSBitmapImageRep(
                        bitmapDataPlanes: nil,
                        pixelsWide: pxW,
                        pixelsHigh: pxH,
                        bitsPerSample: 8,
                        samplesPerPixel: 4,
                        hasAlpha: true,
                        isPlanar: false,
                        colorSpaceName: .deviceRGB,
                        bytesPerRow: 0,
                        bitsPerPixel: 0
                    ) {
                        rep.size = bounds.size
                        hosting.cacheDisplay(in: bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            RealTurnOutputPolicy.writeExclusive(png, to: realOutPath)
                        }
                    }
                } else if let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) {
                    hosting.cacheDisplay(in: bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        RealTurnOutputPolicy.writeExclusive(png, to: realOutPath)
                    }
                }

                let execPath = vm.mlxEngine.lastExecutionPath?.rawValue ?? "unknown"
                let fallbackReason = vm.mlxEngine.lastWorkerFallbackReason ?? ""
                let lastAssistant = vm.chatMessages.last(where: { $0.role == .assistant })
                let m = lastAssistant?.metrics
                fputs("[HiveDeck] Real turn finished via path=\(execPath) fallback=\(fallbackReason)\n", stderr)

                if let reportPath = self.realTurnReportPath {
                    var payload: [String: Any] = [
                        "modelID": chosenDescriptor.modelID,
                        "executionPath": execPath,
                        "workerAvailable": vm.mlxEngine.workerClient.isWorkerAvailable,
                        "fallbackReason": fallbackReason,
                        "replyText": lastAssistant?.content ?? "",
                        "statusBanner": vm.statusBanner
                    ]
                    if let fit = fitBefore {
                        payload["appPrediction"] = [
                            "category": fit.category.displayLabel,
                            "estimatedPeakMemoryGB": fit.estimatedPeakMemoryGB,
                            "usableBudgetGB": fit.usableBudgetGB,
                            "weightsGB": fit.weightsGB,
                            "kvCacheGB": fit.kvCacheGB,
                            "speedRange": fit.speedEstimate?.formattedRange ?? "—",
                            "speedSource": fit.speedEstimate?.sourceLabel ?? "—",
                            "reason": fit.reason
                        ]
                    }
                    if let m {
                        payload["metrics"] = [
                            "decodeTokPerSec": m.decodeTokPerSec,
                            "ttftMs": m.ttftMs,
                            "tokensGenerated": m.tokensGenerated,
                            "promptTokens": m.promptTokens as Any,
                            "contextUsedTokens": m.contextUsedTokens as Any,
                            "contextLimitTokens": m.contextLimitTokens as Any,
                            "queueMs": m.queueMs as Any,
                            "loadMs": m.loadMs as Any,
                            "truncatedTokens": m.truncatedTokens as Any,
                            "formattedTokPerSec": m.formattedTokPerSec,
                            "formattedTTFT": m.formattedTTFT,
                            "formattedContextUsage": m.formattedContextUsage,
                            "deviceName": m.deviceName
                        ]
                    }
                    if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                        RealTurnOutputPolicy.writeExclusive(data, to: reportPath)
                    }
                }

                let succeeded = lastAssistant?.metrics != nil && !(lastAssistant?.content ?? "").isEmpty
                vm.stopTimers()
                RealTurnOutputPolicy.removeTemporaryDirectory(self.realTurnTempDir)
                self.realTurnTempDir = nil
                if !succeeded { exit(4) }
                NSApp.terminate(nil)
            }
            return
        }

        if let outPath = snapshotPath, let vm {
            let hosting = NSHostingView(
                rootView: HiveDeckRootView(vm: vm, inlineSheetsForSnapshot: true)
                    .frame(width: desiredSize.width, height: desiredSize.height)
            )
            hosting.frame = NSRect(origin: .zero, size: desiredSize)
            let win = NSWindow(
                contentRect: NSRect(origin: .zero, size: desiredSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            win.title = "HiveDeck"
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.isOpaque = false
            win.backgroundColor = .clear
            win.appearance = NSAppearance(named: vm.palette.isDark ? .darkAqua : .aqua)
            win.contentView = hosting
            win.center()
            win.makeKeyAndOrderFront(nil)
            hosting.layoutSubtreeIfNeeded()

            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                hosting.layoutSubtreeIfNeeded()
                let bounds = hosting.bounds
                if self.retina2x {
                    let pxW = Int(bounds.width * 2)
                    let pxH = Int(bounds.height * 2)
                    if let rep = NSBitmapImageRep(
                        bitmapDataPlanes: nil,
                        pixelsWide: pxW,
                        pixelsHigh: pxH,
                        bitsPerSample: 8,
                        samplesPerPixel: 4,
                        hasAlpha: true,
                        isPlanar: false,
                        colorSpaceName: .deviceRGB,
                        bytesPerRow: 0,
                        bitsPerPixel: 0
                    ) {
                        rep.size = bounds.size
                        hosting.cacheDisplay(in: bounds, to: rep)
                        if let png = rep.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: outPath))
                        }
                    }
                } else if let rep = hosting.bitmapImageRepForCachingDisplay(in: bounds) {
                    hosting.cacheDisplay(in: bounds, to: rep)
                    if let png = rep.representation(using: .png, properties: [:]) {
                        try? png.write(to: URL(fileURLWithPath: outPath))
                    }
                }
                vm.stopTimers()
                NSApp.terminate(nil)
            }
            return
        }

        openMainWindow()
    }

    /// Builds the main NSWindow by hand matching ScintoraUI/AppDelegate.swift:78–80
    /// so four-surface behind-window blur shows through with no opaque SwiftUI backing.
    func openMainWindow() {
        if let existing = mainWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let vm else { return }
        let w = NSWindow(
            contentRect: NSRect(origin: .zero, size: desiredSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "HiveDeck"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 780, height: 560)
        w.collectionBehavior = .fullScreenPrimary
        w.isOpaque = false
        w.backgroundColor = .clear
        w.appearance = NSAppearance(named: vm.palette.isDark ? .darkAqua : .aqua)
        w.contentView = NSHostingView(rootView: HiveDeckRootView(vm: vm))
        w.delegate = self
        w.setContentSize(desiredSize)
        w.center()
        mainWindow = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openChatPopoutWindow() {
        if let existing = chatPopoutWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        guard let vm else { return }
        let size = NSSize(width: 560, height: 680)
        let w = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        w.title = "HiveDeck Chat"
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        w.contentMinSize = NSSize(width: 460, height: 520)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.appearance = NSAppearance(named: vm.palette.isDark ? .darkAqua : .aqua)
        let root = HiveDeckChatView(vm: vm, presentationMode: .popoutWindow)
            .padding(.top, 28)
            .padding(14)
            .background { WindowBackdrop(palette: vm.palette) }
            .environment(\.suitePalette, vm.palette)
            .ignoresSafeArea()
        w.contentView = NSHostingView(rootView: root)
        w.center()
        chatPopoutWindow = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { openMainWindow() }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        vm?.stopTimers()
        RealTurnOutputPolicy.removeTemporaryDirectory(realTurnTempDir)
        realTurnTempDir = nil
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
enum HiveDeckMain {
    static func main() {
        MainActor.assumeIsolated { HiveDeckAppDelegate.run() }
    }
}
