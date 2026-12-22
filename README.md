# HiveDeck

**HiveDeck** is a native macOS desktop app for Apple Silicon that links several Macs into a small MLX compute swarm. It is written in Swift and SwiftUI, runs MLX inference through Apple's native `mlx-swift`, and ships as a standalone `HiveDeck.dmg`. It needs no Python, no virtual environment, no administrator password, and no `sudo`. Everything runs in userland.

HiveDeck is **system-agnostic**. It contains no hardcoded hostnames, IP addresses, usernames, or fleet data. Any user can install it on any number of Apple Silicon Macs, pair them from inside the app, and assign roles.

The interface follows the Ops Centre *Slate / HUDdy* visual style. It uses a single-viewport layout with seven tabs: `FLEET`, `CHAT`, `ROLES`, `TELEMETRY`, `MODELS`, `RESILIENCE`, and `SETTINGS`.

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

---

## Requirements

| Item | Requirement |
| --- | --- |
| Hardware | Apple Silicon Mac (M1 or newer) |
| Operating system | macOS 15.0 or later (deployment target in `Package.swift` and `Info.plist`) |
| Network | Macs on the same Thunderbolt bridge, Ethernet LAN, or Wi-Fi network; TCP port **47821**; Bonjour/local network access |
| Privileges | Standard user account. No administrator password is needed to install or run. |
| To build from source | Xcode with Swift 6.2 or later toolchain (`swift-tools-version: 6.2`), plus the macOS command-line tools (`actool`, `hdiutil`, `codesign`) |

Models are not bundled. The default catalog references MLX-quantized models from the `mlx-community` organization on Hugging Face (for example `mlx-community/Qwen2.5-0.5B-Instruct-4bit`). They are downloaded on first use, so the first model load needs internet access. Each model's own license applies.

---

## Install from the DMG

1. Open `HiveDeck.dmg`.
2. Drag **HiveDeck.app** onto the **Applications** shortcut in the disk image.
3. Eject the disk image and launch **HiveDeck** from `/Applications`.

The app is ad-hoc signed (`codesign --sign -`) and is not notarized. If a DMG downloaded from the internet is quarantined and macOS blocks the first launch, remove the quarantine flag in userland:

```zsh
xattr -dr com.apple.quarantine "/Applications/HiveDeck.app"
```

Repeat on every Mac that will join the swarm. Each install starts as a solo, one-Mac swarm.

---

## Pairing Macs (6-digit TLS-pinned code)

1. On the Mac you want to add, open **Settings → Pairing**. This shows that Mac's 6-digit pairing code, its TLS fingerprint, and its listening port. **Rotate Code** issues a new code.
2. On the Mac you are pairing from, click **+ Pair Mac (6-Digit Code)** in the top bar, or use **Settings → Pairing → Pair a new Mac**.
3. Pick the Mac from **Bonjour discovered peers (`_hivedeck._tcp`)**, or use **Join peer · manual host / IP fallback** and enter its host or IP and port.
4. Enter the 6-digit code shown on the target Mac and confirm.

Pairing pins the peer's TLS identity, and status messages between peers are signed with each node's Ed25519 identity (CryptoKit). After pairing, the new Mac and the existing members exchange the signed cluster roster, so Macs that were already linked to the coordinator appear on the new member too. You can pair every Mac from any one member.

Each Mac keeps its own node identity in `identity.json` and its fleet state in `fleet.json`, both under:

```
~/Library/Application Support/HiveDeck/
```

---

## Roles

Open the **ROLES** tab.

- **Layer 1 · MLX compute role.** Each Mac has one compute role: `Coordinator`, `MLX Sharded Worker`, `Draft / Speculator`, or `Standby`.
- **Layer 2 · resilience roles.** `Owner`, `Doctor`, and `Witness` monitor each other in the self-heal ring.

Every change is shown as a preview that you confirm (`[y]`) or cancel (`[n]`). Recent changes can be reverted with **Undo**.

---

## Persistence, offline cards, and Reset Local Fleet

- **Persistence.** The fleet roster, links, and roles are written atomically to `fleet.json` and restored when HiveDeck relaunches.
- **Offline cards.** If a linked Mac is unreachable, for example because it is asleep, shut down, or off the network, its card is greyed out and labeled `OFFLINE` with *Auto-reconnect*. HiveDeck keeps retrying, and the card returns to normal when the Mac is reachable again. Offline Macs do not block the app.
- **Reassign Roles.** An offline card offers **Reassign Roles**, which moves that node's roles to a Mac that is online.
- **Remove.** Removing a Mac unenrolls it from the swarm. The removal propagates to the other members, and the removed Mac returns to solo mode.
- **Reset Local Fleet.** **Settings → Local Fleet State → Reset Local Fleet** clears this Mac's saved peers, rotates its cluster key, and returns it to solo mode. It acts immediately, with no confirmation dialog, and affects only the Mac where you click it. Use it to recover a Mac whose saved fleet state is stale, then pair it again.

---

## Thunderbolt, Ethernet, and Wi-Fi

HiveDeck classifies each peer link as Thunderbolt, Ethernet, Wi-Fi, loopback, or unknown, and shows the link type on the fleet cards and in the topology view. No special network setup is needed beyond the Macs being able to reach each other on TCP port 47821. If Bonjour discovery is unavailable, for example across some bridged or segmented networks, use the manual host/IP fallback.

---

## Build from source

```zsh
git clone https://github.com/davidprush/hivedeck.git
cd hivedeck

# Build and test (use -j 2 on machines with limited memory)
swift build -j 2
swift test -j 2

# Build the standalone app and dist/HiveDeck.dmg (release build, ad-hoc codesign, SHA-256 checksum)
./scripts/build_dmg.sh
```

`scripts/build_dmg.sh` builds `HiveDeckApp` and `HiveDeckPeerCLI` in release mode. It bundles `mlx.metallib` and the MLX resource bundle, writes `Info.plist`, compiles the app icon set (`Resources/Icons/AppIcon.icon`) into `Assets.car` with `actool` and falls back to the committed `Resources/Icons/Assets.car`, adds `Resources/Icons/HiveDeck.icns`, ad-hoc signs the bundle, and creates a drag-to-Applications DMG with its SHA-256 checksum.

### Repository layout

| Path | Purpose |
| --- | --- |
| `Sources/HiveDeckCore` | Models, roles and role planning, Ed25519 signing and TLS identity, cluster roster, fleet persistence, local host detection |
| `Sources/HiveDeckDiscovery` | Bonjour discovery, link probing, Thunderbolt/Ethernet/Wi-Fi classification, pairing, and mesh gossip |
| `Sources/HiveDeckTelemetry` | Pure-userland Metal, IOKit, and Mach telemetry collection |
| `Sources/HiveDeckMLX` | Native MLX runtime engine, model catalog, prefix/KV cache tracking, adaptive speculative decoding |
| `Sources/HiveDeckResilience` | Owner/Doctor/Witness self-heal, parity gate, and recovery logic |
| `Sources/HiveDeckUI` | SwiftUI views, theme, shared chat view, settings and pairing, swarm view model |
| `Sources/HiveDeckApp` | macOS app entry point |
| `Sources/HiveDeckPeerCLI` | Helper and CLI peer service, bundled in `Contents/Helpers` |
| `Tests/HiveDeckTests` | Unit, pairing, mesh, persistence, and resilience tests |
| `Resources/Icons` | App icon sources: `AppIcon.icon` (Icon Composer layers), `Assets.car`, `HiveDeck.icns` |
| `scripts/build_dmg.sh` | Release build and DMG packaging |
| `BUILD_BRIEF.md` | Original v1 build brief and UI update notes |

---

## Privacy and security notes

- HiveDeck stores its node identity and fleet state locally in `~/Library/Application Support/HiveDeck/`.
- Pairing requires the 6-digit code displayed on the target Mac, and peer connections are TLS-pinned.
- The repository contains no real IP addresses, hostnames, credentials, or fleet-specific data.

---

## Acknowledgements and third-party software

HiveDeck is built on the following open-source projects. They are resolved by Swift Package Manager (see `Package.resolved`) and are **not vendored** in this repository. Licenses were checked against each project's license file at the pinned version.

### Direct dependencies

| Project | Version | License | Copyright |
| --- | --- | --- | --- |
| [mlx-swift](https://github.com/ml-explore/mlx-swift) | 0.33.1 | MIT | Copyright (c) 2023 ml-explore |
| [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) | 3.33.0 | MIT | Copyright (c) 2024 ml-explore |
| [swift-huggingface](https://github.com/huggingface/swift-huggingface) | 0.13.0 | Apache License 2.0 | Hugging Face |
| [swift-transformers](https://github.com/huggingface/swift-transformers) | 1.4.0 | Apache License 2.0 | Hugging Face |

### MLX and components bundled through mlx-swift

| Component | License | Copyright |
| --- | --- | --- |
| [MLX](https://github.com/ml-explore/mlx) (Apple machine learning framework) | MIT | Copyright © 2023 Apple Inc. |
| [mlx-c](https://github.com/ml-explore/mlx-c) | MIT | Copyright (c) 2023 ml-explore |
| [metal-cpp](https://github.com/apple/metal-cpp) | Apache License 2.0 | Apple Inc. |
| [{fmt}](https://github.com/fmtlib/fmt) | MIT (with an exception noted in its license) | Copyright (c) 2012 - present, Victor Zverovich and {fmt} contributors |
| [JSON for Modern C++](https://github.com/nlohmann/json) | MIT | Copyright (c) 2013-2022 Niels Lohmann |
| PocketFFT | BSD 3-Clause | Copyright (C) 2010-2018 Max-Planck-Society |
| gguf-tools | MIT | Copyright (c) 2022 Georgi Gerganov |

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

### Design and icons

- The interface is styled after **Ops Centre** (Slate / HUDdy theme) by David P. Rush.
- The HiveDeck app icon (`Resources/Icons/AppIcon.icon` with its SVG layers, `Assets.car`, and `HiveDeck.icns`) is original artwork made for HiveDeck in the same visual style as the Ops Centre icon. It contains no third-party icon assets.
- The MLX compositor panel is labeled *NeuralSplice-inspired*. This credits a design inspiration only; no NeuralSplice code is included.

### Models

The default model catalog points to community-converted MLX models published by [`mlx-community`](https://huggingface.co/mlx-community) on Hugging Face, based on the Qwen model family. Models are downloaded at runtime and are not redistributed with HiveDeck.

---

## Author

Created by **David P. Rush** ([@davidprush](https://github.com/davidprush)).
