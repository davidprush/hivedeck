# Third-party notices for HiveDeck

This file lists the software that HiveDeck links or ships with, and the license of each. The license texts are in this repository, at the paths given below.

HiveDeck's own code is under the MIT License, in [LICENSE](LICENSE). The licenses below apply only to the components they name, and each of those inherited licenses stays in force.

Versions of the Swift packages are those pinned in `Package.resolved`. Each license text was copied from the package checkout at that pinned revision. HiveDeck resolves the same pinned revisions as Nuzeva.

`HiveDeckMLX` links the MLX and Hugging Face packages into both executables, `HiveDeckApp` and `HiveDeckPeerCLI`.

## 1. Swift packages linked into HiveDeck

| Package | Version | Revision | License | License text |
| --- | --- | --- | --- | --- |
| [mlx-swift](https://github.com/ml-explore/mlx-swift) | 0.33.1 | 4838dd67987ffb10bfa75005cdf5f8766171d3e8 | MIT, Copyright (c) 2023 ml-explore | `LICENSES/swift/mlx-swift-LICENSE.txt` |
| [mlx-swift-lm](https://github.com/ml-explore/mlx-swift-lm) | 3.33.0 | ca661dc6885f8603e911746838b60d312439a368 | MIT, Copyright (c) 2024 ml-explore | `LICENSES/swift/mlx-swift-lm-LICENSE.txt` |
| [swift-huggingface](https://github.com/huggingface/swift-huggingface) | 0.13.0 | f0a0cb43cb1b402d2bbf6fb10d8981328c449c48 | Apache License 2.0 | `LICENSES/swift/swift-huggingface-LICENSE.txt` |
| [swift-transformers](https://github.com/huggingface/swift-transformers) | 1.4.0 | 402a8a1105f52038b0949d9596981fc9e32bed17 | Apache License 2.0 | `LICENSES/swift/swift-transformers-LICENSE.txt` |

### Components built into mlx-swift and mlx-swift-lm

| Component | License | License text |
| --- | --- | --- |
| [MLX](https://github.com/ml-explore/mlx) | MIT, Copyright © 2023 Apple Inc. | `LICENSES/mlx/mlx-LICENSE.txt` |
| [mlx-c](https://github.com/ml-explore/mlx-c) | MIT, Copyright (c) 2023 ml-explore | `LICENSES/mlx/mlx-c-LICENSE.txt` |
| [metal-cpp](https://github.com/apple/metal-cpp) | Apache License 2.0 | `LICENSES/mlx/metal-cpp-LICENSE.txt` |
| [{fmt}](https://github.com/fmtlib/fmt) | MIT, Copyright (c) 2012 - present, Victor Zverovich and {fmt} contributors, with an optional exception for embedded portions | `LICENSES/mlx/fmt-LICENSE.txt` |
| [JSON for Modern C++](https://github.com/nlohmann/json) | MIT, Copyright (c) 2013-2022 Niels Lohmann | `LICENSES/mlx/nlohmann-json-LICENSE.MIT` |
| PocketFFT | BSD 3-Clause, Copyright (C) 2010-2018 Max-Planck-Society | `LICENSES/mlx/mlx-swift-ACKNOWLEDGMENTS.md` |
| gguf-tools | MIT, Copyright (c) 2022 Georgi Gerganov | `LICENSES/mlx/mlx-swift-ACKNOWLEDGMENTS.md` |
| [XGrammar](https://github.com/mlc-ai/xgrammar) v0.1.30, vendored in mlx-swift-lm under `Libraries/MLXCXGrammar/xgrammar` | Apache License 2.0, Copyright (c) 2024 by XGrammar Contributors | `LICENSES/mlx/xgrammar-LICENSE.txt`, `LICENSES/mlx/xgrammar-NOTICE.txt` |
| picojson, vendored inside XGrammar | BSD 2-Clause, Copyright 2009-2010 Cybozu Labs, Inc., Copyright 2011-2014 Kazuho Oku | `LICENSES/mlx/picojson-LICENSE-from-header.txt` |
| [DLPack](https://github.com/dmlc/dlpack) v1.0, header vendored inside XGrammar | Apache License 2.0, Copyright (c) 2017 by Contributors. The vendored folder has only the header, and that header matches dmlc/dlpack v1.0 byte for byte. The Apache 2.0 text is the LICENSE published with that tag. See `LICENSES/mlx/dlpack-ATTRIBUTION.md`. | `LICENSES/mlx/dlpack-LICENSE.txt`, `LICENSES/mlx/dlpack-copyright-from-header.txt`, `LICENSES/mlx/dlpack-ATTRIBUTION.md` |

XGrammar is linked into the built app: its symbols are present in both `HiveDeck.app/Contents/MacOS/HiveDeck` and `HiveDeck.app/Contents/Helpers/HiveDeckPeerCLI`. `mlx-swift-ACKNOWLEDGMENTS.md` is mlx-swift's own acknowledgements file and holds the PocketFFT and gguf-tools notices. PocketFFT is vendored as `mlx/mlx/3rdparty/pocketfft.h` inside MLX.

The picojson license is the BSD 2-Clause comment at the top of the vendored `picojson.h`. That folder has no separate license file.

### Transitive Swift packages

| Package | Version | Revision | License | License text |
| --- | --- | --- | --- | --- |
| [swift-crypto](https://github.com/apple/swift-crypto) | 4.5.2 | da9d28d69ebe3894b18376c8f2395c2f37b8448f | Apache License 2.0 | `LICENSES/swift/swift-crypto-LICENSE.txt`, `LICENSES/swift/swift-crypto-NOTICE.txt` |
| [swift-asn1](https://github.com/apple/swift-asn1) | 1.8.1 | 298eca20ac3bff311aea140d21ee221f1cc04460 | Apache License 2.0 | `LICENSES/swift/swift-asn1-LICENSE.txt`, `LICENSES/swift/swift-asn1-NOTICE.txt` |
| [swift-collections](https://github.com/apple/swift-collections) | 1.7.8 | c423e344e9d88520855da70b8e51c38624895e8b | Apache License 2.0 | `LICENSES/swift/swift-collections-LICENSE.txt` |
| [swift-numerics](https://github.com/apple/swift-numerics) | 1.1.1 | 0c0290ff6b24942dadb83a929ffaaa1481df04a2 | Apache License 2.0 | `LICENSES/swift/swift-numerics-LICENSE.txt` |
| [swift-jinja](https://github.com/huggingface/swift-jinja) | 3.4.0 | 6221a38fbf4719ef1b5cfe406eedf38d035edfde | Apache License 2.0 | `LICENSES/swift/swift-jinja-LICENSE.txt` |
| [EventSource](https://github.com/mattt/EventSource) | 1.6.1 | c3c9534a38895f13a6fd929ea18619c97f889631 | MIT, Copyright 2025 Mattt | `LICENSES/swift/EventSource-LICENSE.md` |
| [yyjson](https://github.com/ibireme/yyjson) | 0.13.0 | 6447536015f3d600f3d65323b10976103b337ca7 | MIT, Copyright (c) 2020 YaoYuan | `LICENSES/swift/yyjson-LICENSE.txt` |
| [swift-syntax](https://github.com/swiftlang/swift-syntax) | 603.0.2 | 79e4b74a295b6eb74a8b585e3a39d29e70c1dbd1 | Apache License 2.0 | `LICENSES/swift/swift-syntax-LICENSE.txt` |

swift-syntax is used by mlx-swift-lm's macro plugin at build time. It is listed because it is pinned in `Package.resolved`.

Not included: swift-huggingface declares an optional swift-xet dependency behind a trait that HiveDeck does not enable, and it is not in `Package.resolved`. EventSource's own manifest names async-http-client and swift-nio, but neither is resolved for HiveDeck. mlx-swift's manifest also names swift-argument-parser and swift-docc-plugin, which are not in HiveDeck's `Package.resolved`.

The Apache License 2.0 components are used under that license. Their NOTICE files, where the project provides one, are copied beside the license text.

## 2. Apple system frameworks and libraries

HiveDeck uses macOS system frameworks, including SwiftUI, AppKit, Foundation, Network, CryptoKit, Security, Metal, and IOKit. They are part of macOS and are not redistributed.

## 3. Bundled resources and assets

| Item | Source and license |
| --- | --- |
| `mlx.metallib` and `mlx-swift_Cmlx.bundle` | MLX Metal shaders built from mlx-swift. Covered by the MLX license above |
| `swift-crypto_Crypto.bundle` | swift-crypto privacy manifest. Covered by the swift-crypto license above |
| `swift-transformers_Hub.bundle` | Tokenizer configuration files (`gpt2_tokenizer_config.json`, `t5_tokenizer_config.json`) from swift-transformers. Covered by the swift-transformers license above |
| `Resources/Icons/` | The HiveDeck app icon, original artwork made for HiveDeck |

The built `HiveDeck.app` does not currently contain copies of these license texts. They are kept in this repository.

Models are not bundled. The catalog models are MLX-format models from the `mlx-community` organization on Hugging Face, downloaded the first time a model is loaded. Each model's own license applies.
