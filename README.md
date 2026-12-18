<p align="center">
  <img src="assets/tumbler-logo.png" alt="Tumbler Logo" width="140" />
</p>

<h1 align="center">Tumbler</h1>

<p align="center">
  <strong>Royalty-free AV1 video decoder built from scratch in Zig and Assembly with drop-in <code>libdav1d</code> C ABI compatibility for <a href="https://github.com/buntatoes/shochu">Shochu</a> on FreeBSD.</strong>
</p>

<p align="center">
  <a href="LICENSE"><img alt="License: BSD-3-Clause" src="https://img.shields.io/badge/License-BSD_3--Clause-green.svg" /></a>
</p>

---

> [!NOTE]
> **Developer's Note:** I am currently in college for Computer Science and learning programming, with an understanding of the core concepts behind low-level languages and other programming languages. AI was used throughout this project for coding/development.

## Overview

Tumbler implements the royalty-free AV1 video specification from scratch in Zig and Assembly. It exports a drop-in `libdav1d` v7 C ABI for standalone use and GStreamer inside the [Shochu](https://github.com/buntatoes/shochu) compatibility stack.

## Patent & Media Policy

Tumbler implements only the royalty-free AV1 specification covered by the Alliance for Open Media Patent License 1.0 (see [PATENTS.AV1](PATENTS.AV1)). Software decoders for patent-encumbered codecs (H.264/AVC, H.265/HEVC, AAC, VC-1) are out of scope.

## Quick Start

Requires **Zig 0.17+**:

```bash
zig build -Doptimize=ReleaseSafe
zig build test --summary all
```

## Documentation & Ecosystem

- [Architecture & Build Details](docs/ARCHITECTURE.md) · [Changelog](CHANGELOG.md) · [GitHub Releases](https://github.com/buntatoes/tumbler/releases) · [AV1 Patent License](PATENTS.AV1)
- Part of the BSD-3-Clause [Shochu](https://github.com/buntatoes/shochu) stack alongside [Bitters](https://github.com/buntatoes/bitters), [Tonic](https://github.com/buntatoes/tonic), [Coupe](https://github.com/buntatoes/coupe), and [Potato](https://github.com/buntatoes/potato).

## Licensing & Trademarks

- **Source Code:** Licensed under the [BSD 3-Clause License](LICENSE) (`Copyright (c) 2026 buntatoes`; see [NOTICE](NOTICE) and [PATENTS.AV1](PATENTS.AV1)).
- **Name & Logo:** The Tumbler name, wordmark, and logo (`assets/tumbler-logo.png`) are `Copyright (c) 2026 buntatoes. All rights reserved.`
- **Non-Affiliation:** Tumbler is an independent project with no affiliation or endorsement. AV1, dav1d, GStreamer, Steam, and Proton belong to their respective owners.
