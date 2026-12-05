<p align="center">
  <img src="assets/tumbler-logo.png" alt="Tumbler Logo" width="140" />
</p>

<h1 align="center">Tumbler</h1>

<p align="center">
  <strong>From-scratch Apache-2.0 AV1 video decoder written in Zig and Assembly with drop-in <code>libdav1d</code> C ABI compatibility for <a href="https://github.com/buntatoes/pisco">Pisco</a>.</strong>
</p>

---

> [!NOTE]
> **Developer's Note:** I am currently in college for Computer Science and learning programming, with an understanding of the core concepts behind low-level languages and other programming languages. I personally designed this project and bounced ideas off of AI (Google Gemini / Antigravity), which assisted in its development.

## Overview

**Tumbler** is a from-scratch 100% pure **Zig + Assembly** implementation of the royalty-free **AV1** video bitstream specification (Alliance for Open Media) with zero C implementation code. Wired into **Pisco** (`AV1_DEP := tumbler`), it exports thin C ABI compatibility headers in `include/dav1d/` and a drop-in `libdav1d` v7 C ABI shared library so GStreamer's `gst-plugins-rs` (`libgstdav1d.so`) links directly without modification.

### Roadmap
1. **Stage 1 (Implemented):** OBU / LEB128 framing, `OBU_SEQUENCE_HEADER` + `ColorConfig` parsing, and `libdav1d` C ABI surface + `pkg-config`.
2. **Stage 2 (In Progress):** `OBU_FRAME_HEADER` / tile / quantization / loop filter / CDEF / loop restoration parsing, 15-bit CDF Daala range decoder with Section 8.2.5 CDF updates, and SIMD 4x4/8x8 inverse transforms (`IDCT`/`IADST`/`FLIPADST`/`IDENTITY`) implemented; intra prediction and tile group decode next.
3. **Stage 3:** Inter prediction (motion vectors, warped motion, compound blending), full 2D inverse transform sizes, deblocking, CDEF, loop restoration (Wiener/SGR), and film grain synthesis.
4. **Stage 4:** Hand-tuned `x86_64` AVX2/SSSE3 assembly kernels + multi-threaded tile/frame worker pool.

## Patent & Media Policy
Tumbler implements **only** the royalty-free AV1 specification covered by the **Alliance for Open Media Patent License 1.0** (included verbatim in [PATENTS.AV1](PATENTS.AV1) and installed with binary outputs). Software decoders for patent-encumbered codecs (H.264/AVC, H.265/HEVC, AAC, VC-1) are intentionally out of scope.

## Building & Testing

Requires **Zig 0.17+**:

```bash
zig build test --summary all
zig build -Doptimize=ReleaseSafe -Dglibc-compat=true
```

## Licensing & Attribution

- **Source Code (Apache-2.0)**: All source code in this repository is `Copyright (c) 2026 buntatoes` and licensed under the **Apache License, Version 2.0** — see [LICENSE](LICENSE). AV1 patent grants are covered by the **Alliance for Open Media Patent License 1.0** — see [PATENTS.AV1](PATENTS.AV1).
- **Name & Logo (All Rights Reserved)**: The **Tumbler** name, wordmark, and logo (`assets/tumbler-logo.png`) are `Copyright (c) 2026 buntatoes. All rights reserved.` The Apache License 2.0 does not grant trademark rights to use the Tumbler name or logo except as required for reasonable and customary attribution.

## Trademarks & Non-Affiliation

Tumbler is an independent project by `buntatoes` and is not affiliated with, endorsed by, or sponsored by the Alliance for Open Media, VideoLAN, the GStreamer project, or Valve Corporation. **AV1** is a trademark of the Alliance for Open Media; **dav1d** is a project of VideoLAN; **Steam** and **Proton** are trademarks of Valve Corporation. All third-party C-ABI symbol and header names are used solely for technical interoperability.
