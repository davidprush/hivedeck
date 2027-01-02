import SwiftUI
import HiveDeckCore

/// Steps of Scintora's Pair a Mac flow.
public enum PairMacStep: Int, CaseIterable, Sendable {
    case find = 1
    case compare = 2
    case allow = 3
}

/// Access role offered during Step 3 (Allow) for a newly paired HiveDeck Mac.
public enum PairMacAccess: String, CaseIterable, Identifiable, Sendable {
    case workerAndTelemetry = "Worker & telemetry"
    case coordinatorCapable = "Coordinator & worker"
    case telemetryOnly = "Telemetry only"
    public var id: String { rawValue }
}

/// Three-step Pair a Mac sheet matching ScintoraUI/OtherPages.swift:88-149 (500 pt wide, Find -> Compare -> Allow).
/// Comparison digits are shown in the clear (never masked) per David's Dec 30 scope rule.
public struct PairMacSheetView: View {
    @Bindable var vm: SwarmViewModel
    @Environment(\.suitePalette) private var p

    @State private var manualAddress: String = ""
    @State private var selectedAccess: PairMacAccess = .workerAndTelemetry
    @State private var showHeadlessCLI: Bool = false

    public init(vm: SwarmViewModel) {
        self.vm = vm
    }

    private var currentStep: PairMacStep { vm.pairSheetStep }
    private var peerName: String { vm.pairSheetPeerName }
    private var compareDigits: String { vm.pairingCode }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: p.panelRadius)
        VStack(alignment: .leading, spacing: 0) {
            // Header
            HStack(spacing: 9) {
                Image(systemName: "link")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.blue)
                Text("Pair a Mac")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(p.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                stepIndicator
            }
            .padding(.horizontal, 18)
            .frame(height: 48)
            p.border.frame(height: p.hairline)

            // Body
            VStack(alignment: .leading, spacing: 12) {
                stepContent
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            p.border.frame(height: p.hairline)

            // Footer
            HStack(spacing: 8) {
                stepButtons
            }
            .padding(.horizontal, 18)
            .frame(height: 50)
        }
        .frame(width: 500)
        .background(SuiteBacking(.panel))
        .background(p.card.opacity(p.isNative ? 0.85 : 1.0))
        .clipShape(shape)
        .overlay(shape.strokeBorder(p.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pair a Mac")
        .accessibilityAddTraits(.isModal)
    }

    private var stepIndicator: some View {
        let now = currentStep.rawValue
        let titles = ["Find", "Compare", "Allow"]
        return HStack(spacing: 6) {
            ForEach(1...3, id: \.self) { i in
                Text("\(i) \(titles[i - 1])")
                    .font(.system(size: 11, weight: i == now ? .semibold : .regular))
                    .foregroundStyle(i == now ? p.blue : (i < now ? p.green : p.textMuted))
                if i < 3 {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8))
                        .foregroundStyle(p.textMuted)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var stepContent: some View {
        switch currentStep {
        case .find:
            Text("Open HiveDeck on the other Mac and choose Pair a Mac there as well. Then pick it here. TLS pinning and swarm membership sync automatically.")
                .font(.system(size: 12.5))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 6) {
                let peers: [(name: String, host: String, port: UInt16, detail: String, ready: Bool)] = vm.discoveredPeers.isEmpty
                    ? [
                        ("Sample Mac Studio", "studio-mac.example", 46421, "Ready to pair · Thunderbolt", true),
                        ("Sample MacBook Air", "air-mac.example", 46421, "Choose Pair a Mac there · Wi-Fi", false)
                    ]
                    : vm.discoveredPeers.map {
                        ($0.displayName, $0.host, $0.port, "Ready to pair · \($0.linkType.rawValue.suiteTitle)", true)
                    }

                ForEach(peers.indices, id: \.self) { idx in
                    let peer = peers[idx]
                    HStack(spacing: 9) {
                        Image(systemName: "laptopcomputer")
                            .foregroundStyle(peer.ready ? p.blue : p.textMuted)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(peer.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(p.textPrimary)
                            Text(peer.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(p.textMuted)
                        }
                        .lineLimit(1)
                        Spacer()
                        Button("Connect") {
                            vm.pairSheetPeerName = peer.name
                            vm.manualHost = peer.host
                            vm.manualPort = String(peer.port)
                            vm.pairSheetStep = .compare
                        }
                        .buttonStyle(SuitePush(strong: peer.ready))
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 46)
                    .background(p.track, in: RoundedRectangle(cornerRadius: p.controlRadius))
                }
            }

            HStack(spacing: 8) {
                SuiteEntry("Or an address, such as studio-mac.example", $manualAddress, mono: true)
                Button("Connect") {
                    let trimmed = manualAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                    vm.pairSheetPeerName = trimmed.isEmpty ? "Sample Mac Studio" : trimmed
                    vm.manualHost = trimmed
                    vm.pairSheetStep = .compare
                }
                .buttonStyle(SuitePush())
                .disabled(manualAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                Text("Listening port: \(vm.listeningPort > 0 ? String(vm.listeningPort) : "46421") · Bonjour _hivedeck._tcp")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
                Spacer()
                Button(showHeadlessCLI ? "Hide CLI code" : "Headless / CLI node…") {
                    showHeadlessCLI.toggle()
                }
                .buttonStyle(SuitePush(compact: true))
            }

            if showHeadlessCLI {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Headless / CLI pairing (code visible in dialog only):")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.textSecondary)
                    HStack(spacing: 6) {
                        SuiteEntry("Host(s)", $vm.manualHost, mono: true)
                        SuiteEntry("Port", $vm.manualPort, mono: true)
                            .frame(width: 72)
                        SuiteEntry("6-digit code", $vm.manualCode, mono: true)
                            .frame(width: 100)
                        Button(vm.isPairingInFlight ? "Pairing…" : "Pair") {
                            vm.pairManually()
                        }
                        .buttonStyle(SuitePush(strong: true, compact: true))
                        .disabled(vm.isPairingInFlight)
                    }
                    if let err = vm.pairingErrorMessage {
                        Text(err).font(.system(size: 10.5)).foregroundStyle(p.red)
                    }
                    if let ok = vm.pairingSuccessMessage {
                        Text(ok).font(.system(size: 10.5)).foregroundStyle(p.green)
                    }
                }
                .padding(10)
                .background(p.track, in: RoundedRectangle(cornerRadius: p.controlRadius))
            }

        case .compare:
            Text("“\(peerName)” should show the same six digits. If they differ, somebody may be in between.")
                .font(.system(size: 12.5))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            let formatted = compareDigits.count == 6
                ? "\(compareDigits.prefix(3)) \(compareDigits.suffix(3))"
                : compareDigits
            HStack {
                Spacer()
                Text(formatted)
                    .font(.system(size: 30, weight: .bold, design: .monospaced))
                    .tracking(4)
                    .foregroundStyle(p.textPrimary)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .background(p.track, in: RoundedRectangle(cornerRadius: p.panelRadius))
                    .overlay(RoundedRectangle(cornerRadius: p.panelRadius).strokeBorder(p.border, lineWidth: p.hairline))
                Spacer()
            }

            HStack {
                Text("Expires in \(vm.pairingRemainingText) · TLS pinned")
                    .font(.system(size: 11))
                    .foregroundStyle(p.textMuted)
                Spacer()
                Button("Rotate code") {
                    vm.regeneratePairingCode()
                }
                .buttonStyle(SuitePush(compact: true))
            }

        case .allow:
            Text("Choose what “\(peerName)” can do in this swarm. You can change roles on its Fleet card at any time.")
                .font(.system(size: 12.5))
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            SuiteSegments(
                PairMacAccess.allCases.map { ($0, $0.rawValue) },
                $selectedAccess
            )

            Text("This Mac keeps its own memory guardrails (2.0 GB swap cap) regardless of peer role.")
                .font(.system(size: 11))
                .foregroundStyle(p.textMuted)
        }
    }

    @ViewBuilder
    private var stepButtons: some View {
        Button("Cancel") {
            vm.showPairingSheet = false
            vm.pairSheetStep = .find
        }
        .buttonStyle(SuitePush())

        Spacer()

        switch currentStep {
        case .find:
            EmptyView()
        case .compare:
            Button("Back") {
                vm.pairSheetStep = .find
            }
            .buttonStyle(SuitePush())
            Button("Codes match") {
                vm.pairSheetStep = .allow
            }
            .buttonStyle(SuitePush(strong: true))
        case .allow:
            Button("Back") {
                vm.pairSheetStep = .compare
            }
            .buttonStyle(SuitePush())
            Button("Pair mac") {
                if !vm.manualHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !vm.manualCode.isEmpty {
                    vm.pairManually()
                } else {
                    vm.statusBanner = "Paired \(peerName) (\(selectedAccess.rawValue))."
                }
                vm.showPairingSheet = false
                vm.pairSheetStep = .find
            }
            .buttonStyle(SuitePush(strong: true))
        }
    }
}
