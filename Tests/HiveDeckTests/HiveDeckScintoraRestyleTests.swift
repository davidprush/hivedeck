import Testing
import AppKit
import SwiftUI
@testable import HiveDeckMLX
@testable import HiveDeckUI
@testable import HiveDeckCore

@Suite("HiveDeck Scintora Restyle Tests")
@MainActor
struct HiveDeckScintoraRestyleTests {

    @Test("MaskedCodeModel copy sets both ConcealedType and TransientType")
    func maskedCopyConcealedAndTransient() {
        let pb = NSPasteboard.withUniqueName()
        let model = MaskedCodeModel(pasteboard: pb, clipboardDelay: 60)
        #expect(model.accessibilityValue(for: "482910") == "hidden")
        #expect(model.displayText(for: "482910") == String(repeating: "\u{2022}", count: 6))

        let ok = model.copy("482910")
        #expect(ok)
        #expect(pb.string(forType: .string) == "482910")
        #expect(pb.types?.contains(MaskedCodeModel.concealedType) == true)
        #expect(pb.types?.contains(MaskedCodeModel.transientType) == true)

        model.clearClipboardIfStillOurs()
        #expect(pb.string(forType: .string) == nil)
    }

    @Test("MaskedCodeModel reveal confirmation and immediate hide triggers")
    func maskedRevealLifecycle() {
        let pb = NSPasteboard.withUniqueName()
        let model = MaskedCodeModel(pasteboard: pb)
        #expect(!model.isRevealed)
        model.confirmReveal()
        #expect(!model.isRevealed) // must requestReveal first

        model.requestReveal()
        #expect(model.isConfirming)
        #expect(!model.isRevealed)

        model.confirmReveal()
        #expect(model.isRevealed)
        #expect(!model.isConfirming)
        #expect(model.accessibilityValue(for: "123456") == "1 2 3 4 5 6")

        model.windowLostFocus()
        #expect(!model.isRevealed)

        model.requestReveal()
        model.confirmReveal()
        #expect(model.isRevealed)
        model.pageChanged()
        #expect(!model.isRevealed)
    }

    @Test("Shared tab bar hides and expands on Fleet main page only")
    func sharedTabBarHideAndExpand() {
        let vm = SwarmViewModel(useFixtureSwarm: true, openChatDrawer: true, autoStartNetworking: false)
        #expect(vm.selectedTab == .fleet)
        #expect(vm.effectiveShowsTopBar)
        #expect(vm.isChatDrawerOpen)

        vm.toggleTopBar()
        #expect(!vm.showsTopBar)
        #expect(!vm.effectiveShowsTopBar)

        // Switching to any other tab always shows the top bar
        vm.selectedTab = .settings
        #expect(vm.effectiveShowsTopBar)
        vm.toggleTopBar() // no-op off main page
        #expect(!vm.showsTopBar)

        // Back to Fleet: hidden again, then Expand & Restore
        vm.selectedTab = .fleet
        #expect(!vm.effectiveShowsTopBar)
        vm.toggleTopBar()
        #expect(vm.effectiveShowsTopBar)

        vm.toggleExpand()
        #expect(vm.isExpanded)
        #expect(!vm.showsTopBar)
        #expect(!vm.isChatDrawerOpen)

        vm.toggleExpand()
        #expect(!vm.isExpanded)
        #expect(vm.showsTopBar)
        #expect(vm.isChatDrawerOpen)
    }

    @Test("HiveDeckMenuBar installs menus in Scintora order")
    func menuBarScintoraOrder() {
        let vm = SwarmViewModel(useFixtureSwarm: true, autoStartNetworking: false)
        let app = NSApplication.shared
        HiveDeckMenuBar.install(on: app, vm: vm)
        let titles = app.mainMenu?.items.compactMap { $0.submenu?.title } ?? []
        #expect(titles == ["HiveDeck", "Swarm", "Edit", "View", "Window"])
    }

    @Test("HiveDeckPalette matches Scintora 1.2.1 tokens and four-surface blur")
    func paletteTokensAndMaterials() {
        let dark = HiveDeckPalette.forLook(.dark)
        let light = HiveDeckPalette.forLook(.light)
        let huddy = HiveDeckPalette.forLook(.huddy)
        let slate = HiveDeckPalette.forLook(.slate)

        #expect(dark.isNative && dark.isDark)
        #expect(light.isNative && !light.isDark)
        #expect(!huddy.isNative && !slate.isNative)

        #expect(dark.panelRadius == 12 && dark.controlRadius == 7)
        #expect(light.panelRadius == 12 && light.controlRadius == 7)

        #expect(dark.glassSpec(for: .window).material == .underWindowBackground)
        #expect(dark.glassSpec(for: .bar).material == .titlebar)
        #expect(dark.glassSpec(for: .side).material == .sidebar)
        #expect(dark.glassSpec(for: .panel).material == .popover)
    }

    @Test("SettingsViewportMetrics picks model catalog columns from real catalog width")
    func settingsCatalogColumnsAndReflow() {
        // 1440x960 drawer closed (~1416 pt pane) -> 2 columns
        let wideClosed = SettingsViewportMetrics.compute(size: CGSize(width: 1416, height: 800))
        #expect(wideClosed.catalogColumnCount == 2)
        #expect(!wideClosed.narrowPane)
        #expect(!wideClosed.wrapThemeSegments)

        // 1440x960 drawer open (~1056 pt pane; pairing ~388, catalog ~640 < 768) -> 1 column (no overlap!)
        let wideOpen = SettingsViewportMetrics.compute(size: CGSize(width: 1056, height: 800))
        #expect(wideOpen.catalogColumnCount == 1)
        #expect(!wideOpen.narrowPane)

        // 1800x1000 drawer open (~1416 pt pane) -> 2 columns
        let xlOpen = SettingsViewportMetrics.compute(size: CGSize(width: 1416, height: 840))
        #expect(xlOpen.catalogColumnCount == 2)

        // 780x560 drawer closed (~756 pt pane) -> 1 column
        let minClosed = SettingsViewportMetrics.compute(size: CGSize(width: 756, height: 420))
        #expect(minClosed.catalogColumnCount == 1)
        #expect(!minClosed.narrowPane)

        // 780x560 drawer open (~456 pt pane) -> narrowPane reflow + wrapped theme segments + 1 column
        let minOpen = SettingsViewportMetrics.compute(size: CGSize(width: 456, height: 420))
        #expect(minOpen.narrowPane)
        #expect(minOpen.wrapThemeSegments)
        #expect(minOpen.catalogColumnCount == 1)
    }

    @Test("Header never intersects macOS traffic-light rect at any window size or tab")
    func headerClearsTrafficLightsAtAllSizes() {
        let trafficLights = CGRect(x: 0, y: 0, width: 78, height: 28)
        let sizes: [CGSize] = [
            CGSize(width: 780, height: 560),
            CGSize(width: 860, height: 640),
            CGSize(width: 1280, height: 780),
            CGSize(width: 1440, height: 960),
        ]
        for tab in HiveDeckTab.allCases {
            for sz in sizes {
                let vm = SwarmViewModel(useFixtureSwarm: true, initialTab: tab, initialTheme: .light, autoStartNetworking: false)
                let hosting = NSHostingView(rootView: HiveDeckRootView(vm: vm, inlineSheetsForSnapshot: true).frame(width: sz.width, height: sz.height))
                hosting.frame = NSRect(origin: .zero, size: sz)
                hosting.layoutSubtreeIfNeeded()

                // Collect NSTextField labels containing "HiveDeck" (not the centered title strip)
                var queue: [NSView] = [hosting]
                while !queue.isEmpty {
                    let v = queue.removeFirst()
                    queue.append(contentsOf: v.subviews)
                    if let tf = v as? NSTextField {
                        let txt = tf.stringValue
                        if txt == "HiveDeck" {
                            // Convert to top-left origin coordinates matching macOS window chrome
                            let rectInHost = tf.convert(tf.bounds, to: hosting)
                            let topY = hosting.isFlipped ? rectInHost.minY : (sz.height - rectInHost.maxY)
                            let topRect = CGRect(x: rectInHost.minX, y: topY, width: rectInHost.width, height: rectInHost.height)
                            #expect(!topRect.intersects(trafficLights), "Header '\(txt)' at \(topRect) intersected traffic lights on \(tab.rawValue) at \(sz)")
                        }
                    }
                }
            }
        }
    }

    @Test("Settings rendered model cards never overlap and theme segments never collapse to single letters")
    func settingsRenderedLayoutNoOverlap() {
        let cases: [(CGSize, Bool)] = [
            (CGSize(width: 1440, height: 960), false),
            (CGSize(width: 1440, height: 960), true),
            (CGSize(width: 1800, height: 1000), true),
            (CGSize(width: 780, height: 560), false),
            (CGSize(width: 780, height: 560), true),
        ]
        let modelTitles = Set(MLXModelDescriptor.curatedCatalog.map(\.displayName))
        let themeTitles = Set(HiveDeckThemeMode.allCases.map(\.title))

        for (sz, drawerOpen) in cases {
            let vm = SwarmViewModel(
                useFixtureSwarm: true,
                initialTab: .settings,
                initialTheme: .light,
                openChatDrawer: drawerOpen,
                autoStartNetworking: false
            )
            let hosting = NSHostingView(rootView: HiveDeckRootView(vm: vm, inlineSheetsForSnapshot: true).frame(width: sz.width, height: sz.height))
            hosting.frame = NSRect(origin: .zero, size: sz)
            hosting.layoutSubtreeIfNeeded()

            var titleFrames: [(String, CGRect)] = []
            var queue: [NSView] = [hosting]
            while !queue.isEmpty {
                let v = queue.removeFirst()
                queue.append(contentsOf: v.subviews)
                if let tf = v as? NSTextField {
                    let s = tf.stringValue
                    let rect = tf.convert(tf.bounds, to: hosting)
                    if modelTitles.contains(s), rect.width > 1, rect.height > 1 {
                        titleFrames.append((s, rect))
                        // Every visible model title must stay inside the window bounds
                        #expect(rect.minX >= -1 && rect.maxX <= sz.width + 1, "Model title '\(s)' overflowed at \(sz) drawer=\(drawerOpen)")
                    }
                    if themeTitles.contains(s), rect.width > 1, rect.height > 1 {
                        // Theme segment labels must have reasonable width (never collapsed to 1 letter < 24 pt)
                        #expect(rect.width >= 24, "Theme segment '\(s)' collapsed to width \(rect.width) at \(sz) drawer=\(drawerOpen)")
                    }
                }
            }
            // No two rendered model title frames may overlap each other
            for i in 0..<titleFrames.count {
                for j in (i + 1)..<titleFrames.count {
                    #expect(!titleFrames[i].1.intersects(titleFrames[j].1), "Model titles '\(titleFrames[i].0)' and '\(titleFrames[j].0)' overlapped at \(sz) drawer=\(drawerOpen)")
                }
            }
        }
    }

    @Test("Sentence-case label helper preserves acronyms and converts all-caps headings")
    func sentenceCaseAcronyms() {
        let light = HiveDeckPalette.forLook(.light)
        #expect(light.label("PRESETS") == "Presets")
        #expect(light.label("LIVE SELF-HEAL & EVENT FEED") == "Live self-heal & event feed")
        #expect(light.label("LAYER 1 · MLX COMPUTE ROLE") == "Layer 1 · MLX compute role")
        #expect(light.label("MLX COMPOSITOR · NEURALSPLICE-INSPIRED") == "MLX compositor · NeuralSplice-inspired")
        #expect(light.label("ACTIVE SCOPE & KV POLICY") == "Active scope & KV policy")
    }


    @Test("Settings heading and punctuated labels preserve technical acronyms")
    func settingsHeadingPreservesAcronyms() {
        for look in [HiveDeckLook.light, .dark] {
            let p = HiveDeckPalette.forLook(look)
            #expect(p.label(SettingsTabView.heading) == "Settings · models, pairing, web research, API bridge & appearance")
            #expect(p.label("CONNECT TO API, MCP, TLS, MLX, HF, KV") == "Connect to API, MCP, TLS, MLX, HF, KV")
            #expect(p.label("ROUTES (API) / CPU-GPU & TLS/MCP") == "Routes (API) / CPU-GPU & TLS/MCP")
            #expect(p.label("JOIN PEER · ORDERED HOST / IP / TAILSCALE FALLBACK") == "Join peer · ordered host / IP / Tailscale fallback")
            #expect(p.label("POOLED 3-MAC SWARM BUDGET (70B)") == "Pooled 3-Mac swarm budget (70B)")
            #expect(p.label("USERLAND METAL/IOKIT · WI-FI") == "Userland Metal/IOKit · Wi-Fi")
            #expect(p.label("SANDBOXED RUN_CMD · EXPLICIT APPROVAL") == "Sandboxed run_cmd · explicit approval")
            #expect(p.displayLabel("USER") == "User")
            #expect(p.displayLabel("MLX SWARM") == "MLX swarm")
            #expect(p.displayLabel("PASS") == "Pass")
            #expect(p.displayLabel("Flagship Swarm Coder") == "Flagship Swarm Coder")
        }
        #expect("CONNECT TO API, MCP & HF".suiteTitle == "Connect to API, MCP & HF")
        #expect(HiveDeckPalette.forLook(.slate).label(SettingsTabView.heading) == SettingsTabView.heading)
    }


    @Test("Settings header stays on one line and shows the full note", arguments: [HiveDeckThemeMode.light, .dark])
    func settingsHeaderNarrowAndWide(theme: HiveDeckThemeMode) {
        let cases: [(CGSize, Bool)] = [
            (CGSize(width: 780, height: 560), true),
            (CGSize(width: 780, height: 560), false),
            (CGSize(width: 860, height: 640), true),
            (CGSize(width: 860, height: 640), false),
            (CGSize(width: 1440, height: 960), true),
            (CGSize(width: 1440, height: 960), false),
        ]
        for (size, drawer) in cases {
            let vm = SwarmViewModel(useFixtureSwarm: true, initialTab: .settings, initialTheme: theme,
                                    openChatDrawer: drawer, autoStartNetworking: false)
            vm.stopTimers()
            let probe = SettingsHeaderTestProbe()
            let host = NSHostingView(rootView: SettingsHeaderTestRoot(vm: vm, size: size, probe: probe))
            host.frame = NSRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.contentView = nil; window.close() }
            for _ in 0..<3 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            let label = "\(theme) \(Int(size.width))x\(Int(size.height)) drawer=\(drawer)"
            let headings = probe.boxes.filter { $0.part == .heading }
            let notes = probe.boxes.filter { $0.part == .note }
            #expect(headings.count == 1, "\(label): heading count \(headings.count)")
            #expect(notes.count == 1, "\(label): note count \(notes.count)")
            guard let heading = headings.first, let note = notes.first else { continue }

            #expect(heading.lines == 1, "\(label): heading has \(heading.lines) lines")
            #expect(!heading.truncated, "\(label): heading truncated at this size")
            #expect(!note.truncated, "\(label): note truncated")
            let intersection = heading.rect.intersection(note.rect)
            #expect(intersection.isNull || intersection.width < 0.5 || intersection.height < 0.5,
                    "\(label): heading \(heading.rect) intersects note \(note.rect)")
            for (name, box) in [("heading", heading), ("note", note)] {
                #expect(box.rect.minX >= 0 && box.rect.maxX <= size.width && box.rect.minY >= 0 && box.rect.maxY <= size.height,
                        "\(label): \(name) outside window: \(box.rect)")
                for other in probe.boxes where other.part == nil {
                    let overlap = box.rect.intersection(other.rect)
                    #expect(overlap.isNull || overlap.width <= 1.5 || overlap.height <= 3,
                            "\(label): \(name) \(box.rect) overlaps other text \(other.rect)")
                }
            }
            if size.width == 1440 {
                #expect(abs(heading.rect.midY - note.rect.midY) < 3, "\(label): wide header should keep both on one row")
            } else if drawer {
                #expect(note.rect.minY >= heading.rect.maxY - 0.5, "\(label): narrow note should be below heading")
            }
        }
    }

}

struct SettingsHeaderTestBox {
    let part: SettingsHeaderTextAttribute.Part?
    let rect: CGRect
    let lines: Int
    let truncated: Bool
}
@MainActor final class SettingsHeaderTestProbe { var boxes: [SettingsHeaderTestBox] = [] }
struct SettingsHeaderTestRoot: View {
    let vm: SwarmViewModel
    let size: CGSize
    let probe: SettingsHeaderTestProbe
    var body: some View {
        HiveDeckRootView(vm: vm, inlineSheetsForSnapshot: true)
            .frame(width: size.width, height: size.height)
            .overlayPreferenceValue(Text.LayoutKey.self) { layouts in
                GeometryReader { geo in
                    let _ = record(layouts, geo)
                    Color.clear
                }
            }
    }
    private func record(_ layouts: Text.LayoutKey.Value, _ geo: GeometryProxy) {
        probe.boxes = layouts.compactMap { item in
            let rects = item.layout.map { $0.typographicBounds.rect }
            guard let first = rects.first else { return nil }
            let origin = geo[item.origin]
            var part: SettingsHeaderTextAttribute.Part?
            for line in item.layout {
                for run in line {
                    if let attr = run[SettingsHeaderTextAttribute.self] { part = attr.part }
                }
            }
            return SettingsHeaderTestBox(part: part, rect: rects.dropFirst().reduce(first) { $0.union($1) }
                .offsetBy(dx: origin.x, dy: origin.y),
                lines: rects.count, truncated: item.layout.isTruncated)
        }
    }
}
