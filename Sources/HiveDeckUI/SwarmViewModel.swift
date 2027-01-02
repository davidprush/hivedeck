import Foundation
import SwiftUI
import Observation
import HiveDeckCore
import HiveDeckDiscovery
import HiveDeckTelemetry
import HiveDeckMLX
import HiveDeckModelFit
import HiveDeckResilience

public enum HiveDeckTab: String, CaseIterable, Identifiable, Sendable {
    case fleet = "FLEET"
    case chat = "CHAT"
    case telemetry = "TELEMETRY"
    case resilience = "RESILIENCE"
    case settings = "SETTINGS"

    public var id: String { rawValue }

    /// Sentence-case title for Scintora-standard chrome and menus.
    public var chromeTitle: String {
        switch self {
        case .fleet: return "Fleet"
        case .chat: return "Chat"
        case .telemetry: return "Telemetry"
        case .resilience: return "Resilience"
        case .settings: return "Settings"
        }
    }

    /// Parses canonical 5-tab names and routes legacy "MODELS" shortcuts cleanly to `.settings`.
    public static func from(rawOrLegacy raw: String) -> HiveDeckTab? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch normalized {
        case "MODELS", "MODEL", "MODELS_ADVISOR", "MODELS-ADVISOR":
            return .settings
        default:
            return HiveDeckTab(rawValue: normalized)
        }
    }
}

public struct SwarmFeedEntry: Identifiable, Equatable, Sendable {
    public enum Kind: String, Sendable {
        case heartbeat = "HEARTBEAT"
        case recovery = "SELF-HEAL"
        case link = "LINK"
        case parity = "PARITY"
        case audit = "DOCTOR"
    }

    public let id: String
    public let timestamp: Date
    public let kind: Kind
    public let roleTag: String
    public let message: String
    public let isAlert: Bool

    public init(id: String = UUID().uuidString, timestamp: Date = Date(), kind: Kind, roleTag: String, message: String, isAlert: Bool = false) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.roleTag = roleTag
        self.message = message
        self.isAlert = isAlert
    }
}

private final class LatestRosterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshot: ClusterRosterSnapshot?
    func set(_ value: ClusterRosterSnapshot) { lock.withLock { snapshot = value } }
    func get() -> ClusterRosterSnapshot? { lock.withLock { snapshot } }
}

@MainActor
@Observable
public final class SwarmViewModel {
    public var selectedTab: HiveDeckTab = .fleet

    /// Routes canonical tab names and legacy "MODELS" shortcuts cleanly to `.settings`.
    public func navigateToTab(rawOrLegacy raw: String) {
        if let tab = HiveDeckTab.from(rawOrLegacy: raw) {
            selectedTab = tab
        }
    }

    /// Legacy Models shortcut routed to unified Settings + Models view.
    public func openModelsSettings() {
        selectedTab = .settings
    }
    public private(set) var themeMode: HiveDeckThemeMode = .system
    /// Whether macOS is dark, used only while System is selected.
    var systemIsDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    public var plan: SwarmPlan
    public var compositor: CompositorMetrics
    public var pendingPreview: PlanActionPreview?
    public var undoStack: [UndoRecord] = []
    public var showPairingSheet: Bool = false
    public var pairSheetStep: PairMacStep = .find
    public var pairSheetPeerName: String = "Sample Mac Studio"

    // Scintora shared tab bar hide & expand state (applies on main .fleet page only).
    public var showsTopBar: Bool = true
    public var isExpanded: Bool = false
    private var savedChatDrawerBeforeExpand: Bool = false

    /// Top bar hides only on the main Fleet page, matching Scintora MainView.swift.
    public var effectiveShowsTopBar: Bool {
        showsTopBar || selectedTab != .fleet
    }

    public func toggleTopBar() {
        guard selectedTab == .fleet else { return }
        showsTopBar.toggle()
        if showsTopBar { isExpanded = false }
    }

    public func toggleExpand() {
        guard selectedTab == .fleet else { return }
        if isExpanded {
            isExpanded = false
            showsTopBar = true
            isChatDrawerOpen = savedChatDrawerBeforeExpand
        } else {
            savedChatDrawerBeforeExpand = isChatDrawerOpen
            isExpanded = true
            showsTopBar = false
            isChatDrawerOpen = false
        }
    }

    /// Hook installed by HiveDeckAppDelegate to open the AppKit pop-out Chat window.
    public var onOpenChatPopout: (@MainActor () -> Void)? = nil
    public var discoveredPeers: [DiscoveredPeer] = []
    public var pairingCode: String = "000000"
    public var pairingRemainingText: String = "5:00"
    public var localTLSFingerprint: String = ""

    /// Settings display only. Fixture/demo renders show a masked placeholder; runtime TLS pinning is unchanged.
    public var settingsFingerprintDisplay: String {
        fixtureMode ? "sha256: <masked-fixture>" : "\(localTLSFingerprint)…"
    }
    public var listeningPort: UInt16 = 0

    // Manual pairing form state (preserved on error)
    public var manualHost: String = ""
    public var manualPort: String = ""
    public var manualCode: String = ""
    public var pairingErrorMessage: String?
    public var pairingSuccessMessage: String?
    public var isPairingInFlight: Bool = false

    // MLX Inference & Parity state
    public var promptInput: String = "Explain in one crisp sentence why Apple Silicon unified memory speeds up MLX inference."
    public var isRunningInference: Bool = false
    public var lastInferenceResult: InferenceResult?
    public var lastParityResult: ParityGateResult?
    public var inferenceErrorMessage: String?

    // Shared Chat Store (synced across CHAT tab, Fleet slide-over drawer, and Pop-Out macOS Window)
    public var chatMessages: [HiveDeckChatMessage] = []
    public var chatDraft: String = ""
    public var isChatDrawerOpen: Bool = false

    // HiveDeck 2.0.0: Memory Guardrail, Live Telemetry & Cancellable Inference
    public var hardwareMemoryProfile: HardwareMemoryProfile = HardwareMemoryProfile.current()
    public var liveTelemetry: InferenceTelemetrySnapshot = InferenceTelemetrySnapshot()
    public var lastCancelLatencyMs: Double?

    // HiveDeck 2.4.0: Model-Fit Advisor & Per-Reply Calibration
    public var advisorContextTokens: Int = 8192
    /// Explicit user override from the fit-table context picker. When nil, Chat uses each model's own recommendedContextTokens.
    public var advisorContextOverrideTokens: Int? = nil

    public func setAdvisorContextTokens(_ tokens: Int) {
        advisorContextTokens = tokens
        advisorContextOverrideTokens = tokens
    }

    public func effectiveChatContextTokens(for descriptor: MLXModelDescriptor) -> Int {
        let requested = advisorContextOverrideTokens ?? descriptor.recommendedContextTokens
        return min(descriptor.maxContextTokens, requested)
    }
    public var preferredKVBits: Int? = 4
    public var showModelFitMatrix: Bool = true
    public let speedCalibrationStore: SpeedCalibrationStore

    // HiveDeck 2.1.0: Unified Swarm Scope, Topology Selection, 60s Rolling History & Role Presets
    public var modelAdvisorScope: ModelAdvisorScope = .singleMac
    public var selectedTopologyNodeID: String?
    public var telemetryHistory: TelemetryHistoryBuffer = TelemetryHistoryBuffer()
    public var activeRolePreset: RolePreset? = .balanced
    internal var activeInferenceTask: Task<Void, Never>?
    private var activeTurnFirstTokenTime: CFAbsoluteTime?

    // HiveDeck 2.0.0: Scoped Project Workspace
    public let workspaceManager = ProjectWorkspaceManager()
    public var showWorkspacePanel: Bool = false
    public var workspaceRootName: String?
    public var workspaceAccessMode: WorkspaceAccessMode = .readOnly
    public var workspaceFiles: [WorkspaceTreeEntry] = []
    public var workspaceSearchQuery: String = ""
    public var workspaceSearchHits: [WorkspaceSearchHit] = []
    public var workspaceSelectedFile: String?
    public var workspaceSelectedFileContent: String = ""
    public var workspacePatches: [ProposedPatch] = []
    public var workspaceCommands: [PendingCommandRequest] = []
    public var workspacePrefixDigest: String?
    public var workspaceStatusMessage: String?

    // HiveDeck 2.0.0: Web Search & Research Mode
    public let webResearchService = WebResearchService()
    public var researchModeEnabled: Bool = false
    public var webSearchSettings: WebSearchSettings = WebSearchSettings()
    public var lastResearchResult: WebResearchResult?
    public var isSearchingWeb: Bool = false

    // HiveDeck 2.0.0: Opt-In Local API Bridge (Loopback 127.0.0.1:11435)
    public var apiBridgeConfig: LocalAPIBridgeConfig = LocalAPIBridgeConfig()
    public var apiBridgeRunning: Bool = false
    public var apiBridgeStatusText: String = "Off (loopback 127.0.0.1:11435/v1 · opt-in)"
    internal var localAPIServer: LocalAPIBridgeServer?

    // Resilience & Event Feed
    public var doctorReport: DoctorHealthReport?
    public var eventFeed: [SwarmFeedEntry] = []
    public var statusBanner: String?

    private let planner = RolePlanner()
    public let identity: NodeIdentity
    public let discovery: PeerDiscoveryService
    public let telemetryCollector: UserlandTelemetryCollector
    public let mlxEngine: MLXRuntimeEngine
    public let resilienceEngine: ResilienceEngine
    public let persistenceStore: FleetPersistenceStore
    public let addressConfigStore: PeerAddressConfigStore
    public var localTailscaleEndpoint: String = ""
    public var tailscaleEndpointStatus: String?

    private var telemetryTimer: Timer?
    private var heartbeatCounter: Int = 0
    private var probeTickCounter: Int = 0
    private var clusterID: String = UUID().uuidString
    /// Cluster IDs this Mac left. A delayed removal roster from one of them must not unenroll this Mac again after it re-pairs.
    private var retiredClusterIDs: Set<String> = []
    private var clusterKeyRotation: Task<Void, Never>?
    private var isMeshSyncInFlight: Bool = false
    private var missedProbeCounts: [String: Int] = [:]
    private var lastAuthenticatedContact: [String: Date] = [:]
    private var appNapActivity: NSObjectProtocol?
    private let rosterBox = LatestRosterBox()
    /// Peers for which the current unreachable/OFFLINE transition has already been logged (dedupe).
    private var offlineAnnouncedPeers: Set<String> = []
    /// Signature of the last ring-heartbeat line appended; unchanged heartbeats are not repeated.
    private var lastHeartbeatSignature: String?
    private var recentPathNotes: [String: Date] = [:]
    private let fixtureMode: Bool
    private let autoStartNetworking: Bool
    private let appearanceStore: AppearanceStore
    private var appearanceObservation: NSKeyValueObservation?

    public init(
        useFixtureSwarm: Bool = false,
        initialTab: HiveDeckTab = .fleet,
        initialTheme: HiveDeckThemeMode? = nil,
        openChatDrawer: Bool = false,
        fixtureNodeCount: Int = 4,
        fixtureOfflineCount: Int = 0,
        fixtureLinkFallback: Bool = false,
        fixtureOfflineDedupe: Bool = false,
        fixtureFallbackLocalViewpoint: Bool = false,
        fixtureLongNames: Bool = false,
        fixtureNotice: Bool = false,
        fixtureV2Scenario: String? = nil,
        persistenceStore: FleetPersistenceStore = FleetPersistenceStore(),
        autoStartNetworking: Bool = true
    ) {
        self.fixtureMode = useFixtureSwarm
        self.persistenceStore = persistenceStore
        self.addressConfigStore = PeerAddressConfigStore(
            configURL: persistenceStore.storeURL
                .deletingLastPathComponent()
                .appendingPathComponent("peer-addresses.json")
        )
        self.autoStartNetworking = autoStartNetworking
        self.selectedTab = initialTab
        let storeDir = persistenceStore.storeURL.deletingLastPathComponent()
        self.speedCalibrationStore = SpeedCalibrationStore(
            storageURL: useFixtureSwarm ? nil : storeDir.appendingPathComponent("speed-calibration.json")
        )
        self.appearanceStore = AppearanceStore(directory: storeDir)
        if let initialTheme {
            self.themeMode = initialTheme
        } else if !useFixtureSwarm, case .loaded(let saved) = appearanceStore.load() {
            self.themeMode = saved
        }
        self.isChatDrawerOpen = openChatDrawer

        let id = useFixtureSwarm ? NodeIdentity() : persistenceStore.loadOrCreateIdentity()
        self.identity = id
        self.localTLSFingerprint = id.shortFingerprint
        self.discovery = PeerDiscoveryService(identity: id)
        if !useFixtureSwarm {
            let addrConfig = self.addressConfigStore.load()
            if let ts = addrConfig.localTailscaleEndpoint, !ts.isEmpty {
                self.localTailscaleEndpoint = ts
                self.discovery.setAdvertisedAlternateHosts([ts])
            }
            for profile in addrConfig.profiles {
                self.discovery.setOrderedAddresses(
                    nodeID: profile.id,
                    hosts: profile.addresses,
                    port: profile.defaultPort
                )
            }
        }
        self.telemetryCollector = UserlandTelemetryCollector()
        self.mlxEngine = MLXRuntimeEngine()
        self.resilienceEngine = ResilienceEngine()

        if useFixtureSwarm {
            let built = Self.makeGenericFixtureSwarm(localIdentity: id)
            var fixturePlan = built.plan
            let keep = max(1, min(fixtureNodeCount, fixturePlan.nodes.count))
            if keep < fixturePlan.nodes.count {
                fixturePlan.nodes = Array(fixturePlan.nodes.prefix(keep))
            }
            var fixtureFeed = built.feed
            if fixtureLongNames {
                let longNames = ["Node-A": "Living-Room-Mac-Studio", "Node-B": "Design-Team-MacBook-Pro", "Node-C": "Kitchen-Mac-mini", "Node-D": "Upstairs-MacBook-Air"]
                for i in fixturePlan.nodes.indices {
                    fixturePlan.nodes[i].displayName = longNames[fixturePlan.nodes[i].displayName] ?? fixturePlan.nodes[i].displayName
                }
            }
            if fixtureNodeCount > fixturePlan.nodes.count, let spare = fixturePlan.nodes.last {
                for n in fixturePlan.nodes.count..<min(fixtureNodeCount, 8) {
                    var extra = spare
                    let letter = ["E", "F", "G", "H"][n - 4]
                    extra.id = "fixture-node-\(letter.lowercased())"
                    extra.displayName = fixtureLongNames ? "Studio-Render-Mac-\(letter)" : "Node-\(letter)"
                    extra.hostAddress = "node-\(letter.lowercased()).local"
                    fixturePlan.nodes.append(extra)
                }
            }
            if fixtureNotice { self.statusBanner = "Node-B is now Draft · the change applies on the next request" }
            let offlineCount = max(0, min(fixtureOfflineCount, max(0, fixturePlan.nodes.count - 1)))
            if offlineCount > 0 {
                let offlineTargets = fixturePlan.nodes.filter { !$0.isLocal }.suffix(offlineCount)
                for target in offlineTargets {
                    if let idx = fixturePlan.nodes.firstIndex(where: { $0.id == target.id }) {
                        fixturePlan.nodes[idx].lastSeen = Date().addingTimeInterval(-185)
                    }
                    let (updated, summary) = planner.markNodeOfflineAndFailover(plan: fixturePlan, nodeID: target.id)
                    fixturePlan = updated
                    if let summary {
                        fixtureFeed.insert(
                            SwarmFeedEntry(kind: .recovery, roleTag: "DOCTOR", message: summary, isAlert: true),
                            at: 0
                        )
                    }
                }
            }
            if fixtureLinkFallback {
                // Thunderbolt path to Node-B dropped; Ethernet fallback keeps Node-B online.
                fixturePlan.nodes = Array(fixturePlan.nodes.prefix(3))
                if let bIdx = fixturePlan.nodes.firstIndex(where: { $0.displayName == "Node-B" }) {
                    fixturePlan.nodes[bIdx].linkType = .ethernet
                    fixturePlan.nodes[bIdx].linkRTTMs = 0.8
                    fixturePlan.nodes[bIdx].linkGoodputGbps = InterfaceClassifier.estimatedBandwidthGbps(for: .ethernet)
                    fixturePlan.nodes[bIdx].hostAddress = "node-b-eth.local"
                    fixturePlan.nodes[bIdx].lifecycleState = .active
                    fixturePlan.nodes[bIdx].footnote = "paired · TLS pinned · fallback path"
                }
                if let cIdx = fixturePlan.nodes.firstIndex(where: { $0.displayName == "Node-C" }) {
                    fixturePlan.nodes[cIdx].linkType = .ethernet
                }
                fixtureFeed = [
                    SwarmFeedEntry(kind: .link, roleTag: "DOCTOR", message: "Node-B Thunderbolt path dropped · fell back to ETHERNET · peer stays online", isAlert: false),
                    SwarmFeedEntry(kind: .link, roleTag: "OWNER", message: "Node-B endpoint switched to Ethernet path · persisted atomically", isAlert: false)
                ] + fixtureFeed.filter { !$0.message.contains("Thunderbolt Bridge") }
            }
            if fixtureFallbackLocalViewpoint {
                // Viewpoint of the Mac whose own Thunderbolt cable was unplugged: its peers are now reached over Wi-Fi.
                fixturePlan.nodes = Array(fixturePlan.nodes.prefix(3))
                for i in fixturePlan.nodes.indices {
                    fixturePlan.nodes[i].linkType = .wifi
                    fixturePlan.nodes[i].linkRTTMs = 3.0
                    fixturePlan.nodes[i].linkGoodputGbps = InterfaceClassifier.estimatedBandwidthGbps(for: .wifi)
                    if !fixturePlan.nodes[i].isLocal {
                        fixturePlan.nodes[i].lifecycleState = .active
                    }
                }
                fixtureFeed = [
                    SwarmFeedEntry(kind: .link, roleTag: "DOCTOR", message: "Node-B THUNDERBOLT path dropped · fell back to WI-FI · peer stays online", isAlert: false),
                    SwarmFeedEntry(kind: .link, roleTag: "DOCTOR", message: "Node-C THUNDERBOLT path dropped · fell back to WI-FI · peer stays online", isAlert: false)
                ] + fixtureFeed.filter { !$0.message.contains("Thunderbolt Bridge") }
            }
            self.plan = fixturePlan
            self.compositor = built.compositor
            self.eventFeed = fixtureFeed
            if fixtureFallbackLocalViewpoint {
                // Heartbeat ticks with unchanged ring state must not add repeated lines.
                for _ in 0..<4 { self.recordRingHeartbeat() }
            }
            if fixtureOfflineDedupe {
                // Replay a true disconnect: repeated failed probes must log the OFFLINE line exactly once.
                if let target = self.plan.nodes.last(where: { !$0.isLocal }) {
                    for _ in 0..<8 {
                        self.handlePeerReachability(peerID: target.id, reachable: false)
                    }
                }
            }
            self.chatMessages = [
                HiveDeckChatMessage(
                    role: .user,
                    content: "State in one crisp sentence why Apple Silicon unified memory accelerates MLX inference."
                ),
                HiveDeckChatMessage(
                    role: .assistant,
                    content: "Apple Silicon's unified memory lets CPU and GPU share model weights and KV caches with zero PCIe copies, enabling high-bandwidth MLX token generation across the swarm.",
                    metrics: ChatTurnMetrics(
                        decodeTokPerSec: 158.4,
                        prefillTokPerSec: 1420,
                        tokensGenerated: 32,
                        prefixCacheHitRate: 0.86,
                        deviceName: "Device(gpu, 0)"
                    )
                )
            ]
            self.telemetryHistory = TelemetryHistoryBuffer.seededFixture()
            if self.plan.activeNodes.count > 1 {
                self.modelAdvisorScope = .pooledSwarm
            }
            if let scenario = fixtureV2Scenario {
                self.applyV2FixtureScenario(scenario)
            }
        } else {
            let localInfo = LocalHostDetector.detect()
            let initialSnap = telemetryCollector.sample()
            let localLink = InterfaceClassifier.localLink(onlinePeerLinks: [])
            let localNode = SwarmNode(
                id: id.nodeID,
                displayName: localInfo.displayName,
                chipName: localInfo.chipName,
                memoryTotalGB: localInfo.memoryTotalGB,
                hostAddress: "localhost",
                port: 0,
                linkType: localLink,
                linkRTTMs: 0.2,
                linkGoodputGbps: InterfaceClassifier.estimatedBandwidthGbps(for: localLink),
                computeRole: .coordinator,
                resilience: ResilienceFlags(owner: true, doctor: true, witness: true),
                lifecycleState: .active,
                tlsFingerprint: id.tlsFingerprint,
                isLocal: true,
                lastSeen: Date(),
                telemetry: initialSnap,
                footnote: "this Mac · runs HiveDeck"
            )
            var initialNodes: [SwarmNode] = [localNode]
            var loadedModelID = MLXModelDescriptor.defaultCatalog[0].modelID
            var loadedModelGB = MLXModelDescriptor.defaultCatalog[0].estimatedMemoryGB
            var loadedRevision = 1
            var loadedFeed: [SwarmFeedEntry] = [
                SwarmFeedEntry(kind: .heartbeat, roleTag: "OWNER", message: "Local coordinator \(localInfo.displayName) online · pure-userland telemetry active", isAlert: false),
                SwarmFeedEntry(kind: .heartbeat, roleTag: "DOCTOR", message: "Metal/IOKit 1 Hz HUD running (zero admin prompts)", isAlert: false),
                SwarmFeedEntry(kind: .link, roleTag: "WITNESS", message: "Ready for 6-digit TLS-pinned peer pairing via Bonjour or manual host", isAlert: false)
            ]

            if let saved = persistenceStore.load() {
                self.clusterID = saved.clusterID
                if let savedPSK = saved.clusterPSK, !savedPSK.isEmpty {
                    discovery.setClusterPSK(savedPSK)
                }
                loadedModelID = saved.modelID.isEmpty ? loadedModelID : saved.modelID
                loadedModelGB = saved.estimatedModelGB > 0 ? saved.estimatedModelGB : loadedModelGB
                loadedRevision = max(1, saved.revision)
                if let savedRes = saved.localResilience {
                    initialNodes[0].resilience = savedRes
                }
                if let savedLocalModelsEnabled = saved.localModelsEnabled {
                    initialNodes[0].localModelsEnabled = savedLocalModelsEnabled
                }
                // Local surviving Mac must remain online Coordinator + Owner until peers reconnect
                initialNodes[0].computeRole = .coordinator
                initialNodes[0].resilience.owner = true
                initialNodes[0].resilience.doctor = true
                initialNodes[0].resilience.witness = true

                for peer in saved.peers where peer.id != id.nodeID {
                    initialNodes.append(peer.toOfflineSwarmNode())
                    discovery.restorePersistedPeer(
                        nodeID: peer.id,
                        host: peer.hostAddress,
                        port: peer.port,
                        psk: peer.clusterPSK,
                        tlsFingerprint: peer.tlsFingerprint,
                        publicKeyBase64: peer.publicKeyBase64
                    )
                    if let alternates = peer.alternateHosts, !alternates.isEmpty {
                        discovery.restoreAlternatePaths(nodeID: peer.id, hosts: alternates, port: peer.port)
                    }
                }
                if !saved.peers.isEmpty {
                    loadedFeed.insert(
                        SwarmFeedEntry(
                            kind: .link,
                            roleTag: "OWNER",
                            message: "Reloaded \(saved.peers.count) saved peer\(saved.peers.count == 1 ? "" : "s") · background reconnect probes active",
                            isAlert: false
                        ),
                        at: 0
                    )
                }
            }

            self.plan = SwarmPlan(
                modelID: loadedModelID,
                estimatedModelGB: loadedModelGB,
                distributionMode: .singleNode,
                nodes: initialNodes,
                revision: loadedRevision
            )
            self.compositor = CompositorMetrics(
                prefixCacheHitRate: 0.0,
                speculativeAcceptRate: 0.0,
                speedupVsSingleMac: 1.0,
                draftDepth: 2,
                parityStatus: .pending
            )
            self.eventFeed = loadedFeed
        }

        if autoStartNetworking {
            if !fixtureMode {
                appNapActivity = ProcessInfo.processInfo.beginActivity(
                    options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                    reason: "HiveDeck swarm peer health & telemetry"
                )
            }
            wireDiscovery()
            startTimers()
        }
    }

    public var palette: HiveDeckPalette {
        HiveDeckPalette.forLook(themeMode.look(systemIsDark: systemIsDark))
    }

    /// Settings, Appearance. Fixture runs never touch the saved choice.
    public func selectTheme(_ mode: HiveDeckThemeMode) {
        themeMode = mode
        applyAppearance()
        if !fixtureMode, !appearanceStore.save(mode) {
            statusBanner = "Theme applied but not saved · the appearance settings file could not be read or written"
        }
    }

    /// Follows macOS light and dark changes while the app runs.
    public func followSystemAppearance() {
        guard appearanceObservation == nil else { return }
        appearanceObservation = NSApplication.shared.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.readSystemAppearance() }
        }
        applyAppearance()
    }

    /// Dark and Light pin native controls and materials to the chosen appearance; every other choice leaves macOS in charge.
    private func applyAppearance() {
        guard let app = NSApp else { return }
        switch themeMode {
        case .dark: app.appearance = NSAppearance(named: .darkAqua)
        case .light: app.appearance = NSAppearance(named: .aqua)
        case .system, .huddy, .slate: app.appearance = nil
        }
        readSystemAppearance()
    }

    private func readSystemAppearance() {
        guard let app = NSApp, app.appearance == nil else { return }
        let dark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        if systemIsDark != dark { systemIsDark = dark }
    }

    public var quorumStatus: QuorumStatus {
        resilienceEngine.verifyQuorum(in: plan)
    }

    public var availableLinks: [LinkType] {
        // Show the paths actually in use to linked peers (falls back with them); solo Mac shows its own link.
        let remotes = plan.visibleNodes.filter { !$0.isLocal && $0.lifecycleState != .offline }
        // Offline peers have no path in use, so with none online this Mac's own link is shown.
        let present = Set((remotes.isEmpty ? plan.visibleNodes.filter(\.isLocal) : remotes).map(\.linkType))
        let ordered: [LinkType] = [.thunderbolt, .ethernet, .wifi, .tailscale]
        let filtered = ordered.filter { present.contains($0) }
        if !filtered.isEmpty { return filtered }
        // Never substitute a real link name for a path that is not known.
        return present.contains(.loopback) ? [.loopback] : [.unknown]
    }

    /// Receiving side of pairing: adds the joining Mac, or refreshes it when it was already listed.
    func registerPairedPeer(_ newNode: SwarmNode) {
        let wasMultiNode = plan.visibleNodes.count >= 2
        if let idx = plan.nodes.firstIndex(where: { $0.id == newNode.id }) {
            plan.nodes[idx].telemetry = newNode.telemetry
            plan.nodes[idx].lastSeen = Date()
            plan.nodes[idx].port = newNode.port
            plan.nodes[idx].hostAddress = newNode.hostAddress
            plan.nodes[idx].lifecycleState = .active
            // Paired again: the label from before no longer applies, even if the new one is unknown.
            plan.nodes[idx].linkType = newNode.linkType
            plan.nodes[idx].linkRTTMs = newNode.linkRTTMs
            plan.nodes[idx].linkGoodputGbps = newNode.linkGoodputGbps
        } else {
            var nodeToAdd = newNode
            // Host keeps Coordinator + Owner; joining Mac gets Sharded Worker (never duplicate Coordinator)
            nodeToAdd.computeRole = .shardedWorker
            nodeToAdd.resilience.owner = false
            plan.nodes.append(nodeToAdd)
        }
        plan.distributionMode = .pipeline
        if wasMultiNode {
            plan.revision += 1
        }
        plan.updatedAt = Date()
        appendFeed(kind: .link, roleTag: "OWNER", message: "Paired \(newNode.displayName) (TLS pinned · \(newNode.linkType.rawValue)) · gossiping cluster roster (epoch \(plan.revision))")
        persistFleet()
        _ = currentRosterSnapshot()
    }

    private func wireDiscovery() {
        let collector = self.telemetryCollector
        discovery.setTelemetryProvider {
            collector.sample()
        }
        let box = self.rosterBox
        box.set(currentRosterSnapshot())
        discovery.setClusterRosterProvider {
            box.get() ?? ClusterRosterSnapshot(clusterID: "default", epoch: 1, modelID: "", estimatedModelGB: 0.25, distributionMode: .singleNode, members: [])
        }
        discovery.setOnDiscoveredPeersChanged { [weak self] peers in
            Task { @MainActor in
                guard let self else { return }
                self.discoveredPeers = peers
                // Bonjour service names are legitimate alternate paths for known peers (link fallback candidates).
                for discovered in peers {
                    if let known = self.plan.nodes.first(where: { !$0.isLocal && $0.displayName == discovered.displayName }) {
                        let port = known.port > 0 ? known.port : PeerDiscoveryService.defaultPeerPort
                        self.discovery.noteAlternatePath(nodeID: known.id, host: discovered.host, port: port)
                    }
                }
                // If Bonjour discovers a known offline peer by displayName, refresh its host if needed and probe
                var shouldProbe = false
                for discovered in peers {
                    if let idx = self.plan.nodes.firstIndex(where: { !$0.isLocal && $0.displayName == discovered.displayName && $0.lifecycleState == .offline }) {
                        let peerID = self.plan.nodes[idx].id
                        let currentPort = self.plan.nodes[idx].port > 0 ? self.plan.nodes[idx].port : PeerDiscoveryService.defaultPeerPort
                        if !discovered.host.isEmpty && (self.plan.nodes[idx].hostAddress.isEmpty || self.plan.nodes[idx].hostAddress == "localhost") {
                            self.plan.nodes[idx].hostAddress = discovered.host
                            self.discovery.restorePersistedPeer(
                                nodeID: peerID,
                                host: discovered.host,
                                port: currentPort,
                                psk: self.discovery.endpoint(for: peerID)?.psk ?? self.discovery.currentClusterPSK(),
                                tlsFingerprint: self.plan.nodes[idx].tlsFingerprint,
                                publicKeyBase64: self.discovery.allPublicKeys()[peerID] ?? ""
                            )
                        }
                        shouldProbe = true
                    }
                }
                if shouldProbe && !self.fixtureMode && !self.isMeshSyncInFlight {
                    self.broadcastRosterUpdate()
                }
            }
        }
        discovery.setOnPeerLinkChanged { [weak self] peerID, host, port, linkType in
            Task { @MainActor in
                guard let self else { return }
                // A path without an interface can still be known: the connection itself stayed on this Mac.
                let hostIsLoopback = host.lowercased() == "localhost" || host.hasPrefix("127.") || host == "::1"
                let onThisMac = linkType == .unknown && (hostIsLoopback || self.discovery.currentPath(for: peerID) == .loopback)
                self.applyPeerPathInUse(peerID: peerID, host: host, port: port, linkType: onThisMac ? .loopback : linkType)
            }
        }
        discovery.setOnPeerEndpointUpdated { [weak self] peerID, host, port in
            Task { @MainActor in
                guard let self else { return }
                if let idx = self.plan.nodes.firstIndex(where: { $0.id == peerID && !$0.isLocal }) {
                    let changed = self.plan.nodes[idx].hostAddress != host || self.plan.nodes[idx].port != port
                    if changed {
                        self.plan.nodes[idx].hostAddress = host
                        self.plan.nodes[idx].port = port
                        self.persistFleet()
                        if !self.fixtureMode && !self.isMeshSyncInFlight {
                            self.broadcastRosterUpdate()
                        }
                    }
                }
            }
        }
        discovery.setOnPeerPaired { [weak self] newNode in
            guard let self else { return nil }
            let sem = DispatchSemaphore(value: 0)
            Task { @MainActor in
                self.registerPairedPeer(newNode)
                sem.signal()
            }
            _ = sem.wait(timeout: .now() + 2.0)
            return box.get()
        }
        discovery.setOnRosterReceived { [weak self] incomingRoster, forceAdopt in
            Task { @MainActor in
                guard let self else { return }
                // Hard invariant: if a higher-epoch authenticated roster omits this Mac, we were removed/unenrolled.
                // Never adopt the sender's node list without self — cleanly unenroll to a solo 1-Mac swarm!
                if !incomingRoster.excludesLocalNode(self.identity.nodeID) {
                    self.retiredClusterIDs.remove(incomingRoster.clusterID)
                }
                if !forceAdopt && incomingRoster.excludesLocalNode(self.identity.nodeID) && self.retiredClusterIDs.contains(incomingRoster.clusterID) {
                    return
                }
                if !forceAdopt && incomingRoster.epoch > self.plan.revision && incomingRoster.excludesLocalNode(self.identity.nodeID) {
                    self.unenrollToSolo(reason: "Unenrolled from remote swarm · running solo")
                    return
                }
                let prevPlan = self.plan
                let prevCount = prevPlan.visibleNodes.count
                if forceAdopt || incomingRoster.epoch > prevPlan.revision {
                    self.clusterID = incomingRoster.clusterID
                }
                var merged = prevPlan.merging(roster: incomingRoster, localNodeID: self.identity.nodeID, forceAdopt: forceAdopt)
                // Hard invariant: localNode must NEVER be absent or marked removed/offline
                if let localIdx = merged.nodes.firstIndex(where: { $0.id == self.identity.nodeID }) {
                    merged.nodes[localIdx].isLocal = true
                    if merged.nodes[localIdx].lifecycleState == .removed || merged.nodes[localIdx].lifecycleState == .offline {
                        merged.nodes[localIdx].lifecycleState = .active
                    }
                } else if let prevLocal = prevPlan.nodes.first(where: { $0.id == self.identity.nodeID }) {
                    merged.nodes.insert(prevLocal, at: 0)
                }
                // A roster cannot give a usable address for its sender; use the one this Mac saw it connect from.
                for endpoint in self.discovery.allKnownEndpoints() {
                    if let idx = merged.nodes.firstIndex(where: { $0.id == endpoint.nodeID && !$0.isLocal && $0.hostAddress.isEmpty }) {
                        merged.nodes[idx].hostAddress = endpoint.host
                    }
                }
                let membershipOrRolesChanged = !merged.hasIdenticalMembershipAndRoles(as: prevPlan) || merged.visibleNodes.count != prevCount
                self.plan = merged
                if membershipOrRolesChanged {
                    self.appendFeed(
                        kind: .link,
                        roleTag: "OWNER",
                        message: "Synced cluster roster (epoch \(self.plan.revision) · \(self.plan.visibleNodes.count) Macs)"
                    )
                    self.persistFleet()
                }
            }
        }
        discovery.setOnPeerTelemetryReceived { [weak self] peerID, snap in
            Task { @MainActor in
                guard let self else { return }
                if let idx = self.plan.nodes.firstIndex(where: { $0.id == peerID }) {
                    if self.plan.nodes[idx].lifecycleState == .offline {
                        self.handlePeerReachability(peerID: peerID, reachable: true)
                    }
                    self.plan.nodes[idx].telemetry = snap
                    self.plan.nodes[idx].lastSeen = Date()
                }
            }
        }
        discovery.setOnPeerReachabilityChanged { [weak self] peerID, reachable in
            Task { @MainActor in
                self?.handlePeerReachability(peerID: peerID, reachable: reachable)
            }
        }

        Task {
            do {
                let (port, session) = try await discovery.startHosting(port: 0, advertiseBonjour: true, preferDefaultPort: !fixtureMode)
                self.listeningPort = port
                if let localIdx = self.plan.nodes.firstIndex(where: { $0.isLocal }) {
                    self.plan.nodes[localIdx].port = port
                }
                self.pairingCode = session.code
                self.pairingRemainingText = session.formattedRemaining
                self.discovery.startBrowsing()
                if !self.fixtureMode && !self.discovery.allKnownEndpoints().isEmpty {
                    let roster = self.currentRosterSnapshot()
                    await self.discovery.broadcastRosterAndTelemetry(roster)
                }
            } catch {
                let fallback = PairingCodeSession(hostFingerprint: identity.tlsFingerprint)
                self.pairingCode = fallback.code
                self.pairingRemainingText = fallback.formattedRemaining
            }
        }
    }

    public func currentRosterSnapshot() -> ClusterRosterSnapshot {
        let snap = plan.toClusterRoster(clusterID: clusterID, publicKeys: discovery.allPublicKeys())
        rosterBox.set(snap)
        return snap
    }

    public func broadcastRosterUpdate() {
        guard !fixtureMode else { return }
        let roster = currentRosterSnapshot()
        Task {
            await discovery.broadcastRosterAndTelemetry(roster)
        }
    }

    private func startTimers() {
        telemetryTimer?.invalidate()
        telemetryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tickTelemetry()
            }
        }
    }

    public func stopTimers() {
        telemetryTimer?.invalidate()
        telemetryTimer = nil
        if let token = appNapActivity {
            ProcessInfo.processInfo.endActivity(token)
            appNapActivity = nil
        }
        discovery.stopHosting()
        discovery.stopBrowsing()
    }

    private func tickTelemetry() {
        defer { recordTelemetryHistorySample() }
        let snap = telemetryCollector.sample()
        if let localIdx = plan.nodes.firstIndex(where: { $0.isLocal }) {
            if fixtureMode {
                // Keep fixture decode/kv metrics while updating live GPU/RAM/thermal from real local Metal/IOKit
                var merged = plan.nodes[localIdx].telemetry
                merged.gpuUtilizationPercent = snap.gpuUtilizationPercent > 0 ? snap.gpuUtilizationPercent : merged.gpuUtilizationPercent
                merged.memoryUsedGB = snap.memoryUsedGB > 0 ? snap.memoryUsedGB : merged.memoryUsedGB
                merged.swapUsedMB = snap.swapUsedMB
                merged.thermal = snap.thermal
                merged.powerSource = snap.powerSource
                merged.timestamp = snap.timestamp
                plan.nodes[localIdx].telemetry = merged
            } else {
                plan.nodes[localIdx].telemetry = snap
            }
            plan.nodes[localIdx].lastSeen = Date()
        }

        if let session = discovery.currentPairingSession() {
            if session.isExpired {
                regeneratePairingCode()
            } else {
                pairingCode = session.code
                pairingRemainingText = session.formattedRemaining
            }
        }

        // 3s heartbeat probe interval with 4.5s socket timeout + 3-miss hysteresis (~12–15s) to prevent flapping
        probeTickCounter += 1
        if !fixtureMode && probeTickCounter % 3 == 0 && !discovery.allKnownEndpoints().isEmpty && !isMeshSyncInFlight {
            isMeshSyncInFlight = true
            let roster = currentRosterSnapshot()
            Task {
                defer { self.isMeshSyncInFlight = false }
                await self.discovery.broadcastRosterAndTelemetry(roster)
            }
        }

        heartbeatCounter += 1
        if heartbeatCounter % 15 == 0 {
            recordRingHeartbeat()
        }

        // Keep path labels aligned with the interfaces actually up on this Mac (e.g. Thunderbolt unplugged).
        if !fixtureMode {
            reconcileLocalInterfaceState()
        }
    }

    /// Appends a ring heartbeat line only when the ring state (epoch / active / standby / offline) changed.
    public func recordRingHeartbeat() {
        let q = quorumStatus
        let message = "Ring heartbeat OK · epoch \(q.leaseEpoch) · \(plan.activeNodes.count) active / \(plan.standbyNodes.count) standby"
            + (plan.offlineNodes.isEmpty ? "" : " / \(plan.offlineNodes.count) offline")
        guard message != lastHeartbeatSignature else { return }
        lastHeartbeatSignature = message
        appendFeed(kind: .heartbeat, roleTag: "WITNESS", message: message)
    }

    /// Keeps every displayed link in step with what is confirmed right now. Runs once a second.
    /// A peer shows the link its newest path evidence confirms, or unknown when that evidence no longer identifies an
    /// interface. Without evidence, whatever label it had is replaced by the current kernel route to the peer, or unknown
    /// when no route identifies a link (including while its name is still being resolved).
    /// LOCAL is shown only while path evidence shows a loopback connection to that peer. Its listed address, which may
    /// come from another Mac, never produces LOCAL.
    /// Offline peers have no path. This Mac's own label follows its peers. Nothing is inferred from which links have
    /// carrier, and callers cannot supply a replacement: the closures only stand in for the live lookups.
    /// observedLink returns .unknown for evidence that identifies no interface, and nil for no evidence.
    public func reconcileLocalInterfaceState(
        thunderboltUp: Bool = InterfaceClassifier.isLinkCarrierActive(.thunderbolt),
        observedLink: ((String) -> LinkType?)? = nil,
        routeLink: ((String) -> LinkType?)? = nil
    ) {
        let observed = observedLink ?? { [discovery] id in discovery.currentPath(for: id) }
        let routed = routeLink ?? { host in InterfaceClassifier.cachedRouteLinkType(forRemoteHost: host) }
        func usable(_ l: LinkType?) -> LinkType? {
            guard let l, l != .loopback, l != .unknown, l != .thunderbolt || thunderboltUp else { return nil }
            return l
        }

        for peer in plan.nodes where !peer.isLocal && peer.lifecycleState != .removed {
            func show(_ link: LinkType) {
                applyPeerPathInUse(peerID: peer.id, host: peer.hostAddress, port: peer.port, linkType: link)
            }
            if peer.lifecycleState == .offline {
                if peer.linkType != .unknown { show(.unknown) }
                continue
            }
            let evidence = observed(peer.id)
            let link: LinkType
            if let confirmed = usable(evidence) {
                link = confirmed
            } else if evidence == .loopback {
                link = .loopback
            } else {
                // Only a peer without evidence is judged by the route to its listed address.
                link = evidence == nil ? usable(routed(peer.hostAddress)) ?? .unknown : .unknown
            }
            if link != peer.linkType { show(link) }
        }

        guard let localIdx = plan.nodes.firstIndex(where: { $0.isLocal }) else { return }
        let online = plan.nodes.filter { !$0.isLocal && $0.lifecycleState != .removed && $0.lifecycleState != .offline }
        // A stale THUNDERBOLT answer never labels this Mac either.
        let local = InterfaceClassifier.localLink(
            onlinePeerLinks: online.map { $0.linkType == .thunderbolt && !thunderboltUp ? .unknown : $0.linkType },
            routeLink: { usable(routed($0)) }
        )
        if plan.nodes[localIdx].linkType != local {
            plan.nodes[localIdx].linkType = local
            plan.nodes[localIdx].linkGoodputGbps = InterfaceClassifier.estimatedBandwidthGbps(for: local)
        }
    }

    public func regeneratePairingCode() {
        Task {
            do {
                let (port, session) = try await discovery.startHosting(port: listeningPort, advertiseBonjour: true)
                self.listeningPort = port
                self.pairingCode = session.code
                self.pairingRemainingText = session.formattedRemaining
                appendFeed(kind: .link, roleTag: "OWNER", message: "Rotated 6-digit TLS pairing code (expires in 5:00)")
            } catch {
                let session = PairingCodeSession(hostFingerprint: identity.tlsFingerprint)
                self.pairingCode = session.code
                self.pairingRemainingText = session.formattedRemaining
            }
        }
    }

    public func saveLocalTailscaleEndpoint(_ rawValue: String) {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        localTailscaleEndpoint = trimmed
        let alternates = trimmed.isEmpty ? [] : [trimmed]
        discovery.setAdvertisedAlternateHosts(alternates)
        guard !fixtureMode else {
            tailscaleEndpointStatus = trimmed.isEmpty ? "Cleared" : "Saved \(trimmed)"
            return
        }
        var cfg = addressConfigStore.load()
        cfg.localTailscaleEndpoint = trimmed.isEmpty ? nil : trimmed
        cfg.updatedAt = Date()
        do {
            try addressConfigStore.save(cfg)
            tailscaleEndpointStatus = trimmed.isEmpty ? "Cleared" : "Saved to peer-addresses.json"
        } catch {
            tailscaleEndpointStatus = "Save failed: \(error.localizedDescription)"
        }
    }

    public func pairManually() {
        pairingErrorMessage = nil
        pairingSuccessMessage = nil
        let hosts = PeerAddressConfig.parseAddressList(manualHost)
        let code = manualCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hosts.isEmpty else {
            pairingErrorMessage = "Enter one or more peer hostnames/IPs (comma-separated fallback order, e.g. 192.0.2.10, peer.local, peer.example.ts.net)."
            return
        }
        guard let port = UInt16(manualPort.trimmingCharacters(in: .whitespacesAndNewlines)), port > 0 else {
            pairingErrorMessage = "Enter a valid TCP port (1–65535)."
            return
        }
        guard code.count == 6, code.allSatisfy(\.isNumber) else {
            pairingErrorMessage = "Enter the 6-digit numeric pairing code shown on the peer Mac."
            return
        }

        isPairingInFlight = true
        Task {
            defer { self.isPairingInFlight = false }
            do {
                await self.waitForClusterKeyRotation()
                var result: PairedPeerResult
                var attempt = 0
                let retryStarted = Date()
                while true {
                    do {
                        result = try await discovery.pairWithAddresses(hosts: hosts, port: port, code: code)
                        break
                    } catch {
                        attempt += 1
                        // Retry only a brief listener rebind. Wrong codes and unreachable peers fail immediately.
                        let elapsed = Date().timeIntervalSince(retryStarted)
                        if !PairingRetryPolicy.shouldRetry(error, attempt: attempt, elapsed: elapsed) { throw error }
                        try await Task.sleep(for: .milliseconds(150))
                    }
                }
                let winningHost = result.node.hostAddress
                let remoteEpoch = result.verifiedRoster?.payload.epoch ?? 0
                let newEpoch = max(self.plan.revision, remoteEpoch) + 1
                // Unknown stays unknown until a live connection identifies the carrying interface.
                let resolvedLink = result.node.linkType
                let localIsSolo = self.plan.visibleNodes.count <= 1
                let incomingHasMultipleExistingPeers = (result.verifiedRoster?.payload.members.count ?? 0) > 2

                if let verifiedRoster = result.verifiedRoster, localIsSolo && incomingHasMultipleExistingPeers {
                    self.clusterID = verifiedRoster.payload.clusterID
                    self.plan = self.plan.merging(roster: verifiedRoster.payload, localNodeID: self.identity.nodeID, forceAdopt: true)
                    if let idx = self.plan.nodes.firstIndex(where: { $0.id == result.node.id }) {
                        self.plan.nodes[idx].hostAddress = winningHost
                        self.plan.nodes[idx].port = port
                        self.plan.nodes[idx].linkType = resolvedLink
                        self.plan.nodes[idx].lifecycleState = .active
                    }
                    self.plan.revision = newEpoch
                } else {
                    // Coordinator pairing a peer (or re-pairing a previously removed peer):
                    // keep our existing cluster & localNode intact, add/update the peer, bump to max(local, remote) + 1, and gossip!
                    var added = result.node
                    added.hostAddress = winningHost
                    added.port = port
                    added.linkType = resolvedLink
                    added.lifecycleState = .active
                    added.computeRole = .shardedWorker
                    added.resilience.owner = false
                    added.isLocal = false
                    added.footnote = "paired · TLS pinned"
                    if let idx = plan.nodes.firstIndex(where: { $0.id == added.id }) {
                        plan.nodes[idx] = added
                    } else {
                        plan.nodes.append(added)
                    }
                    plan.distributionMode = .pipeline
                    plan.revision = newEpoch
                    plan.updatedAt = Date()
                }
                if !fixtureMode {
                    var addrCfg = addressConfigStore.load()
                    addrCfg.upsertProfile(
                        id: result.node.id,
                        displayName: result.node.displayName,
                        addresses: hosts,
                        defaultPort: port
                    )
                    try? addressConfigStore.save(addrCfg)
                }
                persistFleet()
                broadcastRosterUpdate()
                pairingSuccessMessage = "Paired \(result.node.displayName) via \(winningHost) (\(resolvedLink.rawValue)) · TLS pin \(result.node.tlsFingerprint.prefix(12))…"
                appendFeed(kind: .link, roleTag: "OWNER", message: "TLS-pinned pair succeeded with \(result.node.displayName) via \(winningHost) (\(resolvedLink.rawValue))")
            } catch {
                // Keep user input intact on error
                pairingErrorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Two-Layer Role & Lifecycle Mutations (with Preview/Confirm & Undo)

    public func requestComputeRoleChange(nodeID: String, role: ComputeRole) {
        if let preview = planner.previewComputeRoleChange(plan: plan, nodeID: nodeID, newRole: role) {
            applyPreviewImmediately(preview)
        }
    }

    public func requestToggleResilience(nodeID: String, role: ResilienceRole) {
        if let preview = planner.previewToggleResilience(plan: plan, nodeID: nodeID, role: role) {
            applyPreviewImmediately(preview)
        }
    }

    public func requestJoin(nodeID: String) {
        pendingPreview = planner.previewJoin(plan: plan, nodeID: nodeID)
    }

    public func requestDrain(nodeID: String) {
        pendingPreview = planner.previewDrain(plan: plan, nodeID: nodeID)
    }

    public func requestRemove(nodeID: String) {
        pendingPreview = planner.previewRemove(plan: plan, nodeID: nodeID)
    }

    public func onlineReassignTargets(excluding nodeID: String) -> [SwarmNode] {
        plan.onlineNodes.filter { $0.id != nodeID }
    }

    public func requestReassignRoles(fromNodeID: String, toNodeID: String) {
        if let preview = planner.previewReassignRoles(plan: plan, fromNodeID: fromNodeID, toNodeID: toNodeID) {
            applyPreviewImmediately(preview)
        }
    }

    public func handlePeerReachability(peerID: String, reachable: Bool, offlineThreshold: Int = 3) {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == peerID }),
              !plan.nodes[idx].isLocal,
              plan.nodes[idx].lifecycleState != .removed else {
            return
        }
        if reachable {
            lastAuthenticatedContact[peerID] = Date()
            missedProbeCounts[peerID] = 0
            if plan.nodes[idx].lifecycleState == .offline {
                let name = plan.nodes[idx].displayName
                let (updated, reconnected) = planner.markNodeOnline(plan: plan, nodeID: peerID)
                if reconnected {
                    plan = updated
                    offlineAnnouncedPeers.remove(peerID)
                    statusBanner = "Auto-reconnected \(name) · live telemetry restored"
                    appendFeed(
                        kind: .link,
                        roleTag: "DOCTOR",
                        message: "Auto-reconnected \(name) · live telemetry restored (zero manual re-pairing)"
                    )
                    persistFleet()
                    broadcastRosterUpdate()
                }
            }
        } else {
            // If an authenticated inbound/outbound message succeeded within the last 5s, ignore concurrent probe race
            if let lastOK = lastAuthenticatedContact[peerID], Date().timeIntervalSince(lastOK) < 5.0 {
                return
            }
            let misses = (missedProbeCounts[peerID] ?? 0) + 1
            missedProbeCounts[peerID] = misses
            if misses >= offlineThreshold && plan.nodes[idx].lifecycleState != .offline {
                let (updated, summary) = planner.markNodeOfflineAndFailover(plan: plan, nodeID: peerID)
                plan = updated
                // Record the unreachable/OFFLINE transition exactly once.
                if let summary, !offlineAnnouncedPeers.contains(peerID) {
                    offlineAnnouncedPeers.insert(peerID)
                    statusBanner = summary
                    appendFeed(kind: .recovery, roleTag: "DOCTOR", message: summary, isAlert: true)
                }
                persistFleet()
                broadcastRosterUpdate()
            }
        }
    }

    /// Applies a verified path change (fallback to Ethernet/Wi-Fi, or confirmed return to a preferred path).
    public func applyPeerPathInUse(peerID: String, host: String, port: UInt16, linkType: LinkType) {
        guard let idx = plan.nodes.firstIndex(where: { $0.id == peerID && !$0.isLocal }),
              plan.nodes[idx].lifecycleState != .removed else { return }
        let previousLink = plan.nodes[idx].linkType
        let name = plan.nodes[idx].displayName
        var changed = false
        if !host.isEmpty && plan.nodes[idx].hostAddress != host {
            plan.nodes[idx].hostAddress = host
            changed = true
        }
        // The interface carrying this path is not known: an earlier label no longer applies.
        if linkType == .unknown && previousLink != .unknown {
            plan.nodes[idx].linkType = .unknown
            plan.nodes[idx].linkGoodputGbps = InterfaceClassifier.estimatedBandwidthGbps(for: .unknown)
            changed = true
            if plan.nodes[idx].lifecycleState != .offline {
                appendPathNote("\(name) \(previousLink.rawValue) path no longer confirmed · link not identified yet · peer stays online")
            }
        }
        if port > 0 && plan.nodes[idx].port != port {
            plan.nodes[idx].port = port
            changed = true
        }
        if linkType != .unknown && previousLink != linkType {
            plan.nodes[idx].linkType = linkType
            plan.nodes[idx].linkGoodputGbps = InterfaceClassifier.estimatedBandwidthGbps(for: linkType)
            switch linkType {
            case .thunderbolt: plan.nodes[idx].linkRTTMs = 0.3
            case .ethernet: plan.nodes[idx].linkRTTMs = 0.8
            case .wifi: plan.nodes[idx].linkRTTMs = 3.0
            case .tailscale: plan.nodes[idx].linkRTTMs = 12.0
            default: break
            }
            changed = true
            if plan.nodes[idx].lifecycleState != .offline {
                let better = LinkFallbackPolicy.priority(linkType) < LinkFallbackPolicy.priority(previousLink)
                let newlyKnown = previousLink == .unknown || previousLink == .loopback || linkType == .loopback
                let fixed = newlyKnown
                    ? "\(name) path identified · \(linkType.rawValue)"
                    : better
                    ? "\(name) \(linkType.rawValue) path restored · switched back from \(previousLink.rawValue) · peer stays online"
                    : "\(name) \(previousLink.rawValue) path dropped · fell back to \(linkType.rawValue) · peer stays online"
                if newlyKnown {
                    appendPathNote(fixed)
                } else if eventFeed.first?.message != fixed {
                    appendFeed(kind: .link, roleTag: "DOCTOR", message: fixed)
                }
            }
        }
        if changed {
            persistFleet()
        }
    }

    /// Logs a path becoming known or unknown, at most once a minute per message, so a path that alternates between
    /// the two does not flood the feed. The label itself always changes at once.
    private func appendPathNote(_ message: String) {
        let now = Date()
        recentPathNotes = recentPathNotes.filter { now.timeIntervalSince($0.value) < 60 }
        guard recentPathNotes[message] == nil else { return }
        recentPathNotes[message] = now
        appendFeed(kind: .link, roleTag: "DOCTOR", message: message)
    }

    public func persistFleet() {
        guard !fixtureMode else { return }
        let pubKeys = discovery.allPublicKeys()
        let meshPSK = discovery.currentClusterPSK()
        let fallbackPSK = meshPSK.isEmpty ? (discovery.currentPairingSession()?.code ?? "") : meshPSK
        let localNode = plan.nodes.first(where: { $0.isLocal })
        let remotePeers: [PersistedPeerRecord] = plan.visibleNodes
            .filter { !$0.isLocal }
            .map { node in
                let ep = discovery.endpoint(for: node.id)
                return PersistedPeerRecord(
                    node: node,
                    publicKeyBase64: pubKeys[node.id] ?? "",
                    clusterPSK: ep?.psk ?? fallbackPSK,
                    alternateHosts: {
                        let hosts = self.discovery.alternatePaths(for: node.id).map(\.host)
                        return hosts.isEmpty ? nil : hosts
                    }()
                )
            }
        let record = PersistedFleetRecord(
            clusterID: clusterID,
            clusterPSK: fallbackPSK.isEmpty ? nil : fallbackPSK,
            revision: plan.revision,
            modelID: plan.modelID,
            estimatedModelGB: plan.estimatedModelGB,
            distributionMode: plan.distributionMode,
            localComputeRole: localNode?.computeRole,
            localResilience: localNode?.resilience,
            localModelsEnabled: localNode?.localModelsEnabled,
            peers: remotePeers
        )
        try? persistenceStore.save(record)
    }

    public func confirmPendingPreview() {
        guard let preview = pendingPreview else { return }
        applyPreviewImmediately(preview)
        pendingPreview = nil
    }

    public func cancelPendingPreview() {
        pendingPreview = nil
    }

    /// Cleanly unenrolls this Mac back to a solo 1-Mac swarm (keeping localNode + identity.json, rotating clusterPSK & epoch = 1).
    public func unenrollToSolo(reason: String, logToFeed: Bool = true) {
        let localNode: SwarmNode
        if var existingLocal = plan.nodes.first(where: { $0.id == identity.nodeID || $0.isLocal }) {
            existingLocal.isLocal = true
            existingLocal.lifecycleState = .active
            existingLocal.computeRole = .coordinator
            existingLocal.resilience = ResilienceFlags(owner: true, doctor: true, witness: true)
            existingLocal.footnote = "this Mac · runs HiveDeck"
            localNode = existingLocal
        } else {
            let localInfo = LocalHostDetector.detect()
            localNode = SwarmNode(
                id: identity.nodeID,
                displayName: localInfo.displayName,
                chipName: localInfo.chipName,
                memoryTotalGB: localInfo.memoryTotalGB,
                hostAddress: "localhost",
                port: listeningPort,
                linkType: InterfaceClassifier.localLink(onlinePeerLinks: []),
                computeRole: .coordinator,
                resilience: ResilienceFlags(owner: true, doctor: true, witness: true),
                lifecycleState: .active,
                tlsFingerprint: identity.tlsFingerprint,
                isLocal: true,
                lastSeen: Date(),
                telemetry: telemetryCollector.sample(),
                footnote: "this Mac · runs HiveDeck"
            )
        }

        discovery.removeAllPeers()
        missedProbeCounts.removeAll()
        lastAuthenticatedContact.removeAll()
        retiredClusterIDs.insert(clusterID)
        clusterID = UUID().uuidString
        // Close the listener before this Mac is visible as solo, so a re-pair cannot land on the old cluster key
        // and then lose it when the delayed rotation restarts the listener.
        discovery.suspendHostingKeepingPort()

        plan.nodes = [localNode]
        plan.distributionMode = .singleNode
        plan.revision = 1
        plan.updatedAt = Date()
        _ = currentRosterSnapshot()

        if logToFeed {
            statusBanner = reason
            appendFeed(kind: .recovery, roleTag: "OWNER", message: reason)
        }
        persistFleet()

        clusterKeyRotation = Task {
            await discovery.rotateClusterPSK()
            self.persistFleet()
        }
    }

    /// Waits until the cluster-key rotation started by unenroll has rebound the listener.
    public func waitForClusterKeyRotation() async {
        await clusterKeyRotation?.value
    }

    /// One-click Settings action to clear saved fleet peers and reset this Mac to a clean solo swarm.
    public func resetLocalFleet() {
        undoStack.removeAll()
        unenrollToSolo(reason: "Reset local fleet · cleared saved peers and rotated cluster key")
    }

    private func applyPreviewImmediately(_ preview: PlanActionPreview) {
        let record = UndoRecord(description: preview.summary, previousPlan: plan)
        undoStack.append(record)
        if undoStack.count > 20 { undoStack.removeFirst() }
        plan = preview.proposedPlan
        if preview.kind == .remove {
            // Drop removed node cleanly from plan.nodes so no tombstone leaks into future rosters
            plan.nodes.removeAll { $0.id == preview.nodeID }
            let removedEP = discovery.endpoint(for: preview.nodeID)
            discovery.removePeer(nodeID: preview.nodeID)
            missedProbeCounts.removeValue(forKey: preview.nodeID)
            lastAuthenticatedContact.removeValue(forKey: preview.nodeID)
            statusBanner = preview.summary
            appendFeed(kind: .heartbeat, roleTag: "OWNER", message: preview.summary)
            persistFleet()
            let finalRoster = currentRosterSnapshot()
            if !fixtureMode && autoStartNetworking {
                Task {
                    if let ep = removedEP {
                        await self.discovery.sendFinalRoster(finalRoster, to: ep)
                    }
                    await self.discovery.broadcastRosterAndTelemetry(finalRoster)
                }
            }
            return
        }
        statusBanner = preview.summary
        appendFeed(kind: preview.kind == .reassignRoles ? .recovery : .heartbeat, roleTag: "OWNER", message: preview.summary)
        persistFleet()
        broadcastRosterUpdate()
    }

    public func undoLastChange() {
        guard let last = undoStack.popLast() else { return }
        plan = last.previousPlan
        plan.revision += 1
        statusBanner = "Undid: \(last.description)"
        appendFeed(kind: .recovery, roleTag: "OWNER", message: "Rolled back: \(last.description)")
        persistFleet()
        broadcastRosterUpdate()
    }

    // MARK: - MLX Inference, Parity, Doctor & Self-Heal

    public func toggleChatDrawer() {
        isChatDrawerOpen.toggle()
    }

    public func clearChat() {
        chatMessages.removeAll()
        inferenceErrorMessage = nil
    }

    public func sendChatMessage() {
        let trimmed = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            inferenceErrorMessage = "Enter a message to send to the MLX swarm."
            return
        }
        let check = selectedModelAssessment
        guard check.allowed else {
            inferenceErrorMessage = "\(check.badgeText): \(check.reason)"
            return
        }
        inferenceErrorMessage = nil
        chatMessages.append(HiveDeckChatMessage(role: .user, content: trimmed))
        chatDraft = ""
        isRunningInference = true
        let activePlan = plan
        let doResearch = researchModeEnabled
        let searchSettings = webSearchSettings
        let prefixDigest = workspacePrefixDigest

        let assistantID = UUID().uuidString
        chatMessages.append(HiveDeckChatMessage(id: assistantID, role: .assistant, content: doResearch ? "Searching web & preparing fenced sources…" : "Starting isolated MLX worker…"))

        activeInferenceTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isRunningInference = false
                self.isSearchingWeb = false
                self.activeInferenceTask = nil
            }
            do {
                var effectivePrompt = trimmed
                var citations: [WebCitation] = []
                if doResearch {
                    self.isSearchingWeb = true
                    let research = try await self.webResearchService.research(query: trimmed, settings: searchSettings, fetchTopN: 2)
                    self.lastResearchResult = research
                    citations = research.citations
                    self.isSearchingWeb = false
                    effectivePrompt = research.fencedContext + "\n\nUser Question: " + trimmed
                }

                let descriptor = self.selectedModelDescriptor
                let effectiveContextLimit = self.effectiveChatContextTokens(for: descriptor)
                let req = InferenceRequest(
                    prompt: effectivePrompt,
                    modelID: activePlan.modelID,
                    maxTokens: 256,
                    deterministic: true,
                    kvBits: self.preferredKVBits ?? 4,
                    maxContextTokens: effectiveContextLimit,
                    projectPrefixDigest: prefixDigest
                )

                let sendStart = CFAbsoluteTimeGetCurrent()
                self.activeTurnFirstTokenTime = nil

                let finalCitations = citations
                let res = try await self.mlxEngine.runStreamingInference(
                    request: req,
                    plan: activePlan,
                    profile: self.hardwareMemoryProfile,
                    telemetryCollector: self.telemetryCollector,
                    onEvent: { [weak self] event in
                        Task { @MainActor in
                            guard let self else { return }
                            if case .token(let tok, let snap) = event {
                                if self.activeTurnFirstTokenTime == nil {
                                    self.activeTurnFirstTokenTime = CFAbsoluteTimeGetCurrent()
                                }
                                self.liveTelemetry = snap
                                if let idx = self.chatMessages.firstIndex(where: { $0.id == assistantID }) {
                                    let prev = self.chatMessages[idx].content
                                    let base = (prev.hasPrefix("Starting isolated") || prev.hasPrefix("Searching web")) ? "" : prev
                                    self.chatMessages[idx] = HiveDeckChatMessage(id: assistantID, role: .assistant, content: base + tok, citations: finalCitations)
                                }
                            }
                        }
                    }
                )
                self.lastInferenceResult = res
                self.compositor = self.mlxEngine.compositorMetrics
                let monotonicTTFTMs = self.activeTurnFirstTokenTime.map { max(0, ($0 - sendStart) * 1000.0) } ?? res.ttftMs
                let contextLimit = res.contextLimitTokens ?? effectiveContextLimit
                let contextUsed = res.promptTokens + res.tokensGenerated
                let metrics = ChatTurnMetrics(
                    decodeTokPerSec: res.decodeTokPerSec,
                    prefillTokPerSec: res.prefillTokPerSec,
                    tokensGenerated: res.tokensGenerated,
                    prefixCacheHitRate: res.prefixCacheHitRate,
                    deviceName: res.deviceName,
                    ttftMs: (monotonicTTFTMs * 10).rounded() / 10.0,
                    wiredVRAMPercent: res.wiredVRAMPercent,
                    kvCacheMB: res.kvCacheMB,
                    schemaVersion: 1,
                    queueMs: res.queueMs,
                    loadMs: res.loadMs,
                    promptTokens: res.promptTokens,
                    contextUsedTokens: contextUsed,
                    contextLimitTokens: contextLimit,
                    truncatedTokens: res.truncatedTokens,
                    status: res.usedRealMLX ? .completed : .stub,
                    isStubWorker: !res.usedRealMLX
                )
                if res.usedRealMLX, res.tokensGenerated >= 2, res.decodeTokPerSec > 0,
                   let localNode = self.plan.visibleNodes.first(where: { $0.isLocal }) {
                    self.speedCalibrationStore.record(
                        chipName: localNode.chipName,
                        modelID: res.modelID,
                        quantization: descriptor.quantization,
                        contextTokens: contextLimit,
                        decodeTokPerSec: res.decodeTokPerSec
                    )
                }
                if let idx = self.chatMessages.firstIndex(where: { $0.id == assistantID }) {
                    self.chatMessages[idx] = HiveDeckChatMessage(id: assistantID, role: .assistant, content: res.generatedText, metrics: metrics, citations: citations)
                }
                if let localIdx = self.plan.nodes.firstIndex(where: { $0.isLocal }) {
                    self.plan.nodes[localIdx].telemetry.decodeTokPerSec = res.decodeTokPerSec
                    self.plan.nodes[localIdx].telemetry.prefillTokPerSec = res.prefillTokPerSec
                    self.plan.nodes[localIdx].telemetry.kvCacheHitRate = res.prefixCacheHitRate
                }
                self.appendFeed(
                    kind: .parity,
                    roleTag: "DOCTOR",
                    message: String(format: "Chat MLX turn: %.1f tok/s decode · TTFT %.0f ms · %d/%d ctx", res.decodeTokPerSec, metrics.ttftMs, contextUsed, contextLimit)
                )
            } catch is CancellationError {
                self.inferenceErrorMessage = "Inference cancelled."
                self.finalizeCancelledChatMessage(id: assistantID, citations: [], contextLimit: self.effectiveChatContextTokens(for: self.selectedModelDescriptor))
            } catch let err as MLXRuntimeError where err == .cancelled {
                self.inferenceErrorMessage = "Inference cancelled."
                self.finalizeCancelledChatMessage(id: assistantID, citations: [], contextLimit: self.effectiveChatContextTokens(for: self.selectedModelDescriptor))
            } catch {
                self.inferenceErrorMessage = error.localizedDescription
            }
        }
    }

    private func finalizeCancelledChatMessage(id: String, citations: [WebCitation], contextLimit: Int) {
        guard let idx = chatMessages.firstIndex(where: { $0.id == id }) else { return }
        let existing = chatMessages[idx]
        let snap = liveTelemetry
        let partialMetrics = ChatTurnMetrics(
            decodeTokPerSec: snap.decodeTokPerSec,
            prefillTokPerSec: snap.prefillTokPerSec,
            tokensGenerated: max(0, snap.contextTokensUsed),
            prefixCacheHitRate: snap.prefixCacheHitRate,
            deviceName: plan.visibleNodes.first(where: { $0.isLocal })?.chipName ?? "Apple Silicon GPU",
            ttftMs: snap.ttftMs,
            wiredVRAMPercent: snap.wiredVRAMPercent,
            kvCacheMB: snap.kvCacheMB,
            schemaVersion: 1,
            contextUsedTokens: snap.contextTokensUsed > 0 ? snap.contextTokensUsed : nil,
            contextLimitTokens: contextLimit,
            status: .cancelled
        )
        chatMessages[idx] = HiveDeckChatMessage(
            id: existing.id,
            role: .assistant,
            content: existing.content,
            timestamp: existing.timestamp,
            metrics: partialMetrics,
            citations: citations
        )
    }

    public func runInferencePrompt() {
        let prompt = promptInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            inferenceErrorMessage = "Enter a prompt to run MLX inference."
            return
        }
        let check = selectedModelAssessment
        guard check.allowed else {
            inferenceErrorMessage = "\(check.badgeText): \(check.reason)"
            return
        }
        inferenceErrorMessage = nil
        isRunningInference = true
        let activePlan = plan
        let req = InferenceRequest(
            prompt: prompt,
            modelID: plan.modelID,
            maxTokens: 128,
            deterministic: true,
            kvBits: 4,
            maxContextTokens: selectedModelDescriptor.recommendedContextTokens,
            projectPrefixDigest: workspacePrefixDigest
        )

        activeInferenceTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isRunningInference = false
                self.activeInferenceTask = nil
            }
            do {
                let res = try await self.mlxEngine.runStreamingInference(
                    request: req,
                    plan: activePlan,
                    profile: self.hardwareMemoryProfile,
                    telemetryCollector: self.telemetryCollector,
                    onEvent: { event in
                        if case .token(_, let snap) = event {
                            Task { @MainActor in self.liveTelemetry = snap }
                        }
                    }
                )
                self.lastInferenceResult = res
                self.compositor = self.mlxEngine.compositorMetrics
                if let localIdx = self.plan.nodes.firstIndex(where: { $0.isLocal }) {
                    self.plan.nodes[localIdx].telemetry.decodeTokPerSec = res.decodeTokPerSec
                    self.plan.nodes[localIdx].telemetry.prefillTokPerSec = res.prefillTokPerSec
                    self.plan.nodes[localIdx].telemetry.kvCacheHitRate = res.prefixCacheHitRate
                }
                self.appendFeed(
                    kind: .parity,
                    roleTag: "DOCTOR",
                    message: String(format: "MLX inference complete: %.1f tok/s decode · %d tokens on %@", res.decodeTokPerSec, res.tokensGenerated, res.deviceName)
                )
            } catch is CancellationError {
                self.inferenceErrorMessage = "Inference cancelled."
            } catch let err as MLXRuntimeError where err == .cancelled {
                self.inferenceErrorMessage = "Inference cancelled."
            } catch {
                self.inferenceErrorMessage = error.localizedDescription
            }
        }
    }

    public func runParityGate() {
        let prompt = promptInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectivePrompt = prompt.isEmpty ? "List three benefits of Apple Silicon unified memory." : prompt
        inferenceErrorMessage = nil
        isRunningInference = true
        let activePlan = plan

        Task {
            defer { self.isRunningInference = false }
            do {
                let res = try await mlxEngine.runParityGate(
                    prompt: effectivePrompt,
                    modelID: activePlan.modelID,
                    maxTokens: 28,
                    plan: activePlan,
                    telemetryCollector: telemetryCollector
                )
                self.lastParityResult = res
                self.compositor = mlxEngine.compositorMetrics
                self.appendFeed(
                    kind: .parity,
                    roleTag: "DOCTOR",
                    message: res.summary,
                    isAlert: !res.passed
                )
            } catch {
                self.inferenceErrorMessage = error.localizedDescription
            }
        }
    }

    public func runDoctorAudit() {
        let activePlan = plan
        let parity = lastParityResult
        Task {
            let (ready, detail) = await mlxEngine.checkRuntimeReadiness()
            let report = resilienceEngine.runDoctorAudit(
                plan: activePlan,
                mlxReady: ready,
                mlxDetail: detail,
                parityResult: parity
            )
            self.doctorReport = report
            self.appendFeed(
                kind: .audit,
                roleTag: "DOCTOR",
                message: "Audit: \(report.passCount) pass, \(report.warnCount) warn, \(report.failCount) fail",
                isAlert: !report.overallPassed
            )
        }
    }

    public func triggerSelfHealSimulation(nodeID: String? = nil) {
        let targetID = nodeID
            ?? plan.activeNodes.first(where: { $0.computeRole == .shardedWorker || $0.computeRole == .draftSpeculator })?.id
            ?? plan.activeNodes.first?.id
        guard let targetID else { return }

        let prevPlan = plan
        let (updated, event) = resilienceEngine.executeSelfHeal(
            plan: plan,
            failedNodeID: targetID,
            reason: "Link timeout / missed 3 heartbeats",
            speculator: mlxEngine.speculator
        )
        undoStack.append(UndoRecord(description: "Self-heal drain of \(event.failedNodeName)", previousPlan: prevPlan))
        plan = updated
        compositor.draftDepth = mlxEngine.speculator.draftDepth
        appendFeed(
            kind: .recovery,
            roleTag: "DOCTOR",
            message: event.actionsTaken.joined(separator: " "),
            isAlert: true
        )
    }

    internal func appendFeed(kind: SwarmFeedEntry.Kind, roleTag: String, message: String, isAlert: Bool = false) {
        eventFeed.insert(SwarmFeedEntry(kind: kind, roleTag: roleTag, message: message, isAlert: isAlert), at: 0)
        if eventFeed.count > 24 { eventFeed.removeLast() }
    }

    /// Generic, 100% system-agnostic fixture swarm for UI snapshot verification (zero fleet names or IPs).
    public static func makeGenericFixtureSwarm(localIdentity: NodeIdentity) -> (plan: SwarmPlan, compositor: CompositorMetrics, feed: [SwarmFeedEntry]) {
        let nodeA = SwarmNode(
            id: localIdentity.nodeID,
            displayName: "Node-A",
            chipName: "Apple Silicon Ultra · 128 GB",
            memoryTotalGB: 128,
            hostAddress: "localhost",
            port: 51420,
            linkType: .thunderbolt,
            linkRTTMs: 0.3,
            linkGoodputGbps: 18.0,
            computeRole: .coordinator,
            resilience: ResilienceFlags(owner: true, doctor: false, witness: false),
            lifecycleState: .active,
            tlsFingerprint: localIdentity.tlsFingerprint,
            isLocal: true,
            telemetry: NodeTelemetrySnapshot(
                gpuUtilizationPercent: 62,
                memoryUsedGB: 14.2,
                memoryTotalGB: 128,
                swapUsedMB: 128,
                kvCacheHitRate: 0.88,
                kvPressurePercent: 55,
                decodeTokPerSec: 58.2,
                prefillTokPerSec: 1420,
                thermal: .nominal,
                decodeHistory: [48, 52, 55, 51, 56, 59, 57, 60, 58, 58.2],
                prefillHistory: [1200, 1340, 1280, 1410, 1390, 1450, 1400, 1420]
            ),
            footnote: "this Mac · runs HiveDeck"
        )

        let nodeB = SwarmNode(
            id: "fixture-node-b",
            displayName: "Node-B",
            chipName: "Apple Silicon Max · 64 GB",
            memoryTotalGB: 64,
            hostAddress: "node-b.local",
            port: 51421,
            linkType: .thunderbolt,
            linkRTTMs: 0.4,
            linkGoodputGbps: 17.0,
            computeRole: .shardedWorker,
            resilience: ResilienceFlags(owner: false, doctor: true, witness: false),
            lifecycleState: .active,
            tlsFingerprint: "a1b2c3d4e5f60718293a4b5c6d7e8f90",
            isLocal: false,
            telemetry: NodeTelemetrySnapshot(
                gpuUtilizationPercent: 71,
                memoryUsedGB: 11.8,
                memoryTotalGB: 64,
                swapUsedMB: 64,
                kvCacheHitRate: 0.84,
                kvPressurePercent: 61,
                decodeTokPerSec: 51.6,
                prefillTokPerSec: 1310,
                thermal: .nominal,
                decodeHistory: [44, 46, 49, 50, 52, 49, 51, 53, 51.6],
                prefillHistory: [1150, 1220, 1290, 1250, 1300, 1330, 1310]
            ),
            footnote: "paired · TLS pinned"
        )

        let nodeC = SwarmNode(
            id: "fixture-node-c",
            displayName: "Node-C",
            chipName: "Apple Silicon · 24 GB",
            memoryTotalGB: 24,
            hostAddress: "node-c.local",
            port: 51422,
            linkType: .wifi,
            linkRTTMs: 3.1,
            linkGoodputGbps: 0.94,
            computeRole: .draftSpeculator,
            resilience: ResilienceFlags(owner: false, doctor: false, witness: true),
            lifecycleState: .active,
            tlsFingerprint: "1029384756abcdef1029384756abcdef",
            isLocal: false,
            telemetry: NodeTelemetrySnapshot(
                gpuUtilizationPercent: 44,
                memoryUsedGB: 8.2,
                memoryTotalGB: 24,
                swapUsedMB: 42,
                kvCacheHitRate: nil,
                kvPressurePercent: 34,
                decodeTokPerSec: 0,
                prefillTokPerSec: 0,
                thermal: .nominal,
                decodeHistory: [24, 28, 35, 31, 38, 40, 39, 44],
                prefillHistory: [420, 460, 440, 500, 480, 510, 495]
            ),
            footnote: "paired · runs small draft model"
        )

        let nodeD = SwarmNode(
            id: "fixture-node-d",
            displayName: "Node-D",
            chipName: "Apple Silicon · 16 GB",
            memoryTotalGB: 16,
            hostAddress: "node-d.local",
            port: 51423,
            linkType: .ethernet,
            linkRTTMs: 0.8,
            linkGoodputGbps: 9.4,
            computeRole: .standby,
            resilience: ResilienceFlags(owner: false, doctor: false, witness: false),
            lifecycleState: .standby,
            tlsFingerprint: "fedcba9876543210fedcba9876543210",
            isLocal: false,
            telemetry: NodeTelemetrySnapshot(
                gpuUtilizationPercent: 3,
                memoryUsedGB: 5.1,
                memoryTotalGB: 16,
                swapUsedMB: 0,
                kvCacheHitRate: nil,
                kvPressurePercent: 0,
                decodeTokPerSec: 0,
                prefillTokPerSec: 0,
                thermal: .nominal,
                decodeHistory: [2, 3, 2, 4, 3, 3, 3],
                prefillHistory: [10, 12, 10, 11, 10, 10]
            ),
            footnote: "paired · ready to join"
        )

        let plan = SwarmPlan(
            modelID: "mlx-community/Qwen2.5-0.5B-Instruct-4bit",
            estimatedModelGB: 0.25,
            distributionMode: .pipeline,
            nodes: [nodeA, nodeB, nodeC, nodeD],
            revision: 4
        )

        let comp = CompositorMetrics(
            prefixCacheHitRate: 0.86,
            speculativeAcceptRate: 0.71,
            speedupVsSingleMac: 1.9,
            draftDepth: 3,
            parityStatus: .pass
        )

        let feed: [SwarmFeedEntry] = [
            SwarmFeedEntry(kind: .heartbeat, roleTag: "OWNER", message: "Lease epoch 4 attested · Node-A coordinating 2 pipeline shards", isAlert: false),
            SwarmFeedEntry(kind: .heartbeat, roleTag: "DOCTOR", message: "All 4 nodes Nominal · peak swap 128 MB (< 2 GB cap) · TLS pins valid", isAlert: false),
            SwarmFeedEntry(kind: .heartbeat, roleTag: "WITNESS", message: "Quorum ring healthy (Node-A ↔ Node-B ↔ Node-C) · Node-D warm standby", isAlert: false),
            SwarmFeedEntry(kind: .parity, roleTag: "DOCTOR", message: "Parity Gate PASS · bit-exact match vs single-Mac reference (1.9× speedup)", isAlert: false),
            SwarmFeedEntry(kind: .link, roleTag: "DOCTOR", message: "Thunderbolt Bridge 0.3 ms / 18 Gb/s · Wi-Fi draft link 3.1 ms / 940 Mb/s", isAlert: false)
        ]

        return (plan, comp, feed)
    }
}
