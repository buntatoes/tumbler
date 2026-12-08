# Changelog

All notable changes to Tumbler will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added
- From-scratch Zig and Assembly AV1 decoder scaffold with drop-in `libdav1d` v7 C ABI surface, thin `include/dav1d/` headers, and `pkg-config` metadata.
- OBU/LEB128 framing, `OBU_SEQUENCE_HEADER` + `ColorConfig` parsing, and `OBU_FRAME_HEADER` parsing (tile, quantization, loop filter, CDEF, and loop restoration fields).
- 15-bit CDF Daala range decoder with Section 8.2.5 CDF updates and SIMD 4x4/8x8 inverse transforms (`IDCT`, `IADST`, `FLIPADST`, `IDENTITY`).
- Verbatim Alliance for Open Media Patent License 1.0 (`PATENTS.AV1`) bundled with source and build outputs.

### Changed
- Changed source license from Apache-2.0 to Blue Oak Model License 1.0.0 (`BlueOak-1.0.0`, [LICENSE](LICENSE)).
- Wired Tumbler into Pisco (`AV1_DEP := tumbler`) as the in-house replacement for upstream `dav1d`.
- Defaulted `x86_64` release builds to the portable `x86_64_v2` baseline (`glibc 2.31`).
- Standardized repository layout, Linux `x86_64` platform documentation, licensing, trademark notices, and static `README.md`.
