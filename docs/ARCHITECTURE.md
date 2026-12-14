# Tumbler Architecture

Tumbler is a from-scratch **Zig + Assembly** implementation of the royalty-free **AV1** video bitstream specification (Alliance for Open Media) with zero C implementation code. Wired into [Pisco](https://github.com/buntatoes/pisco) (`AV1_DEP := tumbler`), it exports thin C ABI headers in `include/dav1d/` and a drop-in `libdav1d` v7 C ABI shared library so GStreamer's `gst-plugins-rs` (`libgstdav1d.so`) links without modification.

## Subsystems

- **AV1 Bitstream & Entropy (`src/obu.zig`, `src/frame.zig`, `src/entropy.zig`):** OBU/LEB128 framing, sequence and frame header parsing (`ColorConfig`, tile, quantization, loop filter, CDEF, and loop restoration metadata), and a 15-bit CDF Daala range decoder with Section 8.2.5 CDF updates.
- **Transform & Reconstruction (`src/itx.zig`, `src/recon.zig`, `src/tile.zig`):** SIMD inverse transforms (`IDCT`, `IADST`, `FLIPADST`, `IDENTITY`) targeting portable `x86_64` (`x86_64_v2` baseline).
- **Drop-In `libdav1d` v7 C ABI (`src/c_abi.zig`, `include/dav1d/`):** Exports `include/dav1d/` headers, `libdav1d` v7 shared library, `libtumbler.a` static library, and `pkgconfig/dav1d.pc`.

## Build Targets & Outputs

Requires **Zig 0.17+**:

```bash
zig build test --summary all
zig build -Doptimize=ReleaseSafe
```

Outputs under `zig-out/`:
- `lib/libdav1d.so` (version `7.0.0`)
- `lib/libtumbler.a`
- `include/dav1d/`
- `lib/pkgconfig/dav1d.pc`
- `share/doc/tumbler/LICENSE` and `share/doc/tumbler/PATENTS.AV1`
