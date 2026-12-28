# HiveDeck

**HiveDeck** is a native macOS desktop app for Apple Silicon that links several Macs into a small MLX compute swarm. It is written in Swift and SwiftUI, runs MLX inference through Apple's native `mlx-swift`, and ships as a standalone `HiveDeck.dmg`. It needs no Python, no virtual environment, no administrator password, and no `sudo`. Everything runs in userland.

![HiveDeck FLEET tab in the Dark look: swarm cards for four fixture Macs with link types, compute and resilience roles, live GPU telemetry, the swarm topology and the self-heal event feed](docs/screenshots/fleet-dark.png)

HiveDeck is **system-agnostic**. It contains no hardcoded hostnames, IP addresses, usernames, or fleet data. Any user can install it on any number of Apple Silicon Macs, pair them from inside the app, and assign roles.

The interface follows macOS light or dark by default (System). Dark, Light, HUDdy and HUDdy Slate, the last two in the Ops Centre visual style, are optional in Settings, Appearance. It uses a single-viewport layout with seven tabs: `FLEET`, `CHAT`, `ROLES`, `TELEMETRY`, `MODELS`, `RESILIENCE`, and `SETTINGS`.

Current version: 2.0.0, build 200.

## Highlights

- **Native MLX swarm.** Swift and SwiftUI with Apple's `mlx-swift`; no Python, no virtual environment and no administrator password.
- **Pairing inside the app.** A 6-digit TLS-pinned code, over Bonjour discovery or a manual host/IP fallback.
- **Any local link.** Thunderbolt, Ethernet and Wi-Fi are detected and labeled for each peer, with fallback between them.
- **Two-layer roles with self-healing.** MLX compute roles plus an Owner, Doctor and Witness resilience ring.
- **Offline Macs stay visible.** An unavailable Mac stays as an `OFFLINE` card with auto-reconnect, and its roles can be reassigned.
- **Smart model advisor and memory guardrails.** The `MODELS` tab recommends MLX models that fit the Mac's safe GPU budget, and blocks a model that would exceed it.
- **Scoped project workspace.** Chat can review a chosen project folder, propose a unified diff for approval, and keep an undo snapshot. `.git`, `.env`, and key files stay protected, and a sandboxed command runs only after explicit approval.
- **Cited web research.** An optional research mode answers with citations. DuckDuckGo Lite is the default; Brave Search and a self-hosted SearXNG endpoint are optional.
- **Isolated worker.** MLX generation can run in `HiveDeckWorker`, so a cancel returns quickly and a stuck generation does not freeze the window.
- **Opt-in local API bridge.** An OpenAI-compatible API and an MCP server stay off by default and, when enabled, listen only on loopback.

## Contents

- [Highlights](#highlights)
- [Features](#features)
- [Tab-by-tab guide](#tab-by-tab-guide)
- [First run](#first-run)
- [Pairing Macs (6-digit TLS-pinned code)](#pairing-macs-6-digit-tls-pinned-code)
- [Roles](#roles)
- [Persistence, offline cards, and Reset Local Fleet](#persistence-offline-cards-and-reset-local-fleet)
- [Thunderbolt, Ethernet, and Wi-Fi](#thunderbolt-ethernet-and-wi-fi)
- [Command-line helpers and launch options](#command-line-helpers-and-launch-options)
- [Where data lives](#where-data-lives)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Install from the DMG](#install-from-the-dmg)
- [Build from source](#build-from-source)
- [Testing](#testing)
- [Troubleshooting](#troubleshooting)
- [Repository layout](#repository-layout)
- [Scripts](#scripts)
- [Privacy and security notes](#privacy-and-security-notes)
- [Changelog](#changelog)
- [License](#license)
- [Third-party software and assets](#third-party-software-and-assets)
- [Credits and background](#credits-and-background)

---

## Features

- **Native and standalone.** Swift 6, SwiftUI, and native `mlx-swift` / `mlx-swift-lm`. The Metal shader library (`mlx.metallib`) is bundled inside `HiveDeck.app`.
- **In-app pairing** with a 6-digit TLS-pinned code, over Bonjour discovery (`_hivedeck._tcp`) or a manual host/IP fallback.
- **Any local link.** Thunderbolt, Ethernet, and Wi-Fi are detected and labeled per peer.
- **Transitive swarm mesh.** When a Mac joins, it receives the signed cluster roster. Peers it has not paired with directly are learned through gossip, so every member sees the whole swarm. Linked systems are shared across the fleet, and a Mac removed on one member is unenrolled on the others.
- **Two-layer roles.**
  - *Layer 1, MLX compute role:* `Coordinator`, `MLX Sharded Worker`, `Draft / Speculator`, or `Standby`.
  - *Layer 2, resilience roles:* `Owner`, `Doctor`, and `Witness`, which form a self-heal ring.
  - Role changes use preview, confirm, and undo.
- **Persistence.** Linked systems and roles are saved atomically and restored on the next launch.
- **Offline cards.** A linked Mac that becomes unavailable stays in the fleet as a greyed-out `OFFLINE` card marked *Auto-reconnect*. The rest of the swarm keeps working, whatever the number of reachable Macs.
- **Role reassignment and absorption.** An offline node's roles can be moved to another Mac with **Reassign Roles**. Missing resilience roles can also be absorbed by Macs that are still online, so one Mac may hold several roles.
- **Live telemetry.** Pure-userland Metal, IOKit, and Mach GPU HUDs with no `powermetrics` and no root: GPU utilization, memory, thermals, and decode/prefill tok/s.
- **MLX chat.** One shared chat view, available as the `CHAT` tab, as a collapsible **Chat Drawer** on every other tab, and as a pop-out window.
- **Resilience checks.** Parity Gate (swarm output compared with a single-Mac reference), Doctor health audit, and a simulated worker drop that exercises the Self-Heal Gate.
- **Live Self-Heal & Event Feed** in the bottom-right panel of the `FLEET` view.

Peers exchange pairing messages, signed status and telemetry, and the signed cluster roster. MLX inference for chat, the verified prompt, and the Parity Gate runs in the MLX runtime on the Mac where you start it.

---

## Tab-by-tab guide

The pictures below are HiveDeck 2.0.0 in the Dark and Light looks, using the app's built-in fixture swarm of made-up Macs.

| Tab | What it holds |
| --- | --- |
| `FLEET` | Swarm cards for each Mac with its link, roles, and status; the topology view with the Owner, Doctor, and Witness self-heal ring; the **Live Self-Heal & Event Feed** with **Doctor** and **Test Heal** |
| `CHAT` | The shared MLX chat: prompt, replies with decode and prefill tok/s, tokens, and KV-cache hit rate, **Clear**, and **Pop Out** |
| `ROLES` | **Swarm Macs · two-layer role assignment**, with preview, **Confirm [y]**, **Cancel [n]**, and **Undo** |
| `TELEMETRY` | **Live GPU HUDs & real-time telemetry** at 1 Hz over the last 60 s, and the MLX compositor panel |
| `MODELS` | **MLX model & live inference runner**: the verified MLX prompt and **Run Parity Gate** |
| `RESILIENCE` | **Resilience · Owner / Doctor / Witness**: **Run Doctor Health Audit** and **Simulate Worker Drop (Self-Heal Gate)** |
| `SETTINGS` | **Settings · pairing & appearance**: this Mac's pairing code, fingerprint, and port, Bonjour peers, the manual host/IP fallback, theme, and **Reset Local Fleet** |

The top bar shows the swarm size, the model, the links, and the average GPU load, plus **Chat Drawer** and **+ Pair Mac**. The theme is **System** by default and follows macOS light or dark. **Dark**, **Light**, **HUDdy** and **HUDdy Slate** can be chosen in Settings, Appearance. The default window is 1440 × 960, and the smallest supported size is 780 × 560.

On a fleet card, each peer's link is labeled `THUNDERBOLT`, `ETHERNET`, `WI-FI`, `LOCAL`, or `UNKNOWN`. `LOCAL` means a loopback connection on this Mac. A linked Mac that cannot be reached shows `OFFLINE`.

### Fleet

`FLEET` shows one card per Mac with its link type, compute role, resilience roles, memory, GPU and decode speed, the live GPU HUDs, the topology with the self-heal ring, and the event feed. A Mac that drops off stays as a greyed-out `OFFLINE` card. The **Chat Drawer** opens the shared chat beside the fleet.

| Fleet, macOS in Dark | Fleet, macOS in Light |
| --- | --- |
| ![FLEET in the Dark look: four fixture Macs](docs/screenshots/fleet-dark.png) | ![FLEET in the Light look: four fixture Macs](docs/screenshots/fleet-light.png) |

### Chat, workspace, and web research

`CHAT` is the shared MLX chat, also available as the drawer and as a pop-out window. In 2.0.0 it can open a scoped project workspace, with inline diff approval, or cited web research.

| Scoped workspace and diff approval | Cited web research |
| --- | --- |
| ![CHAT with the scoped project workspace: a proposed patch, inline diff approval, and a sandboxed command waiting for approval](docs/screenshots/workspace-diff-dark.png) | ![CHAT in research mode: a cited answer with source links](docs/screenshots/web-research-dark.png) |

### Models

`MODELS` is the smart MLX model advisor. It groups models by the memory they need, marks the recommended model, and blocks a model that exceeds the safe GPU budget.

| Model advisor |
| --- |
| ![MODELS: smart MLX model advisor with memory guardrails, recommended and blocked models](docs/screenshots/model-advisor-dark.png) |

### Roles, Telemetry, Resilience, and Settings

`ROLES` assigns the compute role and the resilience roles on each card, with preview, confirm, cancel and undo. `TELEMETRY` shows the live GPU, memory and thermal HUDs for each Mac. `RESILIENCE` runs the Doctor health audit and simulates a worker drop to exercise the Self-Heal Gate. `SETTINGS` covers web research, the opt-in loopback API bridge, pairing, appearance, and Reset Local Fleet. These tabs are described here without separate screenshots.

## First run

HiveDeck has no setup wizard. A new install opens on the `FLEET` tab as a solo swarm that contains only this Mac, and it starts listening for peers.

1. Open **HiveDeck** on each Mac.
2. Pair the Macs with the 6-digit code, as described below.
3. Assign compute and resilience roles on the `ROLES` tab.

The node identity is created on the first launch and kept for later launches, so paired Macs keep recognizing this Mac.

---

## Pairing Macs (6-digit TLS-pinned code)

1. On the Mac you want to add, open **Settings → Pairing**. This shows that Mac's 6-digit pairing code, its TLS fingerprint, and its listening port. The code expires after 5 minutes. **Rotate Code** issues a new code.
2. On the Mac you are pairing from, click **+ Pair Mac (6-Digit Code)** in the top bar, or use **Settings → Pairing → Pair a new Mac**.
3. Pick the Mac from **Bonjour discovered peers (`_hivedeck._tcp`)**, or use **Join peer · manual host / IP fallback** and enter its host or IP and port.
4. Enter the 6-digit code shown on the target Mac and confirm.

The default listening port is **47821**. If that port is already taken on the Mac, HiveDeck falls back to a free port, which Settings then shows.

Pairing uses TLS with a pre-shared key derived from the pairing code, with the `TLS_PSK_WITH_AES_128_GCM_SHA256` cipher suite. The joiner proves it knows the code with an HMAC-SHA256 proof over a nonce and both Macs' identity fingerprints. After pairing, the joiner checks that the host's fingerprint matches the one in the challenge, and rejects the pairing if it does not. Each Mac has an Ed25519 identity (CryptoKit), and its fingerprint is the SHA-256 of its public key. Status, telemetry, and roster messages between peers are signed with that identity. Once paired, members talk over TLS with a pre-shared key derived from the swarm's cluster key.

After pairing, the new Mac and the existing members exchange the signed cluster roster, so Macs that were already linked to the coordinator appear on the new member too. You can pair every Mac from any one member.

---

## Roles

Open the **ROLES** tab.

- **Layer 1 · MLX compute role.** Each Mac has one compute role: `Coordinator`, `MLX Sharded Worker`, `Draft / Speculator`, or `Standby`.
- **Layer 2 · resilience roles.** `Owner`, `Doctor`, and `Witness` monitor each other in the self-heal ring.

Every change is shown as a preview that you confirm (`[y]`) or cancel (`[n]`). Recent changes can be reverted with **Undo**.

Each card also offers **Join**, **Drain**, and **Remove**, which ask for confirmation first.

---

## Persistence, offline cards, and Reset Local Fleet

- **Persistence.** The fleet roster, links, and roles are written atomically to `fleet.json` and restored when HiveDeck relaunches.
- **Offline cards.** If a linked Mac is unreachable, for example because it is asleep, shut down, or off the network, its card is greyed out and labeled `OFFLINE` with *Auto-reconnect*. A peer is marked offline after repeated missed probes. HiveDeck keeps retrying, and the card returns to normal when the Mac is reachable again. Offline Macs do not block the app.
- **Reassign Roles.** An offline card offers **Reassign Roles**, which moves that node's roles to a Mac that is online.
- **Remove.** Removing a Mac unenrolls it from the swarm. The removal propagates to the other members, and the removed Mac returns to solo mode.
- **Reset Local Fleet.** **Settings → Local Fleet State → Reset Local Fleet** clears this Mac's saved peers, rotates its cluster key, and returns it to solo mode. It acts immediately, with no confirmation dialog, and affects only the Mac where you click it. Use it to recover a Mac whose saved fleet state is stale, then pair it again.

---

## Thunderbolt, Ethernet, and Wi-Fi

HiveDeck classifies each peer link as Thunderbolt, Ethernet, Wi-Fi, loopback (`LOCAL`), or unknown, and shows the link type on the fleet cards and in the topology view. The label follows the kernel route to the connected address for outgoing connections, and the interface the connection arrived on for incoming connections. When a link drops, HiveDeck tries other paths the peer advertised, previously used, or that Bonjour discovered, preferring Thunderbolt over Ethernet over Wi-Fi, and switches back to a more-preferred path after repeated successful probes. No special network setup is needed beyond the Macs being able to reach each other on TCP port 47821. If Bonjour discovery is unavailable, for example across some bridged or segmented networks, use the manual host/IP fallback.

---

## Command-line helpers and launch options

`HiveDeckPeerCLI` is bundled at `HiveDeck.app/Contents/Helpers/HiveDeckPeerCLI`. It is a development and test helper for driving peers from a terminal. Pairing Macs for normal use is done in the app.

| Command | What it does |
| --- | --- |
| `telemetry` | Prints one signed telemetry sample as JSON, and whether its signature verifies (the default command) |
| `host [--port N] [--code NNNNNN] [--name NAME]` | Hosts a pairing endpoint for 30 seconds and prints its port, code, and fingerprint |
| `pair --host HOST --port N --code NNNNNN [--name NAME]` | Pairs with a host using its 6-digit code |
| `mesh-peer [--name NAME] [--port N] [--code NNNNNN] [--pair-host HOST --pair-port N --pair-code NNNNNN] [--state-file FILE] [--control-file FILE] [--duration SECONDS]` | Runs a headless mesh peer, optionally pairing with another peer, for mesh tests |
| `verify-e2e [--model ID] [--prompt TEXT]` | Runs an end-to-end MLX inference check |

The app itself accepts launch options used for screenshots and fixtures:

| Option | Effect |
| --- | --- |
| `--tab NAME` | Opens on `FLEET`, `CHAT`, `ROLES`, `TELEMETRY`, `MODELS`, `RESILIENCE`, or `SETTINGS` |
| `--theme huddy` | Starts with the HUDdy theme |
| `--chat-drawer` | Opens the Chat Drawer |
| `--width N`, `--height N` | Sets the window size |
| `--snapshot FILE` | Saves a picture of the window to `FILE` |
| `--fixture`, `--fixture-nodes N`, `--nodes N`, `--fixture-offline N`, `--fixture-fallback`, `--fixture-offline-dedupe`, `--fixture-fallback-local` | Shows a made-up fixture swarm instead of the saved fleet |

---

## Where data lives

| What | Where |
| --- | --- |
| Fleet state | `~/Library/Application Support/HiveDeck/fleet.json`: the saved peers, links, and roles |
| Node identity | `~/Library/Application Support/HiveDeck/identity.json`: this Mac's node id and its Ed25519 private key |
| Models | The Hugging Face cache used by the model loader, normally `~/.cache/huggingface/hub`. A model is downloaded the first time it is loaded |

HiveDeck installs no login item and no LaunchDaemon.

---

## Architecture

HiveDeck is a native Swift package with SwiftUI views. Each module is its own Swift target, and lower modules do not depend on the window. `HiveDeckMLX` links MLX directly into the app, and the Metal shader library is bundled inside `HiveDeck.app`. Peers talk over TLS with pre-shared keys, and status, telemetry and roster messages are signed with each Mac's Ed25519 identity.

### Modules

Each module is its own Swift target. Lower modules do not depend on the window.

| Module | Job | Depends on |
| --- | --- | --- |
| HiveDeckCore | Models, compute and resilience roles, role planning, Ed25519 signing and identity fingerprints, pairing-code sessions, cluster roster, fleet persistence, local host detection | none |
| HiveDeckDiscovery | Bonjour `_hivedeck._tcp` discovery and advertising, TLS pre-shared-key channels, 6-digit pairing, signed roster gossip, link probing, kernel route lookup, interface classification, link fallback, per-peer path evidence | HiveDeckCore |
| HiveDeckTelemetry | Pure-userland Metal, IOKit, and Mach telemetry, signed telemetry samples | HiveDeckCore |
| HiveDeckMLX | MLX runtime engine, model catalog and loading, prefix/KV cache tracking, adaptive speculative decoding, Parity Gate | HiveDeckCore, HiveDeckTelemetry, MLX, MLXLLM, MLXLMCommon, MLXHuggingFace, HuggingFace, Tokenizers |
| HiveDeckResilience | Owner authority, Witness quorum, lease attestation, Doctor health audit, Self-Heal Gate | HiveDeckCore, HiveDeckTelemetry, HiveDeckMLX |
| HiveDeckUI | SwiftUI views for the seven tabs, System, Dark, Light, HUDdy and HUDdy Slate looks, shared chat view, settings and pairing, swarm view model | HiveDeckCore, HiveDeckDiscovery, HiveDeckTelemetry, HiveDeckMLX, HiveDeckResilience |
| HiveDeckApp | App entry point, launch options, App Nap prevention | HiveDeckCore, HiveDeckUI |
| HiveDeckWorker | Isolated MLX worker process used for generation and cancellation | HiveDeckCore, HiveDeckMLX |
| HiveDeckPeerCLI | Command-line helper and headless mesh peer | HiveDeckCore, HiveDeckDiscovery, HiveDeckTelemetry, HiveDeckMLX, HiveDeckResilience |

The products are the libraries above plus the executables `HiveDeckApp`, `HiveDeckWorker`, and `HiveDeckPeerCLI`. `HiveDeckMLX` links MLX directly into the app.

---

## Requirements

| Item | Requirement |
| --- | --- |
| Hardware | Apple Silicon Mac (M1 or newer) |
| Operating system | macOS 15.0 or later (deployment target in `Package.swift`, and `LSMinimumSystemVersion` 15.0 in the `Info.plist` written by `scripts/build_dmg.sh`) |
| Network | Macs on the same Thunderbolt bridge, Ethernet LAN, or Wi-Fi network; TCP port **47821** by default; Bonjour/local network access |
| Privileges | Standard user account. No administrator password is needed to install or run. |
| To build from source | Xcode with Swift 6.2 or later toolchain (`swift-tools-version: 6.2`), plus the macOS command-line tools (`actool`, `hdiutil`, `codesign`) |

Models are not bundled. The default catalog references MLX-quantized models from the `mlx-community` organization on Hugging Face:

| Model | Catalog name |
| --- | --- |
| `mlx-community/Qwen2.5-0.5B-Instruct-4bit` | Qwen2.5 0.5B · 4-bit |
| `mlx-community/Qwen2.5-3B-Instruct-4bit` | Qwen2.5 3B · 4-bit |
| `mlx-community/Qwen3-30B-A3B-4bit` | Qwen3 30B-A3B · 4-bit |

They are downloaded on first use, so the first model load needs internet access. Each model's own license applies.

---

## Install from the DMG

1. Open `HiveDeck.dmg`.
2. Drag **HiveDeck.app** onto the **Applications** shortcut in the disk image.
3. Eject the disk image and launch **HiveDeck** from `/Applications`. For an install without administrator rights, drag **HiveDeck.app** into your own `~/Applications` folder instead.

The app is ad-hoc signed (`codesign --sign -`) and is not notarized. If a DMG downloaded from the internet is quarantined and macOS blocks the first launch, remove the quarantine flag in userland:

```zsh
xattr -dr com.apple.quarantine "/Applications/HiveDeck.app"
```

macOS may ask whether HiveDeck may accept incoming network connections, and may ask for local network access so it can find peers over Bonjour. Both are needed for other Macs to pair with this one.

Repeat on every Mac that will join the swarm. Each install starts as a solo, one-Mac swarm.

---

## Build from source

```zsh
git clone https://github.com/davidprush/hivedeck.git hivedeck
cd hivedeck

# Build and test (use -j 2 on machines with limited memory)
swift build -j 2
swift test -j 2

# Build the standalone app and dist/HiveDeck.dmg (release build, ad-hoc codesign, SHA-256 checksum)
./scripts/build_dmg.sh
```

`scripts/build_dmg.sh` builds `HiveDeckApp`, `HiveDeckWorker`, and `HiveDeckPeerCLI` in release mode with `-j 2`. It bundles `mlx.metallib` and the SwiftPM resource bundles, writes `Info.plist` (version 2.0.0, build 200), compiles the app icon set (`Resources/Icons/AppIcon.icon`) into `Assets.car` with `actool` and falls back to the committed `Resources/Icons/Assets.car`, adds `Resources/Icons/HiveDeck.icns`, ad-hoc signs the bundle, and creates a drag-to-Applications DMG. It then checks that the DMG holds no unreferenced bytes and writes `dist/HiveDeck.dmg.sha256`.

## Testing

```zsh
swift build -j 2
swift test -j 2
```

`Tests/HiveDeckTests/` holds 84 tests covering roles and role planning, signing, pairing, the mesh and roster gossip, fleet persistence, offline cards, link-path labels and fallback, telemetry, resilience, and the 2.0.0 memory guardrails, workspace, web research, and local API bridge. They use loopback connections and made-up peers.

After `./scripts/build_dmg.sh`, `scripts/check_dmg_unreferenced.py` checks that the DMG holds no unreferenced bytes, and `dist/HiveDeck.dmg.sha256` holds its SHA-256 checksum.

For screenshots and manual checks, the app can open on a tab with a made-up fixture swarm, for example `HiveDeck.app/Contents/MacOS/HiveDeck --fixture --tab ROLES --snapshot roles.png`. The launch options are listed under [Command-line helpers and launch options](#command-line-helpers-and-launch-options).

## Troubleshooting

- **macOS blocks the first launch of a downloaded DMG.** The app is ad-hoc signed and not notarized. Remove the quarantine flag with `xattr -dr com.apple.quarantine "/Applications/HiveDeck.app"`, or approve the app in System Settings > Privacy & Security.
- **A Mac does not appear under Bonjour discovered peers.** Allow local network access for HiveDeck when macOS asks, and check that both Macs are on the same network. Otherwise use **Join peer · manual host / IP fallback** with the other Mac's host or IP and port.
- **Pairing is rejected.** The code expires after 5 minutes and changes with **Rotate Code**; read the current code on the target Mac and try again. Pairing is also rejected if the host's fingerprint does not match.
- **Other Macs cannot pair with this one.** Allow incoming network connections for HiveDeck when macOS asks. If the default port is taken, HiveDeck uses a free port, which Settings shows.
- **A Mac shows as `OFFLINE`.** It is asleep, shut down, or off the network. HiveDeck keeps retrying and the card returns when the Mac is reachable. Use **Reassign Roles** to move its roles to a Mac that is online.
- **Link labels look wrong after a cable is unplugged.** Labels follow the current route or the interface a connection arrived on, and fall back to another path. Give the fallback a few probes, or reconnect the preferred link.
- **The saved fleet state is stale.** **Settings → Local Fleet State → Reset Local Fleet** returns this Mac to solo mode; then pair it again.
- **The first model load fails.** Models are downloaded from Hugging Face on first use, so the Mac needs internet access for that first load.

## Repository layout

```
.
├── README.md                 This file
├── CHANGELOG.md              Release history
├── LICENSE                   MIT license for HiveDeck's own code
├── NOTICE.md                 Third-party software, licenses, and attributions
├── NOTICE                    Notices bundled inside HiveDeck.app
├── LICENSES/                 License texts of the Swift packages and of MLX and its bundled components
│   ├── swift/
│   └── mlx/
├── BUILD_BRIEF.md            Original v1 build brief and done criterion
├── Package.swift             Swift package: modules, products, and dependencies
├── Package.resolved          Pinned dependency versions
├── docs/
│   └── screenshots/          Screenshots used in this README
├── Resources/
│   └── Icons/                App icon sources: AppIcon.icon (Icon Composer SVG layers), Assets.car, HiveDeck.icns
├── Sources/
│   ├── HiveDeckCore/         Models, roles and role planning, Ed25519 signing, cluster roster, fleet persistence, local host detection
│   ├── HiveDeckDiscovery/    Bonjour discovery, link probing, kernel route lookup, link classification and fallback, pairing, mesh gossip
│   ├── HiveDeckTelemetry/    Pure-userland Metal, IOKit, and Mach telemetry collection
│   ├── HiveDeckMLX/          Native MLX runtime engine, model catalog, prefix/KV cache tracking, adaptive speculative decoding
│   ├── HiveDeckResilience/   Owner/Doctor/Witness self-heal, parity gate, and recovery logic
│   ├── HiveDeckUI/           SwiftUI views, theme, shared chat view, settings and pairing, swarm view model
│   ├── HiveDeckApp/          macOS app entry point
│   ├── HiveDeckWorker/       Isolated MLX worker process
│   └── HiveDeckPeerCLI/      Helper and CLI peer service, bundled in Contents/Helpers
├── Tests/
│   └── HiveDeckTests/        Unit, pairing, mesh, persistence, link-path, and resilience tests
└── scripts/
    ├── build_dmg.sh          Release build and DMG packaging
    └── check_dmg_unreferenced.py  Fails if a DMG holds bytes nothing in the image refers to
```

The dependencies are resolved by Swift Package Manager and are not vendored in this repository. `dist/` and `.build/` are build output and are not tracked.

---

## Scripts

| Script | Purpose |
| --- | --- |
| `scripts/build_dmg.sh` | Builds `dist/HiveDeck.app` and `dist/HiveDeck.dmg` and writes `dist/HiveDeck.dmg.sha256` |
| `scripts/check_dmg_unreferenced.py` | Checks a UDIF disk image for unreferenced bytes, called by `build_dmg.sh` |

---

## Privacy and security notes

- HiveDeck stores its node identity and fleet state locally in `~/Library/Application Support/HiveDeck/`.
- Pairing requires the 6-digit code displayed on the target Mac, and peer connections use TLS with pre-shared keys derived from the pairing code or the swarm's cluster key.
- Signed status, telemetry, and roster messages are verified with each node's Ed25519 identity.
- The only network access beyond the local swarm is downloading a model from Hugging Face the first time it is loaded, plus web research when you turn that mode on.
- The local API bridge and MCP server are off by default. When enabled, they listen only on loopback.
- The scoped workspace stays inside the folder you choose, blocks `.git`, `.env`, and key files, and does not run a command until you approve it.
- The repository contains no real IP addresses, hostnames, credentials, or fleet-specific data.

---

## Changelog

See [CHANGELOG.md](CHANGELOG.md).

## License

HiveDeck's own code is under the MIT License, copyright 2026 David P. Rush. The full text is in [LICENSE](LICENSE). The third-party components keep their own licenses, listed in [NOTICE.md](NOTICE.md).

---

## Third-party software and assets

[NOTICE.md](NOTICE.md) lists every linked dependency with its license, and the license texts are in [`LICENSES/`](LICENSES/README.md).

HiveDeck is built on the following open-source projects. They are resolved by Swift Package Manager (see `Package.resolved`) and are **not vendored** in this repository.

### Direct dependencies

| Project | Version | License | Copyright |
| --- | --- | --- | --- |
| [mlx-swift](https://github.com/ml-explore/mlx-swift) | 0.33.1 | MIT | Copyright (c) 2023 ml-explore |
| [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) | 3.33.0 | MIT | Copyright (c) 2024 ml-explore |
| [swift-huggingface](https://github.com/huggingface/swift-huggingface) | 0.13.0 | Apache License 2.0 | Hugging Face |
| [swift-transformers](https://github.com/huggingface/swift-transformers) | 1.4.0 | Apache License 2.0 | Hugging Face |

### MLX and components bundled through mlx-swift and mlx-swift-lm

| Component | License | Copyright |
| --- | --- | --- |
| [MLX](https://github.com/ml-explore/mlx) (Apple machine learning framework) | MIT | Copyright © 2023 Apple Inc. |
| [mlx-c](https://github.com/ml-explore/mlx-c) | MIT | Copyright (c) 2023 ml-explore |
| [metal-cpp](https://github.com/apple/metal-cpp) | Apache License 2.0 | Apple Inc. |
| [{fmt}](https://github.com/fmtlib/fmt) | MIT (with an exception noted in its license) | Copyright (c) 2012 - present, Victor Zverovich and {fmt} contributors |
| [JSON for Modern C++](https://github.com/nlohmann/json) | MIT | Copyright (c) 2013-2022 Niels Lohmann |
| PocketFFT | BSD 3-Clause | Copyright (C) 2010-2018 Max-Planck-Society |
| gguf-tools | MIT | Copyright (c) 2022 Georgi Gerganov |
| [XGrammar](https://github.com/mlc-ai/xgrammar) v0.1.30, vendored in mlx-swift-lm | Apache License 2.0 | Copyright (c) 2024 by XGrammar Contributors |
| picojson, vendored inside XGrammar | BSD 2-Clause | Copyright 2009-2010 Cybozu Labs, Inc., Copyright 2011-2014 Kazuho Oku |
| [DLPack](https://github.com/dmlc/dlpack) v1.0, header vendored inside XGrammar | Apache License 2.0 | Copyright (c) 2017 by Contributors |

### Transitive Swift package dependencies

| Package | Version | License |
| --- | --- | --- |
| [swift-crypto](https://github.com/apple/swift-crypto) | 4.5.2 | Apache License 2.0 |
| [swift-asn1](https://github.com/apple/swift-asn1) | 1.8.1 | Apache License 2.0 |
| [swift-collections](https://github.com/apple/swift-collections) | 1.7.8 | Apache License 2.0 |
| [swift-numerics](https://github.com/apple/swift-numerics) | 1.1.1 | Apache License 2.0 |
| [swift-syntax](https://github.com/swiftlang/swift-syntax) | 603.0.2 | Apache License 2.0 |
| [swift-jinja](https://github.com/huggingface/swift-jinja) | 3.4.0 | Apache License 2.0 |
| [EventSource](https://github.com/mattt/EventSource) | 1.6.1 | MIT, Copyright 2025 Mattt |
| [yyjson](https://github.com/ibireme/yyjson) | 0.13.0 | MIT, Copyright (c) 2020 YaoYuan |

HiveDeck also uses Apple system frameworks: SwiftUI, AppKit, Foundation, Network, CryptoKit, Security, Metal, and IOKit.

### Models

The default model catalog points to community-converted MLX models published by [`mlx-community`](https://huggingface.co/mlx-community) on Hugging Face, based on the Qwen model family. Models are downloaded at runtime and are not redistributed with HiveDeck.

---

## Credits and background

- The interface is styled after **Ops Centre** (Slate / HUDdy theme) by David P. Rush.
- The HiveDeck app icon (`Resources/Icons/AppIcon.icon` with its SVG layers, `Assets.car`, and `HiveDeck.icns`) is original artwork made for HiveDeck in the same visual style as the Ops Centre icon. It contains no third-party icon assets.
- The MLX compositor panel is labeled *NeuralSplice-inspired*. This credits a design inspiration only; no NeuralSplice code is included.
- Created by **David P. Rush**.
