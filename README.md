<p align="center">
  <img src="assets/tumbler-logo.png" alt="Tumbler Logo" width="140" />
</p>

<h1 align="center">Tumbler</h1>

<p align="center">
  <strong>From-scratch Blue Oak Model License 1.0.0 (<code>BlueOak-1.0.0</code>) AV1 video decoder written in Zig and Assembly with drop-in <code>libdav1d</code> C ABI compatibility for <a href="https://github.com/buntatoes/pisco">Pisco</a>.</strong>
</p>

---

> [!NOTE]
> **Developer's Note:** I am currently in college for Computer Science and learning programming, with an understanding of the core concepts behind low-level languages and other programming languages. I personally designed this project and bounced ideas off of AI (Google Gemini / Antigravity), which assisted in its development.

## Overview

**Tumbler** is a from-scratch **Zig + Assembly** implementation of the royalty-free **AV1** video bitstream specification (Alliance for Open Media) with zero C implementation code. Wired into **[Pisco](https://github.com/buntatoes/pisco)** (`AV1_DEP := tumbler`), it exports thin C ABI compatibility headers in `include/dav1d/` and a drop-in `libdav1d` v7 C ABI shared library so GStreamer's `gst-plugins-rs` (`libgstdav1d.so`) links directly without modification.

### Key Capabilities

- **AV1 Bitstream & Entropy Core:** OBU/LEB128 framing, sequence and frame header parsing (`ColorConfig`, tile, quantization, loop filter, CDEF, and loop restoration metadata), and a 15-bit CDF Daala range decoder with CDF adaptation.
- **Transform Pipeline:** SIMD inverse transforms (`IDCT`, `IADST`, `FLIPADST`, `IDENTITY`) targeting portable Linux `x86_64` (`x86_64_v2` baseline, `glibc 2.31`).
- **Drop-In `libdav1d` v7 C ABI:** Exports `include/dav1d/` headers, shared/static libraries, and `pkg-config` metadata for ecosystem linking.

## Patent & Media Policy

Tumbler implements **only** the royalty-free AV1 specification covered by the **Alliance for Open Media Patent License 1.0** (included verbatim in [PATENTS.AV1](PATENTS.AV1) and installed with binary outputs). Software decoders for patent-encumbered codecs (H.264/AVC, H.265/HEVC, AAC, VC-1) are intentionally out of scope.

## Building & Testing

Requires **Zig 0.17+**:

```bash
zig build test --summary all
zig build -Doptimize=ReleaseSafe -Dglibc-compat=true
```

## Releases & Changelog

See [CHANGELOG.md](CHANGELOG.md) and [GitHub Releases](https://github.com/buntatoes/tumbler/releases) for version history, decoder milestones, and release notes.

## Licensing & Attribution

- **Source Code (BlueOak-1.0.0):** All source code in this repository is `Copyright (c) 2026 buntatoes` and licensed under the **Blue Oak Model License 1.0.0** — see [LICENSE](LICENSE). AV1 patent grants are covered by the **Alliance for Open Media Patent License 1.0** — see [PATENTS.AV1](PATENTS.AV1).
- **Name & Logo (All Rights Reserved):** The **Tumbler** name, wordmark, and logo (`assets/tumbler-logo.png`) are `Copyright (c) 2026 buntatoes. All rights reserved.` The Blue Oak Model License 1.0.0 does not grant trademark rights to use the Tumbler name or logo except as required for reasonable and customary attribution.

## Trademarks & Non-Affiliation

Tumbler is an independent project by `buntatoes` and is not affiliated with, endorsed by, or sponsored by the Alliance for Open Media, VideoLAN, the GStreamer project, or Valve Corporation. **AV1** is a trademark of the Alliance for Open Media; **dav1d** is a project of VideoLAN; **Steam** and **Proton** are trademarks of Valve Corporation. All third-party C-ABI symbol and header names are used solely for technical interoperability.
