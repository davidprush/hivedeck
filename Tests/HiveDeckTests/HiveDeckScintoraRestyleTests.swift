import Testing
import AppKit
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
}
