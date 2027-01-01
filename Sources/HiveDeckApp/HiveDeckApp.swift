import SwiftUI
import AppKit
import HiveDeckCore
import HiveDeckUI

@MainActor
final class HiveDeckAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var desiredSize: NSSize = NSSize(width: 1440, height: 960)
    var snapshotPath: String?
    var retina2x: Bool = false
    var vm: SwarmViewModel?
    private var mainWindow: NSWindow?
    private var chatPopoutWindow: NSWindow?
    private var appNapToken: NSObjectProtocol?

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

        let model = SwarmViewModel(
            useFixtureSwarm: useFixture,
            initialTab: initialTab,
            initialTheme: initialTheme,
            openChatDrawer: openChatDrawer,
            fixtureNodeCount: fixtureNodeCount,
            fixtureOfflineCount: fixtureOfflineCount,
            fixtureLinkFallback: fixtureLinkFallback,
            fixtureOfflineDedupe: fixtureOfflineDedupe,
            fixtureFallbackLocalViewpoint: fixtureFallbackLocalViewpoint,
            fixtureLongNames: args.contains("--fixture-long-names"),
            fixtureNotice: args.contains("--fixture-notice"),
            fixtureV2Scenario: v2Scenario,
            autoStartNetworking: !useFixture
        )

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
        retina2x = args.contains("--retina-2x")
        vm = model
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if snapshotPath == nil {
            appNapToken = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "HiveDeck swarm peer health & telemetry"
            )
        }
        NSApp.setActivationPolicy(.regular)
        if let vm {
            vm.followSystemAppearance()
            if snapshotPath == nil {
                HiveDeckMenuBar.install(on: NSApp, vm: vm)
            }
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
