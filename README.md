<p align="center">
  <img src="assets/tumbler-logo.png" alt="Tumbler Logo" width="140" />
</p>

<h1 align="center">Tumbler</h1>

<p align="center">
  <strong>From-scratch Apache-2.0 AV1 video decoder written in Zig and Assembly with drop-in <code>libdav1d</code> C ABI compatibility for <a href="https://github.com/buntatoes/pisco">Pisco</a>.</strong>
</p>

---

> [!NOTE]
> **Developer's Note:** I started this project simply because I enjoy building things—it was never intended for, nor expected to see, widespread adoption. I built it as a gamer as personal insurance in case Valve ever steps away from Proton or Linux gaming. Because Proton's GPL and licensing constraints are difficult to work around, this stack is meant to serve as a cleaner, faster alternative.

## Overview

**Tumbler** is a from-scratch **Zig + Assembly** implementation of the royalty-free **AV1** video bitstream specification (Alliance for Open Media), designed to replace `dav1d` inside **Pisco** while exporting a drop-in `libdav1d` C ABI so GStreamer's `gst-plugins-rs` (`libgstdav1d.so`) links directly without modification.

### Roadmap
1. **Stage 1 (Implemented):** OBU / LEB128 framing, `OBU_SEQUENCE_HEADER` + `ColorConfig` parsing, and `libdav1d` C ABI surface + `pkg-config`.
2. **Stage 2 (In Progress):** `OBU_FRAME_HEADER` / tile / quantization / loop filter / CDEF / loop restoration parsing, 15-bit CDF Daala range decoder with Section 8.2.5 CDF updates, and SIMD 4x4/8x8 inverse transforms (`IDCT`/`IADST`/`FLIPADST`/`IDENTITY`) implemented; intra prediction and tile group decode next.
3. **Stage 3:** Inter prediction (motion vectors, warped motion, compound blending), full 2D inverse transform sizes, deblocking, CDEF, loop restoration (Wiener/SGR), and film grain synthesis.
4. **Stage 4:** Hand-tuned x86_64 AVX2/SSSE3 and AArch64 NEON assembly kernels + multi-threaded tile/frame worker pool.

## Patent & Media Policy
Tumbler implements **only** the royalty-free AV1 specification covered by the **Alliance for Open Media Patent License 1.0** (included verbatim in [PATENTS.AV1](PATENTS.AV1) and installed with binary outputs). Software decoders for patent-encumbered codecs (H.264/AVC, H.265/HEVC, AAC, VC-1) are intentionally out of scope.

## Building & Testing

Requires **Zig 0.17+**:

```bash
zig build test --summary all
zig build -Doptimize=ReleaseSafe -Dglibc-compat=true
```

## License

Licensed under the **Apache License 2.0** (`Apache-2.0`). See [LICENSE](LICENSE) and [PATENTS.AV1](PATENTS.AV1).

## Trademarks & Non-Affiliation

Tumbler is an independent project by `buntatoes` and is not affiliated with, endorsed by, or sponsored by the Alliance for Open Media, VideoLAN, the GStreamer project, Valve Corporation, or Arm Limited. **AV1** is a trademark of the Alliance for Open Media; **dav1d** is a project of VideoLAN; **Steam** and **Proton** are trademarks of Valve Corporation; **Arm** is a registered trademark of Arm Limited. All third-party C-ABI symbol and header names are used solely for technical interoperability.
