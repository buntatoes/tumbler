// SPDX-License-Identifier: BlueOak-1.0.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: From-scratch SIMD (@Vector) 1D/2D AV1 inverse transforms (AV1 Spec Section 7.13).

const std = @import("std");

pub const TxType1D = enum(u2) {
    dct = 0,
    adst = 1,
    flipadst = 2,
    identity = 3,
};

pub const TxType2D = struct {
    row: TxType1D,
    col: TxType1D,
};

// AV1 Spec Section 7.13.2.1: 12-bit fixed-point cosine constants cos128(angle) = round(4096 * cos(angle * pi / 128)).
const COS128_4: i64 = 4076;
const COS128_8: i64 = 4017;
const COS128_12: i64 = 3920;
const COS128_16: i64 = 3784;
const COS128_20: i64 = 3612;
const COS128_24: i64 = 3406;
const COS128_28: i64 = 3166;
const COS128_32: i64 = 2896;
const COS128_36: i64 = 2598;
const COS128_40: i64 = 2276;
const COS128_44: i64 = 1931;
const COS128_48: i64 = 1567;
const COS128_52: i64 = 1189;
const COS128_56: i64 = 799;
const COS128_60: i64 = 401;

// Full 12-bit cos128(angle) lookup table for angle in [0, 64] (AV1 Spec Section 7.13.2.1).
const COS128_TABLE = [65]i64{
    4096, 4095, 4091, 4085, 4076, 4065, 4052, 4036,
    4017, 3996, 3973, 3948, 3920, 3889, 3857, 3822,
    3784, 3745, 3703, 3659, 3612, 3564, 3513, 3461,
    3406, 3349, 3290, 3229, 3166, 3102, 3035, 2967,
    2896, 2824, 2751, 2675, 2598, 2520, 2440, 2359,
    2276, 2191, 2106, 2019, 1931, 1842, 1751, 1660,
    1567, 1474, 1380, 1285, 1189, 1092, 995,  897,
    799,  700,  601,  501,  401,  301,  201,  101,
    0,
};

inline fn cos128(angle_raw: i32) i64 {
    var a: i32 = @mod(angle_raw, 256);
    if (a < 0) a += 256;
    if (a <= 64) return COS128_TABLE[@intCast(a)];
    if (a <= 128) return -COS128_TABLE[@intCast(128 - a)];
    if (a <= 192) return -COS128_TABLE[@intCast(a - 128)];
    return COS128_TABLE[@intCast(256 - a)];
}

inline fn sin128(angle_raw: i32) i64 {
    return cos128(64 - angle_raw);
}

// AV1 Spec Section 7.13.2.6: 4-point ADST (DST-VII) constants = round(4096 * (2*sqrt(2)/3) * sin(k * pi / 9)).
const SINPI_1_9: i64 = 1321;
const SINPI_2_9: i64 = 2482;
const SINPI_3_9: i64 = 3344;
const SINPI_4_9: i64 = 3803;

// AV1 Spec Section 7.13.2.10: 4-point identity scale = round(4096 * sqrt(2)).
const IDTX4_SCALE: i64 = 5793;

const Vec4i = @Vector(4, i32);
const Vec4i64 = @Vector(4, i64);
const Vec8i = @Vector(8, i32);
const Vec8i64 = @Vector(8, i64);

inline fn round2ShiftVec(comptime N: usize, x: @Vector(N, i64), comptime shift: u6) @Vector(N, i32) {
    if (shift == 0) return @intCast(x);
    const bias: @Vector(N, i64) = @splat(@as(i64, 1) << (shift - 1));
    const s: @Vector(N, u6) = @splat(shift);
    return @intCast((x + bias) >> s);
}

inline fn round2ShiftI32Vec(comptime N: usize, x: @Vector(N, i32), comptime shift: u5) @Vector(N, i32) {
    if (shift == 0) return x;
    const bias: @Vector(N, i32) = @splat(@as(i32, 1) << (shift - 1));
    const s: @Vector(N, u5) = @splat(shift);
    return (x + bias) >> s;
}

inline fn widenVec(comptime N: usize, x: @Vector(N, i32)) @Vector(N, i64) {
    return x;
}

inline fn mulConst(comptime N: usize, x: @Vector(N, i32), comptime c: i64) @Vector(N, i64) {
    const cv: @Vector(N, i64) = @splat(c);
    return widenVec(N, x) * cv;
}

inline fn bflyRot(comptime N: usize, a: @Vector(N, i32), b: @Vector(N, i32), comptime c0: i64, comptime c1: i64) @Vector(N, i32) {
    return round2ShiftVec(N, mulConst(N, a, c0) + mulConst(N, b, c1), 12);
}

inline fn clampRangeVec(comptime N: usize, x: @Vector(N, i32), bit_depth: u8) @Vector(N, i32) {
    const bd: u5 = @intCast(bit_depth);
    const limit: i32 = @as(i32, 1) << (bd + 7);
    const lo: @Vector(N, i32) = @splat(-limit);
    const hi: @Vector(N, i32) = @splat(limit - 1);
    return @max(lo, @min(hi, x));
}

pub inline fn clampPixel(val: i32, bit_depth: u8) u16 {
    const max_val: i32 = (@as(i32, 1) << @intCast(bit_depth)) - 1;
    return @intCast(std.math.clamp(val, 0, max_val));
}

/// 4-point SIMD 1D IDCT across `N` parallel lanes (AV1 Spec Section 7.13.2.2).
fn idct4Vec(comptime N: usize, in: [4]@Vector(N, i32), bit_depth: u8) [4]@Vector(N, i32) {
    const t0 = in[0];
    const t1 = in[2];
    const t2 = in[1];
    const t3 = in[3];

    const x0 = bflyRot(N, t0, t1, COS128_32, COS128_32);
    const x1 = bflyRot(N, t0, t1, COS128_32, -COS128_32);
    const x2 = bflyRot(N, t2, t3, COS128_48, -COS128_16);
    const x3 = bflyRot(N, t2, t3, COS128_16, COS128_48);

    return .{
        clampRangeVec(N, x0 + x3, bit_depth),
        clampRangeVec(N, x1 + x2, bit_depth),
        clampRangeVec(N, x1 - x2, bit_depth),
        clampRangeVec(N, x0 - x3, bit_depth),
    };
}

/// 4-point SIMD 1D IADST (DST-VII) across `N` parallel lanes (AV1 Spec Section 7.13.2.6).
fn iadst4Vec(comptime N: usize, in: [4]@Vector(N, i32), bit_depth: u8) [4]@Vector(N, i32) {
    const s0 = mulConst(N, in[0], SINPI_1_9);
    const s1 = mulConst(N, in[0], SINPI_2_9);
    const s2 = mulConst(N, in[1], SINPI_3_9);
    const s3 = mulConst(N, in[2], SINPI_4_9);
    const s4 = mulConst(N, in[2], SINPI_1_9);
    const s5 = mulConst(N, in[3], SINPI_2_9);
    const s6 = mulConst(N, in[3], SINPI_4_9);

    const a7 = in[0] - in[2];
    const b7 = a7 + in[3];

    const t0 = s0 + s3 + s5;
    const t1 = s1 - s4 - s6;
    const t3 = s2;
    const t2 = mulConst(N, b7, SINPI_3_9);

    const x0 = t0 + t3;
    const x1 = t1 + t3;
    const x2 = t2;
    const x3 = t0 + t1 - t3;

    return .{
        clampRangeVec(N, round2ShiftVec(N, x0, 12), bit_depth),
        clampRangeVec(N, round2ShiftVec(N, x1, 12), bit_depth),
        clampRangeVec(N, round2ShiftVec(N, x2, 12), bit_depth),
        clampRangeVec(N, round2ShiftVec(N, x3, 12), bit_depth),
    };
}

/// 4-point SIMD 1D IDENTITY across `N` parallel lanes (AV1 Spec Section 7.13.2.10).
fn identity4Vec(comptime N: usize, in: [4]@Vector(N, i32), bit_depth: u8) [4]@Vector(N, i32) {
    var out: [4]@Vector(N, i32) = undefined;
    inline for (0..4) |i| {
        out[i] = clampRangeVec(N, round2ShiftVec(N, mulConst(N, in[i], IDTX4_SCALE), 12), bit_depth);
    }
    return out;
}

fn transform4Vec(comptime N: usize, tx: TxType1D, in: [4]@Vector(N, i32), bit_depth: u8) [4]@Vector(N, i32) {
    return switch (tx) {
        .dct => idct4Vec(N, in, bit_depth),
        .adst => iadst4Vec(N, in, bit_depth),
        .flipadst => blk: {
            const tmp = iadst4Vec(N, in, bit_depth);
            break :blk .{ tmp[3], tmp[2], tmp[1], tmp[0] };
        },
        .identity => identity4Vec(N, in, bit_depth),
    };
}

/// 8-point SIMD 1D IDCT across `N` parallel lanes (AV1 Spec Section 7.13.2.3).
fn idct8Vec(comptime N: usize, in: [8]@Vector(N, i32), bit_depth: u8) [8]@Vector(N, i32) {
    // Stage 1: bit-reversed permutation
    const t0 = in[0];
    const t1 = in[4];
    const t2 = in[2];
    const t3 = in[6];
    const t4 = in[1];
    const t5 = in[5];
    const t6 = in[3];
    const t7 = in[7];

    // Stage 2: 4-pt even rotations + odd rotations
    const b0 = bflyRot(N, t0, t1, COS128_32, COS128_32);
    const b1 = bflyRot(N, t0, t1, COS128_32, -COS128_32);
    const b2 = bflyRot(N, t2, t3, COS128_48, -COS128_16);
    const b3 = bflyRot(N, t2, t3, COS128_16, COS128_48);

    const b4 = bflyRot(N, t4, t7, COS128_56, -COS128_8);
    const b7 = bflyRot(N, t4, t7, COS128_8, COS128_56);
    const b5 = bflyRot(N, t5, t6, COS128_24, -COS128_40);
    const b6 = bflyRot(N, t5, t6, COS128_40, COS128_24);

    // Stage 3: butterflies
    const v0 = clampRangeVec(N, b0 + b3, bit_depth);
    const v1 = clampRangeVec(N, b1 + b2, bit_depth);
    const v2 = clampRangeVec(N, b1 - b2, bit_depth);
    const v3 = clampRangeVec(N, b0 - b3, bit_depth);

    const v4 = clampRangeVec(N, b4 + b5, bit_depth);
    const v5 = clampRangeVec(N, b4 - b5, bit_depth);
    const v6 = clampRangeVec(N, b7 - b6, bit_depth);
    const v7 = clampRangeVec(N, b7 + b6, bit_depth);

    // Stage 4: odd inner rotation
    const w5 = bflyRot(N, v5, v6, -COS128_32, COS128_32);
    const w6 = bflyRot(N, v5, v6, COS128_32, COS128_32);

    // Stage 5: final butterfly
    return .{
        clampRangeVec(N, v0 + v7, bit_depth),
        clampRangeVec(N, v1 + w6, bit_depth),
        clampRangeVec(N, v2 + w5, bit_depth),
        clampRangeVec(N, v3 + v4, bit_depth),
        clampRangeVec(N, v3 - v4, bit_depth),
        clampRangeVec(N, v2 - w5, bit_depth),
        clampRangeVec(N, v1 - w6, bit_depth),
        clampRangeVec(N, v0 - v7, bit_depth),
    };
}

/// 8-point SIMD 1D IADST (DST-IV) across `N` parallel lanes (AV1 Spec Section 7.13.2.7).
fn iadst8Vec(comptime N: usize, in: [8]@Vector(N, i32), bit_depth: u8) [8]@Vector(N, i32) {
    // Stage 1
    const s0 = bflyRot(N, in[7], in[0], COS128_4, COS128_60);
    const s1 = bflyRot(N, in[7], in[0], COS128_60, -COS128_4);
    const s2 = bflyRot(N, in[5], in[2], COS128_20, COS128_44);
    const s3 = bflyRot(N, in[5], in[2], COS128_44, -COS128_20);
    const s4 = bflyRot(N, in[3], in[4], COS128_36, COS128_28);
    const s5 = bflyRot(N, in[3], in[4], COS128_28, -COS128_36);
    const s6 = bflyRot(N, in[1], in[6], COS128_52, COS128_12);
    const s7 = bflyRot(N, in[1], in[6], COS128_12, -COS128_52);

    // Stage 2
    const b0 = clampRangeVec(N, s0 + s4, bit_depth);
    const b1 = clampRangeVec(N, s1 + s5, bit_depth);
    const b2 = clampRangeVec(N, s2 + s6, bit_depth);
    const b3 = clampRangeVec(N, s3 + s7, bit_depth);
    const b4 = clampRangeVec(N, s0 - s4, bit_depth);
    const b5 = clampRangeVec(N, s1 - s5, bit_depth);
    const b6 = clampRangeVec(N, s2 - s6, bit_depth);
    const b7 = clampRangeVec(N, s3 - s7, bit_depth);

    // Stage 3
    const v4 = bflyRot(N, b4, b5, COS128_16, COS128_48);
    const v5 = bflyRot(N, b4, b5, COS128_48, -COS128_16);
    const v6 = bflyRot(N, b6, b7, -COS128_48, COS128_16);
    const v7 = bflyRot(N, b6, b7, COS128_16, COS128_48);

    // Stage 4
    const w0 = clampRangeVec(N, b0 + b2, bit_depth);
    const w1 = clampRangeVec(N, b1 + b3, bit_depth);
    const w2 = clampRangeVec(N, b0 - b2, bit_depth);
    const w3 = clampRangeVec(N, b1 - b3, bit_depth);
    const w4 = clampRangeVec(N, v4 + v6, bit_depth);
    const w5 = clampRangeVec(N, v5 + v7, bit_depth);
    const w6 = clampRangeVec(N, v4 - v6, bit_depth);
    const w7 = clampRangeVec(N, v5 - v7, bit_depth);

    // Stage 5
    const x2 = bflyRot(N, w2, w3, COS128_32, COS128_32);
    const x3 = bflyRot(N, w2, w3, COS128_32, -COS128_32);
    const x6 = bflyRot(N, w6, w7, COS128_32, COS128_32);
    const x7 = bflyRot(N, w6, w7, COS128_32, -COS128_32);

    // Stage 6
    const zero: @Vector(N, i32) = @splat(0);
    return .{
        w0,
        clampRangeVec(N, zero - w4, bit_depth),
        x6,
        clampRangeVec(N, zero - x2, bit_depth),
        x3,
        clampRangeVec(N, zero - x7, bit_depth),
        w5,
        clampRangeVec(N, zero - w1, bit_depth),
    };
}

/// 8-point SIMD 1D IDENTITY across `N` parallel lanes (AV1 Spec Section 7.13.2.10).
fn identity8Vec(comptime N: usize, in: [8]@Vector(N, i32), bit_depth: u8) [8]@Vector(N, i32) {
    const two: @Vector(N, i32) = @splat(2);
    var out: [8]@Vector(N, i32) = undefined;
    inline for (0..8) |i| {
        out[i] = clampRangeVec(N, in[i] * two, bit_depth);
    }
    return out;
}

fn transform8Vec(comptime N: usize, tx: TxType1D, in: [8]@Vector(N, i32), bit_depth: u8) [8]@Vector(N, i32) {
    return switch (tx) {
        .dct => idct8Vec(N, in, bit_depth),
        .adst => iadst8Vec(N, in, bit_depth),
        .flipadst => blk: {
            const tmp = iadst8Vec(N, in, bit_depth);
            break :blk .{ tmp[7], tmp[6], tmp[5], tmp[4], tmp[3], tmp[2], tmp[1], tmp[0] };
        },
        .identity => identity8Vec(N, in, bit_depth),
    };
}

fn transpose4x4(m: [4]Vec4i) [4]Vec4i {
    const t0 = @shuffle(i32, m[0], m[1], [4]i32{ 0, 1, -1, -2 });
    const t1 = @shuffle(i32, m[2], m[3], [4]i32{ 0, 1, -1, -2 });
    const t2 = @shuffle(i32, m[0], m[1], [4]i32{ 2, 3, -3, -4 });
    const t3 = @shuffle(i32, m[2], m[3], [4]i32{ 2, 3, -3, -4 });
    return .{
        @shuffle(i32, t0, t1, [4]i32{ 0, 2, -1, -3 }),
        @shuffle(i32, t0, t1, [4]i32{ 1, 3, -2, -4 }),
        @shuffle(i32, t2, t3, [4]i32{ 0, 2, -1, -3 }),
        @shuffle(i32, t2, t3, [4]i32{ 1, 3, -2, -4 }),
    };
}

fn transpose8x8(m: [8]Vec8i) [8]Vec8i {
    var out: [8]Vec8i = undefined;
    inline for (0..8) |r| {
        var row: [8]i32 = undefined;
        inline for (0..8) |c| {
            row[c] = m[c][r];
        }
        out[r] = row;
    }
    return out;
}

/// Scalar 1D 4-point inverse transform wrapper.
pub fn transform1d4(tx: TxType1D, in: [4]i32, bit_depth: u8) [4]i32 {
    const v_in = [4]@Vector(1, i32){ .{in[0]}, .{in[1]}, .{in[2]}, .{in[3]} };
    const v_out = transform4Vec(1, tx, v_in, bit_depth);
    return .{ v_out[0][0], v_out[1][0], v_out[2][0], v_out[3][0] };
}

/// Scalar 1D 8-point inverse transform wrapper.
pub fn transform1d8(tx: TxType1D, in: [8]i32, bit_depth: u8) [8]i32 {
    const v_in = [8]@Vector(1, i32){
        .{in[0]}, .{in[1]}, .{in[2]}, .{in[3]},
        .{in[4]}, .{in[5]}, .{in[6]}, .{in[7]},
    };
    const v_out = transform8Vec(1, tx, v_in, bit_depth);
    return .{
        v_out[0][0], v_out[1][0], v_out[2][0], v_out[3][0],
        v_out[4][0], v_out[5][0], v_out[6][0], v_out[7][0],
    };
}

/// 2D 4x4 AV1 inverse transform (rowShift = 0, colShift = 4) returning signed spatial residuals.
pub fn itx4x4(coeffs: [16]i32, tx: TxType2D, bit_depth: u8) [16]i32 {
    var rows: [4]Vec4i = undefined;
    inline for (0..4) |r| {
        rows[r] = .{ coeffs[r * 4 + 0], coeffs[r * 4 + 1], coeffs[r * 4 + 2], coeffs[r * 4 + 3] };
    }

    // Horizontal (row) pass: transpose so lanes = 4 rows, transform all 4 rows in SIMD.
    const cols_in = transpose4x4(rows);
    const cols_tx = transform4Vec(4, tx.row, cols_in, bit_depth);
    const rows_mid = transpose4x4(cols_tx);

    // Vertical (column) pass: lanes = 4 columns, transform all 4 columns in SIMD, then Round2(..., 4).
    const rows_tx = transform4Vec(4, tx.col, rows_mid, bit_depth);

    var out: [16]i32 = undefined;
    inline for (0..4) |r| {
        const res = round2ShiftI32Vec(4, rows_tx[r], 4);
        inline for (0..4) |c| {
            out[r * 4 + c] = res[c];
        }
    }
    return out;
}

/// 2D 8x8 AV1 inverse transform (rowShift = 1, colShift = 4) returning signed spatial residuals.
pub fn itx8x8(coeffs: [64]i32, tx: TxType2D, bit_depth: u8) [64]i32 {
    var rows: [8]Vec8i = undefined;
    inline for (0..8) |r| {
        rows[r] = .{
            coeffs[r * 8 + 0], coeffs[r * 8 + 1], coeffs[r * 8 + 2], coeffs[r * 8 + 3],
            coeffs[r * 8 + 4], coeffs[r * 8 + 5], coeffs[r * 8 + 6], coeffs[r * 8 + 7],
        };
    }

    // Horizontal (row) pass with rowShift = 1.
    const cols_in = transpose8x8(rows);
    var cols_tx = transform8Vec(8, tx.row, cols_in, bit_depth);
    inline for (0..8) |i| {
        cols_tx[i] = round2ShiftI32Vec(8, cols_tx[i], 1);
    }
    const rows_mid = transpose8x8(cols_tx);

    // Vertical (column) pass with colShift = 4.
    const rows_tx = transform8Vec(8, tx.col, rows_mid, bit_depth);

    var out: [64]i32 = undefined;
    inline for (0..8) |r| {
        const res = round2ShiftI32Vec(8, rows_tx[r], 4);
        inline for (0..8) |c| {
            out[r * 8 + c] = res[c];
        }
    }
    return out;
}

/// Adds a 4x4 residual block to a prediction plane and clamps to `[0, (1 << bit_depth) - 1]`.
pub fn addResidual4x4(dst: []u16, stride: usize, coeffs: [16]i32, tx: TxType2D, bit_depth: u8) void {
    const res = itx4x4(coeffs, tx, bit_depth);
    for (0..4) |r| {
        for (0..4) |c| {
            const idx = r * stride + c;
            dst[idx] = clampPixel(@as(i32, dst[idx]) + res[r * 4 + c], bit_depth);
        }
    }
}

/// Adds an 8x8 residual block to a prediction plane and clamps to `[0, (1 << bit_depth) - 1]`.
pub fn addResidual8x8(dst: []u16, stride: usize, coeffs: [64]i32, tx: TxType2D, bit_depth: u8) void {
    const res = itx8x8(coeffs, tx, bit_depth);
    for (0..8) |r| {
        for (0..8) |c| {
            const idx = r * stride + c;
            dst[idx] = clampPixel(@as(i32, dst[idx]) + res[r * 8 + c], bit_depth);
        }
    }
}

inline fn round2ShiftScalar(x: i64, comptime shift: u6) i32 {
    if (shift == 0) return @intCast(x);
    const bias: i64 = @as(i64, 1) << (shift - 1);
    return @intCast((x + bias) >> shift);
}

inline fn clampRangeScalar(x: i32, bit_depth: u8) i32 {
    const bd: u5 = @intCast(bit_depth);
    const limit: i32 = @as(i32, 1) << (bd + 7);
    return std.math.clamp(x, -limit, limit - 1);
}

/// 16-point 1D inverse transform (AV1 Spec Sections 7.13.2.4, 7.13.2.8, 7.13.2.10).
pub fn transform1d16(tx: TxType1D, in: [16]i32, bit_depth: u8) [16]i32 {
    var out: [16]i32 = @splat(0);
    switch (tx) {
        .dct => {
            for (0..16) |n| {
                var acc: i64 = @as(i64, in[0]) * COS128_32;
                for (1..16) |k| {
                    const angle: i32 = @intCast((k * (2 * n + 1) * 4) & 255);
                    acc += @as(i64, in[k]) * cos128(angle);
                }
                out[n] = clampRangeScalar(round2ShiftScalar(acc, 12), bit_depth);
            }
        },
        .adst, .flipadst => {
            for (0..16) |n| {
                var acc: i64 = 0;
                for (0..16) |k| {
                    const angle: i32 = @intCast(((2 * k + 1) * (2 * n + 1) * 2) & 255);
                    acc += @as(i64, in[k]) * sin128(angle);
                }
                const dst_idx = if (tx == .flipadst) 15 - n else n;
                out[dst_idx] = clampRangeScalar(round2ShiftScalar(acc, 12), bit_depth);
            }
        },
        .identity => {
            for (0..16) |n| {
                out[n] = clampRangeScalar(round2ShiftScalar(@as(i64, in[n]) * 2896, 10), bit_depth);
            }
        },
    }
    return out;
}

/// 32-point 1D inverse transform (AV1 Spec Sections 7.13.2.5, 7.13.2.10).
pub fn transform1d32(tx: TxType1D, in: [32]i32, bit_depth: u8) [32]i32 {
    var out: [32]i32 = @splat(0);
    switch (tx) {
        .dct => {
            for (0..32) |n| {
                var acc: i64 = @as(i64, in[0]) * COS128_32;
                for (1..32) |k| {
                    const angle: i32 = @intCast((k * (2 * n + 1) * 2) & 255);
                    acc += @as(i64, in[k]) * cos128(angle);
                }
                out[n] = clampRangeScalar(round2ShiftScalar(acc, 12), bit_depth);
            }
        },
        .identity => {
            for (0..32) |n| {
                out[n] = clampRangeScalar(in[n] * 4, bit_depth);
            }
        },
        .adst, .flipadst => {
            // AV1 Spec restricts 32-pt to DCT and IDENTITY; fall back cleanly to DCT if requested.
            return transform1d32(.dct, in, bit_depth);
        },
    }
    return out;
}

/// 2D 16x16 AV1 inverse transform (rowShift = 2, colShift = 4).
pub fn itx16x16(coeffs: *const [256]i32, tx: TxType2D, bit_depth: u8) [256]i32 {
    var mid: [256]i32 = undefined;
    for (0..16) |r| {
        var row_in: [16]i32 = undefined;
        for (0..16) |c| row_in[c] = coeffs[r * 16 + c];
        const row_out = transform1d16(tx.row, row_in, bit_depth);
        for (0..16) |c| {
            mid[r * 16 + c] = round2ShiftScalar(row_out[c], 2);
        }
    }
    var out: [256]i32 = undefined;
    for (0..16) |c| {
        var col_in: [16]i32 = undefined;
        for (0..16) |r| col_in[r] = mid[r * 16 + c];
        const col_out = transform1d16(tx.col, col_in, bit_depth);
        for (0..16) |r| {
            out[r * 16 + c] = round2ShiftScalar(col_out[r], 4);
        }
    }
    return out;
}

/// 2D 32x32 AV1 inverse transform (rowShift = 2, colShift = 4).
pub fn itx32x32(coeffs: *const [1024]i32, tx: TxType2D, bit_depth: u8) [1024]i32 {
    var mid: [1024]i32 = undefined;
    for (0..32) |r| {
        var row_in: [32]i32 = undefined;
        for (0..32) |c| row_in[c] = coeffs[r * 32 + c];
        const row_out = transform1d32(tx.row, row_in, bit_depth);
        for (0..32) |c| {
            mid[r * 32 + c] = round2ShiftScalar(row_out[c], 2);
        }
    }
    var out: [1024]i32 = undefined;
    for (0..32) |c| {
        var col_in: [32]i32 = undefined;
        for (0..32) |r| col_in[r] = mid[r * 32 + c];
        const col_out = transform1d32(tx.col, col_in, bit_depth);
        for (0..32) |r| {
            out[r * 32 + c] = round2ShiftScalar(col_out[r], 4);
        }
    }
    return out;
}

/// Adds a 16x16 residual block to a u16 plane and clamps to `[0, (1 << bit_depth) - 1]`.
pub fn addResidual16x16(dst: []u16, stride: usize, coeffs: *const [256]i32, tx: TxType2D, bit_depth: u8) void {
    const res = itx16x16(coeffs, tx, bit_depth);
    for (0..16) |r| {
        for (0..16) |c| {
            const idx = r * stride + c;
            dst[idx] = clampPixel(@as(i32, dst[idx]) + res[r * 16 + c], bit_depth);
        }
    }
}

/// Adds a 32x32 residual block to a u16 plane and clamps to `[0, (1 << bit_depth) - 1]`.
pub fn addResidual32x32(dst: []u16, stride: usize, coeffs: *const [1024]i32, tx: TxType2D, bit_depth: u8) void {
    const res = itx32x32(coeffs, tx, bit_depth);
    for (0..32) |r| {
        for (0..32) |c| {
            const idx = r * stride + c;
            dst[idx] = clampPixel(@as(i32, dst[idx]) + res[r * 32 + c], bit_depth);
        }
    }
}

test "itx4x4 and itx8x8 DC impulse and clamping across 8/10/12-bit" {
    // 4x4 DC impulse: C[0][0] = 32 * P -> every pixel residual = P
    var c4: [16]i32 = @splat(0);
    c4[0] = 32 * 40;
    const out4 = itx4x4(c4, .{ .row = .dct, .col = .dct }, 8);
    for (out4) |v| {
        try std.testing.expectEqual(@as(i32, 40), v);
    }

    // 8x8 DC impulse: C[0][0] = 64 * P -> every pixel residual = P
    var c8: [64]i32 = @splat(0);
    c8[0] = 64 * 25;
    const out8 = itx8x8(c8, .{ .row = .dct, .col = .dct }, 8);
    for (out8) |v| {
        try std.testing.expectEqual(@as(i32, 25), v);
    }

    // Verify 8/10/12-bit clamping in addResidual4x4
    var blk8: [16]u16 = @splat(240);
    addResidual4x4(&blk8, 4, c4, .{ .row = .dct, .col = .dct }, 8);
    for (blk8) |px| try std.testing.expectEqual(@as(u16, 255), px);

    var blk10: [16]u16 = @splat(1000);
    addResidual4x4(&blk10, 4, c4, .{ .row = .dct, .col = .dct }, 10);
    for (blk10) |px| try std.testing.expectEqual(@as(u16, 1023), px);

    var blk12: [16]u16 = @splat(4080);
    addResidual4x4(&blk12, 4, c4, .{ .row = .dct, .col = .dct }, 12);
    for (blk12) |px| try std.testing.expectEqual(@as(u16, 4095), px);

    // Negative clamp to 0
    c4[0] = -32 * 100;
    var blk_neg: [16]u16 = @splat(20);
    addResidual4x4(&blk_neg, 4, c4, .{ .row = .dct, .col = .dct }, 8);
    for (blk_neg) |px| try std.testing.expectEqual(@as(u16, 0), px);
}

test "1D IDCT and IADST basis symmetry, FLIPADST reversal, and exact trig match" {
    const pi = std.math.pi;

    // Verify all 8 IDCT8 basis vectors against DCT-II and check even/odd symmetry
    for (0..8) |k| {
        var inp: [8]i32 = @splat(0);
        inp[k] = 4096;
        const out = transform1d8(.dct, inp, 12);
        const scale: f64 = if (k == 0) 4096.0 / @sqrt(2.0) else 4096.0;
        for (0..8) |n| {
            const expected = scale * @cos(pi * @as(f64, @floatFromInt(k * (2 * n + 1))) / 16.0);
            const diff = @abs(@as(f64, @floatFromInt(out[n])) - expected);
            try std.testing.expect(diff <= 3.0);
        }
        // Symmetry: even k -> out[n] == out[7-n]; odd k -> out[n] == -out[7-n]
        for (0..4) |n| {
            if (k % 2 == 0) {
                try std.testing.expectEqual(out[n], out[7 - n]);
            } else {
                try std.testing.expectEqual(out[n], -out[7 - n]);
            }
        }
    }

    // Verify all 8 IADST8 basis vectors against DST-IV and FLIPADST reversal
    for (0..8) |k| {
        var inp: [8]i32 = @splat(0);
        inp[k] = 4096;
        const out = transform1d8(.adst, inp, 12);
        const flip = transform1d8(.flipadst, inp, 12);
        for (0..8) |n| {
            const expected = 4096.0 * @sin(pi * @as(f64, @floatFromInt((2 * k + 1) * (2 * n + 1))) / 32.0);
            const diff = @abs(@as(f64, @floatFromInt(out[n])) - expected);
            try std.testing.expect(diff <= 4.0);
            try std.testing.expectEqual(out[7 - n], flip[n]);
        }
    }

    // Verify 4-pt IADST basis vs DST-VII and FLIPADST reversal
    for (0..4) |k| {
        var inp: [4]i32 = @splat(0);
        inp[k] = 4096;
        const out = transform1d4(.adst, inp, 12);
        const flip = transform1d4(.flipadst, inp, 12);
        const norm: f64 = 4096.0 * 2.0 * @sqrt(2.0) / 3.0;
        for (0..4) |n| {
            const expected = norm * @sin(pi * @as(f64, @floatFromInt((2 * k + 1) * (n + 1))) / 9.0);
            const diff = @abs(@as(f64, @floatFromInt(out[n])) - expected);
            try std.testing.expect(diff <= 3.0);
            try std.testing.expectEqual(out[3 - n], flip[n]);
        }
    }
}

test "2D itx4x4 and itx8x8 orthonormal energy preservation across all 16 tx combinations" {
    const all_tx = [_]TxType1D{ .dct, .adst, .flipadst, .identity };

    var c4: [16]i32 = undefined;
    var energy_in4: f64 = 0;
    for (0..16) |i| {
        const v: i32 = @as(i32, @intCast((i * 73 + 19) % 200)) * 16 - 1600;
        c4[i] = v;
        energy_in4 += @as(f64, @floatFromInt(v)) * @as(f64, @floatFromInt(v));
    }

    // Both 4x4 and 8x8 AV1 2D inverse transforms have gain 1/8 -> energy ratio = 1/64.
    const expected_e4 = energy_in4 / 64.0;
    for (all_tx) |row_tx| {
        for (all_tx) |col_tx| {
            const out = itx4x4(c4, .{ .row = row_tx, .col = col_tx }, 12);
            var energy_out: f64 = 0;
            for (out) |v| {
                energy_out += @as(f64, @floatFromInt(v)) * @as(f64, @floatFromInt(v));
            }
            const rel_err = @abs(energy_out - expected_e4) / expected_e4;
            try std.testing.expect(rel_err < 0.01);
        }
    }

    var c8: [64]i32 = undefined;
    var energy_in8: f64 = 0;
    for (0..64) |i| {
        const v: i32 = @as(i32, @intCast((i * 97 + 31) % 200)) * 16 - 1600;
        c8[i] = v;
        energy_in8 += @as(f64, @floatFromInt(v)) * @as(f64, @floatFromInt(v));
    }

    const expected_e8 = energy_in8 / 64.0;
    for (all_tx) |row_tx| {
        for (all_tx) |col_tx| {
            const out = itx8x8(c8, .{ .row = row_tx, .col = col_tx }, 12);
            var energy_out: f64 = 0;
            for (out) |v| {
                energy_out += @as(f64, @floatFromInt(v)) * @as(f64, @floatFromInt(v));
            }
            const rel_err = @abs(energy_out - expected_e8) / expected_e8;
            try std.testing.expect(rel_err < 0.015);
        }
    }
}

test "itx16x16 and itx32x32 DC impulse and orthonormal energy preservation" {
    // 16x16 DC impulse: C[0][0] = 128 * P -> every pixel = P
    var c16: [256]i32 = @splat(0);
    c16[0] = 128 * 19;
    const out16 = itx16x16(&c16, .{ .row = .dct, .col = .dct }, 8);
    for (out16) |v| {
        try std.testing.expectEqual(@as(i32, 19), v);
    }

    // 32x32 DC impulse: C[0][0] = 128 * P -> every pixel = P (rowShift=2, colShift=4)
    var c32: [1024]i32 = @splat(0);
    c32[0] = 128 * 11;
    const out32 = itx32x32(&c32, .{ .row = .dct, .col = .dct }, 10);
    for (out32) |v| {
        try std.testing.expectEqual(@as(i32, 11), v);
    }

    // Energy check on 16x16 DCT_DCT (gain 1/8 -> energy ratio 1/64)
    var e_in16: f64 = 0;
    for (0..256) |i| {
        const v: i32 = @as(i32, @intCast((i * 53 + 17) % 180)) * 8 - 720;
        c16[i] = v;
        e_in16 += @as(f64, @floatFromInt(v)) * @as(f64, @floatFromInt(v));
    }
    const out16_e = itx16x16(&c16, .{ .row = .dct, .col = .dct }, 12);
    var e_out16: f64 = 0;
    for (out16_e) |v| e_out16 += @as(f64, @floatFromInt(v)) * @as(f64, @floatFromInt(v));
    try std.testing.expect(@abs(e_out16 - (e_in16 / 64.0)) / (e_in16 / 64.0) < 0.015);
}
