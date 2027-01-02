# Changelog

All notable changes to HiveDeck are documented in this file.

## [2.5.1] - 2027-01-02 (Build 228)

- **Pairing retries:** Wrong pairing codes and unreachable peers fail immediately. Only a brief listener rebind is retried, and total retry time is bounded.
- **Model-fit advisor:** Fit reasons use 11 pt wrapping text in every state. The context picker highlights the selected model's recommended context, including 16K. Later Mac columns stay reachable at 780 and 1440 pt.
- **Chat metrics:** The TTFT pill no longer repeats the TTFT label.
- **Capitalization:** Restored "Pair Mac" and "Local API bridge".
- **Real-turn output:** Exclusive create refuses dangling symlinks and does not follow links. A missing cached model fails fast with a non-zero exit.

## [2.5.0] - 2027-01-02 (Build 227)
### Fixed
- **Re-pairing after unenroll:** Closed the listener as soon as a Mac unenrolls, kept the published port, and restarted it only after the cluster key rotation finished. Pairing waits for a local rotation and retries briefly while a peer is rebinding. A delayed removal roster from a cluster this Mac already left is ignored, and a loopback host is not relabeled unknown when path evidence expires.
- **Legacy rosters:** A roster that omits localModelsEnabled no longer re-enables a paired Mac this Mac already disabled. The missing field decodes as unknown and merge keeps the locally known value; it defaults to enabled only when the peer is not already known.
- **Real-turn launch mode:** Removes the temporary directory that holds the throwaway private key on exit, including refusal paths, and refuses to overwrite an existing snapshot or report.
- **Advisor context:** Fit estimates use each model's recommended context, matching Chat, unless the context picker sets an override.
- **Small-model speed:** Widened the Qwen2.5 0.5B range toward about 220-350 tok/s, labeled it rough, and noted that a busy Mac can drop to about 130 tok/s.
- **Advisor and Chat UI:** Inline fit reasons use 11 pt and wrap instead of truncating at 8 pt. Remaining title-case controls use sentence case. The Chat telemetry bar shows the latest reply's decode speed and time to first token in the same format as the reply footer, or an em dash when unknown.

## [2.5.0] - 2027-01-02 (Build 226)
### Fixed
- **Isolated HiveDeckWorker real-model hang (root cause):** Moved the worker's stdin IPC read loop off com.apple.main-thread onto a dedicated background queue and ran dispatchMain() on the main thread, preventing MainActor deadlock during #huggingFaceLoadModelContainer's @MainActor progress handler. Added thread-safe emitLock framing, configurable first-token and overall worker watchdogs with clean SIGKILL + in-process fallback, and ../MacOS/HiveDeckWorker path resolution for bundled HiveDeckPeerCLI.
- **Per-Mac localModelsEnabled persistence & roster authority:** Persisted localModelsEnabled for both the local Mac (PersistedFleetRecord) and paired Macs (PersistedPeerRecord), preserved it in ClusterRosterMember, and made the local Mac's own flag authoritative during SwarmPlan.merging(roster:localNodeID:forceAdopt:).
- **Runtime exclusion of disabled paired Macs:** Added SwarmPlan.modelEligibleNodes and updated MLXRuntimeEngine pooled budget, prefix-cache routing, coordinator selection, sharding, and speculative draft checks to skip any Mac with localModelsEnabled == false; added per-paired-Mac switches in fit-table column headers.
- **Unmeasured reply metrics:** Preserved nil for unmeasured queueMs, loadMs, and truncatedTokens instead of storing 0, rendering "—" in the reply metrics details popover.
- **Per-model default Chat context:** Restored each model's recommendedContextTokens (including 16K for the three 16K catalog models) as Chat's default when no explicit advisor context override is set.
- **Uncatalogued & 0.5B model metadata:** Added mlx-community/Qwen2.5-0.5B-Instruct-4bit to the catalog and added on-disk Hugging Face cache inspection (safetensors + config.json) for uncatalogued models so app-displayed fit and speed predictions reflect real weight sizes.
- **Fit cells, narrow 780×560 layout & sentence-case polish:** Displayed fit reasons inline and resolved weight sizes in model rows; collapsed middle Settings cards into an expandable strip on short 780×560 viewports with scrollable Pairing column so the fit table gets priority height without outer scrolling; updated remaining legacy title-case button labels to sentence case; added --snapshot-after-real-turn launch mode for real isolated-worker Chat verification.

## [2.5.0] - 2027-01-02 (Build 225)
### Added
- Pure, UI-independent `HiveDeckModelFit` Swift module computing unified-memory model fit (`Fits`, `Tight`, `Does not fit`, `Unknown`, `Disabled`) and expected decode speed ranges (`Estimated` or `Based on recent replies`) with deterministic fixture tests.
- Model-by-Mac fit advisor matrix inside `ModelsAdvisorView` and unified Settings, showing every catalog model across the local Mac and each paired Mac before loading with interactive context-length recalculation (4K–32K) and internal scrolling down to 780×560.
- Capability-flag exclusion (`localModelsEnabled`) per Mac so hosts with local models disabled are excluded by policy without hardcoded hostnames.
- Pre-load fit recheck via `LoadGatePolicy` ensuring the existing runtime memory guard stays authoritative while the fit advisor can only make loading more conservative.
- Backward-compatible `ChatTurnMetrics` optional fields (tokens/s, monotonic time to first token, context used / context limit, status, queue/load times) saved and displayed under every HiveDeck Chat reply in Scintora muted style with inline context indicator and detail popover.

## [2.4.0] - 2027-01-01 (Build 224)
### Documentation
- Refreshed the README and GROK_CONTEXT for 2.4.0 and replaced the README screenshots with six curated 2.4.0 Light/Dark Retina captures.

### Fixed
- The Settings heading stays on one line in narrow windows, and its note moves onto its own line below when both do not fit side by side.

## [2.4.0] - 2027-01-01 (Build 223)
### Changed
- Restyled HiveDeck to the Scintora 1.2.1 interface standard (UI-only):
  - Hand-built AppKit main window (NSWindow with .fullSizeContentView, transparent titlebar, isOpaque = false, clear background) and four-surface behind-window blur (.underWindowBackground, .titlebar, .sidebar, .popover) following active window state.
  - Exact Scintora Light/Dark tokens (bar, side, field, borders 0.13/0.11, muted #98989d/#6e6e73, corners 12/7), keeping HUDdy and HUDdy Slate themes solid.
  - Custom AppKit menu bar in Scintora's order (HiveDeck, Swarm, Edit, View, Window) with main-page-only Top Bar hide and Expand Fleet actions.
  - 17 pt header logo and name, muted Scintora status bar, Scintora 3-step Pair a Mac sheet (Find, Compare, Allow), and mini switches for Fleet resilience roles and Settings toggles.
  - Masked both the 6-digit pairing code and TLS fingerprint in Settings with Reveal confirmation, 30 s auto-hide, immediate hide on focus loss/page change/quit, VoiceOver "hidden", and Concealed + Transient clipboard copy with 60 s auto-clear.

## [2.3.1] - 2026-12-31 (Build 221)
### Changed
- Build 219: Settings shows this Mac's 6-digit pairing code on the Pair a New Mac card masked by default. Reveal asks "Show this code?" first, and a revealed code hides again after 30 seconds or when the window loses focus, the tab changes, or the app quits. Copy works while masked; the clipboard copy is marked concealed and cleared after 60 seconds. The Pair a Mac sheet is unchanged.

### Fixed
- Build 220: a copied Settings code is now cleared from the clipboard after 60 seconds, or on quit, even after leaving Settings. Pending copies are tracked outside the Settings view, and each clear only happens while the clipboard still holds that copy.
- Build 221: the 60 second clipboard clear uses a dispatch timer, so it stays on time when the app is busy. Clipboard tests poll and use private pasteboards.
- Test suite: removed a timer test that parked Swift concurrency worker threads and could make pairing tests flake.

## [2.3.0] - 2026-12-30 (Build 218)
### Added
- Ordered per-machine address fallback lists for pairing and telemetry/monitoring sync (try Thunderbolt, LAN, `.local`, and Tailscale in exact user order with per-attempt timeouts and TLS identity pinning independent of address).
- Dedicated `TAILSCALE` (`TS`) transport classification distinguishing Tailscale CGNAT/ULA/MagicDNS paths from other VPNs, prioritized after direct desk links (Thunderbolt → Ethernet → Wi-Fi → Tailscale).
- Configurable local Tailscale endpoint advertisement and private user-local `peer-addresses.json` persistence (`~/Library/Application Support/HiveDeck/peer-addresses.json`, mode `0600`).

### Fixed
- Guarded host-specific `bridge0` test assertions behind capability checks and updated build-host documentation for 24 GB+ primary and 16 GB fallback hosts.

## [2.2.0] - 2026-12-28 (Build 217)
### Added
- Proportional Live Swarm Topology in `Telemetry` with labeled Thunderbolt RDMA, Ethernet, Wi-Fi TLS Pinned, and Quorum Ring links across desktop, compact, and vertical window sizes.
- Unified viewport-locked `Settings` + `Models` control surface combining single-Mac and 3-Mac swarm live memory budgets, adaptive KV cache policy, 6-digit TLS-pinned pairing, verified out-of-process MLX prompt runner, and the Dec 2026 verified MLX model catalog.
- Adopted Unified Native macOS README Standard v2 (`README.md`, `GROK_CONTEXT.md`, `CONTRIBUTING.md`, 6 curated Light/Dark Retina screenshots).

### Fixed
- Wrapped narrow Telemetry summary strip so controls never clip at minimum window width.
- Masked fixture TLS fingerprints (`sha256: <masked-fixture>`) in demo captures.

## [2.1.0] - 2026-12-28 (Builds 210–215)
### Added
- Dead-center 5-tab glass bar (merging Roles into Fleet).
- Live graphical Telemetry topology with 60-second rolling Swarm Decode, Pooled VRAM, and Inter-Mac RTT charts.
- Unified Single-Mac and 3-Mac Swarm Models fit analyzer.
- In-loop speculative decoding, live `RotatingKVCache` prefix reuse, and unified production KV cache configuration.

## [2.0.0] - 2026-12-27 (Build 200)
### Added
- Isolated out-of-process `HiveDeckWorker` with strict memory and swap guardrails.
- Scoped project workspace access with secret-file exclusions and diff inspection.
- Fenced web research (DuckDuckGo Lite, Brave Search API, SearXNG) and opt-in loopback-only OpenAI/MCP bridge (`127.0.0.1:11435`).
- Complete `LICENSE`, `NOTICE`, and 22 upstream `LICENSES/` bundled in `HiveDeck.app`.

## [1.0.0] - 2026-12-24
### Added
- Initial native macOS SwiftUI MLX swarm app with System Light/Dark default and optional HUDdy / HUDdy Slate themes.
