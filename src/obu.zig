// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: AV1 Open Bitstream Unit (OBU) and LEB128 parser built from scratch in Zig.

const std = @import("std");

pub const ObuType = enum(u4) {
    sequence_header = 1,
    temporal_delimiter = 2,
    frame_header = 3,
    tile_group = 4,
    metadata = 5,
    frame = 6,
    redundant_frame_header = 7,
    tile_list = 8,
    padding = 15,
    _,
};

pub const ObuHeader = struct {
    obu_type: ObuType,
    has_extension: bool,
    has_size_field: bool,
    temporal_id: u3 = 0,
    spatial_id: u2 = 0,
    payload: []const u8,
    total_bytes: usize,
};

pub const SequenceHeader = struct {
    seq_profile: u3,
    still_picture: bool,
    reduced_still_picture_header: bool,
    max_frame_width: u32,
    max_frame_height: u32,
};

pub const ParseError = error{
    UnexpectedEof,
    ForbiddenBitSet,
    InvalidLeb128,
    UnsupportedObu,
};

pub fn readLeb128(data: []const u8) ParseError!struct { value: u64, len: usize } {
    var value: u64 = 0;
    var i: usize = 0;
    while (i < 8) : (i += 1) {
        if (i >= data.len) return error.UnexpectedEof;
        const byte = data[i];
        value |= @as(u64, byte & 0x7F) << @intCast(i * 7);
        if ((byte & 0x80) == 0) {
            if (value > std.math.maxInt(u32)) return error.InvalidLeb128;
            return .{ .value = value, .len = i + 1 };
        }
    }
    return error.InvalidLeb128;
}

pub fn parseObu(data: []const u8) ParseError!ObuHeader {
    if (data.len == 0) return error.UnexpectedEof;
    const h = data[0];
    if ((h & 0x80) != 0) return error.ForbiddenBitSet;

    const obu_type: ObuType = @enumFromInt(@as(u4, @truncate((h >> 3) & 0x0F)));
    const has_extension = (h & 0x04) != 0;
    const has_size_field = (h & 0x02) != 0;

    var pos: usize = 1;
    var temporal_id: u3 = 0;
    var spatial_id: u2 = 0;
    if (has_extension) {
        if (pos >= data.len) return error.UnexpectedEof;
        const ext = data[pos];
        temporal_id = @truncate((ext >> 5) & 0x07);
        spatial_id = @truncate((ext >> 3) & 0x03);
        pos += 1;
    }

    const payload_size: usize = if (has_size_field) blk: {
        const leb = try readLeb128(data[pos..]);
        pos += leb.len;
        break :blk @intCast(leb.value);
    } else data.len - pos;

    if (pos + payload_size > data.len) return error.UnexpectedEof;
    return .{
        .obu_type = obu_type,
        .has_extension = has_extension,
        .has_size_field = has_size_field,
        .temporal_id = temporal_id,
        .spatial_id = spatial_id,
        .payload = data[pos .. pos + payload_size],
        .total_bytes = pos + payload_size,
    };
}

pub const BitReader = struct {
    bytes: []const u8,
    bit_pos: usize = 0,

    pub fn readBits(self: *BitReader, comptime n: u6) ParseError!u32 {
        if (self.bit_pos + n > self.bytes.len * 8) return error.UnexpectedEof;
        var out: u32 = 0;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const byte_idx = (self.bit_pos + i) >> 3;
            const shift: u3 = @intCast(7 - ((self.bit_pos + i) & 7));
            const bit: u32 = (self.bytes[byte_idx] >> shift) & 1;
            out = (out << 1) | bit;
        }
        self.bit_pos += n;
        return out;
    }

    pub fn readDynamicBits(self: *BitReader, n: u6) ParseError!u32 {
        if (self.bit_pos + n > self.bytes.len * 8) return error.UnexpectedEof;
        var out: u32 = 0;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const byte_idx = (self.bit_pos + i) >> 3;
            const shift: u3 = @intCast(7 - ((self.bit_pos + i) & 7));
            const bit: u32 = (self.bytes[byte_idx] >> shift) & 1;
            out = (out << 1) | bit;
        }
        self.bit_pos += n;
        return out;
    }
};

/// Parses an AV1 `OBU_SEQUENCE_HEADER` payload (reduced still-picture header fast path + standard profile).
pub fn parseSequenceHeader(payload: []const u8) ParseError!SequenceHeader {
    var br = BitReader{ .bytes = payload };
    const seq_profile: u3 = @truncate(try br.readBits(3));
    const still_picture = (try br.readBits(1)) != 0;
    const reduced = (try br.readBits(1)) != 0;

    if (reduced) {
        _ = try br.readBits(5); // seq_level_idx[0]
    } else {
        const timing_info_present = (try br.readBits(1)) != 0;
        if (timing_info_present) return error.UnsupportedObu;
        const initial_display_delay_present = (try br.readBits(1)) != 0;
        const op_points_cnt_minus_1 = try br.readBits(5);
        var i: u32 = 0;
        while (i <= op_points_cnt_minus_1) : (i += 1) {
            _ = try br.readBits(12); // operating_point_idc
            const seq_level = try br.readBits(5);
            if (seq_level > 7) _ = try br.readBits(1); // seq_tier
            if (initial_display_delay_present) {
                if ((try br.readBits(1)) != 0) _ = try br.readBits(4);
            }
        }
    }

    const w_bits: u6 = @intCast((try br.readBits(4)) + 1);
    const h_bits: u6 = @intCast((try br.readBits(4)) + 1);
    const max_w = (try br.readDynamicBits(w_bits)) + 1;
    const max_h = (try br.readDynamicBits(h_bits)) + 1;

    return .{
        .seq_profile = seq_profile,
        .still_picture = still_picture,
        .reduced_still_picture_header = reduced,
        .max_frame_width = max_w,
        .max_frame_height = max_h,
    };
}
