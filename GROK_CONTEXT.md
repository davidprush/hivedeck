# GROK_CONTEXT — HiveDeck

Machine-oriented context for future Grok Bot sessions evaluating, testing, or extending `davidprush/hivedeck`.

## Project Identity
- **App:** HiveDeck (native macOS Apple Silicon MLX compute swarm desktop app)
- **Current Release State:** `v2.5.1` (build `228`)
- **Language / Toolchain:** Swift 6.2 (`swift-tools-version: 6.2`), macOS 15+ (`arm64`), SwiftUI + AppKit + Metal + `mlx-swift` / `mlx-swift-lm`
- **License:** MIT (`LICENSE`, `NOTICE`, `LICENSES/` — all bundled inside `HiveDeck.app`)

## Module Architecture
- `HiveDeckCore`: Domain models, two-layer roles (Compute: Coordinator / Sharded Worker / Draft / Standby; Resilience: Owner / Doctor / Witness), `ProjectWorkspace` secret exclusions, KV & memory budget policies.
- `HiveDeckDiscovery`: Bonjour `_hivedeck._tcp` discovery, 6-digit TLS-pinned pairing, transitive cluster roster gossip.
- `HiveDeckTelemetry`: Pure-userland Metal / IOKit / Mach telemetry (no `sudo`, no `powermetrics`, no LaunchDaemons), 1 Hz 60-second ring buffers.
- `HiveDeckMLX`: Native `mlx-swift` / `mlx-swift-lm` execution, in-loop speculative decoding, `RotatingKVCache` prefix reuse, Parity Gate against single-Mac reference.
- `HiveDeckResilience`: Owner ↔ Doctor ↔ Witness quorum ring, lease epochs, self-heal orchestration.
- `HiveDeckUI`: 5-tab centered glass UI (`Fleet`, `Chat`, `Telemetry`, `Resilience`, `Settings`), proportional Live Swarm Topology, unified viewport-locked Settings + Models panel, `Theme.swift` (blurred transparency locked).
- **2.3.x behavior:** Ordered per-machine address fallback (Thunderbolt, LAN, `.local`, Tailscale) with per-attempt timeouts and address-independent TLS identity pinning; Tailscale classified as its own transport after direct links; per-machine address lists kept in private user-local config. In Settings, this Mac's pairing code is masked by default until Reveal is confirmed, re-masks after 30 seconds or on focus loss, tab change, or quit, and a copied code is cleared from the clipboard after 60 seconds or on quit.
- **2.4.0 interface:** UI-only restyle to the Scintora interface standard: hand-built AppKit main window with behind-window blur, Scintora Light/Dark tokens (HUDdy and HUDdy Slate stay solid), AppKit menu bar in Scintora's order (HiveDeck, Swarm, Edit, View, Window), 17 pt header, muted status bar, 3-step Pair a Mac sheet (Find, Compare, Allow), mini switches, and masked pairing code and TLS fingerprint in Settings. Narrow Settings windows keep the heading on one line and move its note below.
- Executables: `HiveDeckApp` (GUI), `HiveDeckWorker` (isolated MLX inference process), `HiveDeckPeerCLI` (bundled helper).

- **2.5.1 patch:** Pairing retries skip wrong codes and unreachable peers and bound retry time. Fit reasons stay 11 pt. The context picker highlights the selected model recommended context, including 16K. Fit-table Mac columns shrink to stay visible when the window is wide enough. The TTFT pill does not repeat its label. Real-turn output uses exclusive create and a missing cached model exits non-zero.
- **2.5.0 model-fit advisor:** Per-model recommended context is used for advisor fit unless the context picker overrides it. Small-model speed ranges are labeled rough. Legacy rosters that omit localModelsEnabled keep the locally known paired-Mac flag.

## Build, Test & Release Contract
- **Unit Tests:** `swift test -j 2` (use `-j 2` on 16 GB build hosts to stay strictly under the 2 GB swap cap).
- **Release DMG:** `./scripts/build_dmg.sh` builds `HiveDeck`, `HiveDeckWorker`, `HiveDeckPeerCLI`, compiles/bundles `mlx.metallib`, embeds `LICENSE`/`NOTICE`/`LICENSES/`, ad-hoc signs, and produces `dist/HiveDeck-<version>.dmg` + `.sha256`.
- **DMG Mounting on macOS 27+:** Prefer `diskutil image attach --mountOptions nobrowse --readOnly --mountPoint <dir> <dmg>` (fallback to `hdiutil attach`).

## Hard Invariants & Rules
1. **System-Agnostic & Public-Safe:** Zero hardcoded hostnames, private IPs, usernames, `/Users/<name>` paths, or real TLS fingerprints. Fixture TLS fingerprints must remain masked (`sha256: <masked-fixture>`).
2. **Theme Lock:** Do not alter `Theme.swift` color palette, blurred transparency (`hudWindow` material, always-active behind-window blending), or `System` Light/Dark default unless explicitly authorized.
3. **Loopback-Only Bridge:** Local OpenAI/MCP API (`127.0.0.1:11435`) is off by default and must never bind `0.0.0.0`.
4. **Pure Userland:** Never require `sudo`, administrator prompts, Python virtual environments, or LaunchDaemons.
5. **Pre-Push Gates:** Full-history `gitleaks` (0), `trufflehog` (0), private-string sweep (0), binary `strings` check (0), EXIF/OCR check on all `docs/screenshots/*.png` (0), and noreply commit author (`davidprush@users.noreply.github.com`).
