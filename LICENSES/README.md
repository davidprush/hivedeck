# License texts

Copies of the license and notice files of the Swift packages HiveDeck resolves, and of the components built into MLX Swift and MLX Swift LM. Each was copied unchanged from the package checkout at the revision pinned in `Package.resolved`, except the picojson file, which is the license comment at the top of the vendored header, and the DLPack files. The DLPack header carries only a copyright comment, copied as `mlx/dlpack-copyright-from-header.txt`. `mlx/dlpack-LICENSE.txt` is the Apache License 2.0 published with dmlc/dlpack v1.0, the release whose header matches the vendored header byte for byte. `mlx/dlpack-ATTRIBUTION.md` records that.

[NOTICE.md](../NOTICE.md) maps each component to its license and file.

- `swift/`: Swift package licenses, plus the NOTICE files of swift-crypto and swift-asn1.
- `mlx/`: MLX, mlx-c, metal-cpp, {fmt}, JSON for Modern C++, mlx-swift's acknowledgements (PocketFFT, gguf-tools), and XGrammar with picojson and DLPack.

HiveDeck's own code is under the MIT License, in [LICENSE](../LICENSE).
