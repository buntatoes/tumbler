// SPDX-License-Identifier: BlueOak-1.0.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: AV1 multi-symbol arithmetic entropy decoder (15-bit CDF range coder, AV1 Spec Section 8.2).

const std = @import("std");
const obu = @import("obu.zig");

pub const EC_PROB_SHIFT: u5 = 6;
pub const EC_MIN_PROB: u32 = 4;
pub const CDF_PROB_BITS: u5 = 15;
pub const CDF_PROB_TOP: u32 = 1 << CDF_PROB_BITS;

/// Updates a 15-bit AV1 CDF table in place per AV1 Spec Section 8.2.5.
/// `cdf` must have length `n_syms + 1`, where `cdf[0..n_syms-1]` hold cumulative probabilities
/// in `[0, 32768]`, `cdf[n_syms-1] == 32768`, and `cdf[n_syms]` is the symbol counter (`0..32`).
pub fn updateCdf(cdf: []u16, n_syms: usize, symbol: usize) void {
    std.debug.assert(n_syms >= 2 and cdf.len >= n_syms + 1 and symbol < n_syms);
    const count = cdf[n_syms];
    const rate: u4 = @intCast(3 +
        @as(u32, @intFromBool(count > 15)) +
        @as(u32, @intFromBool(count > 31)) +
        @min(@as(u32, obu.floorLog2(@intCast(n_syms))), 2));
    var tmp: u32 = 0;
    for (0..n_syms - 1) |i| {
        if (i == symbol) tmp = CDF_PROB_TOP;
        const c: u32 = cdf[i];
        if (tmp < c) {
            cdf[i] = @intCast(c - ((c - tmp) >> rate));
        } else {
            cdf[i] = @intCast(c + ((tmp - c) >> rate));
        }
    }
    if (count < 32) {
        cdf[n_syms] = count + 1;
    }
}

pub const SymbolDecoder = struct {
    data: []const u8,
    bit_pos: usize,
    symbol_value: u32,
    symbol_range: u32,
    symbol_max_bits: i64,
    disable_cdf_update: bool,

    /// Initializes the AV1 symbol decoder per AV1 Spec Section 8.2.1.
    pub fn init(data: []const u8, disable_cdf_update: bool) SymbolDecoder {
        var self = SymbolDecoder{
            .data = data,
            .bit_pos = 0,
            .symbol_value = 0,
            .symbol_range = CDF_PROB_TOP,
            .symbol_max_bits = @as(i64, @intCast(data.len * 8)) - 15,
            .disable_cdf_update = disable_cdf_update,
        };
        const num_bits: u5 = @intCast(@min(data.len * 8, 15));
        const buf = self.readRawBits(num_bits);
        const padded_buf: u32 = buf << @intCast(15 - num_bits);
        self.symbol_value = ((@as(u32, 1) << 15) - 1) ^ padded_buf;
        return self;
    }

    fn readRawBits(self: *SymbolDecoder, n: u5) u32 {
        var out: u32 = 0;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const byte_idx = self.bit_pos >> 3;
            const shift: u3 = @intCast(7 - (self.bit_pos & 7));
            const bit: u32 = if (byte_idx < self.data.len) (self.data[byte_idx] >> shift) & 1 else 0;
            out = (out << 1) | bit;
            self.bit_pos += 1;
        }
        return out;
    }

    /// Renormalization process per AV1 Spec Section 8.2.3.
    fn renormalize(self: *SymbolDecoder) void {
        const bits: u5 = @intCast(15 - obu.floorLog2(self.symbol_range));
        if (bits == 0) return;
        self.symbol_range <<= bits;
        const avail: usize = if (self.symbol_max_bits > 0) @intCast(self.symbol_max_bits) else 0;
        const num_bits: u5 = @intCast(@min(@as(usize, bits), avail));
        const new_data = self.readRawBits(num_bits);
        const padded_data: u32 = new_data << @intCast(bits - num_bits);
        self.symbol_value = padded_data ^ (((self.symbol_value + 1) << bits) - 1);
        self.symbol_max_bits -= @as(i64, bits);
    }

    /// Decodes one symbol from a read-only static CDF of length `N >= 2` (no CDF adaptation).
    pub fn readSymbolStatic(self: *SymbolDecoder, cdf: []const u16) u16 {
        const n_syms = cdf.len;
        std.debug.assert(n_syms >= 2);

        var cur: u32 = self.symbol_range;
        var prev: u32 = cur;
        var symbol: usize = 0;
        while (true) : (symbol += 1) {
            prev = cur;
            if (symbol + 1 == n_syms) {
                cur = 0;
                break;
            }
            const f: u32 = CDF_PROB_TOP - @as(u32, cdf[symbol]);
            cur = (((self.symbol_range >> 8) * (f >> EC_PROB_SHIFT)) >> (7 - EC_PROB_SHIFT)) +
                EC_MIN_PROB * @as(u32, @intCast(n_syms - symbol - 1));
            if (self.symbol_value >= cur) break;
        }

        self.symbol_range = prev - cur;
        self.symbol_value -= cur;
        self.renormalize();
        return @intCast(symbol);
    }

    /// Decodes one symbol from an AV1 adaptive CDF of length `N + 1` per AV1 Spec Section 8.2.2 & 8.2.5.
    /// When `allow_update` is true and `!self.disable_cdf_update`, adapts `cdf[0..N-1]` and `cdf[N]`.
    pub fn readSymbol(self: *SymbolDecoder, cdf: []u16, allow_update: bool) u16 {
        std.debug.assert(cdf.len >= 3);
        const n_syms = cdf.len - 1;
        const sym = self.readSymbolStatic(cdf[0..n_syms]);
        if (allow_update and !self.disable_cdf_update) {
            updateCdf(cdf, n_syms, sym);
        }
        return sym;
    }

    /// Decodes an equiprobable boolean per AV1 Spec Section 8.2.4.
    pub fn readBool(self: *SymbolDecoder) bool {
        const bool_cdf = [_]u16{ 1 << 14, 1 << 15 };
        return self.readSymbolStatic(&bool_cdf) != 0;
    }

    /// Decodes an `n`-bit unsigned literal MSB-first via `readBool` (AV1 Spec Section 8.2.4).
    pub fn readLiteral(self: *SymbolDecoder, n: u6) u32 {
        std.debug.assert(n <= 32);
        var x: u32 = 0;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            x = (x << 1) | @as(u32, @intFromBool(self.readBool()));
        }
        return x;
    }

    /// Decodes a non-symmetric unsigned integer in `[0, n - 1]` via the entropy coder.
    pub fn readNs(self: *SymbolDecoder, n: u32) u32 {
        if (n <= 1) return 0;
        const w: u6 = @as(u6, obu.floorLog2(n)) + 1;
        const m: u32 = (@as(u32, 1) << @intCast(w)) - n;
        const v = self.readLiteral(w - 1);
        if (v < m) return v;
        const extra: u32 = @intFromBool(self.readBool());
        return (v << 1) - m + extra;
    }

    /// Decodes a sub-exponential unsigned integer in `[0, num_syms - 1]` (AV1 Spec Section 5.9.28, k=3).
    pub fn readSubeExp(self: *SymbolDecoder, num_syms: u32) u32 {
        var i: u5 = 0;
        var mk: u32 = 0;
        const k: u5 = 3;
        while (true) {
            const b2: u6 = if (i != 0) @as(u6, k) + @as(u6, i) - 1 else k;
            const a: u32 = @as(u32, 1) << @intCast(b2);
            if (num_syms <= mk + 3 * a) {
                return self.readNs(num_syms - mk) + mk;
            } else {
                if (self.readBool()) {
                    i += 1;
                    mk += a;
                } else {
                    return self.readLiteral(b2) + mk;
                }
            }
        }
    }

    /// Inverse recenter mapping per AV1 Spec Section 5.9.29.
    pub fn readInverseRecenter(r: u32, v: u32) u32 {
        if (v > 2 * r) {
            return v;
        } else if ((v & 1) != 0) {
            return r - ((v + 1) >> 1);
        } else {
            return r + (v >> 1);
        }
    }

    /// Decodes an unsigned sub-exponential value with reference `r` (AV1 Spec Section 5.9.27).
    pub fn readUnsignedSubexpWithRef(self: *SymbolDecoder, mx: u32, r: u32) u32 {
        const v = self.readSubeExp(mx);
        if ((r << 1) <= mx) {
            return readInverseRecenter(r, v);
        } else {
            return mx - 1 - readInverseRecenter(mx - 1 - r, v);
        }
    }

    /// Decodes a signed sub-exponential value in `[low, high - 1]` with reference `r` (AV1 Spec Section 5.9.26).
    pub fn readSignedSubexpWithRef(self: *SymbolDecoder, low: i32, high: i32, r: i32) i32 {
        const mx: u32 = @intCast(high - low);
        const ref: u32 = @intCast(r - low);
        const x = self.readUnsignedSubexpWithRef(mx, ref);
        return @as(i32, @intCast(x)) + low;
    }
};

/// Minimal test-only AV1 15-bit CDF range encoder for exact round-trip verification of `SymbolDecoder`.
pub const SymbolEncoder = struct {
    bits: [65536]u1 = @splat(0),
    bit_len: usize = 0,
    low: u32 = 0,
    rng: u32 = CDF_PROB_TOP,
    disable_cdf_update: bool = false,

    fn propagateCarry(self: *SymbolEncoder, carry_in: u32) void {
        if (carry_in == 0) return;
        var carry: u32 = carry_in;
        var idx: usize = self.bit_len;
        while (carry > 0 and idx > 0) {
            idx -= 1;
            const sum = @as(u32, self.bits[idx]) + carry;
            self.bits[idx] = @truncate(sum & 1);
            carry = sum >> 1;
        }
        std.debug.assert(carry == 0);
    }

    fn emitBit(self: *SymbolEncoder, b: u1) void {
        self.bits[self.bit_len] = b;
        self.bit_len += 1;
    }

    pub fn encodeSymbolStatic(self: *SymbolEncoder, cdf: []const u16, sym: u16) void {
        const n_syms = cdf.len;
        std.debug.assert(n_syms >= 2 and sym < n_syms);

        var prev: u32 = self.rng;
        var cur: u32 = self.rng;
        var s: usize = 0;
        while (s <= sym) : (s += 1) {
            prev = cur;
            if (s + 1 == n_syms) {
                cur = 0;
            } else {
                const f: u32 = CDF_PROB_TOP - @as(u32, cdf[s]);
                cur = (((self.rng >> 8) * (f >> EC_PROB_SHIFT)) >> (7 - EC_PROB_SHIFT)) +
                    EC_MIN_PROB * @as(u32, @intCast(n_syms - s - 1));
            }
        }

        const total_low: u32 = self.low + (self.rng - prev);
        self.propagateCarry(total_low >> 15);
        self.low = total_low & 0x7FFF;
        self.rng = prev - cur;

        while (self.rng < CDF_PROB_TOP) {
            self.emitBit(@truncate((self.low >> 14) & 1));
            self.low = (self.low << 1) & 0x7FFF;
            self.rng <<= 1;
        }
    }

    pub fn encodeSymbol(self: *SymbolEncoder, cdf: []u16, sym: u16, allow_update: bool) void {
        const n_syms = cdf.len - 1;
        self.encodeSymbolStatic(cdf[0..n_syms], sym);
        if (allow_update and !self.disable_cdf_update) {
            updateCdf(cdf, n_syms, sym);
        }
    }

    pub fn encodeBool(self: *SymbolEncoder, b: bool) void {
        const bool_cdf = [_]u16{ 1 << 14, 1 << 15 };
        self.encodeSymbolStatic(&bool_cdf, @intFromBool(b));
    }

    pub fn encodeLiteral(self: *SymbolEncoder, val: u32, n: u6) void {
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const shift: u5 = @intCast(n - 1 - i);
            self.encodeBool(((val >> shift) & 1) != 0);
        }
    }

    pub fn encodeNs(self: *SymbolEncoder, val: u32, n: u32) void {
        if (n <= 1) return;
        const w: u6 = @as(u6, obu.floorLog2(n)) + 1;
        const m: u32 = (@as(u32, 1) << @intCast(w)) - n;
        if (val < m) {
            self.encodeLiteral(val, w - 1);
        } else {
            self.encodeLiteral((val + m) >> 1, w - 1);
            self.encodeBool(((val + m) & 1) != 0);
        }
    }

    pub fn encodeSubeExp(self: *SymbolEncoder, val: u32, num_syms: u32) void {
        var i: u5 = 0;
        var mk: u32 = 0;
        const k: u5 = 3;
        while (true) {
            const b2: u6 = if (i != 0) @as(u6, k) + @as(u6, i) - 1 else k;
            const a: u32 = @as(u32, 1) << @intCast(b2);
            if (num_syms <= mk + 3 * a) {
                self.encodeNs(val - mk, num_syms - mk);
                return;
            } else if (val >= mk + a) {
                self.encodeBool(true);
                i += 1;
                mk += a;
            } else {
                self.encodeBool(false);
                self.encodeLiteral(val - mk, b2);
                return;
            }
        }
    }

    pub fn finish(self: *SymbolEncoder, out_buf: []u8) []const u8 {
        var i: usize = 0;
        while (i < 15) : (i += 1) {
            const shift: u5 = @intCast(14 - i);
            self.emitBit(@truncate((self.low >> shift) & 1));
        }
        const byte_len = (self.bit_len + 7) >> 3;
        @memset(out_buf[0..byte_len], 0);
        for (0..self.bit_len) |b_idx| {
            if (self.bits[b_idx] != 0) {
                const shift: u3 = @intCast(7 - (b_idx & 7));
                out_buf[b_idx >> 3] |= @as(u8, 1) << shift;
            }
        }
        return out_buf[0..byte_len];
    }
};

test "SymbolDecoder round-trip readBool, readLiteral, readNs, readSubeExp, and readInverseRecenter" {
    var enc = SymbolEncoder{};
    const bools = [_]bool{ true, false, true, true, false, false, true, false, true, true, true, false };
    for (bools) |b| enc.encodeBool(b);

    enc.encodeLiteral(0x5A, 8);
    enc.encodeLiteral(0x1337, 13);
    enc.encodeNs(0, 7);
    enc.encodeNs(4, 7);
    enc.encodeNs(6, 7);
    enc.encodeSubeExp(0, 64);
    enc.encodeSubeExp(11, 64);
    enc.encodeSubeExp(59, 64);

    var raw: [512]u8 = undefined;
    const encoded = enc.finish(&raw);

    var dec = SymbolDecoder.init(encoded, false);
    for (bools) |expected| {
        try std.testing.expectEqual(expected, dec.readBool());
    }
    try std.testing.expectEqual(@as(u32, 0x5A), dec.readLiteral(8));
    try std.testing.expectEqual(@as(u32, 0x1337), dec.readLiteral(13));
    try std.testing.expectEqual(@as(u32, 0), dec.readNs(7));
    try std.testing.expectEqual(@as(u32, 4), dec.readNs(7));
    try std.testing.expectEqual(@as(u32, 6), dec.readNs(7));
    try std.testing.expectEqual(@as(u32, 0), dec.readSubeExp(64));
    try std.testing.expectEqual(@as(u32, 11), dec.readSubeExp(64));
    try std.testing.expectEqual(@as(u32, 59), dec.readSubeExp(64));

    // Verify inverse recenter bijective property around r = 5
    try std.testing.expectEqual(@as(u32, 5), SymbolDecoder.readInverseRecenter(5, 0));
    try std.testing.expectEqual(@as(u32, 4), SymbolDecoder.readInverseRecenter(5, 1));
    try std.testing.expectEqual(@as(u32, 6), SymbolDecoder.readInverseRecenter(5, 2));
    try std.testing.expectEqual(@as(u32, 3), SymbolDecoder.readInverseRecenter(5, 3));
    try std.testing.expectEqual(@as(u32, 12), SymbolDecoder.readInverseRecenter(5, 12));
}

test "SymbolDecoder round-trip static and adaptive multi-symbol CDFs across long stream" {
    const static_cdf = [_]u16{ 4096, 12288, 24576, 32768 };
    const init_adaptive_cdf = [_]u16{ 4096, 8192, 12288, 16384, 20480, 24576, 28672, 32768, 0 };

    var enc_cdf = init_adaptive_cdf;
    var dec_cdf = init_adaptive_cdf;

    var enc = SymbolEncoder{ .disable_cdf_update = false };

    var static_syms: [128]u16 = undefined;
    var adaptive_syms: [256]u16 = undefined;

    // Deterministic pseudo-random skewed stream to stress carry propagation and CDF adaptation.
    var prng = std.Random.DefaultPrng.init(0xA71C0DEC);
    const rand = prng.random();

    for (0..static_syms.len) |i| {
        const s: u16 = @intCast(rand.uintLessThan(u16, 4));
        static_syms[i] = s;
        enc.encodeSymbolStatic(&static_cdf, s);
    }

    for (0..adaptive_syms.len) |i| {
        // Skew heavily toward symbols 1 and 6 so adaptation shifts CDF significantly.
        const r = rand.uintLessThan(u16, 100);
        const s: u16 = if (r < 45) 1 else if (r < 80) 6 else @intCast(r % 8);
        adaptive_syms[i] = s;
        enc.encodeSymbol(&enc_cdf, s, true);
    }

    var raw: [4096]u8 = undefined;
    const encoded = enc.finish(&raw);

    var dec = SymbolDecoder.init(encoded, false);
    for (static_syms) |expected| {
        try std.testing.expectEqual(expected, dec.readSymbolStatic(&static_cdf));
    }
    for (adaptive_syms) |expected| {
        try std.testing.expectEqual(expected, dec.readSymbol(&dec_cdf, true));
    }

    // Verify encoder and decoder CDFs adapted identically and adaptation count saturated at 32.
    try std.testing.expectEqualSlices(u16, &enc_cdf, &dec_cdf);
    try std.testing.expectEqual(@as(u16, 32), dec_cdf[8]);
    // Symbol 1 and symbol 6 probability masses should have grown well above uniform 4096.
    try std.testing.expect((dec_cdf[1] - dec_cdf[0]) > 8000);
    try std.testing.expect((dec_cdf[6] - dec_cdf[5]) > 7000);
}
