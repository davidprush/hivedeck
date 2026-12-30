# Contributing to HiveDeck

Thank you for your interest in HiveDeck. All contributions must keep the repository system-agnostic, pure-userland, and cleanly verified on Apple Silicon.

## Development Setup
- **Requirements:** macOS 15+ on Apple Silicon (`arm64`), Xcode / Swift 6.2 toolchain.
- **Run Tests:**
  ```zsh
  swift test -j 2
  ```
- **Build Release DMG:**
  ```zsh
  ./scripts/build_dmg.sh
  ```

## Design & Privacy Standards
1. **No Private Data:** Never commit hostnames, LAN/Tailscale IP addresses, usernames, `/Users/...` paths, SSH keys, or real TLS fingerprints. Use generic demo labels (`Node-A`, `Node-B`, `Node-C`, `<masked-fixture>`) in fixtures and screenshots.
2. **Visual & Theme Consistency:** Preserve the established blurred transparency and `System` Light/Dark default in `Theme.swift`. Any UI change must be verified in both Light and Dark at 2x Retina with zero clipped controls.
3. **Licensing:** New code is MIT-licensed. Any added dependency must have its license and notice added to `NOTICE` and `LICENSES/`, and bundled into `HiveDeck.app`.
4. **Pre-PR Verification:** Run `swift test -j 2` and verify zero secret-scanner findings (`gitleaks`, `trufflehog`) across your commits before opening a pull request.
