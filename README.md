# HiveDeck

Native macOS desktop app for Apple Silicon that links your Macs into a pure-userland MLX compute swarm—with live transport topology, isolated out-of-process inference, scoped project workspaces, and cited web research.

![Version](https://img.shields.io/github/v/release/davidprush/hivedeck?label=Version)
![Platform](https://img.shields.io/badge/Platform-macOS%2015%2B%20Apple%20Silicon-0A84FF)
![Stack](https://img.shields.io/badge/Stack-Swift%206%20%7C%20SwiftUI%20%7C%20MLX-F05138)
![License](https://img.shields.io/github/license/davidprush/hivedeck?label=License)

![HiveDeck Chat after a real isolated-worker reply (Dark)](docs/screenshots/2.5.1/v251-b228-chat-real-dark.png)

## At a Glance

| Field | Value |
| :--- | :--- |
| **Current Release** | `v2.5.1` (build `228`) |
| **Platform** | macOS 15+ (Apple Silicon / `arm64`) |
| **Stack** | Swift 6.2, SwiftUI, AppKit, Metal, `mlx-swift` / `mlx-swift-lm` |
| **Executables** | `HiveDeck` (GUI), `HiveDeckWorker` (isolated MLX worker), `HiveDeckPeerCLI` |
| **Local API / MCP** | Opt-in loopback-only `127.0.0.1:11435` (`/v1/models`, `/v1/chat/completions`, `/mcp`) |
| **License** | MIT (`LICENSE`, `NOTICE`, `LICENSES/`) |

## Why HiveDeck

Running local LLMs across multiple Apple Silicon Macs usually means juggling Python virtual environments, ad-hoc SSH tunnels, and fragile CLI daemons. HiveDeck packages the entire swarm into a standalone native `HiveDeck.dmg` with zero Python, zero `sudo`, and zero hardcoded hostnames or IPs. Pair Macs in-app with a 6-digit TLS-pinned code, inspect live Metal/IOKit telemetry and proportional link topology, and run verified MLX models in an isolated worker with hard memory and swap guardrails.

## Features

- **5-Tab Glass Control Surface (Scintora interface standard):** Dead-center tab bar (`Fleet`, `Chat`, `Telemetry`, `Resilience`, `Settings`) with System Light/Dark default and optional `HUDdy` / `HUDdy Slate` themes, preserving blurred transparency across window focus states.
- **Proportional Live Swarm Topology (`Telemetry`):** Real-time labeled transport graph (Thunderbolt RDMA, Ethernet, Wi-Fi TLS Pinned, Owner ↔ Doctor ↔ Witness Quorum Ring) with rolling 60-second Swarm Decode, Pooled VRAM, and Inter-Mac RTT charts.
- **Unified Settings & Verified Models (`Settings`):** Single-Mac and 3-Mac Swarm live memory budgets, adaptive KV cache policy (8-bit / 4-bit), 6-digit TLS-pinned Bonjour (`_hivedeck._tcp`) and ordered multi-address fallback pairing (Thunderbolt, LAN, `.local`, and Tailscale), with this Mac's pairing code and TLS fingerprint masked by default until a confirmed Reveal, out-of-process verified MLX prompt runner with Parity Gate, and a curated catalog of verified MLX models.
- **Isolated Out-of-Process MLX Worker (`HiveDeckWorker`):** Runs `mlx-swift` / `mlx-swift-lm` with bundled `mlx.metallib`, in-loop speculative decoding, `RotatingKVCache` prefix reuse, and strict memory/swap caps so the GUI stays responsive.
- **Scoped Project Workspace & Cited Web Research:** Grant explicit folder access for read/search/diff workflows (with secret-file exclusions) and optional fenced web research via DuckDuckGo Lite, Brave Search API, or self-hosted SearXNG.
- **Model-Fit Advisor:** Before loading, the Models advisor compares every catalog model across this Mac and each paired Mac, using each model's recommended context unless the context picker overrides it, and shows fit, memory, and a rough speed range.
- **Opt-In Local OpenAI & MCP Bridge:** Off by default; binds strictly to `127.0.0.1:11435` (never `0.0.0.0`) with JSON-RPC 2.0 MCP tools honoring workspace and memory guardrails.

## Screenshots

| Chat after a real reply (Light) | Model-fit advisor (Dark) |
| :---: | :---: |
| ![HiveDeck Chat after a real isolated-worker reply (Light)](docs/screenshots/2.5.1/v251-b228-chat-real-light.png) | ![HiveDeck model-fit advisor (Dark)](docs/screenshots/2.5.1/v251-b228-fit-1440-dark.png) |

| Model-fit advisor (Light) |
| :---: |
| ![HiveDeck model-fit advisor (Light)](docs/screenshots/2.5.1/v251-b228-fit-1440-light.png) |

> **Known issue:** The fit-table screenshots above show model names misaligned with their fit results; see [known issues in 2.5.1](docs/KNOWN_ISSUES_2.5.1.md).

## Requirements & Installation

- **Requirements:** Apple Silicon Mac (`arm64`), macOS 15.0 or later.
- **Prebuilt DMG:** Download `HiveDeck-2.5.1.dmg` and `HiveDeck-2.5.1.dmg.sha256` from [GitHub Releases](https://github.com/davidprush/hivedeck/releases), verify the checksum, and drag `HiveDeck.app` into `/Applications`.

```zsh
shasum -a 256 -c HiveDeck-2.5.1.dmg.sha256
```

## Quick Start & Usage

Build and run the unit test suite from source on Apple Silicon (using `-j 2` to stay memory-friendly on 16 GB Macs):

```zsh
swift test -j 2
```

**Expected output:**

```text
Test Suite 'All tests' passed ...
Executed ... tests, with 0 failures (0 unexpected)
```

Build a standalone release `HiveDeck.app` and `HiveDeck-2.5.1.dmg`:

```zsh
./scripts/build_dmg.sh
```

**Expected output:** `dist/HiveDeck-2.5.1.dmg` and `dist/HiveDeck-2.5.1.dmg.sha256` created, ad-hoc signed, with `mlx.metallib`, `LICENSE`, `NOTICE`, and `LICENSES/` bundled inside `HiveDeck.app`.

## Architecture & Repository Layout

```text
HiveDeck/
├── Package.swift                 # Swift 6.2 manifest (6 libraries, 3 executables, 1 test target)
├── Sources/
│   ├── HiveDeckCore/             # Fleet models, roles, workspace guardrails, KV & memory policy
│   ├── HiveDeckDiscovery/        # Bonjour (_hivedeck._tcp), TLS-pinned 6-digit pairing, mesh gossip
│   ├── HiveDeckTelemetry/        # Userland Metal/IOKit/Mach metrics & 60s rolling history
│   ├── HiveDeckMLX/              # mlx-swift / mlx-swift-lm runner, speculative & RotatingKVCache
│   ├── HiveDeckResilience/       # Owner/Doctor/Witness quorum ring & self-heal policies
│   ├── HiveDeckUI/               # SwiftUI 5-tab interface, Topology view, unified Settings+Models
│   ├── HiveDeckApp/              # Native macOS app entry point
│   ├── HiveDeckWorker/           # Isolated out-of-process MLX inference worker
│   └── HiveDeckPeerCLI/          # Headless peer helper CLI
├── Tests/HiveDeckTests/          # Unit & integration test suite
├── Resources/                    # App icons and bundled assets
├── scripts/                      # build_dmg.sh & DMG verification scripts
├── docs/screenshots/             # Curated 2.5.1 Light/Dark Retina screenshots
├── LICENSE, NOTICE, LICENSES/    # MIT license & full upstream dependency attributions
├── CONTRIBUTING.md               # Contribution & verification standards
└── GROK_CONTEXT.md               # Machine-oriented architecture & agent context
```

## Configuration

- **Appearance:** `Settings → Appearance & runtime` (`System` default follows macOS Light/Dark; `Dark`, `Light`, `HUDdy`, and `HUDdy Slate` are optional).
- **Local API / MCP Bridge:** Disabled by default. Enable in `Settings → Local API bridge` to bind strictly to `127.0.0.1:11435`.
- **Web Research:** Select `DuckDuckGo Lite` (zero-key default), `Brave Search API` (local key), or `Self-Hosted SearXNG`. Untrusted web content is always fenced from prompts and tool calls.
- **Mixed-Network & Tailscale Pairing:** Bonjour (`_hivedeck._tcp`) discovers local desk Macs automatically. For Macs on isolated VLANs or remote subnets where `.local` does not resolve, enter a single Tailscale hostname/IP or a comma-separated ordered fallback list in `Settings → Pair a New Mac` (for example: `192.0.2.10, peer-mac.local, peer-mac.example.ts.net, 100.64.0.20`). HiveDeck tries each address in order with per-attempt timeouts, pins the peer by TLS identity fingerprint (independent of which address succeeded), classifies Tailscale separately from other VPNs (ranked after direct Thunderbolt, Ethernet, and Wi-Fi links), and persists per-machine address lists plus your optional advertised Tailscale endpoint in private user-local config at `~/Library/Application Support/HiveDeck/peer-addresses.json` (mode `0600`).
- **Pairing:** Click `+ Pair Mac (6-Digit Code)` or use `Settings → Pair a new Mac` for Bonjour discovery or manual host/port join.
- **Masked Settings Code:** On the `Settings → Pair a New Mac` card, this Mac's 6-digit code is shown as bullets until you choose `Reveal…` and confirm `Show this code?`. A revealed code hides again after 30 seconds, or immediately when the window loses focus, you leave Settings, or the app quits. `Copy` works while the code is masked; the clipboard copy is marked concealed and cleared after 60 seconds (or on quit) if it is still unchanged. The `Pair a Mac` sheet is unchanged.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for Swift build/test instructions, UI theme preservation rules, privacy scan requirements, and PR guidelines.

## Roadmap & Acknowledgments

- Inspired by distributed Apple Silicon MLX inference research (including Exo Labs concepts), implemented from scratch in MIT-licensed Swift 6 and `mlx-swift`.
- Third-party Swift packages (`mlx-swift`, `mlx-swift-lm`, `swift-huggingface`, `swift-transformers`, and transitive dependencies) are attributed in `NOTICE` and `LICENSES/`.

## License

MIT License — see [LICENSE](LICENSE), [NOTICE](NOTICE), and [LICENSES/](LICENSES/).
