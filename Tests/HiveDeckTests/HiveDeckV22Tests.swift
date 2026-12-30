import Testing
import Foundation
import CoreGraphics
@testable import HiveDeckCore
@testable import HiveDeckUI

@Suite("HiveDeck 2.2.0 Responsive UI & Unified Settings Tests")
struct HiveDeckV22Tests {

    @Test("Proportional Live Swarm Topology allocates 248:174 ratio at maximized, preferred, and compact widths")
    func proportionalTopologyWidths() {
        // 3 nodes: weight = 3*248 + 2*174 = 1092
        let maxMetrics = TopologyLayoutMetrics.compute(availableWidth: 1388, nodeCount: 3)
        let usableMax: CGFloat = 1388 - 24
        #expect(!maxMetrics.isVerticalFallback)
        #expect(abs(maxMetrics.cardWidth - usableMax * 248 / 1092) < 0.01)
        #expect(abs(maxMetrics.linkWidth - usableMax * 174 / 1092) < 0.01)
        #expect(abs(maxMetrics.cardWidth / maxMetrics.linkWidth - 248.0 / 174.0) < 0.001)
        #expect(maxMetrics.cardWidth > 300) // Grows past legacy 248 pt cap!

        // Compact 3-node window (e.g. 972 pt container -> 948 usable -> ~215 / 151 pt)
        let compactMetrics = TopologyLayoutMetrics.compute(availableWidth: 972, nodeCount: 3)
        #expect(!compactMetrics.isVerticalFallback)
        #expect(compactMetrics.isCompactPill)
        #expect(abs(compactMetrics.cardWidth - 948 * 248 / 1092) < 0.01)
        #expect(abs(compactMetrics.linkWidth - 948 * 174 / 1092) < 0.01)

        // 2-node swarm: weight = 2*248 + 174 = 670
        let twoNode = TopologyLayoutMetrics.compute(availableWidth: 1024, nodeCount: 2)
        #expect(!twoNode.isVerticalFallback)
        #expect(abs(twoNode.cardWidth - 1000 * 248 / 670) < 0.01)
        #expect(abs(twoNode.linkWidth - 1000 * 174 / 670) < 0.01)

        // 4-node swarm at 1440 window: weight = 4*248 + 3*174 = 1514
        let fourNode = TopologyLayoutMetrics.compute(availableWidth: 1388, nodeCount: 4)
        #expect(!fourNode.isVerticalFallback)
        #expect(abs(fourNode.cardWidth - usableMax * 248 / 1514) < 0.01)
        #expect(abs(fourNode.linkWidth - usableMax * 174 / 1514) < 0.01)
    }

    @Test("Topology enforces 190 pt card floor and falls back to vertical stack on narrow windows or open Chat Drawer")
    func topologyCardFloorAndVerticalFallback() {
        // 3 nodes at 840 pt container (816 usable): proportionalCard = 185.3 < 190, remainingLink = (816 - 570)/2 = 123 >= 108 -> horizontal with 190 floor
        let floorMetrics = TopologyLayoutMetrics.compute(availableWidth: 840, nodeCount: 3, chatDrawerOpen: false)
        #expect(!floorMetrics.isVerticalFallback)
        #expect(floorMetrics.cardWidth == 190)
        #expect(abs(floorMetrics.linkWidth - 123) < 0.01)
        #expect(floorMetrics.isCompactPill)

        // Same width with Chat Drawer open -> vertical fallback
        let drawerFallback = TopologyLayoutMetrics.compute(availableWidth: 840, nodeCount: 3, chatDrawerOpen: true)
        #expect(drawerFallback.isVerticalFallback)
        #expect(drawerFallback.cardWidth >= 190)

        // Very narrow window (740 pt container -> remainingLink = (716 - 570)/2 = 73 < 108) -> vertical fallback
        let narrowFallback = TopologyLayoutMetrics.compute(availableWidth: 740, nodeCount: 3, chatDrawerOpen: false)
        #expect(narrowFallback.isVerticalFallback)
        #expect(narrowFallback.cardWidth >= 190)
    }

    @Test("Topology row is centered and Quorum / Return arcs anchor exactly to first and last node card centers")
    func topologyCenteredRowAndArcAnchors() {
        let m = TopologyLayoutMetrics.compute(availableWidth: 1388, nodeCount: 3)
        #expect(abs(m.rowOriginX - (1388 - m.rowWidth) / 2) < 0.01)
        #expect(abs(m.firstCardCenterX - (m.rowOriginX + m.cardWidth / 2)) < 0.01)
        #expect(abs(m.lastCardCenterX - (m.rowOriginX + m.rowWidth - m.cardWidth / 2)) < 0.01)
        // Midpoint of first and last card centers equals container center
        #expect(abs((m.firstCardCenterX + m.lastCardCenterX) / 2 - 1388 / 2) < 0.01)
    }

    @Test("Topology horizontal row height breathes smoothly from 168 pt to 210 pt")
    func topologyBreathingRowHeight() {
        #expect(TopologyLayoutMetrics.breathingRowHeight(forWindowHeight: 560) == 168)
        #expect(TopologyLayoutMetrics.breathingRowHeight(forWindowHeight: 720) == 168)
        #expect(abs(TopologyLayoutMetrics.breathingRowHeight(forWindowHeight: 840) - 189) < 0.01)
        #expect(TopologyLayoutMetrics.breathingRowHeight(forWindowHeight: 960) == 210)
        #expect(TopologyLayoutMetrics.breathingRowHeight(forWindowHeight: 1200) == 210)
    }

    @Test("5-tab navigation folds Models into Settings and routes legacy Models shortcuts cleanly")
    @MainActor
    func fiveTabNavigationAndLegacyModelsRouting() {
        #expect(HiveDeckTab.allCases.count == 5)
        #expect(HiveDeckTab.allCases.map(\.rawValue) == ["FLEET", "CHAT", "TELEMETRY", "RESILIENCE", "SETTINGS"])
        #expect(!HiveDeckTab.allCases.map(\.rawValue).contains("MODELS"))

        #expect(HiveDeckTab.from(rawOrLegacy: "MODELS") == .settings)
        #expect(HiveDeckTab.from(rawOrLegacy: "models") == .settings)
        #expect(HiveDeckTab.from(rawOrLegacy: "models-advisor") == .settings)
        #expect(HiveDeckTab.from(rawOrLegacy: "TELEMETRY") == .telemetry)

        let vm = SwarmViewModel(useFixtureSwarm: true, fixtureNodeCount: 3, autoStartNetworking: false)
        defer { vm.stopTimers() }
        vm.navigateToTab(rawOrLegacy: "models")
        #expect(vm.selectedTab == .settings)

        vm.selectedTab = .fleet
        vm.openModelsSettings()
        #expect(vm.selectedTab == .settings)

        // Legacy fixture scenarios route to .settings
        let vmSingle = SwarmViewModel(useFixtureSwarm: true, fixtureNodeCount: 3, fixtureV2Scenario: "models-single", autoStartNetworking: false)
        defer { vmSingle.stopTimers() }
        #expect(vmSingle.selectedTab == .settings)
    }

    @Test("Unified Settings viewport metrics adapt cleanly across default, compact, and 780x560 minimum sizes")
    func settingsViewportBreakpoints() {
        let wide = SettingsViewportMetrics.compute(size: CGSize(width: 1416, height: 850))
        #expect(!wide.compact)
        #expect(!wide.twoColumn)
        #expect(wide.cardPadding == 10)
        #expect(wide.gap == 8)

        let compact = SettingsViewportMetrics.compute(size: CGSize(width: 980, height: 680))
        #expect(compact.compact)
        #expect(!compact.twoColumn)
        #expect(compact.cardPadding == 8)
        #expect(compact.gap == 6)

        let minimum = SettingsViewportMetrics.compute(size: CGSize(width: 756, height: 456))
        #expect(minimum.compact)
        #expect(minimum.twoColumn)
        #expect(minimum.cardPadding == 8)
        #expect(minimum.gap == 6)
    }
}
