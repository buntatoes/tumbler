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
1. **Stage 1 (Implemented):** OBU / LEB128 framing, `OBU_SEQUENCE_HEADER` parsing, and `libdav1d` C ABI skeleton.
2. **Stage 2:** Frame header parser, tile group parser, multi-symbol arithmetic entropy decoder (CDF / range coder), and intra prediction (DC, directional, Paeth, CFL, smooth).
3. **Stage 3:** Inter prediction (motion vectors, warped motion, compound blending), 2D inverse transforms (`DCT`/`ADST`/`FLIPADST`/`IDENTITY`), deblocking, CDEF, loop restoration (Wiener/SGR), and film grain synthesis.
4. **Stage 4:** Hand-tuned x86_64 AVX2/SSSE3 and AArch64 NEON assembly kernels + multi-threaded tile/frame worker pool.

## Patent & Media Policy
Tumbler implements **only** the royalty-free AV1 specification (AOM Patent License 1.0). Software decoders for patent-encumbered codecs (H.264/AVC, H.265/HEVC, AAC, VC-1) are intentionally out of scope.

## Building & Testing

Requires **Zig 0.17+**:

```bash
zig build test --summary all
zig build -Doptimize=ReleaseSafe -Dglibc-compat=true
```

## License

Licensed under the **Apache License 2.0** (`Apache-2.0`). See [LICENSE](LICENSE).
