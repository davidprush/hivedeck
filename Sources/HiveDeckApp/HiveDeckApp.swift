import SwiftUI
import AppKit
import HiveDeckCore
import HiveDeckUI

@MainActor
final class HiveDeckAppDelegate: NSObject, NSApplicationDelegate {
    var desiredSize: NSSize = NSSize(width: 1440, height: 960)
    var snapshotPath: String?
    var retina2x: Bool = false
    var vm: SwarmViewModel?
    private var appNapToken: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if snapshotPath == nil {
            appNapToken = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "HiveDeck swarm peer health & telemetry"
            )
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        vm?.followSystemAppearance()

        if let outPath = snapshotPath, let vm = vm {
            let hosting = NSHostingView(rootView: HiveDeckRootView(vm: vm).frame(width: desiredSize.width, height: desiredSize.height))
            hosting.frame = NSRect(origin: .zero, size: desiredSize)
            let win = NSWindow(
                contentRect: NSRect(origin: .zero, size: desiredSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            win.title = "HiveDeck"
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

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, let win = NSApp.windows.first else { return }
            win.title = "HiveDeck"
            win.setContentSize(self.desiredSize)
            win.center()
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct HiveDeckApp: App {
    @NSApplicationDelegateAdaptor(HiveDeckAppDelegate.self) var appDelegate
    @State private var vm: SwarmViewModel

    init() {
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
        _vm = State(initialValue: model)
        appDelegate.desiredSize = NSSize(width: width, height: height)
        appDelegate.snapshotPath = snapPath
        appDelegate.retina2x = args.contains("--retina-2x")
        appDelegate.vm = model
    }

    var body: some Scene {
        WindowGroup("HiveDeck") {
            HiveDeckRootView(vm: vm)
                .frame(minWidth: 780, minHeight: 560)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1440, height: 960)

        Window("HiveDeck Chat", id: "hivedeck-chat") {
            HiveDeckChatView(vm: vm, presentationMode: .popoutWindow)
                .padding(14)
                .background { WindowBackdrop(palette: vm.palette) }
                .frame(minWidth: 460, minHeight: 520)
        }
        .defaultSize(width: 560, height: 680)
    }
}
