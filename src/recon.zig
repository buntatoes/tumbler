// SPDX-License-Identifier: BlueOak-1.0.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: AV1 Intra Prediction, Dequantization, and Pixel Plane Reconstruction (AV1 Spec Sections 7.11 & 7.12).

const std = @import("std");
const frame = @import("frame.zig");
const itx = @import("itx.zig");

pub const IntraMode = enum(u4) {
    dc = 0,
    v = 1,
    h = 2,
    d45 = 3,
    d135 = 4,
    d113 = 5,
    d157 = 6,
    d203 = 7,
    d67 = 8,
    smooth = 9,
    smooth_v = 10,
    smooth_h = 11,
    paeth = 12,
    uv_cfl = 13,

    pub fn isDirectional(self: IntraMode) bool {
        return switch (self) {
            .v, .h, .d45, .d135, .d113, .d157, .d203, .d67 => true,
            else => false,
        };
    }

    pub fn nominalAngle(self: IntraMode) i32 {
        return switch (self) {
            .v => 90,
            .h => 180,
            .d45 => 45,
            .d135 => 135,
            .d113 => 113,
            .d157 => 157,
            .d203 => 203,
            .d67 => 67,
            else => 0,
        };
    }
};

// AV1 Spec Section 7.11.2.4 smooth predictor weights.
const SM_WEIGHTS_4 = [4]u16{ 255, 149, 85, 64 };
const SM_WEIGHTS_8 = [8]u16{ 255, 197, 146, 105, 73, 50, 37, 32 };
const SM_WEIGHTS_16 = [16]u16{ 255, 225, 196, 170, 145, 123, 102, 84, 68, 54, 43, 33, 26, 20, 17, 16 };
const SM_WEIGHTS_32 = [32]u16{
    255, 240, 225, 210, 196, 182, 169, 157, 145, 133, 122, 111, 101, 92, 83, 74,
    66,  59,  52,  45,  39,  34,  29,  25,  21,  17,  14,  12,  10,  9,  8,  8,
};
const SM_WEIGHTS_64 = [64]u16{
    255, 248, 240, 233, 225, 218, 210, 203, 196, 189, 182, 176, 169, 163, 156, 150,
    144, 138, 133, 127, 121, 116, 111, 106, 101, 96,  91,  86,  82,  77,  73,  69,
    65,  61,  57,  54,  50,  47,  44,  41,  38,  35,  32,  29,  27,  25,  22,  20,
    18,  16,  15,  13,  12,  10,  9,   8,   7,   6,   6,   5,   5,   4,   4,   4,
};

fn smoothWeights(len: usize) []const u16 {
    return switch (len) {
        4 => &SM_WEIGHTS_4,
        8 => &SM_WEIGHTS_8,
        16 => &SM_WEIGHTS_16,
        32 => &SM_WEIGHTS_32,
        64 => &SM_WEIGHTS_64,
        else => &SM_WEIGHTS_4,
    };
}

/// AV1 Spec Section 7.11.2.4 directional intra derivative lookup (`angle` in `1..89`).
pub fn drIntraDerivative(angle: i32) i32 {
    return switch (angle) {
        3 => 1023,
        6 => 547,
        9 => 372,
        14 => 273,
        17 => 215,
        20 => 178,
        23 => 151,
        26 => 132,
        29 => 116,
        32 => 102,
        36 => 90,
        39 => 80,
        42 => 71,
        45 => 64,
        48 => 57,
        51 => 51,
        54 => 45,
        58 => 40,
        61 => 35,
        64 => 31,
        67 => 27,
        70 => 23,
        73 => 19,
        76 => 15,
        81 => 11,
        84 => 7,
        87 => 3,
        else => blk: {
            const clamped = std.math.clamp(angle, 1, 89);
            const rad = @as(f64, @floatFromInt(clamped)) * (std.math.pi / 180.0);
            const v: i32 = @intFromFloat(@round(64.0 / @tan(rad)));
            break :blk std.math.clamp(v, 1, 1023);
        },
    };
}

pub const MAX_EDGE_LEN: usize = 128;

pub const IntraNeighbors = struct {
    above: [MAX_EDGE_LEN]u16 = @splat(0),
    left: [MAX_EDGE_LEN]u16 = @splat(0),
    top_left: u16 = 0,
    have_above: bool = false,
    have_left: bool = false,
};

/// Prepares `above[0..bw+bh]`, `left[0..bh+bw]`, and `top_left` per AV1 Spec Section 7.11.2.1.
pub fn prepareNeighbors(
    above_raw: []const u16,
    left_raw: []const u16,
    top_left_raw: ?u16,
    have_above: bool,
    have_left: bool,
    bw: usize,
    bh: usize,
    bit_depth: u8,
) IntraNeighbors {
    var nb = IntraNeighbors{
        .have_above = have_above,
        .have_left = have_left,
    };
    const base: u16 = @as(u16, 1) << @intCast(bit_depth - 1);
    const edge_w = @min(bw + bh, MAX_EDGE_LEN);
    const edge_h = @min(bh + bw, MAX_EDGE_LEN);

    if (!have_above and !have_left) {
        @memset(nb.above[0..edge_w], base - 1);
        @memset(nb.left[0..edge_h], base + 1);
        nb.top_left = base;
        return nb;
    }

    if (have_above) {
        const copy_n = @min(above_raw.len, edge_w);
        if (copy_n > 0) {
            @memcpy(nb.above[0..copy_n], above_raw[0..copy_n]);
            const pad_val = above_raw[copy_n - 1];
            if (copy_n < edge_w) @memset(nb.above[copy_n..edge_w], pad_val);
        } else {
            @memset(nb.above[0..edge_w], base - 1);
        }
    }

    if (have_left) {
        const copy_n = @min(left_raw.len, edge_h);
        if (copy_n > 0) {
            @memcpy(nb.left[0..copy_n], left_raw[0..copy_n]);
            const pad_val = left_raw[copy_n - 1];
            if (copy_n < edge_h) @memset(nb.left[copy_n..edge_h], pad_val);
        } else {
            @memset(nb.left[0..edge_h], base + 1);
        }
    }

    if (have_above and !have_left) {
        @memset(nb.left[0..edge_h], nb.above[0]);
        nb.top_left = nb.above[0];
    } else if (!have_above and have_left) {
        @memset(nb.above[0..edge_w], nb.left[0]);
        nb.top_left = nb.left[0];
    } else {
        nb.top_left = top_left_raw orelse nb.above[0];
    }

    return nb;
}

/// Predicts a `bw x bh` intra block into `dst` (row-major `u16` samples, stride in samples).
pub fn predictIntraBlock(
    dst: []u16,
    stride: usize,
    bw: usize,
    bh: usize,
    mode: IntraMode,
    angle_delta: i8,
    nb: *const IntraNeighbors,
    bit_depth: u8,
) void {
    const max_sample: u16 = @intCast((@as(u32, 1) << @intCast(bit_depth)) - 1);
    const base_mid: u16 = @as(u16, 1) << @intCast(bit_depth - 1);

    switch (mode) {
        .dc, .uv_cfl => {
            var val: u16 = base_mid;
            if (nb.have_above and nb.have_left) {
                var sum: u32 = 0;
                for (0..bw) |c| sum += nb.above[c];
                for (0..bh) |r| sum += nb.left[r];
                const denom: u32 = @intCast(bw + bh);
                val = @intCast((sum + (denom >> 1)) / denom);
            } else if (nb.have_above) {
                var sum: u32 = 0;
                for (0..bw) |c| sum += nb.above[c];
                const denom: u32 = @intCast(bw);
                val = @intCast((sum + (denom >> 1)) / denom);
            } else if (nb.have_left) {
                var sum: u32 = 0;
                for (0..bh) |r| sum += nb.left[r];
                const denom: u32 = @intCast(bh);
                val = @intCast((sum + (denom >> 1)) / denom);
            }
            for (0..bh) |r| {
                @memset(dst[r * stride .. r * stride + bw], val);
            }
        },
        .v, .h, .d45, .d135, .d113, .d157, .d203, .d67 => {
            const p_angle = mode.nominalAngle() + @as(i32, angle_delta) * 3;
            predictDirectional(dst, stride, bw, bh, p_angle, nb, max_sample);
        },
        .paeth => {
            const tl: i32 = nb.top_left;
            for (0..bh) |r| {
                const l: i32 = nb.left[r];
                const row = dst[r * stride .. r * stride + bw];
                for (0..bw) |c| {
                    const a: i32 = nb.above[c];
                    const base = a + l - tl;
                    const p_left = @abs(base - l);
                    const p_top = @abs(base - a);
                    const p_tl = @abs(base - tl);
                    if (p_left <= p_top and p_left <= p_tl) {
                        row[c] = @intCast(l);
                    } else if (p_top <= p_tl) {
                        row[c] = @intCast(a);
                    } else {
                        row[c] = @intCast(tl);
                    }
                }
            }
        },
        .smooth => {
            const sm_w = smoothWeights(bw);
            const sm_h = smoothWeights(bh);
            const below_pred: u32 = nb.left[bh - 1];
            const right_pred: u32 = nb.above[bw - 1];
            for (0..bh) |r| {
                const wy: u32 = sm_h[r];
                const row = dst[r * stride .. r * stride + bw];
                for (0..bw) |c| {
                    const wx: u32 = sm_w[c];
                    const v_term = wy * nb.above[c] + (256 - wy) * below_pred;
                    const h_term = wx * nb.left[r] + (256 - wx) * right_pred;
                    row[c] = @intCast((v_term + h_term + 256) >> 9);
                }
            }
        },
        .smooth_v => {
            const sm_h = smoothWeights(bh);
            const below_pred: u32 = nb.left[bh - 1];
            for (0..bh) |r| {
                const wy: u32 = sm_h[r];
                const row = dst[r * stride .. r * stride + bw];
                for (0..bw) |c| {
                    row[c] = @intCast((wy * nb.above[c] + (256 - wy) * below_pred + 128) >> 8);
                }
            }
        },
        .smooth_h => {
            const sm_w = smoothWeights(bw);
            const right_pred: u32 = nb.above[bw - 1];
            for (0..bh) |r| {
                const l: u32 = nb.left[r];
                const row = dst[r * stride .. r * stride + bw];
                for (0..bw) |c| {
                    const wx: u32 = sm_w[c];
                    row[c] = @intCast((wx * l + (256 - wx) * right_pred + 128) >> 8);
                }
            }
        },
    }
}

fn predictDirectional(
    dst: []u16,
    stride: usize,
    bw: usize,
    bh: usize,
    p_angle: i32,
    nb: *const IntraNeighbors,
    max_sample: u16,
) void {
    if (p_angle == 90) {
        for (0..bh) |r| {
            @memcpy(dst[r * stride .. r * stride + bw], nb.above[0..bw]);
        }
        return;
    }
    if (p_angle == 180) {
        for (0..bh) |r| {
            @memset(dst[r * stride .. r * stride + bw], nb.left[r]);
        }
        return;
    }

    const max_base_x: i32 = @intCast(@min(bw + bh, MAX_EDGE_LEN) - 1);
    const max_base_y: i32 = @intCast(@min(bh + bw, MAX_EDGE_LEN) - 1);

    if (p_angle < 90) {
        // Zone 1: 0 < p_angle < 90
        const dx = drIntraDerivative(p_angle);
        for (0..bh) |r| {
            const row = dst[r * stride .. r * stride + bw];
            for (0..bw) |c| {
                const idx = @as(i32, @intCast(r + 1)) * dx;
                const base = (idx >> 6) + @as(i32, @intCast(c));
                const shift: u32 = @intCast((idx >> 1) & 0x1F);
                if (base < max_base_x) {
                    const b: usize = @intCast(@max(base, 0));
                    const p0: u32 = nb.above[b];
                    const p1: u32 = nb.above[b + 1];
                    const v = (p0 * (32 - shift) + p1 * shift + 16) >> 5;
                    row[c] = @min(@as(u16, @intCast(v)), max_sample);
                } else {
                    row[c] = nb.above[@intCast(max_base_x)];
                }
            }
        }
    } else if (p_angle < 180) {
        // Zone 2: 90 < p_angle < 180
        const dx = drIntraDerivative(180 - p_angle);
        const dy = drIntraDerivative(p_angle - 90);
        for (0..bh) |r| {
            const row = dst[r * stride .. r * stride + bw];
            for (0..bw) |c| {
                const x_off = @as(i32, @intCast(c << 6)) - @as(i32, @intCast(r + 1)) * dx;
                const base_x = x_off >> 6;
                if (base_x >= -1) {
                    const shift: u32 = @intCast((x_off >> 1) & 0x1F);
                    const p0: u32 = if (base_x == -1) nb.top_left else nb.above[@intCast(@min(base_x, max_base_x))];
                    const p1: u32 = nb.above[@intCast(@min(base_x + 1, max_base_x))];
                    const v = (p0 * (32 - shift) + p1 * shift + 16) >> 5;
                    row[c] = @min(@as(u16, @intCast(v)), max_sample);
                } else {
                    const y_off = @as(i32, @intCast(r << 6)) - @as(i32, @intCast(c + 1)) * dy;
                    const base_y = y_off >> 6;
                    const shift: u32 = @intCast((y_off >> 1) & 0x1F);
                    const p0: u32 = if (base_y <= -1) nb.top_left else nb.left[@intCast(@min(base_y, max_base_y))];
                    const p1: u32 = if (base_y + 1 <= -1) nb.top_left else nb.left[@intCast(@min(base_y + 1, max_base_y))];
                    const v = (p0 * (32 - shift) + p1 * shift + 16) >> 5;
                    row[c] = @min(@as(u16, @intCast(v)), max_sample);
                }
            }
        }
    } else {
        // Zone 3: 180 < p_angle < 270
        const dy = drIntraDerivative(p_angle - 180);
        for (0..bh) |r| {
            const row = dst[r * stride .. r * stride + bw];
            for (0..bw) |c| {
                const idx = @as(i32, @intCast(c + 1)) * dy;
                const base = (idx >> 6) + @as(i32, @intCast(r));
                const shift: u32 = @intCast((idx >> 1) & 0x1F);
                if (base < max_base_y) {
                    const b: usize = @intCast(@max(base, 0));
                    const p0: u32 = nb.left[b];
                    const p1: u32 = nb.left[b + 1];
                    const v = (p0 * (32 - shift) + p1 * shift + 16) >> 5;
                    row[c] = @min(@as(u16, @intCast(v)), max_sample);
                } else {
                    row[c] = nb.left[@intCast(max_base_y)];
                }
            }
        }
    }
}

// ============================================================================
// AV1 Spec Section 7.12.2: Dequantization Lookup Tables (8-bit, 10-bit, 12-bit)
// ============================================================================

const DC_QLOOKUP_8 = [256]u16{
    4,   8,   8,   9,   10,  11,  12,  12,  13,  14,  15,  16,  17,  18,  19,  19,
    20,  21,  22,  23,  24,  25,  26,  26,  27,  28,  29,  30,  31,  32,  32,  33,
    34,  35,  36,  37,  38,  38,  39,  40,  41,  42,  43,  43,  44,  45,  46,  47,
    48,  48,  49,  50,  51,  52,  53,  53,  54,  55,  56,  57,  57,  58,  59,  60,
    61,  62,  62,  63,  64,  65,  66,  66,  67,  68,  69,  70,  70,  71,  72,  73,
    74,  74,  75,  76,  77,  78,  78,  79,  80,  81,  81,  82,  83,  84,  85,  85,
    87,  88,  90,  92,  93,  95,  96,  98,  99,  101, 102, 104, 105, 107, 108, 110,
    111, 113, 114, 116, 117, 118, 120, 121, 123, 125, 127, 129, 131, 134, 136, 138,
    140, 142, 144, 146, 148, 150, 152, 154, 156, 158, 161, 164, 166, 169, 172, 174,
    177, 180, 182, 185, 187, 190, 192, 195, 199, 202, 205, 208, 211, 214, 217, 220,
    223, 226, 230, 233, 237, 240, 243, 247, 250, 253, 257, 261, 265, 269, 272, 276,
    280, 284, 288, 292, 296, 300, 304, 309, 313, 317, 322, 326, 330, 335, 340, 344,
    349, 354, 359, 364, 369, 374, 379, 384, 389, 395, 400, 406, 411, 417, 423, 429,
    435, 441, 447, 454, 461, 467, 475, 482, 489, 497, 505, 513, 522, 530, 539, 549,
    559, 569, 579, 590, 602, 614, 626, 640, 654, 668, 684, 700, 717, 736, 755, 775,
    796, 819, 843, 869, 896, 925, 955, 988, 1022, 1058, 1098, 1139, 1184, 1232, 1282, 1336,
};

const AC_QLOOKUP_8 = [256]u16{
    4,   8,   9,   10,  11,  12,  13,  14,  15,  16,  17,  18,  19,  20,  21,  22,
    23,  24,  25,  26,  27,  28,  29,  30,  31,  32,  33,  34,  35,  36,  37,  38,
    39,  40,  41,  42,  43,  44,  45,  46,  47,  48,  49,  50,  51,  52,  53,  54,
    55,  56,  57,  58,  59,  60,  61,  62,  63,  64,  65,  66,  67,  68,  69,  70,
    71,  72,  73,  74,  75,  76,  77,  78,  79,  80,  81,  82,  83,  84,  85,  86,
    87,  88,  89,  90,  91,  92,  93,  94,  95,  96,  97,  98,  99,  100, 101, 102,
    104, 106, 108, 110, 112, 114, 116, 118, 120, 122, 124, 126, 128, 130, 132, 134,
    136, 138, 140, 142, 144, 146, 148, 150, 152, 155, 158, 161, 164, 167, 170, 173,
    176, 179, 182, 185, 188, 191, 194, 197, 200, 203, 207, 211, 215, 219, 223, 227,
    231, 235, 239, 243, 247, 251, 255, 260, 265, 270, 275, 280, 285, 290, 295, 300,
    305, 311, 317, 323, 329, 335, 341, 347, 353, 359, 366, 373, 380, 387, 394, 401,
    408, 416, 424, 432, 440, 448, 456, 465, 474, 483, 492, 501, 510, 520, 530, 540,
    550, 560, 571, 582, 593, 604, 615, 627, 639, 651, 663, 676, 689, 702, 715, 729,
    743, 757, 771, 786, 801, 816, 832, 848, 864, 881, 898, 915, 933, 951, 969, 988,
    1007, 1026, 1046, 1066, 1087, 1108, 1129, 1151, 1173, 1196, 1219, 1243, 1267, 1292, 1317, 1343,
    1369, 1396, 1423, 1451, 1479, 1508, 1537, 1567, 1597, 1628, 1660, 1692, 1725, 1759, 1793, 1828,
};

pub fn getDcQuant(q_idx: u8, bit_depth: u8) u16 {
    const q8: u32 = DC_QLOOKUP_8[q_idx];
    return switch (bit_depth) {
        8 => @intCast(q8),
        10 => @intCast(if (q_idx == 0) 4 else q8 * 4),
        12 => @intCast(if (q_idx == 0) 4 else q8 * 16),
        else => @intCast(q8),
    };
}

pub fn getAcQuant(q_idx: u8, bit_depth: u8) u16 {
    const q8: u32 = AC_QLOOKUP_8[q_idx];
    return switch (bit_depth) {
        8 => @intCast(q8),
        10 => @intCast(if (q_idx == 0) 4 else q8 * 4),
        12 => @intCast(if (q_idx == 0) 4 else q8 * 16),
        else => @intCast(q8),
    };
}

pub fn getPlaneQuant(
    qp: *const frame.QuantizationParams,
    plane: u2,
    is_dc: bool,
    bit_depth: u8,
    seg_delta_q: i16,
) u16 {
    const delta: i32 = switch (plane) {
        0 => if (is_dc) qp.delta_q_y_dc else 0,
        1 => if (is_dc) qp.delta_q_u_dc else qp.delta_q_u_ac,
        else => if (is_dc) qp.delta_q_v_dc else qp.delta_q_v_ac,
    };
    const qindex: u8 = @intCast(std.math.clamp(@as(i32, qp.base_q_idx) + delta + seg_delta_q, 0, 255));
    return if (is_dc) getDcQuant(qindex, bit_depth) else getAcQuant(qindex, bit_depth);
}

/// Dequantizes a quantized transform coefficient level per AV1 Spec Section 7.12.3.
pub fn dequantizeCoeff(level: i32, quant: u16, tx_width: usize, tx_height: usize) i32 {
    if (level == 0) return 0;
    const sign: i32 = if (level < 0) -1 else 1;
    const abs_lvl: i64 = @abs(level);
    var dq: i64 = abs_lvl * @as(i64, quant);
    if (tx_width * tx_height >= 1024) {
        dq >>= 1;
    } else {
        dq = dq >> 0;
    }
    return @intCast(sign * dq);
}

/// Unified pixel plane view backed by either 8-bit (`u8`) or 10/12-bit (`u16` LE) memory.
pub const PlaneView = struct {
    ptr: [*]u8,
    stride_bytes: usize,
    width: usize,
    height: usize,
    bit_depth: u8,

    pub inline fn isHighBitDepth(self: PlaneView) bool {
        return self.bit_depth > 8;
    }

    pub fn getSample(self: PlaneView, x: usize, y: usize) u16 {
        if (self.bit_depth <= 8) {
            return self.ptr[y * self.stride_bytes + x];
        } else {
            const row_ptr: [*]const u16 = @ptrCast(@alignCast(self.ptr + y * self.stride_bytes));
            return row_ptr[x];
        }
    }

    pub fn setSample(self: PlaneView, x: usize, y: usize, val: u16) void {
        if (self.bit_depth <= 8) {
            self.ptr[y * self.stride_bytes + x] = @intCast(@min(val, 255));
        } else {
            const row_ptr: [*]u16 = @ptrCast(@alignCast(self.ptr + y * self.stride_bytes));
            row_ptr[x] = val;
        }
    }

    /// Reads boundary neighbors from already reconstructed pixels in the plane and runs intra prediction + ITX residual add.
    pub fn reconstructIntraBlock(
        self: PlaneView,
        x0: usize,
        y0: usize,
        bw: usize,
        bh: usize,
        mode: IntraMode,
        angle_delta: i8,
        coeffs: []const i32,
        tx_type: itx.TxType2D,
        has_coeffs: bool,
    ) void {
        const have_above = y0 > 0;
        const have_left = x0 > 0;

        var above_raw: [MAX_EDGE_LEN]u16 = @splat(0);
        var left_raw: [MAX_EDGE_LEN]u16 = @splat(0);
        var above_len: usize = 0;
        var left_len: usize = 0;

        if (have_above) {
            const max_x = @min(x0 + bw + bh, self.width);
            above_len = if (max_x > x0) @min(max_x - x0, MAX_EDGE_LEN) else 0;
            for (0..above_len) |i| {
                above_raw[i] = self.getSample(x0 + i, y0 - 1);
            }
        }
        if (have_left) {
            const max_y = @min(y0 + bh + bw, self.height);
            left_len = if (max_y > y0) @min(max_y - y0, MAX_EDGE_LEN) else 0;
            for (0..left_len) |i| {
                left_raw[i] = self.getSample(x0 - 1, y0 + i);
            }
        }
        const tl: ?u16 = if (have_above and have_left) self.getSample(x0 - 1, y0 - 1) else null;

        const nb = prepareNeighbors(
            above_raw[0..above_len],
            left_raw[0..left_len],
            tl,
            have_above,
            have_left,
            bw,
            bh,
            self.bit_depth,
        );

        var pred_buf: [32 * 32]u16 = undefined;
        std.debug.assert(bw <= 32 and bh <= 32);
        predictIntraBlock(pred_buf[0 .. bw * bh], bw, bw, bh, mode, angle_delta, &nb, self.bit_depth);

        if (has_coeffs) {
            if (bw == 4 and bh == 4 and coeffs.len >= 16) {
                var c4: [16]i32 = undefined;
                @memcpy(&c4, coeffs[0..16]);
                itx.addResidual4x4(pred_buf[0..16], 4, c4, tx_type, self.bit_depth);
            } else if (bw == 8 and bh == 8 and coeffs.len >= 64) {
                var c8: [64]i32 = undefined;
                @memcpy(&c8, coeffs[0..64]);
                itx.addResidual8x8(pred_buf[0..64], 8, c8, tx_type, self.bit_depth);
            } else if (bw == 16 and bh == 16 and coeffs.len >= 256) {
                var c16: [256]i32 = undefined;
                @memcpy(&c16, coeffs[0..256]);
                itx.addResidual16x16(pred_buf[0..256], 16, &c16, tx_type, self.bit_depth);
            } else if (bw == 32 and bh == 32 and coeffs.len >= 1024) {
                var c32: [1024]i32 = undefined;
                @memcpy(&c32, coeffs[0..1024]);
                itx.addResidual32x32(pred_buf[0..1024], 32, &c32, tx_type, self.bit_depth);
            }
        }

        const write_w = @min(bw, if (self.width > x0) self.width - x0 else 0);
        const write_h = @min(bh, if (self.height > y0) self.height - y0 else 0);
        for (0..write_h) |r| {
            for (0..write_w) |c| {
                self.setSample(x0 + c, y0 + r, pred_buf[r * bw + c]);
            }
        }
    }
};

// ============================================================================
// Unit Tests
// ============================================================================

test "Intra prediction DC, V, H, Paeth, Smooth, Smooth-V, Smooth-H on 4x4, 8x8, 16x16, 32x32" {
    const sizes = [_]usize{ 4, 8, 16, 32 };
    for (sizes) |sz| {
        var above: [64]u16 = undefined;
        var left: [64]u16 = undefined;
        for (0..64) |i| {
            above[i] = @intCast(20 + i * 3);
            left[i] = @intCast(40 + i * 2);
        }
        const nb = prepareNeighbors(&above, &left, 16, true, true, sz, sz, 8);
        var buf: [32 * 32]u16 = undefined;
        const block = buf[0 .. sz * sz];

        // DC_PRED: uniform rounded mean of above[0..sz] and left[0..sz]
        predictIntraBlock(block, sz, sz, sz, .dc, 0, &nb, 8);
        var expected_sum: u32 = 0;
        for (0..sz) |i| expected_sum += above[i] + left[i];
        const expected_dc: u16 = @intCast((expected_sum + sz) / (2 * sz));
        for (block) |px| try std.testing.expectEqual(expected_dc, px);

        // V_PRED: each row equals above[0..sz]
        predictIntraBlock(block, sz, sz, sz, .v, 0, &nb, 8);
        for (0..sz) |r| {
            for (0..sz) |c| try std.testing.expectEqual(above[c], block[r * sz + c]);
        }

        // H_PRED: each column equals left[r]
        predictIntraBlock(block, sz, sz, sz, .h, 0, &nb, 8);
        for (0..sz) |r| {
            for (0..sz) |c| try std.testing.expectEqual(left[r], block[r * sz + c]);
        }

        // PAETH_PRED: exact nearest of (left, above, top_left) to (above + left - top_left)
        predictIntraBlock(block, sz, sz, sz, .paeth, 0, &nb, 8);
        for (0..sz) |r| {
            for (0..sz) |c| {
                const a: i32 = above[c];
                const l: i32 = left[r];
                const tl: i32 = 16;
                const base = a + l - tl;
                const pl = @abs(base - l);
                const pt = @abs(base - a);
                const ptl = @abs(base - tl);
                const exp: u16 = if (pl <= pt and pl <= ptl) @intCast(l) else if (pt <= ptl) @intCast(a) else @intCast(tl);
                try std.testing.expectEqual(exp, block[r * sz + c]);
            }
        }

        // SMOOTH, SMOOTH_V, SMOOTH_H: stay strictly bounded within [min_edge, max_edge]
        for ([_]IntraMode{ .smooth, .smooth_v, .smooth_h }) |m| {
            predictIntraBlock(block, sz, sz, sz, m, 0, &nb, 8);
            for (block) |px| {
                try std.testing.expect(px >= 20 and px <= 220);
            }
        }
    }
}

test "Directional angular predictors (D45, D67, D113, D135, D157, D203) across 8-bit and 10-bit" {
    // Constant boundary -> every directional mode must reproduce the constant across both 8-bit and 10-bit.
    for ([_]u8{ 8, 10, 12 }) |bd| {
        const val: u16 = if (bd == 8) 173 else if (bd == 10) 701 else 3100;
        var above: [32]u16 = @splat(val);
        var left: [32]u16 = @splat(val);
        const nb = prepareNeighbors(&above, &left, val, true, true, 16, 16, bd);
        var buf: [256]u16 = undefined;
        for ([_]IntraMode{ .d45, .d67, .d113, .d135, .d157, .d203 }) |mode| {
            for ([_]i8{ -3, 0, 3 }) |delta| {
                predictIntraBlock(&buf, 16, 16, 16, mode, delta, &nb, bd);
                for (buf) |px| try std.testing.expectEqual(val, px);
            }
        }
    }

    // D45 on 4x4: pred[r][c] should equal above[r + c + 1]
    const above4 = [_]u16{ 10, 20, 30, 40, 50, 60, 70, 80 };
    const left4 = [_]u16{ 15, 25, 35, 45, 55, 65, 75, 85 };
    const nb4 = prepareNeighbors(&above4, &left4, 5, true, true, 4, 4, 8);
    var out4: [16]u16 = undefined;
    predictIntraBlock(&out4, 4, 4, 4, .d45, 0, &nb4, 8);
    for (0..4) |r| {
        for (0..4) |c| {
            try std.testing.expectEqual(above4[r + c + 1], out4[r * 4 + c]);
        }
    }

    // D135 on 4x4: diagonal r == c should equal top_left = 5
    predictIntraBlock(&out4, 4, 4, 4, .d135, 0, &nb4, 8);
    for (0..4) |i| {
        try std.testing.expectEqual(@as(u16, 5), out4[i * 4 + i]);
    }
}

test "Dequantization and PlaneView 8-bit and 10-bit intra reconstruction with ITX" {
    const qp = frame.QuantizationParams{ .base_q_idx = 100, .delta_q_y_dc = -4 };
    try std.testing.expectEqual(DC_QLOOKUP_8[96], getPlaneQuant(&qp, 0, true, 8, 0));
    try std.testing.expectEqual(AC_QLOOKUP_8[100], getPlaneQuant(&qp, 0, false, 8, 0));
    try std.testing.expectEqual(DC_QLOOKUP_8[96] * 4, getPlaneQuant(&qp, 0, true, 10, 0));

    // 8-bit 8x8 plane reconstruction: DC_PRED with no neighbors -> 128, plus DC residual +20 -> 148
    var buf8: [64]u8 = @splat(0);
    const pv8 = PlaneView{ .ptr = &buf8, .stride_bytes = 8, .width = 8, .height = 8, .bit_depth = 8 };
    var c8: [64]i32 = @splat(0);
    c8[0] = 64 * 20;
    pv8.reconstructIntraBlock(0, 0, 8, 8, .dc, 0, &c8, .{ .row = .dct, .col = .dct }, true);
    for (buf8) |px| try std.testing.expectEqual(@as(u8, 148), px);

    // 10-bit 8x8 plane reconstruction: DC_PRED with no neighbors -> 512, plus DC residual +30 -> 542
    var buf10: [64]u16 align(64) = @splat(0);
    const pv10 = PlaneView{
        .ptr = @ptrCast(&buf10),
        .stride_bytes = 16,
        .width = 8,
        .height = 8,
        .bit_depth = 10,
    };
    c8[0] = 64 * 30;
    pv10.reconstructIntraBlock(0, 0, 8, 8, .dc, 0, &c8, .{ .row = .dct, .col = .dct }, true);
    for (buf10) |px| try std.testing.expectEqual(@as(u16, 542), px);
}
