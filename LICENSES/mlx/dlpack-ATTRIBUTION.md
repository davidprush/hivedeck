# DLPack attribution

DLPack is the open in-memory tensor header from the dmlc project: https://github.com/dmlc/dlpack

## How it reaches HiveDeck

HiveDeck depends on mlx-swift-lm 3.33.0 (https://github.com/ml-explore/mlx-swift-lm, revision ca661dc6885f8603e911746838b60d312439a368). That package vendors XGrammar v0.1.30 (https://github.com/mlc-ai/xgrammar) under `Libraries/MLXCXGrammar/xgrammar`. XGrammar vendors one DLPack file, `3rdparty/dlpack/include/dlpack/dlpack.h`. XGrammar is linked into `HiveDeckApp` and `HiveDeckPeerCLI`.

## Why the vendored copy has no license file

The vendored DLPack folder contains only that header. The header's own comment is a copyright line, "Copyright (c) 2017 by Contributors", and it does not name a license. The license file that belongs with it was not included in the vendored copy.

## Which license applies

The vendored header is byte-for-byte the header in dmlc/dlpack tag v1.0. Both have SHA-256 `99996dc5c822604961efa190a033f146bfcb8d81d664005a402e0d976b56f600`, and both declare DLPack version 1.0.

The LICENSE file published with that same tag is the Apache License, Version 2.0. It is copied unchanged here as `dlpack-LICENSE.txt`, SHA-256 `3e8f6bc39276a586d60c8c5aaece2ff989262181cf2b3d2a128db58f97a9300c`, from https://raw.githubusercontent.com/dmlc/dlpack/v1.0/LICENSE.

`dlpack-copyright-from-header.txt` is the copyright comment copied from the vendored header. It is kept as the header's own notice. It is not a license text.

DLPack stays under Apache License 2.0. This note does not change that license, and it does not change the MIT license of HiveDeck's own code.
