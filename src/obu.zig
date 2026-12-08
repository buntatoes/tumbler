// SPDX-License-Identifier: BlueOak-1.0.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: AV1 Open Bitstream Unit (OBU), LEB128, and Sequence Header parser built from scratch in Zig.

const std = @import("std");

pub const SELECT_SCREEN_CONTENT_TOOLS: u2 = 2;
pub const SELECT_INTEGER_MV: u2 = 2;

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

pub const TimingInfo = struct {
    num_units_in_display_tick: u32 = 0,
    time_scale: u32 = 0,
    equal_picture_interval: bool = false,
    num_ticks_per_picture_minus_1: u32 = 0,
};

pub const DecoderModelInfo = struct {
    buffer_delay_length_minus_1: u5 = 0,
    num_units_in_decoding_tick: u32 = 0,
    buffer_removal_time_length_minus_1: u5 = 0,
    frame_presentation_time_length_minus_1: u5 = 0,
};

pub const OperatingPoint = struct {
    idc: u12 = 0,
    seq_level_idx: u5 = 0,
    seq_tier: u1 = 0,
    decoder_model_present: bool = false,
    decoder_buffer_delay: u32 = 0,
    encoder_buffer_delay: u32 = 0,
    low_delay_mode_flag: bool = false,
    initial_display_delay_present: bool = false,
    initial_display_delay_minus_1: u4 = 0,
};

pub const ChromaSamplePosition = enum(u2) {
    unknown = 0,
    vertical = 1,
    colocated = 2,
    reserved = 3,
};

pub const ColorConfig = struct {
    bit_depth: u8 = 8,
    mono_chrome: bool = false,
    color_description_present: bool = false,
    color_primaries: u8 = 2, // CP_UNSPECIFIED
    transfer_characteristics: u8 = 2, // TC_UNSPECIFIED
    matrix_coefficients: u8 = 2, // MC_UNSPECIFIED
    color_range: bool = false, // false = studio/limited, true = full
    subsampling_x: bool = true,
    subsampling_y: bool = true,
    chroma_sample_position: ChromaSamplePosition = .unknown,
    separate_uv_delta_q: bool = false,

    pub fn numPlanes(self: ColorConfig) u8 {
        return if (self.mono_chrome) 1 else 3;
    }
};

pub const SequenceHeader = struct {
    seq_profile: u3,
    still_picture: bool,
    reduced_still_picture_header: bool,
    timing_info_present: bool = false,
    timing_info: TimingInfo = .{},
    decoder_model_info_present: bool = false,
    decoder_model_info: DecoderModelInfo = .{},
    initial_display_delay_present: bool = false,
    operating_points_cnt: u6 = 1,
    operating_points: [32]OperatingPoint = @splat(.{}),
    frame_width_bits: u5 = 16,
    frame_height_bits: u5 = 16,
    max_frame_width: u32,
    max_frame_height: u32,
    frame_id_numbers_present: bool = false,
    delta_frame_id_length_minus_2: u4 = 0,
    additional_frame_id_length_minus_1: u3 = 0,
    use_128x128_superblock: bool = false,
    enable_filter_intra: bool = false,
    enable_intra_edge_filter: bool = false,
    enable_interintra_compound: bool = false,
    enable_masked_compound: bool = false,
    enable_warped_motion: bool = false,
    enable_dual_filter: bool = false,
    enable_order_hint: bool = false,
    enable_jnt_comp: bool = false,
    enable_ref_frame_mvs: bool = false,
    seq_force_screen_content_tools: u2 = SELECT_SCREEN_CONTENT_TOOLS,
    seq_force_integer_mv: u2 = SELECT_INTEGER_MV,
    order_hint_bits: u4 = 0,
    enable_superres: bool = false,
    enable_cdef: bool = false,
    enable_restoration: bool = false,
    color_config: ColorConfig = .{},
    film_grain_params_present: bool = false,
};

pub const ParseError = error{
    UnexpectedEof,
    ForbiddenBitSet,
    InvalidLeb128,
    UnsupportedObu,
    InvalidSequenceHeader,
    InvalidFrameHeader,
};

pub fn floorLog2(x: u32) u5 {
    std.debug.assert(x > 0);
    return @intCast(31 - @clz(x));
}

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

    pub fn remainingBits(self: BitReader) usize {
        const total = self.bytes.len * 8;
        return if (self.bit_pos >= total) 0 else total - self.bit_pos;
    }

    pub fn byteOffset(self: BitReader) usize {
        return (self.bit_pos + 7) >> 3;
    }

    pub fn readBit(self: *BitReader) ParseError!bool {
        if (self.bit_pos >= self.bytes.len * 8) return error.UnexpectedEof;
        const byte_idx = self.bit_pos >> 3;
        const shift: u3 = @intCast(7 - (self.bit_pos & 7));
        const bit = (self.bytes[byte_idx] >> shift) & 1;
        self.bit_pos += 1;
        return bit != 0;
    }

    pub fn readBits(self: *BitReader, comptime n: u6) ParseError!u32 {
        comptime std.debug.assert(n <= 32);
        if (n == 0) return 0;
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
        std.debug.assert(n <= 32);
        if (n == 0) return 0;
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

    /// AV1 Section 4.10.3: Variable length unsigned n-bit number `uvlc()`.
    pub fn readUvlc(self: *BitReader) ParseError!u32 {
        var leading_zeros: u32 = 0;
        while (true) {
            const done = try self.readBit();
            if (done) break;
            leading_zeros += 1;
        }
        if (leading_zeros >= 32) {
            return std.math.maxInt(u32);
        }
        const value = try self.readDynamicBits(@intCast(leading_zeros));
        return value + (@as(u32, 1) << @intCast(leading_zeros)) - 1;
    }

    /// AV1 Section 4.10.6: Signed integer converted from `n`-bit unsigned `su(n)`.
    pub fn readSu(self: *BitReader, n: u6) ParseError!i32 {
        std.debug.assert(n >= 1 and n <= 32);
        const value = try self.readDynamicBits(n);
        const sign_mask: u32 = @as(u32, 1) << @intCast(n - 1);
        if ((value & sign_mask) != 0) {
            const signed_val: i64 = @as(i64, value) - (@as(i64, sign_mask) * 2);
            return @intCast(signed_val);
        }
        return @intCast(value);
    }

    /// AV1 Section 4.10.7: Non-symmetric unsigned encoded integer `ns(n)`.
    pub fn readNs(self: *BitReader, n: u32) ParseError!u32 {
        if (n <= 1) return 0;
        const w: u6 = @as(u6, floorLog2(n)) + 1;
        const m: u32 = (@as(u32, 1) << @intCast(w)) - n;
        const v = try self.readDynamicBits(w - 1);
        if (v < m) return v;
        const extra: u32 = if (try self.readBit()) 1 else 0;
        return (v << 1) - m + extra;
    }

    /// AV1 Section 5.3.5: Advances to the next byte boundary.
    pub fn byteAlign(self: *BitReader) ParseError!void {
        const rem = self.bit_pos & 7;
        if (rem != 0) {
            const pad = 8 - rem;
            if (self.bit_pos + pad > self.bytes.len * 8) return error.UnexpectedEof;
            self.bit_pos += pad;
        }
    }
};

fn parseColorConfig(br: *BitReader, seq_profile: u3) ParseError!ColorConfig {
    var cc = ColorConfig{};
    const high_bitdepth = try br.readBit();
    if (seq_profile == 2 and high_bitdepth) {
        const twelve_bit = try br.readBit();
        cc.bit_depth = if (twelve_bit) 12 else 10;
    } else if (seq_profile <= 2) {
        cc.bit_depth = if (high_bitdepth) 10 else 8;
    }

    cc.mono_chrome = if (seq_profile == 1) false else try br.readBit();

    cc.color_description_present = try br.readBit();
    if (cc.color_description_present) {
        cc.color_primaries = @truncate(try br.readBits(8));
        cc.transfer_characteristics = @truncate(try br.readBits(8));
        cc.matrix_coefficients = @truncate(try br.readBits(8));
    } else {
        cc.color_primaries = 2; // CP_UNSPECIFIED
        cc.transfer_characteristics = 2; // TC_UNSPECIFIED
        cc.matrix_coefficients = 2; // MC_UNSPECIFIED
    }

    if (cc.mono_chrome) {
        cc.color_range = try br.readBit();
        cc.subsampling_x = true;
        cc.subsampling_y = true;
        cc.chroma_sample_position = .unknown;
        cc.separate_uv_delta_q = false;
        return cc;
    } else if (cc.color_primaries == 1 and // CP_BT_709
        cc.transfer_characteristics == 13 and // TC_SRGB
        cc.matrix_coefficients == 0) // MC_IDENTITY
    {
        cc.color_range = true;
        cc.subsampling_x = false;
        cc.subsampling_y = false;
        cc.chroma_sample_position = .unknown;
    } else {
        cc.color_range = try br.readBit();
        if (seq_profile == 0) {
            cc.subsampling_x = true;
            cc.subsampling_y = true;
        } else if (seq_profile == 1) {
            cc.subsampling_x = false;
            cc.subsampling_y = false;
        } else {
            if (cc.bit_depth == 12) {
                cc.subsampling_x = try br.readBit();
                if (cc.subsampling_x) {
                    cc.subsampling_y = try br.readBit();
                } else {
                    cc.subsampling_y = false;
                }
            } else {
                cc.subsampling_x = true;
                cc.subsampling_y = false;
            }
        }
        if (cc.subsampling_x and cc.subsampling_y) {
            cc.chroma_sample_position = @enumFromInt(@as(u2, @truncate(try br.readBits(2))));
        } else {
            cc.chroma_sample_position = .unknown;
        }
    }

    cc.separate_uv_delta_q = try br.readBit();
    return cc;
}

/// Parses a complete AV1 `OBU_SEQUENCE_HEADER` payload per AV1 Spec Section 5.5.1 / 5.5.2.
pub fn parseSequenceHeader(payload: []const u8) ParseError!SequenceHeader {
    var br = BitReader{ .bytes = payload };
    const seq_profile: u3 = @truncate(try br.readBits(3));
    if (seq_profile > 2) return error.InvalidSequenceHeader;

    const still_picture = try br.readBit();
    const reduced = try br.readBit();
    if (reduced and !still_picture) return error.InvalidSequenceHeader;

    var sh = SequenceHeader{
        .seq_profile = seq_profile,
        .still_picture = still_picture,
        .reduced_still_picture_header = reduced,
        .max_frame_width = 0,
        .max_frame_height = 0,
    };

    if (reduced) {
        sh.timing_info_present = false;
        sh.decoder_model_info_present = false;
        sh.initial_display_delay_present = false;
        sh.operating_points_cnt = 1;
        sh.operating_points[0] = .{
            .idc = 0,
            .seq_level_idx = @truncate(try br.readBits(5)),
            .seq_tier = 0,
        };
    } else {
        sh.timing_info_present = try br.readBit();
        if (sh.timing_info_present) {
            sh.timing_info.num_units_in_display_tick = try br.readBits(32);
            sh.timing_info.time_scale = try br.readBits(32);
            sh.timing_info.equal_picture_interval = try br.readBit();
            if (sh.timing_info.equal_picture_interval) {
                sh.timing_info.num_ticks_per_picture_minus_1 = try br.readUvlc();
            }
            sh.decoder_model_info_present = try br.readBit();
            if (sh.decoder_model_info_present) {
                sh.decoder_model_info.buffer_delay_length_minus_1 = @truncate(try br.readBits(5));
                sh.decoder_model_info.num_units_in_decoding_tick = try br.readBits(32);
                sh.decoder_model_info.buffer_removal_time_length_minus_1 = @truncate(try br.readBits(5));
                sh.decoder_model_info.frame_presentation_time_length_minus_1 = @truncate(try br.readBits(5));
            }
        } else {
            sh.decoder_model_info_present = false;
        }

        sh.initial_display_delay_present = try br.readBit();
        const op_points_cnt_minus_1: u5 = @truncate(try br.readBits(5));
        sh.operating_points_cnt = @as(u6, op_points_cnt_minus_1) + 1;

        var i: usize = 0;
        while (i < sh.operating_points_cnt) : (i += 1) {
            var op = OperatingPoint{};
            op.idc = @truncate(try br.readBits(12));
            op.seq_level_idx = @truncate(try br.readBits(5));
            if (op.seq_level_idx > 7) {
                op.seq_tier = @truncate(try br.readBits(1));
            }
            if (sh.decoder_model_info_present) {
                op.decoder_model_present = try br.readBit();
                if (op.decoder_model_present) {
                    const n: u6 = @as(u6, sh.decoder_model_info.buffer_delay_length_minus_1) + 1;
                    op.decoder_buffer_delay = try br.readDynamicBits(n);
                    op.encoder_buffer_delay = try br.readDynamicBits(n);
                    op.low_delay_mode_flag = try br.readBit();
                }
            }
            if (sh.initial_display_delay_present) {
                op.initial_display_delay_present = try br.readBit();
                if (op.initial_display_delay_present) {
                    op.initial_display_delay_minus_1 = @truncate(try br.readBits(4));
                }
            }
            sh.operating_points[i] = op;
        }
    }

    const w_bits: u5 = @intCast((try br.readBits(4)) + 1);
    const h_bits: u5 = @intCast((try br.readBits(4)) + 1);
    sh.frame_width_bits = w_bits;
    sh.frame_height_bits = h_bits;
    sh.max_frame_width = (try br.readDynamicBits(w_bits)) + 1;
    sh.max_frame_height = (try br.readDynamicBits(h_bits)) + 1;

    if (reduced) {
        sh.frame_id_numbers_present = false;
    } else {
        sh.frame_id_numbers_present = try br.readBit();
    }
    if (sh.frame_id_numbers_present) {
        sh.delta_frame_id_length_minus_2 = @truncate(try br.readBits(4));
        sh.additional_frame_id_length_minus_1 = @truncate(try br.readBits(3));
    }

    sh.use_128x128_superblock = try br.readBit();
    sh.enable_filter_intra = try br.readBit();
    sh.enable_intra_edge_filter = try br.readBit();

    if (reduced) {
        sh.enable_interintra_compound = false;
        sh.enable_masked_compound = false;
        sh.enable_warped_motion = false;
        sh.enable_dual_filter = false;
        sh.enable_order_hint = false;
        sh.enable_jnt_comp = false;
        sh.enable_ref_frame_mvs = false;
        sh.seq_force_screen_content_tools = SELECT_SCREEN_CONTENT_TOOLS;
        sh.seq_force_integer_mv = SELECT_INTEGER_MV;
        sh.order_hint_bits = 0;
    } else {
        sh.enable_interintra_compound = try br.readBit();
        sh.enable_masked_compound = try br.readBit();
        sh.enable_warped_motion = try br.readBit();
        sh.enable_dual_filter = try br.readBit();
        sh.enable_order_hint = try br.readBit();
        if (sh.enable_order_hint) {
            sh.enable_jnt_comp = try br.readBit();
            sh.enable_ref_frame_mvs = try br.readBit();
        } else {
            sh.enable_jnt_comp = false;
            sh.enable_ref_frame_mvs = false;
        }
        const seq_choose_sct = try br.readBit();
        if (seq_choose_sct) {
            sh.seq_force_screen_content_tools = SELECT_SCREEN_CONTENT_TOOLS;
        } else {
            sh.seq_force_screen_content_tools = @truncate(try br.readBits(1));
        }
        if (sh.seq_force_screen_content_tools > 0) {
            const seq_choose_imv = try br.readBit();
            if (seq_choose_imv) {
                sh.seq_force_integer_mv = SELECT_INTEGER_MV;
            } else {
                sh.seq_force_integer_mv = @truncate(try br.readBits(1));
            }
        } else {
            sh.seq_force_integer_mv = SELECT_INTEGER_MV;
        }
        if (sh.enable_order_hint) {
            const oh_minus_1: u4 = @truncate(try br.readBits(3));
            sh.order_hint_bits = oh_minus_1 + 1;
        } else {
            sh.order_hint_bits = 0;
        }
    }

    sh.enable_superres = try br.readBit();
    sh.enable_cdef = try br.readBit();
    sh.enable_restoration = try br.readBit();
    sh.color_config = try parseColorConfig(&br, seq_profile);
    sh.film_grain_params_present = try br.readBit();

    return sh;
}

/// Test-only MSB-first bit writer for constructing AV1 headers in unit tests.
pub const TestBitWriter = struct {
    buf: [512]u8 = @splat(0),
    bit_pos: usize = 0,

    pub fn writeBit(self: *TestBitWriter, b: bool) void {
        if (b) {
            const byte_idx = self.bit_pos >> 3;
            const shift: u3 = @intCast(7 - (self.bit_pos & 7));
            self.buf[byte_idx] |= @as(u8, 1) << shift;
        }
        self.bit_pos += 1;
    }

    pub fn writeBits(self: *TestBitWriter, val: u32, n: u6) void {
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const shift: u5 = @intCast(n - 1 - i);
            self.writeBit(((val >> shift) & 1) != 0);
        }
    }

    pub fn writeSu(self: *TestBitWriter, val: i32, n: u6) void {
        const mask: u64 = (@as(u64, 1) << n) - 1;
        const raw: u32 = @intCast(@as(u64, @bitCast(@as(i64, val))) & mask);
        self.writeBits(raw, n);
    }

    pub fn writeNs(self: *TestBitWriter, val: u32, n: u32) void {
        if (n <= 1) return;
        const w: u6 = @as(u6, floorLog2(n)) + 1;
        const m: u32 = (@as(u32, 1) << @intCast(w)) - n;
        if (val < m) {
            self.writeBits(val, w - 1);
        } else {
            const q = (val + m) >> 1;
            const r = (val + m) & 1;
            self.writeBits(q, w - 1);
            self.writeBit(r != 0);
        }
    }

    pub fn writeUvlc(self: *TestBitWriter, val: u32) void {
        const v = val + 1;
        const lz = floorLog2(v);
        var i: usize = 0;
        while (i < lz) : (i += 1) self.writeBit(false);
        self.writeBit(true);
        if (lz > 0) {
            self.writeBits(v - (@as(u32, 1) << lz), lz);
        }
    }

    pub fn byteAlign(self: *TestBitWriter) void {
        const rem = self.bit_pos & 7;
        if (rem != 0) self.bit_pos += 8 - rem;
    }

    pub fn bytes(self: *const TestBitWriter) []const u8 {
        return self.buf[0 .. (self.bit_pos + 7) >> 3];
    }
};

test "SequenceHeader full standard profile 0 with timing, operating points, and color config" {
    var bw = TestBitWriter{};
    bw.writeBits(0, 3); // seq_profile = 0
    bw.writeBit(false); // still_picture
    bw.writeBit(false); // reduced_still_picture_header
    bw.writeBit(true); // timing_info_present
    bw.writeBits(1001, 32); // num_units_in_display_tick
    bw.writeBits(60000, 32); // time_scale
    bw.writeBit(true); // equal_picture_interval
    bw.writeUvlc(0); // num_ticks_per_picture_minus_1
    bw.writeBit(false); // decoder_model_info_present
    bw.writeBit(true); // initial_display_delay_present
    bw.writeBits(1, 5); // operating_points_cnt_minus_1 = 1 (2 ops)
    // Op 0
    bw.writeBits(0x101, 12); // idc
    bw.writeBits(8, 5); // seq_level_idx = 8 (>7)
    bw.writeBit(true); // seq_tier = 1
    bw.writeBit(true); // initial_display_delay_present_for_this_op
    bw.writeBits(3, 4); // initial_display_delay_minus_1 = 3
    // Op 1
    bw.writeBits(0x203, 12); // idc
    bw.writeBits(4, 5); // seq_level_idx = 4 (<=7, no tier bit)
    bw.writeBit(false); // initial_display_delay_present_for_this_op
    // Frame dimensions: 1920x1080 -> 11 bits (minus_1 = 10)
    bw.writeBits(10, 4); // frame_width_bits_minus_1
    bw.writeBits(10, 4); // frame_height_bits_minus_1
    bw.writeBits(1919, 11); // max_frame_width_minus_1
    bw.writeBits(1079, 11); // max_frame_height_minus_1
    bw.writeBit(true); // frame_id_numbers_present
    bw.writeBits(13, 4); // delta_frame_id_length_minus_2
    bw.writeBits(1, 3); // additional_frame_id_length_minus_1
    bw.writeBit(true); // use_128x128_superblock
    bw.writeBit(true); // enable_filter_intra
    bw.writeBit(true); // enable_intra_edge_filter
    bw.writeBit(true); // enable_interintra_compound
    bw.writeBit(true); // enable_masked_compound
    bw.writeBit(true); // enable_warped_motion
    bw.writeBit(false); // enable_dual_filter
    bw.writeBit(true); // enable_order_hint
    bw.writeBit(true); // enable_jnt_comp
    bw.writeBit(true); // enable_ref_frame_mvs
    bw.writeBit(true); // seq_choose_screen_content_tools -> SELECT
    bw.writeBit(false); // seq_choose_integer_mv -> explicit
    bw.writeBit(true); // seq_force_integer_mv = 1
    bw.writeBits(6, 3); // order_hint_bits_minus_1 -> 7 bits
    bw.writeBit(false); // enable_superres
    bw.writeBit(true); // enable_cdef
    bw.writeBit(true); // enable_restoration
    // ColorConfig (profile 0, 10-bit, BT.709, full range, vertical chroma)
    bw.writeBit(true); // high_bitdepth -> 10-bit
    bw.writeBit(false); // mono_chrome
    bw.writeBit(true); // color_description_present
    bw.writeBits(1, 8); // CP_BT_709
    bw.writeBits(1, 8); // TC_BT_709
    bw.writeBits(1, 8); // MC_BT_709
    bw.writeBit(true); // color_range = full
    bw.writeBits(1, 2); // chroma_sample_position = vertical
    bw.writeBit(true); // separate_uv_delta_q
    bw.writeBit(true); // film_grain_params_present

    const sh = try parseSequenceHeader(bw.bytes());
    try std.testing.expectEqual(@as(u3, 0), sh.seq_profile);
    try std.testing.expect(!sh.still_picture);
    try std.testing.expect(!sh.reduced_still_picture_header);
    try std.testing.expect(sh.timing_info_present);
    try std.testing.expectEqual(@as(u32, 1001), sh.timing_info.num_units_in_display_tick);
    try std.testing.expectEqual(@as(u32, 60000), sh.timing_info.time_scale);
    try std.testing.expectEqual(@as(u6, 2), sh.operating_points_cnt);
    try std.testing.expectEqual(@as(u12, 0x101), sh.operating_points[0].idc);
    try std.testing.expectEqual(@as(u5, 8), sh.operating_points[0].seq_level_idx);
    try std.testing.expectEqual(@as(u1, 1), sh.operating_points[0].seq_tier);
    try std.testing.expectEqual(@as(u4, 3), sh.operating_points[0].initial_display_delay_minus_1);
    try std.testing.expectEqual(@as(u32, 1920), sh.max_frame_width);
    try std.testing.expectEqual(@as(u32, 1080), sh.max_frame_height);
    try std.testing.expect(sh.frame_id_numbers_present);
    try std.testing.expect(sh.use_128x128_superblock);
    try std.testing.expect(sh.enable_filter_intra);
    try std.testing.expect(sh.enable_intra_edge_filter);
    try std.testing.expect(sh.enable_interintra_compound);
    try std.testing.expect(sh.enable_masked_compound);
    try std.testing.expect(sh.enable_warped_motion);
    try std.testing.expect(!sh.enable_dual_filter);
    try std.testing.expect(sh.enable_order_hint);
    try std.testing.expect(sh.enable_jnt_comp);
    try std.testing.expect(sh.enable_ref_frame_mvs);
    try std.testing.expectEqual(@as(u4, 7), sh.order_hint_bits);
    try std.testing.expect(!sh.enable_superres);
    try std.testing.expect(sh.enable_cdef);
    try std.testing.expect(sh.enable_restoration);
    try std.testing.expectEqual(@as(u8, 10), sh.color_config.bit_depth);
    try std.testing.expect(!sh.color_config.mono_chrome);
    try std.testing.expect(sh.color_config.subsampling_x);
    try std.testing.expect(sh.color_config.subsampling_y);
    try std.testing.expect(sh.color_config.color_range);
    try std.testing.expectEqual(@as(u8, 1), sh.color_config.color_primaries);
    try std.testing.expectEqual(ChromaSamplePosition.vertical, sh.color_config.chroma_sample_position);
    try std.testing.expect(sh.color_config.separate_uv_delta_q);
    try std.testing.expect(sh.film_grain_params_present);
}

test "SequenceHeader profile 2 12-bit 4:2:2 and profile 1 RGB" {
    // Profile 2, 12-bit, 4:2:2
    var bw = TestBitWriter{};
    bw.writeBits(2, 3); // seq_profile = 2
    bw.writeBit(true); // still_picture
    bw.writeBit(true); // reduced_still_picture_header
    bw.writeBits(0, 5); // seq_level_idx[0]
    bw.writeBits(7, 4); // w_bits = 8
    bw.writeBits(7, 4); // h_bits = 8
    bw.writeBits(63, 8); // 64
    bw.writeBits(63, 8); // 64
    bw.writeBit(false); // 128x128 sb
    bw.writeBit(false); // filter_intra
    bw.writeBit(false); // intra_edge
    bw.writeBit(false); // superres
    bw.writeBit(false); // cdef
    bw.writeBit(false); // restoration
    // ColorConfig: high_bitdepth=1, twelve_bit=1, mono_chrome=0, color_desc=0, range=0, sub_x=1, sub_y=0, sep_uv=0
    bw.writeBit(true);
    bw.writeBit(true);
    bw.writeBit(false);
    bw.writeBit(false);
    bw.writeBit(false);
    bw.writeBit(true);
    bw.writeBit(false);
    bw.writeBit(false);
    bw.writeBit(false); // film_grain

    const sh = try parseSequenceHeader(bw.bytes());
    try std.testing.expectEqual(@as(u3, 2), sh.seq_profile);
    try std.testing.expectEqual(@as(u8, 12), sh.color_config.bit_depth);
    try std.testing.expect(sh.color_config.subsampling_x);
    try std.testing.expect(!sh.color_config.subsampling_y);

    // Profile 1, 8-bit, sRGB Identity (color_range forced full, 4:4:4)
    var bw2 = TestBitWriter{};
    bw2.writeBits(1, 3); // seq_profile = 1
    bw2.writeBit(true);
    bw2.writeBit(true);
    bw2.writeBits(0, 5);
    bw2.writeBits(7, 4);
    bw2.writeBits(7, 4);
    bw2.writeBits(31, 8);
    bw2.writeBits(31, 8);
    bw2.writeBits(0, 6); // sb, filter_intra, intra_edge, superres, cdef, restoration
    bw2.writeBit(false); // high_bitdepth = 0 -> 8-bit (no mono_chrome bit in profile 1)
    bw2.writeBit(true); // color_description_present
    bw2.writeBits(1, 8); // CP_BT_709
    bw2.writeBits(13, 8); // TC_SRGB
    bw2.writeBits(0, 8); // MC_IDENTITY
    bw2.writeBit(false); // separate_uv_delta_q
    bw2.writeBit(false); // film_grain

    const sh2 = try parseSequenceHeader(bw2.bytes());
    try std.testing.expectEqual(@as(u8, 8), sh2.color_config.bit_depth);
    try std.testing.expect(sh2.color_config.color_range);
    try std.testing.expect(!sh2.color_config.subsampling_x);
    try std.testing.expect(!sh2.color_config.subsampling_y);
}
