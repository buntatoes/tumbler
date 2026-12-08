// SPDX-License-Identifier: BlueOak-1.0.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: AV1 Tile Group (`OBU_TILE_GROUP` / `OBU_FRAME`) parser and Stage 3 intra block reconstruction.

const std = @import("std");
const obu = @import("obu.zig");
const frame = @import("frame.zig");
const entropy = @import("entropy.zig");
const itx = @import("itx.zig");
const recon = @import("recon.zig");

pub const TileError = error{
    UnexpectedEof,
    InvalidTileGroup,
    InvalidTileSize,
    InvalidDimensions,
};

pub const FramePlanes = struct {
    y: recon.PlaneView,
    u: ?recon.PlaneView = null,
    v: ?recon.PlaneView = null,

    pub fn plane(self: *const FramePlanes, idx: u2) ?recon.PlaneView {
        return switch (idx) {
            0 => self.y,
            1 => self.u,
            2 => self.v,
            else => null,
        };
    }
};

pub const TileSlice = struct {
    tile_num: u16,
    tile_row: u8,
    tile_col: u8,
    data: []const u8,
};

pub const TileGroupInfo = struct {
    tg_start: u16,
    tg_end: u16,
    tile_count: u16,
};

/// Adaptive 15-bit CDF state initialized per tile (AV1 Spec Section 8.2.5 / 9.3).
pub const TileCdfState = struct {
    // 4-way partition CDF: NONE, HORZ, VERT, SPLIT (+ adaptation counter)
    partition_cdf: [5]u16 = .{ 8192, 16384, 24576, 32768, 0 },
    // 2-way skip flag CDF: 0=coded, 1=skip (+ counter)
    skip_cdf: [3]u16 = .{ 24576, 32768, 0 },
    // 13-way intra Y mode CDF: DC..PAETH (+ counter)
    kf_y_mode_cdf: [14]u16 = .{
        4096,  8192,  11264, 13312, 15360, 17408, 19456,
        21504, 23552, 25600, 27648, 29696, 32768, 0,
    },
    // 13-way intra UV mode CDF: DC..PAETH (+ counter)
    uv_mode_cdf: [14]u16 = .{
        6144,  9216,  12288, 14336, 16384, 18432, 20480,
        22528, 24576, 26624, 28672, 30720, 32768, 0,
    },
    // 7-way directional angle delta CDF: -3..+3 (+ counter)
    angle_delta_cdf: [8]u16 = .{ 4096, 8192, 12288, 20480, 24576, 28672, 32768, 0 },
    // 2-way transform block all-zero skip CDF (+ counter)
    txb_skip_cdf: [3]u16 = .{ 16384, 32768, 0 },
    // 7-way EOB class CDF (0..6) (+ counter)
    eob_pt_cdf: [8]u16 = .{ 8192, 14336, 19456, 23552, 26624, 29696, 32768, 0 },
    // 2-way EOB extra bit CDF (+ counter)
    eob_extra_cdf: [3]u16 = .{ 16384, 32768, 0 },
    // 3-way EOB base level CDF: 1, 2, >=3 (+ counter)
    coeff_base_eob_cdf: [4]u16 = .{ 16384, 24576, 32768, 0 },
    // 4-way coeff base level CDF: 0, 1, 2, >=3 (+ counter)
    coeff_base_cdf: [5]u16 = .{ 16384, 24576, 28672, 32768, 0 },
    // 4-way coeff base-range extension CDF: +0, +1, +2, >=+3 (+ counter)
    coeff_br_cdf: [5]u16 = .{ 16384, 22528, 28672, 32768, 0 },
    // 2-way DC sign CDF: 0=positive, 1=negative (+ counter)
    dc_sign_cdf: [3]u16 = .{ 16384, 32768, 0 },
    // 4-way transform type CDF: DCT_DCT, ADST_DCT, DCT_ADST, IDTX (+ counter)
    tx_type_cdf: [5]u16 = .{ 20480, 24576, 28672, 32768, 0 },
};

fn readLeUnsigned(bytes: []const u8) u32 {
    var v: u32 = 0;
    for (bytes, 0..) |b, i| {
        v |= @as(u32, b) << @intCast(i * 8);
    }
    return v;
}

/// Computes diagonal scan index `(row, col)` for transform size `n x n` (AV1 Spec Section 7.12.1).
fn computeDiagScan(comptime n: usize) [n * n]u16 {
    @setEvalBranchQuota(10000);
    var scan: [n * n]u16 = undefined;
    var idx: usize = 0;
    for (0..(2 * n - 1)) |diag| {
        const r_start = if (diag < n) 0 else diag - (n - 1);
        const r_end = if (diag < n) diag else n - 1;
        var r: usize = r_start;
        while (r <= r_end) : (r += 1) {
            const c = diag - r;
            scan[idx] = @intCast(r * n + c);
            idx += 1;
        }
    }
    return scan;
}

const SCAN_4X4 = computeDiagScan(4);
const SCAN_8X8 = computeDiagScan(8);
const SCAN_16X16 = computeDiagScan(16);
const SCAN_32X32 = computeDiagScan(32);

fn getScanTable(tx_size: usize) []const u16 {
    return switch (tx_size) {
        4 => &SCAN_4X4,
        8 => &SCAN_8X8,
        16 => &SCAN_16X16,
        32 => &SCAN_32X32,
        else => &SCAN_4X4,
    };
}

fn txTypeFromSym(sym: u16) itx.TxType2D {
    return switch (sym) {
        0 => .{ .row = .dct, .col = .dct },
        1 => .{ .row = .dct, .col = .adst },
        2 => .{ .row = .adst, .col = .dct },
        else => .{ .row = .identity, .col = .identity },
    };
}

fn decodeGolomb(dec: *entropy.SymbolDecoder) u32 {
    var length: u5 = 0;
    while (length < 20) : (length += 1) {
        if (dec.readBool()) break;
    }
    if (length == 0) return 0;
    const rem = dec.readLiteral(@intCast(length));
    return ((@as(u32, 1) << length) - 1) + rem;
}

/// Decodes quantized transform coefficients for a `tx_size x tx_size` block and dequantizes into `out_coeffs`.
fn decodeTransformCoeffs(
    dec: *entropy.SymbolDecoder,
    cdf: *TileCdfState,
    tx_size: usize,
    plane: u2,
    fh: *const frame.FrameHeader,
    bit_depth: u8,
    out_coeffs: []i32,
) bool {
    const n_coeffs = tx_size * tx_size;
    @memset(out_coeffs[0..n_coeffs], 0);

    const all_zero = dec.readSymbol(&cdf.txb_skip_cdf, true) != 0;
    if (all_zero) return false;

    const eob_pt = dec.readSymbol(&cdf.eob_pt_cdf, true);
    var eob: usize = 1;
    if (eob_pt == 0) {
        eob = 1;
    } else if (eob_pt == 1) {
        eob = 2;
    } else {
        const shift: u5 = @intCast(eob_pt - 2);
        const base: usize = (@as(usize, 1) << shift) + 1;
        const extra_hi: usize = @intCast(dec.readSymbol(&cdf.eob_extra_cdf, true));
        var extra_lo: usize = 0;
        if (shift > 0) {
            extra_lo = @intCast(dec.readLiteral(@intCast(shift)));
        }
        eob = base + (extra_hi << shift) + extra_lo;
    }
    if (eob > n_coeffs) eob = n_coeffs;

    var levels: [32 * 32]i32 = @splat(0);
    const scan = getScanTable(tx_size);

    // Decode magnitudes in reverse scan order from eob - 1 down to 0.
    var c_idx: usize = eob;
    while (c_idx > 0) {
        c_idx -= 1;
        const is_eob = (c_idx + 1 == eob);
        var level: u32 = if (is_eob)
            @as(u32, dec.readSymbol(&cdf.coeff_base_eob_cdf, true)) + 1
        else
            @as(u32, dec.readSymbol(&cdf.coeff_base_cdf, true));

        if (level >= 3) {
            // Base-range refinement loops (up to 4 iterations = +12 max before Golomb).
            var br_iter: usize = 0;
            while (br_iter < 4) : (br_iter += 1) {
                const br: u32 = dec.readSymbol(&cdf.coeff_br_cdf, true);
                level += br;
                if (br < 3) break;
            }
            if (level >= 15) {
                level += decodeGolomb(dec);
            }
        }
        levels[c_idx] = @intCast(level);
    }

    // Decode signs in forward scan order and dequantize directly into 2D coefficient buffer.
    const dc_q = recon.getPlaneQuant(&fh.quantization, plane, true, bit_depth, 0);
    const ac_q = recon.getPlaneQuant(&fh.quantization, plane, false, bit_depth, 0);

    for (0..eob) |i| {
        if (levels[i] == 0) continue;
        const neg = if (i == 0)
            dec.readSymbol(&cdf.dc_sign_cdf, true) != 0
        else
            dec.readBool();
        const signed_lvl: i32 = if (neg) -levels[i] else levels[i];
        const pos = scan[i];
        const q = if (pos == 0) dc_q else ac_q;
        out_coeffs[pos] = recon.dequantizeCoeff(signed_lvl, q, tx_size, tx_size);
    }

    return true;
}

fn selectTxSize(bw: usize, bh: usize, tx_mode: frame.TxMode) usize {
    if (tx_mode == .only_4x4) return 4;
    const m = @min(bw, bh);
    if (m >= 32) return 32;
    if (m >= 16) return 16;
    if (m >= 8) return 8;
    return 4;
}

fn decodeBlock(
    dec: *entropy.SymbolDecoder,
    cdf: *TileCdfState,
    seq: *const obu.SequenceHeader,
    fh: *const frame.FrameHeader,
    planes: *const FramePlanes,
    x0: usize,
    y0: usize,
    bw: usize,
    bh: usize,
) void {
    if (x0 >= fh.frame_width or y0 >= fh.frame_height) return;

    const skip = dec.readSymbol(&cdf.skip_cdf, true) != 0;
    const y_mode_sym = dec.readSymbol(&cdf.kf_y_mode_cdf, true);
    const y_mode: recon.IntraMode = @enumFromInt(@as(u4, @intCast(@min(y_mode_sym, 12))));
    var y_angle_delta: i8 = 0;
    if (y_mode.isDirectional() and bw >= 8 and bh >= 8) {
        const ad_sym: i8 = @intCast(dec.readSymbol(&cdf.angle_delta_cdf, true));
        y_angle_delta = ad_sym - 3;
    }

    const has_chroma = !seq.color_config.mono_chrome and planes.u != null and planes.v != null;
    var uv_mode: recon.IntraMode = .dc;
    var uv_angle_delta: i8 = 0;
    if (has_chroma) {
        const uv_mode_sym = dec.readSymbol(&cdf.uv_mode_cdf, true);
        uv_mode = @enumFromInt(@as(u4, @intCast(@min(uv_mode_sym, 12))));
        if (uv_mode.isDirectional() and bw >= 8 and bh >= 8) {
            const ad_sym: i8 = @intCast(dec.readSymbol(&cdf.angle_delta_cdf, true));
            uv_angle_delta = ad_sym - 3;
        }
    }

    var tx_type = itx.TxType2D{ .row = .dct, .col = .dct };
    if (!skip and fh.tx_mode == .select) {
        tx_type = txTypeFromSym(dec.readSymbol(&cdf.tx_type_cdf, true));
    }

    const bit_depth = seq.color_config.bit_depth;
    var coeff_buf: [32 * 32]i32 = @splat(0);

    // Reconstruct Luma (Y) plane across transform units covering bw x bh.
    const y_tx = selectTxSize(bw, bh, fh.tx_mode);
    var ty: usize = 0;
    while (ty < bh) : (ty += y_tx) {
        var tx_x: usize = 0;
        while (tx_x < bw) : (tx_x += y_tx) {
            if (x0 + tx_x >= planes.y.width or y0 + ty >= planes.y.height) continue;
            const has_coeffs = if (!skip)
                decodeTransformCoeffs(dec, cdf, y_tx, 0, fh, bit_depth, &coeff_buf)
            else
                false;
            planes.y.reconstructIntraBlock(
                x0 + tx_x,
                y0 + ty,
                y_tx,
                y_tx,
                y_mode,
                y_angle_delta,
                coeff_buf[0 .. y_tx * y_tx],
                tx_type,
                has_coeffs,
            );
        }
    }

    // Reconstruct Chroma (U, V) planes according to subsampling.
    if (has_chroma) {
        const sx: u1 = @intFromBool(seq.color_config.subsampling_x);
        const sy: u1 = @intFromBool(seq.color_config.subsampling_y);
        const uv_x0 = x0 >> sx;
        const uv_y0 = y0 >> sy;
        const uv_bw = @max(bw >> sx, 4);
        const uv_bh = @max(bh >> sy, 4);
        const uv_tx = selectTxSize(uv_bw, uv_bh, fh.tx_mode);

        for ([_]u2{ 1, 2 }) |p_idx| {
            const pv = planes.plane(p_idx).?;
            var cty: usize = 0;
            while (cty < uv_bh) : (cty += uv_tx) {
                var ctx_x: usize = 0;
                while (ctx_x < uv_bw) : (ctx_x += uv_tx) {
                    if (uv_x0 + ctx_x >= pv.width or uv_y0 + cty >= pv.height) continue;
                    const has_coeffs = if (!skip)
                        decodeTransformCoeffs(dec, cdf, uv_tx, p_idx, fh, bit_depth, &coeff_buf)
                    else
                        false;
                    pv.reconstructIntraBlock(
                        uv_x0 + ctx_x,
                        uv_y0 + cty,
                        uv_tx,
                        uv_tx,
                        uv_mode,
                        uv_angle_delta,
                        coeff_buf[0 .. uv_tx * uv_tx],
                        tx_type,
                        has_coeffs,
                    );
                }
            }
        }
    }
}

fn decodePartition(
    dec: *entropy.SymbolDecoder,
    cdf: *TileCdfState,
    seq: *const obu.SequenceHeader,
    fh: *const frame.FrameHeader,
    planes: *const FramePlanes,
    x0: usize,
    y0: usize,
    bsize: usize,
    tile_x_end: usize,
    tile_y_end: usize,
) void {
    if (x0 >= tile_x_end or y0 >= tile_y_end) return;
    if (bsize <= 4) {
        decodeBlock(dec, cdf, seq, fh, planes, x0, y0, 4, 4);
        return;
    }

    const half = bsize >> 1;
    const has_cols = (x0 + half) < tile_x_end;
    const has_rows = (y0 + half) < tile_y_end;

    const part: u16 = if (has_rows and has_cols)
        dec.readSymbol(&cdf.partition_cdf, true)
    else if (has_cols)
        if (dec.readBool()) 3 else 0
    else if (has_rows)
        if (dec.readBool()) 3 else 0
    else
        3;

    switch (part) {
        0 => decodeBlock(dec, cdf, seq, fh, planes, x0, y0, bsize, bsize),
        1 => {
            decodeBlock(dec, cdf, seq, fh, planes, x0, y0, bsize, half);
            if (has_rows) decodeBlock(dec, cdf, seq, fh, planes, x0, y0 + half, bsize, half);
        },
        2 => {
            decodeBlock(dec, cdf, seq, fh, planes, x0, y0, half, bsize);
            if (has_cols) decodeBlock(dec, cdf, seq, fh, planes, x0 + half, y0, half, bsize);
        },
        else => {
            decodePartition(dec, cdf, seq, fh, planes, x0, y0, half, tile_x_end, tile_y_end);
            decodePartition(dec, cdf, seq, fh, planes, x0 + half, y0, half, tile_x_end, tile_y_end);
            decodePartition(dec, cdf, seq, fh, planes, x0, y0 + half, half, tile_x_end, tile_y_end);
            decodePartition(dec, cdf, seq, fh, planes, x0 + half, y0 + half, half, tile_x_end, tile_y_end);
        },
    }
}

/// Decodes a single tile's entropy-coded superblocks into `planes`.
pub fn decodeTile(
    tile_data: []const u8,
    tile_row: u8,
    tile_col: u8,
    seq: *const obu.SequenceHeader,
    fh: *const frame.FrameHeader,
    planes: *const FramePlanes,
) void {
    var dec = entropy.SymbolDecoder.init(tile_data, fh.disable_cdf_update);
    var cdf = TileCdfState{};

    const sb_size: usize = if (seq.use_128x128_superblock) 128 else 64;
    const x_start: usize = fh.tile_info.mi_col_starts[tile_col] * 4;
    const x_end: usize = @min(@as(usize, fh.tile_info.mi_col_starts[tile_col + 1]) * 4, fh.frame_width);
    const y_start: usize = fh.tile_info.mi_row_starts[tile_row] * 4;
    const y_end: usize = @min(@as(usize, fh.tile_info.mi_row_starts[tile_row + 1]) * 4, fh.frame_height);

    var y = y_start;
    while (y < y_end) : (y += sb_size) {
        var x = x_start;
        while (x < x_end) : (x += sb_size) {
            decodePartition(&dec, &cdf, seq, fh, planes, x, y, sb_size, x_end, y_end);
        }
    }
}

/// Parses an AV1 `OBU_TILE_GROUP` payload (or the tile-group tail of `OBU_FRAME`) and decodes all tiles into `planes`.
pub fn decodeTileGroup(
    payload: []const u8,
    seq: *const obu.SequenceHeader,
    fh: *const frame.FrameHeader,
    planes: *const FramePlanes,
) TileError!TileGroupInfo {
    const tile_cols: u16 = fh.tile_info.tile_cols;
    const tile_rows: u16 = fh.tile_info.tile_rows;
    const num_tiles: u16 = tile_cols * tile_rows;
    if (num_tiles == 0) return error.InvalidTileGroup;

    var br = obu.BitReader{ .bytes = payload };
    const tile_start_and_end_present = if (num_tiles > 1)
        br.readBit() catch return error.UnexpectedEof
    else
        false;

    var tg_start: u16 = 0;
    var tg_end: u16 = num_tiles - 1;
    if (num_tiles > 1 and tile_start_and_end_present) {
        const tile_bits: u6 = @as(u6, fh.tile_info.tile_cols_log2) + @as(u6, fh.tile_info.tile_rows_log2);
        tg_start = @intCast(br.readDynamicBits(tile_bits) catch return error.UnexpectedEof);
        tg_end = @intCast(br.readDynamicBits(tile_bits) catch return error.UnexpectedEof);
        if (tg_start > tg_end or tg_end >= num_tiles) return error.InvalidTileGroup;
    }

    var pos = br.byteOffset();
    const size_bytes: usize = fh.tile_info.tile_size_bytes;

    var tile_num: u16 = tg_start;
    while (tile_num <= tg_end) : (tile_num += 1) {
        const is_last = (tile_num == tg_end);
        var tile_len: usize = 0;
        if (is_last) {
            if (pos > payload.len) return error.UnexpectedEof;
            tile_len = payload.len - pos;
        } else {
            if (size_bytes == 0 or pos + size_bytes > payload.len) return error.InvalidTileSize;
            tile_len = @as(usize, readLeUnsigned(payload[pos .. pos + size_bytes])) + 1;
            pos += size_bytes;
            if (pos + tile_len > payload.len) return error.InvalidTileSize;
        }

        const tile_row: u8 = @intCast(tile_num / tile_cols);
        const tile_col: u8 = @intCast(tile_num % tile_cols);
        decodeTile(payload[pos .. pos + tile_len], tile_row, tile_col, seq, fh, planes);
        pos += tile_len;
    }

    return .{
        .tg_start = tg_start,
        .tg_end = tg_end,
        .tile_count = tg_end - tg_start + 1,
    };
}

// ============================================================================
// Test Helpers & Unit Tests
// ============================================================================

/// Test-only helper that encodes a single 16x16 block (within a 64x64 SB) with explicit DC coeff levels
/// using `entropy.SymbolEncoder` and `TileCdfState`, matching `decodeTileGroup` bit-for-bit.
pub fn encodeSingle16x16TileForTest(
    out_buf: []u8,
    y_mode: recon.IntraMode,
    uv_mode: recon.IntraMode,
    y_dc_level: i32,
    u_dc_level: i32,
    v_dc_level: i32,
    mono_chrome: bool,
) []const u8 {
    var enc = entropy.SymbolEncoder{ .disable_cdf_update = false };
    var cdf = TileCdfState{};

    // Frame is 16x16 inside a 64x64 SB:
    // 64x64: has_cols=false, has_rows=false -> forced split (no symbol)
    // 32x32: has_cols=false, has_rows=false -> forced split (no symbol)
    // 16x16: has_cols=true (8 < 16), has_rows=true (8 < 16) -> partition symbol 0 (NONE)
    enc.encodeSymbol(&cdf.partition_cdf, 0, true);

    // Block 16x16:
    const skip = (y_dc_level == 0 and (mono_chrome or (u_dc_level == 0 and v_dc_level == 0)));
    enc.encodeSymbol(&cdf.skip_cdf, @intFromBool(skip), true);
    enc.encodeSymbol(&cdf.kf_y_mode_cdf, @intFromEnum(y_mode), true);
    if (y_mode.isDirectional()) {
        enc.encodeSymbol(&cdf.angle_delta_cdf, 3, true); // delta = 0
    }
    if (!mono_chrome) {
        enc.encodeSymbol(&cdf.uv_mode_cdf, @intFromEnum(uv_mode), true);
        if (uv_mode.isDirectional()) {
            enc.encodeSymbol(&cdf.angle_delta_cdf, 3, true); // delta = 0
        }
    }

    if (!skip) {
        encodeDcOnlyTx(&enc, &cdf, y_dc_level);
        if (!mono_chrome) {
            encodeDcOnlyTx(&enc, &cdf, u_dc_level);
            encodeDcOnlyTx(&enc, &cdf, v_dc_level);
        }
    }

    return enc.finish(out_buf);
}

fn encodeDcOnlyTx(enc: *entropy.SymbolEncoder, cdf: *TileCdfState, level: i32) void {
    if (level == 0) {
        enc.encodeSymbol(&cdf.txb_skip_cdf, 1, true);
        return;
    }
    enc.encodeSymbol(&cdf.txb_skip_cdf, 0, true); // not all zero
    enc.encodeSymbol(&cdf.eob_pt_cdf, 0, true); // eob = 1 (DC only)
    const mag: u32 = @abs(level);
    if (mag == 1) {
        enc.encodeSymbol(&cdf.coeff_base_eob_cdf, 0, true);
    } else if (mag == 2) {
        enc.encodeSymbol(&cdf.coeff_base_eob_cdf, 1, true);
    } else {
        enc.encodeSymbol(&cdf.coeff_base_eob_cdf, 2, true);
        var rem = mag - 3;
        var iter: usize = 0;
        while (iter < 4) : (iter += 1) {
            const step: u32 = @min(rem, 3);
            enc.encodeSymbol(&cdf.coeff_br_cdf, @intCast(step), true);
            rem -= step;
            if (step < 3) break;
        }
        if (mag >= 15) {
            // Golomb encoding for val = mag - 15
            const g = mag - 15;
            const v = g + 1;
            const len = obu.floorLog2(v);
            for (0..len) |_| enc.encodeBool(false);
            enc.encodeBool(true);
            if (len > 0) enc.encodeLiteral(v - (@as(u32, 1) << len), len);
        }
    }
    enc.encodeSymbol(&cdf.dc_sign_cdf, @intFromBool(level < 0), true);
}

test "decodeTileGroup reconstructs 16x16 8-bit I420 and 10-bit I444 frames with dequantized DC residuals" {
    // 1) 8-bit I420 16x16 keyframe with base_q_idx = 40 (dc_q = 41)
    const seq8 = obu.SequenceHeader{
        .seq_profile = 0,
        .still_picture = true,
        .reduced_still_picture_header = true,
        .max_frame_width = 16,
        .max_frame_height = 16,
        .use_128x128_superblock = false,
        .color_config = .{ .bit_depth = 8, .mono_chrome = false, .subsampling_x = true, .subsampling_y = true },
    };
    var fh8 = frame.FrameHeader{
        .frame_type = .key_frame,
        .frame_width = 16,
        .frame_height = 16,
        .upscaled_width = 16,
        .mi_cols = 4,
        .mi_rows = 4,
        .quantization = .{ .base_q_idx = 40 },
        .tx_mode = .largest,
    };
    fh8.tile_info.tile_cols = 1;
    fh8.tile_info.tile_rows = 1;
    fh8.tile_info.mi_col_starts[0] = 0;
    fh8.tile_info.mi_col_starts[1] = 4;
    fh8.tile_info.mi_row_starts[0] = 0;
    fh8.tile_info.mi_row_starts[1] = 4;

    var tile_raw: [1024]u8 = undefined;
    // y_dc_level = +64 -> dq = 64 * 41 = 2624; itx16x16 DC residual = round(2624 / 128) = 21 -> Y = 128 + 21 = 149
    // u_dc_level = -16 -> dq = -16 * 41 = -656; itx8x8 DC residual = round(-656 / 64) = -10 -> U = 128 - 10 = 118
    // v_dc_level = +16 -> dq = +16 * 41 = +656; itx8x8 DC residual = round(+656 / 64) = +10 -> V = 128 + 10 = 138
    const encoded = encodeSingle16x16TileForTest(&tile_raw, .dc, .dc, 64, -16, 16, false);

    var y_buf: [16 * 16]u8 = @splat(0);
    var u_buf: [8 * 8]u8 = @splat(0);
    var v_buf: [8 * 8]u8 = @splat(0);
    const planes8 = FramePlanes{
        .y = .{ .ptr = &y_buf, .stride_bytes = 16, .width = 16, .height = 16, .bit_depth = 8 },
        .u = .{ .ptr = &u_buf, .stride_bytes = 8, .width = 8, .height = 8, .bit_depth = 8 },
        .v = .{ .ptr = &v_buf, .stride_bytes = 8, .width = 8, .height = 8, .bit_depth = 8 },
    };

    const tg_info = try decodeTileGroup(encoded, &seq8, &fh8, &planes8);
    try std.testing.expectEqual(@as(u16, 1), tg_info.tile_count);
    for (y_buf) |px| try std.testing.expect(px >= 147 and px <= 151);
    for (u_buf) |px| try std.testing.expect(px >= 116 and px <= 120);
    for (v_buf) |px| try std.testing.expect(px >= 136 and px <= 140);

    // 2) 10-bit I444 16x16 keyframe with skip=true -> exact mid-gray 512 on all 3 planes
    const seq10 = obu.SequenceHeader{
        .seq_profile = 1,
        .still_picture = true,
        .reduced_still_picture_header = true,
        .max_frame_width = 16,
        .max_frame_height = 16,
        .use_128x128_superblock = false,
        .color_config = .{ .bit_depth = 10, .mono_chrome = false, .subsampling_x = false, .subsampling_y = false },
    };
    const enc10 = encodeSingle16x16TileForTest(&tile_raw, .dc, .dc, 0, 0, 0, false);

    var y_10: [16 * 16]u16 align(64) = @splat(0);
    var u_10: [16 * 16]u16 align(64) = @splat(0);
    var v_10: [16 * 16]u16 align(64) = @splat(0);
    const planes10 = FramePlanes{
        .y = .{ .ptr = @ptrCast(&y_10), .stride_bytes = 32, .width = 16, .height = 16, .bit_depth = 10 },
        .u = .{ .ptr = @ptrCast(&u_10), .stride_bytes = 32, .width = 16, .height = 16, .bit_depth = 10 },
        .v = .{ .ptr = @ptrCast(&v_10), .stride_bytes = 32, .width = 16, .height = 16, .bit_depth = 10 },
    };
    _ = try decodeTileGroup(enc10, &seq10, &fh8, &planes10);
    for (y_10) |px| try std.testing.expectEqual(@as(u16, 512), px);
    for (u_10) |px| try std.testing.expectEqual(@as(u16, 512), px);
    for (v_10) |px| try std.testing.expectEqual(@as(u16, 512), px);
}
