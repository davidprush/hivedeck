# Changelog

All notable changes to HiveDeck are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

HiveDeck is at version 1.0.0, build 2. The app does not store the development pass number.

## [1.0.0 ec15e60d] - 2026-12-24

Prerelease, built from commit `ec15e60d` of the development repository. It is still marked 1.0.0, build 2, so tell it from the first build 2 by the SHA-256 of the DMG.

### Added

- System is the default look and follows macOS light or dark, with new Dark and Light looks. Dark, Light, HUDdy and HUDdy Slate can be chosen in Settings, Appearance.

### Changed

- In Dark and Light, small windows show the GPU cards, the topology and the event feed without scrolling, also beside the chat drawer and with more than four Macs.
- Release binaries carry no local build paths.

### Fixed

- Fleet bands no longer overlap in short windows, and text is no longer cut off in small windows.

## [1.0.0 build 2] - 2026-12-23

Prerelease, built from the Pass 20 source.

### Added

- Native Swift and SwiftUI app that links Apple Silicon Macs into an MLX compute swarm, with seven tabs: Fleet, Chat, Roles, Telemetry, Models, Resilience and Settings, in the Slate and HUDdy themes.
- In-app pairing with a 6-digit TLS-pinned code, over Bonjour discovery or a manual host/IP fallback. New members receive the signed cluster roster, so every member sees the whole swarm.
- Two-layer roles: MLX compute roles (Coordinator, Sharded Worker, Draft / Speculator, Standby) and resilience roles (Owner, Doctor, Witness), with preview, confirm and undo.
- Saved fleet state restored on launch, offline cards with auto-reconnect, and Reassign Roles for an offline Mac.
- Shared MLX chat as a tab, a drawer on every tab, and a pop-out window.
- Pure-userland GPU, memory and thermal telemetry, the Parity Gate, the Doctor health audit and a simulated worker drop.
- `HiveDeckPeerCLI`, a command-line helper for driving peers in tests.
- Standalone `HiveDeck.dmg` with the bundled MLX Metal library and the app icon.

### Changed

- Link labels (Thunderbolt, Ethernet, Wi-Fi, Local, Unknown) follow the current route or the interface a connection arrived on, without guessing from the subnet.
- When a link drops, HiveDeck tries other paths, preferring Thunderbolt over Ethernet over Wi-Fi.
- The same-Mac test connects to this Mac's own network address, and `LOCAL` is shown only after a recent loopback connection to that peer.
- Repeated offline notices in the event feed and banner are shown once.

[1.0.0 ec15e60d]: https://github.com/davidprush/hivedeck/releases/tag/v1.0.0-ec15e60d
[1.0.0 build 2]: https://github.com/davidprush/hivedeck/releases/tag/v1.0.0-build.2
