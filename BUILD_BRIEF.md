# HiveDeck v1 — Project Build Brief

## 1. Goal & Locked Done Criterion
Build **HiveDeck**, a 100% system-agnostic, standalone native macOS Apple Silicon Swift + SwiftUI + MLX swarm desktop application packaged as `HiveDeck.dmg`, styled after Ops Centre (HUDdy / Slate).

**Locked v1 Done Criterion**:
Install `HiveDeck.dmg` on any 2+ Apple Silicon Macs with zero system password prompts, pair in-app over Thunderbolt, Ethernet, or Wi-Fi via 6-digit TLS-pinned code, assign MLX compute roles (`Coordinator`, `MLX Sharded Worker`, `Draft / Speculator`, `Standby`) plus `Owner` / `Doctor` / `Witness` resilience toggles, and run a verified MLX inference prompt with live pure-userland Metal/IOKit GPU HUD telemetry and clean parity/self-heal gates.

### Checkable Outcomes
1. Strictly modular Swift Package architecture with 6 library targets (`HiveDeckCore`, `HiveDeckDiscovery`, `HiveDeckTelemetry`, `HiveDeckMLX`, `HiveDeckResilience`, `HiveDeckUI`) + `HiveDeckApp` + `HiveDeckPeerService` executable, 100% `swift test` passing.
2. Two-node local peer pairing via 6-digit TLS-pinned code (Bonjour + manual host/IP fallback), signed 1 Hz pure-userland Metal/IOKit telemetry exchange, and dynamic two-layer role assignment with preview/confirm & undo.
3. Verified real Apple Silicon MLX inference execution with prefix/KV cache reuse tracking, adaptive speculative depth (0–4) with lossless rollback, single-node vs swarm Parity Gate, and Doctor/Witness Self-Heal Gate recovery on simulated worker drop.
4. Native SwiftUI Ops Centre Slate + HUDdy UI matching Prototype v2, verified via real Aqua GUI screenshots at normal and small window sizes (no dead ends, no layout clipping).
5. Clean `HiveDeck.dmg` drag-to-`/Applications` install test with zero password prompts, SHA-256 checksum, `gitleaks` 0 leaks, 0 hardcoded hostnames/IPs/usernames/sudo/powermetrics, and fallback 16 GB build-host swap strictly under 2 GB.

### Out of Scope for v1
- xkv-bridge cross-host KV handoff, Neural Conductor Core ML ANE policy models, NVMe conversation parking, Windows/Linux support, GitHub publishing, touching live fleet Macs.

## 2. Environment
- **Primary build host**: Apple Silicon Mac with 24 GB+ unified memory (macOS 15.0+, verified on macOS 27.3, `arm64`)
- **Fallback build host**: Apple Silicon M1, 16 GB unified memory — strict 2 GB swap cap and **no local AI model workloads** (`HF_HUB_OFFLINE=1`; HiveDeck model workloads must not run on the 16 GB fallback host)
- **Toolchain**: Swift 6.4.2, Xcode 27.2, `hdiutil`, `codesign`, `screencapture`, `gitleaks` 8.30.1
- **Shell**: `/bin/zsh`
- **Package manager**: Swift Package Manager (100% standalone native mlx-swift + mlx-swift-lm, zero Python)
- **Repo path**: any local folder

## 3. Hard Rules
1. **Zero hardcoded hostnames, IPs, usernames, or fleet data** anywhere in source, tests, scripts, or fixtures. Generic test fixtures only (e.g., `Node-A`, `Node-B`).
2. **Pure userland**: ZERO `sudo`, ZERO root LaunchDaemons (`/Library/LaunchDaemons`), ZERO `sudo powermetrics`, ZERO system password prompts on install or run.
3. **Swap cap**: Keep the 16 GB fallback build host swap strictly under 2 GB at all times (build with `-j 2`, record `sysctl vm.swapusage` before, peak, and after; never run local AI model workloads on the 16 GB fallback host).
4. **Security**: Scrub all real IPs/secrets; `gitleaks` must report 0 leaks; never push to GitHub; never touch live Macs.
5. **Usability**: No loops or dead ends; destructive/lifecycle actions (Join, Drain, Remove) preview/confirm and support undo; errors preserve user input; verified at normal and small window sizes.

## 4. Build Pattern & Testing Contract (One-Pass)
- Single builder implements all 6 packages + app + DMG, runs full unit/integration/2-node-pairing/real-MLX/parity/self-heal/GUI-screenshot/clean-DMG/security-audit gates once, and reports honest pass/fail + any unverified physical-only items before handing over for independent verification.

## 5. Deliverables
- Local git repo
- `HiveDeck.dmg` + SHA-256 checksum
- Full verification report (swap before/peak/after, test counts, real MLX output + tok/s, telemetry readings, GUI screenshots, clean DMG mount/install proof, gitleaks & hardcoded-data audit, Go/No-Go verdict).

## 6. UI Layout Update (Dec 21, 2026)
- Top navigation tabs: `FLEET`, `ROLES`, `TELEMETRY`, `MODELS`, `RESILIENCE`, `SETTINGS` (`PAIRING` folded into `SETTINGS → Pairing`).
- Top-bar `+ Pair Mac (6-Digit Code)` button opens the 6-digit TLS-pinned pairing sheet on demand.
- Permanent 6-digit Pairing PIN / TLS fingerprint card lives in `SETTINGS → Pairing`.
- Bottom-right slot of the main `FLEET` view (beside `SWARM TOPOLOGY` and beneath `MLX COMPOSITOR`) hosts the **Live Self-Heal & Event Feed** panel showing real-time `Owner / Doctor / Witness` heartbeats, failover/recovery status, and link alerts.

## 7. UI Update #2 — Shared MLX Chat Placement (Dec 21, 2026)
- Single shared `HiveDeckChatView` backed by the shared `@Observable` chat store on `SwarmViewModel`, accessible in three ways:
  1. Dedicated `CHAT` tab in the 7-tab top nav bar: `FLEET  CHAT  ROLES  TELEMETRY  MODELS  RESILIENCE  SETTINGS` with live decode/prefill tok/s and KV-cache metrics.
  2. Collapsible slide-over Chat drawer toggle (`Chat Drawer`) on the `FLEET` view so users can prompt while watching GPU HUDs and topology react live.
  3. Pop-out native macOS window (`Window("HiveDeck Chat", id: "hivedeck-chat")` via `@Environment(\.openWindow)`) accessible from both the `CHAT` tab and the Fleet drawer.

## 8. Standalone Native mlx-swift & Responsive UI Follow-Up (Dec 21, 2026)
- **Zero Python / 100% Standalone**: Replaced the temporary userland Python bridge with Apple's native Swift `mlx-swift` (`0.33.x`) + `mlx-swift-lm` (`3.33.x`) directly in `HiveDeckMLX`, bundling `mlx.metallib` inside `HiveDeck.app` so `HiveDeck.dmg` requires zero Python, zero venv, and zero external runtime on any fresh Apple Silicon Mac.
- **Responsive Narrow-Window UI**: Top nav bar and status strip adapt cleanly at `860×640` and `780×560` so all 7 tabs (`FLEET`, `CHAT`, `ROLES`, `TELEMETRY`, `MODELS`, `RESILIENCE`, `SETTINGS`) and both `Chat Drawer` and `+ Pair Mac` remain 100% visible and unclipped.
- **All-Tabs Slide-Over Chat Drawer**: Clicking `Chat Drawer` opens `HiveDeckChatView` on every non-`CHAT` tab (`FLEET`, `ROLES`, `TELEMETRY`, `MODELS`, `RESILIENCE`, `SETTINGS`).
- **Layer 1 Role Labels**: `Sharded Worker` never ellipsizes on 4-column `1440×960` Fleet cards.
