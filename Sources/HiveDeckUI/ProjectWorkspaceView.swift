import SwiftUI
import AppKit
import HiveDeckCore

/// Scoped Project Workspace panel with NSOpenPanel + security-scoped bookmarks,
/// Read-Only / Read-Write toggle, .git/.env/.gitignore protection, inline unified diff approval + Undo,
/// and per-command sandboxed run_cmd approval.
public struct ProjectWorkspaceView: View {
    @Bindable var vm: SwarmViewModel

    public init(vm: SwarmViewModel) {
        self.vm = vm
    }

    public var body: some View {
        let p = vm.palette
        VStack(alignment: .leading, spacing: 10) {
            // Top bar: folder picker, mode toggle, protection badge
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    PanelDot(palette: p)
                    Text(p.label("SCOPED PROJECT WORKSPACE"))
                        .font(.system(size: 10.5, weight: .bold, design: p.mono))
                        .tracking(p.tracking(0.8))
                        .foregroundStyle(p.textPrimary)
                }

                if let name = vm.workspaceRootName {
                    Text(name)
                        .font(.system(size: 10.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.blue)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(p.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: p.badgeRadius(5)))
                        .overlay(RoundedRectangle(cornerRadius: p.badgeRadius(5)).stroke(p.blue.opacity(0.45), lineWidth: p.hairline))
                        .lineLimit(1)
                }

                if let digest = vm.workspacePrefixDigest {
                    Text("KV prefix \(digest.prefix(8))")
                        .font(.system(size: 9.5, design: p.mono))
                        .foregroundStyle(p.purple)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(p.purple.opacity(0.12), in: RoundedRectangle(cornerRadius: p.badgeRadius(4)))
                }

                Spacer(minLength: 4)

                // Read-Only / Read-Write segmented toggle
                HStack(spacing: 2) {
                    ForEach(WorkspaceAccessMode.allCases, id: \.self) { mode in
                        let active = vm.workspaceAccessMode == mode
                        Button {
                            vm.setWorkspaceAccessMode(mode)
                        } label: {
                            Text(p.displayLabel(mode.rawValue))
                                .font(.system(size: 9.5, weight: active ? .bold : .medium, design: p.mono))
                                .foregroundStyle(active ? .white : p.textSecondary)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(active ? (mode == .readWrite ? p.amber : p.blue) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: p.hairline))

                Button {
                    vm.openWorkspaceFolderPanel()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 10))
                        Text(vm.workspaceRootName == nil ? "Open Folder…" : "Switch…")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(p.blue, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
            }

            // Security boundary status bar
            HStack(spacing: 8) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 10))
                    .foregroundStyle(p.green)
                Text("Security-scoped bookmark · .git/, .env, keys & .gitignore protected · tools: list_tree, read_file, search_text, propose_patch, gated run_cmd")
                    .font(.system(size: 9.5, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer()
                if let msg = vm.workspaceStatusMessage {
                    Text(msg)
                        .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                        .foregroundStyle(p.green)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: p.hairline))

            if vm.workspaceRootName == nil && vm.workspacePatches.isEmpty && vm.workspaceCommands.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Attach a local project folder to inspect files, search code, review inline unified diffs with one-click Undo, and approve sandboxed commands.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.textSecondary)
                    Text("Default mode is Read-Only. Nothing is modified or executed without your explicit approval.")
                        .font(.system(size: 10, design: p.mono))
                        .foregroundStyle(p.textMuted)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(p.surface, in: RoundedRectangle(cornerRadius: p.radius(8)))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        // Inline Proposed Patches (Unified Diff + Approve / Reject / One-Click Undo)
                        if !vm.workspacePatches.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(p.label("PROPOSED PATCHES · INLINE DIFF APPROVAL"))
                                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                                    .foregroundStyle(p.textSecondary)
                                ForEach(vm.workspacePatches) { patch in
                                    patchCard(patch, p: p)
                                }
                            }
                        }

                        // Sandboxed run_cmd Per-Command Approval Cards
                        if !vm.workspaceCommands.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(p.label("SANDBOXED RUN_CMD · EXPLICIT PER-COMMAND APPROVAL"))
                                    .font(.system(size: 9.5, weight: .bold, design: p.mono))
                                    .foregroundStyle(p.textSecondary)
                                ForEach(vm.workspaceCommands) { cmd in
                                    commandApprovalCard(cmd, p: p)
                                }
                            }
                        }

                        // Search & File Tree
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                TextField("search_text in scoped workspace…", text: $vm.workspaceSearchQuery)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 11, design: p.mono))
                                    .onSubmit { vm.searchWorkspace() }
                                Button("Search") { vm.searchWorkspace() }
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(p.blue)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .background(p.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                                    .buttonStyle(.plain)
                            }

                            if !vm.workspaceSearchHits.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(p.label("SEARCH HITS")) (\(vm.workspaceSearchHits.count))")
                                        .font(.system(size: 9, weight: .bold, design: p.mono))
                                        .foregroundStyle(p.textMuted)
                                    ForEach(vm.workspaceSearchHits.prefix(6)) { hit in
                                        HStack(spacing: 6) {
                                            Text("\(hit.relativePath):\(hit.lineNumber)")
                                                .font(.system(size: 9.5, weight: .semibold, design: p.mono))
                                                .foregroundStyle(p.blue)
                                            Text(hit.lineText.trimmingCharacters(in: .whitespaces))
                                                .font(.system(size: 9.5, design: p.mono))
                                                .foregroundStyle(p.textPrimary)
                                                .lineLimit(1)
                                            Spacer()
                                        }
                                    }
                                }
                                .padding(8)
                                .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                            }

                            if !vm.workspaceFiles.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("\(p.label("WORKSPACE TREE")) (\(vm.workspaceFiles.count) items)")
                                        .font(.system(size: 9, weight: .bold, design: p.mono))
                                        .foregroundStyle(p.textMuted)
                                    ForEach(vm.workspaceFiles.prefix(12)) { entry in
                                        Button {
                                            if !entry.isDirectory {
                                                vm.selectWorkspaceFile(entry.relativePath)
                                            }
                                        } label: {
                                            HStack(spacing: 6) {
                                                Image(systemName: entry.isDirectory ? "folder.fill" : "doc.text")
                                                    .font(.system(size: 9.5))
                                                    .foregroundStyle(entry.isDirectory ? p.amber : p.textSecondary)
                                                Text(entry.relativePath)
                                                    .font(.system(size: 10, design: p.mono))
                                                    .foregroundStyle(vm.workspaceSelectedFile == entry.relativePath ? p.blue : p.textPrimary)
                                                    .lineLimit(1)
                                                Spacer()
                                                if !entry.isDirectory {
                                                    Text("\(entry.sizeBytes) B")
                                                        .font(.system(size: 9, design: p.mono))
                                                        .foregroundStyle(p.textMuted)
                                                }
                                            }
                                            .padding(.vertical, 2)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(8)
                                .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(SuiteBacking(.panel).clipShape(RoundedRectangle(cornerRadius: p.panelRadius)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(10)).stroke(p.border, lineWidth: p.hairline))
    }

    private func patchCard(_ patch: ProposedPatch, p: HiveDeckPalette) -> some View {
        let statusColor: Color = switch patch.status {
        case .pending: p.amber
        case .approved: p.green
        case .rejected: p.red
        case .undone: p.purple
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(patch.relativePath)
                    .font(.system(size: 11, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textPrimary)
                Text(p.displayLabel(patch.status.rawValue))
                    .font(.system(size: 9, weight: .bold, design: p.mono))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                Spacer()
                if patch.status == .pending {
                    Button("Approve") { vm.approveWorkspacePatch(id: patch.id) }
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(p.green, in: RoundedRectangle(cornerRadius: 5))
                        .buttonStyle(.plain)
                    Button("Reject") { vm.rejectWorkspacePatch(id: patch.id) }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.red)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(p.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                        .buttonStyle(.plain)
                } else if patch.status == .approved && patch.hasUndoSnapshot {
                    Button("Undo Snapshot") { vm.undoWorkspacePatch(id: patch.id) }
                        .font(.system(size: 10, weight: .bold, design: p.mono))
                        .foregroundStyle(p.amber)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(p.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(p.amber.opacity(0.45), lineWidth: p.hairline))
                        .buttonStyle(.plain)
                }
            }
            Text(patch.summary)
                .font(.system(size: 10.5))
                .foregroundStyle(p.textSecondary)

            // Unified diff lines
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(patch.unifiedDiff.split(separator: "\n", omittingEmptySubsequences: false).prefix(14).enumerated()), id: \.offset) { _, line in
                    let s = String(line)
                    let fg: Color = s.hasPrefix("+") && !s.hasPrefix("+++") ? p.green
                        : (s.hasPrefix("-") && !s.hasPrefix("---") ? p.red
                           : (s.hasPrefix("@@") ? p.blue : p.textSecondary))
                    let bg: Color = s.hasPrefix("+") && !s.hasPrefix("+++") ? p.green.opacity(0.10)
                        : (s.hasPrefix("-") && !s.hasPrefix("---") ? p.red.opacity(0.10) : Color.clear)
                    Text(s)
                        .font(.system(size: 10, design: p.mono))
                        .foregroundStyle(fg)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(bg)
                }
            }
            .padding(.vertical, 4)
            .background(p.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(p.border, lineWidth: p.hairline))
        }
        .padding(10)
        .background(p.cardHover, in: RoundedRectangle(cornerRadius: p.radius(8)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(8)).stroke(statusColor.opacity(0.4), lineWidth: p.hairline))
    }

    private func commandApprovalCard(_ cmd: PendingCommandRequest, p: HiveDeckPalette) -> some View {
        let statusColor: Color = switch cmd.status {
        case .pendingApproval: p.amber
        case .completed: p.green
        case .rejected, .failed: p.red
        }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.system(size: 10.5))
                    .foregroundStyle(statusColor)
                Text(cmd.displayCommand)
                    .font(.system(size: 10.5, weight: .bold, design: p.mono))
                    .foregroundStyle(p.textPrimary)
                    .lineLimit(1)
                Spacer()
                Text(p.displayLabel(cmd.status.rawValue))
                    .font(.system(size: 9, weight: .bold, design: p.mono))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
            }
            Text(cmd.reason)
                .font(.system(size: 10))
                .foregroundStyle(p.textSecondary)

            if cmd.status == .pendingApproval {
                HStack(spacing: 8) {
                    Button("Approve & Run") { vm.approveWorkspaceCommand(id: cmd.id) }
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(p.amber, in: RoundedRectangle(cornerRadius: 5))
                        .buttonStyle(.plain)
                    Button("Reject") { vm.rejectWorkspaceCommand(id: cmd.id) }
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.red)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(p.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                        .buttonStyle(.plain)
                    Spacer()
                    Text("Sandboxed to workspace root · never auto-runs")
                        .font(.system(size: 9, design: p.mono))
                        .foregroundStyle(p.textMuted)
                }
            } else if !cmd.stdout.isEmpty || !cmd.stderr.isEmpty {
                Text((cmd.stdout + (cmd.stderr.isEmpty ? "" : "\n" + cmd.stderr)).prefix(240))
                    .font(.system(size: 9.5, design: p.mono))
                    .foregroundStyle(p.textSecondary)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(p.surface, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .padding(10)
        .background(p.surface, in: RoundedRectangle(cornerRadius: p.radius(8)))
        .overlay(RoundedRectangle(cornerRadius: p.radius(8)).stroke(statusColor.opacity(0.45), lineWidth: p.hairline))
    }
}
