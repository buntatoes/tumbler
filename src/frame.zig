// SPDX-License-Identifier: BlueOak-1.0.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: AV1 Frame Header (`OBU_FRAME_HEADER` / `uncompressed_header`) parser built from scratch in Zig.

const std = @import("std");
const obu = @import("obu.zig");

pub const NUM_REF_FRAMES: usize = 8;
pub const REFS_PER_FRAME: usize = 7;
pub const PRIMARY_REF_NONE: u3 = 7;
pub const MAX_TILE_COLS: usize = 64;
pub const MAX_TILE_ROWS: usize = 64;
pub const SUPERRES_NUM: u32 = 8;
pub const SUPERRES_DENOM_MIN: u8 = 9;
pub const MAX_SEGMENTS: usize = 8;
pub const SEG_LVL_MAX: usize = 8;

pub const FrameType = enum(u2) {
    key_frame = 0,
    inter_frame = 1,
    intra_only_frame = 2,
    switch_frame = 3,
};

pub const InterpolationFilter = enum(u3) {
    eighttap = 0,
    eighttap_smooth = 1,
    eighttap_sharp = 2,
    bilinear = 3,
    switchable = 4,
};

pub const TxMode = enum(u2) {
    only_4x4 = 0,
    largest = 1,
    select = 2,
};

pub const FrameRestorationType = enum(u2) {
    none = 0,
    wiener = 1,
    sgrproj = 2,
    switchable = 3,
};

pub const TileInfo = struct {
    uniform_tile_spacing: bool = true,
    tile_cols: u8 = 1,
    tile_rows: u8 = 1,
    tile_cols_log2: u4 = 0,
    tile_rows_log2: u4 = 0,
    context_update_tile_id: u12 = 0,
    tile_size_bytes: u4 = 0,
    mi_col_starts: [MAX_TILE_COLS + 1]u32 = @splat(0),
    mi_row_starts: [MAX_TILE_ROWS + 1]u32 = @splat(0),
};

pub const QuantizationParams = struct {
    base_q_idx: u8 = 0,
    delta_q_y_dc: i8 = 0,
    diff_uv_delta: bool = false,
    delta_q_u_dc: i8 = 0,
    delta_q_u_ac: i8 = 0,
    delta_q_v_dc: i8 = 0,
    delta_q_v_ac: i8 = 0,
    using_qmatrix: bool = false,
    qm_y: u4 = 15,
    qm_u: u4 = 15,
    qm_v: u4 = 15,
};

pub const SegmentationParams = struct {
    enabled: bool = false,
    update_map: bool = false,
    temporal_update: bool = false,
    update_data: bool = false,
    feature_enabled: [MAX_SEGMENTS][SEG_LVL_MAX]bool = @splat(@splat(false)),
    feature_data: [MAX_SEGMENTS][SEG_LVL_MAX]i16 = @splat(@splat(0)),
};

pub const DeltaQParams = struct {
    delta_q_present: bool = false,
    delta_q_res: u2 = 0,
};

pub const DeltaLfParams = struct {
    delta_lf_present: bool = false,
    delta_lf_res: u2 = 0,
    delta_lf_multi: bool = false,
};

pub const LoopFilterParams = struct {
    loop_filter_level: [4]u6 = .{ 0, 0, 0, 0 },
    loop_filter_sharpness: u3 = 0,
    loop_filter_delta_enabled: bool = false,
    loop_filter_delta_update: bool = false,
    loop_filter_ref_deltas: [NUM_REF_FRAMES]i8 = .{ 1, 0, 0, 0, -1, 0, -1, -1 },
    loop_filter_mode_deltas: [2]i8 = .{ 0, 0 },
};

pub const CdefParams = struct {
    cdef_damping: u4 = 3,
    cdef_bits: u2 = 0,
    cdef_y_pri_strength: [8]u4 = @splat(0),
    cdef_y_sec_strength: [8]u4 = @splat(0),
    cdef_uv_pri_strength: [8]u4 = @splat(0),
    cdef_uv_sec_strength: [8]u4 = @splat(0),
};

pub const LoopRestorationParams = struct {
    frame_restoration_type: [3]FrameRestorationType = .{ .none, .none, .none },
    loop_restoration_size: [3]u16 = .{ 256, 256, 256 },
    uses_lr: bool = false,
};

pub const FrameHeader = struct {
    show_existing_frame: bool = false,
    frame_to_show_map_idx: u3 = 0,
    frame_type: FrameType = .key_frame,
    show_frame: bool = true,
    showable_frame: bool = false,
    error_resilient_mode: bool = false,
    disable_cdf_update: bool = false,
    disable_frame_end_update_cdf: bool = false,
    allow_screen_content_tools: bool = false,
    force_integer_mv: bool = false,
    current_frame_id: u32 = 0,
    frame_size_override_flag: bool = false,
    order_hint: u8 = 0,
    primary_ref_frame: u3 = PRIMARY_REF_NONE,
    refresh_frame_flags: u8 = 0,
    ref_order_hint: [NUM_REF_FRAMES]u8 = @splat(0),
    ref_frame_idx: [REFS_PER_FRAME]u3 = @splat(0),
    frame_width: u32 = 0,
    frame_height: u32 = 0,
    upscaled_width: u32 = 0,
    superres_denom: u8 = 8,
    mi_cols: u32 = 0,
    mi_rows: u32 = 0,
    render_width: u32 = 0,
    render_height: u32 = 0,
    allow_intrabc: bool = false,
    allow_high_precision_mv: bool = false,
    interpolation_filter: InterpolationFilter = .eighttap,
    is_motion_mode_switchable: bool = false,
    use_ref_frame_mvs: bool = false,
    coded_lossless: bool = false,
    all_lossless: bool = false,
    tile_info: TileInfo = .{},
    quantization: QuantizationParams = .{},
    segmentation: SegmentationParams = .{},
    delta_q: DeltaQParams = .{},
    delta_lf: DeltaLfParams = .{},
    loop_filter: LoopFilterParams = .{},
    cdef: CdefParams = .{},
    lr: LoopRestorationParams = .{},
    tx_mode: TxMode = .largest,
    reference_select: bool = false,
    allow_warped_motion: bool = false,
    reduced_tx_set: bool = false,
    header_bit_len: usize = 0,
    tile_group_offset: usize = 0,
};

pub fn tileLog2(blk_size: u32, target: u32) u4 {
    var k: u4 = 0;
    while ((@as(u64, blk_size) << k) < target) : (k += 1) {}
    return k;
}

fn readDeltaQ(br: *obu.BitReader) obu.ParseError!i8 {
    if (try br.readBit()) {
        return @intCast(try br.readSu(7));
    }
    return 0;
}

fn parseSuperresAndImageSize(br: *obu.BitReader, seq: *const obu.SequenceHeader, fh: *FrameHeader) obu.ParseError!void {
    const use_superres = if (seq.enable_superres) try br.readBit() else false;
    if (use_superres) {
        const coded_denom: u8 = @truncate(try br.readBits(3));
        fh.superres_denom = coded_denom + SUPERRES_DENOM_MIN;
    } else {
        fh.superres_denom = @intCast(SUPERRES_NUM);
    }
    fh.upscaled_width = fh.frame_width;
    fh.frame_width = (fh.upscaled_width * SUPERRES_NUM + (@as(u32, fh.superres_denom) / 2)) / fh.superres_denom;
    fh.mi_cols = 2 * ((fh.frame_width + 7) >> 3);
    fh.mi_rows = 2 * ((fh.frame_height + 7) >> 3);
}

fn parseFrameSize(br: *obu.BitReader, seq: *const obu.SequenceHeader, fh: *FrameHeader) obu.ParseError!void {
    if (fh.frame_size_override_flag) {
        fh.frame_width = (try br.readDynamicBits(seq.frame_width_bits)) + 1;
        fh.frame_height = (try br.readDynamicBits(seq.frame_height_bits)) + 1;
    } else {
        fh.frame_width = seq.max_frame_width;
        fh.frame_height = seq.max_frame_height;
    }
    try parseSuperresAndImageSize(br, seq, fh);
}

fn parseRenderSize(br: *obu.BitReader, fh: *FrameHeader) obu.ParseError!void {
    const render_and_frame_size_different = try br.readBit();
    if (render_and_frame_size_different) {
        fh.render_width = (try br.readBits(16)) + 1;
        fh.render_height = (try br.readBits(16)) + 1;
    } else {
        fh.render_width = fh.upscaled_width;
        fh.render_height = fh.frame_height;
    }
}

fn parseTileInfo(br: *obu.BitReader, seq: *const obu.SequenceHeader, fh: *FrameHeader) obu.ParseError!TileInfo {
    var ti = TileInfo{};
    const sb_cols: u32 = if (seq.use_128x128_superblock) (fh.mi_cols + 31) >> 5 else (fh.mi_cols + 15) >> 4;
    const sb_rows: u32 = if (seq.use_128x128_superblock) (fh.mi_rows + 31) >> 5 else (fh.mi_rows + 15) >> 4;
    if (sb_cols == 0 or sb_rows == 0) return error.InvalidFrameHeader;

    const sb_shift: u5 = if (seq.use_128x128_superblock) 5 else 4;
    const sb_size: u5 = sb_shift + 2;
    const max_tile_width_sb: u32 = @as(u32, 4096) >> sb_size;
    var max_tile_area_sb: u32 = (@as(u32, 4096) * 2304) >> (2 * sb_size);
    const min_log2_tile_cols = tileLog2(max_tile_width_sb, sb_cols);
    const max_log2_tile_cols = tileLog2(1, @min(sb_cols, MAX_TILE_COLS));
    const max_log2_tile_rows = tileLog2(1, @min(sb_rows, MAX_TILE_ROWS));
    const min_log2_tiles = @max(min_log2_tile_cols, tileLog2(max_tile_area_sb, sb_rows * sb_cols));

    ti.uniform_tile_spacing = try br.readBit();
    if (ti.uniform_tile_spacing) {
        ti.tile_cols_log2 = min_log2_tile_cols;
        while (ti.tile_cols_log2 < max_log2_tile_cols) {
            if (try br.readBit()) {
                ti.tile_cols_log2 += 1;
            } else {
                break;
            }
        }
        const tile_width_sb: u32 = (sb_cols + (@as(u32, 1) << ti.tile_cols_log2) - 1) >> ti.tile_cols_log2;
        var i: usize = 0;
        var start_sb: u32 = 0;
        while (start_sb < sb_cols) : (start_sb += tile_width_sb) {
            if (i >= MAX_TILE_COLS) return error.InvalidFrameHeader;
            ti.mi_col_starts[i] = start_sb << sb_shift;
            i += 1;
        }
        ti.mi_col_starts[i] = fh.mi_cols;
        ti.tile_cols = @intCast(i);

        const min_log2_tile_rows: u4 = if (min_log2_tiles > ti.tile_cols_log2) min_log2_tiles - ti.tile_cols_log2 else 0;
        ti.tile_rows_log2 = min_log2_tile_rows;
        while (ti.tile_rows_log2 < max_log2_tile_rows) {
            if (try br.readBit()) {
                ti.tile_rows_log2 += 1;
            } else {
                break;
            }
        }
        const tile_height_sb: u32 = (sb_rows + (@as(u32, 1) << ti.tile_rows_log2) - 1) >> ti.tile_rows_log2;
        i = 0;
        start_sb = 0;
        while (start_sb < sb_rows) : (start_sb += tile_height_sb) {
            if (i >= MAX_TILE_ROWS) return error.InvalidFrameHeader;
            ti.mi_row_starts[i] = start_sb << sb_shift;
            i += 1;
        }
        ti.mi_row_starts[i] = fh.mi_rows;
        ti.tile_rows = @intCast(i);
    } else {
        var widest_tile_sb: u32 = 0;
        var start_sb: u32 = 0;
        var i: usize = 0;
        while (start_sb < sb_cols) {
            if (i >= MAX_TILE_COLS) return error.InvalidFrameHeader;
            ti.mi_col_starts[i] = start_sb << sb_shift;
            const max_width = @min(sb_cols - start_sb, max_tile_width_sb);
            const width_in_sbs_minus_1 = try br.readNs(max_width);
            const size_sb = width_in_sbs_minus_1 + 1;
            widest_tile_sb = @max(size_sb, widest_tile_sb);
            start_sb += size_sb;
            i += 1;
        }
        ti.mi_col_starts[i] = fh.mi_cols;
        ti.tile_cols = @intCast(i);
        ti.tile_cols_log2 = tileLog2(1, ti.tile_cols);

        if (min_log2_tiles > 0) {
            max_tile_area_sb = (sb_rows * sb_cols) >> @intCast(min_log2_tiles + 1);
        } else {
            max_tile_area_sb = sb_rows * sb_cols;
        }
        const max_tile_height_sb = @max(max_tile_area_sb / @max(widest_tile_sb, 1), 1);

        start_sb = 0;
        i = 0;
        while (start_sb < sb_rows) {
            if (i >= MAX_TILE_ROWS) return error.InvalidFrameHeader;
            ti.mi_row_starts[i] = start_sb << sb_shift;
            const max_height = @min(sb_rows - start_sb, max_tile_height_sb);
            const height_in_sbs_minus_1 = try br.readNs(max_height);
            const size_sb = height_in_sbs_minus_1 + 1;
            start_sb += size_sb;
            i += 1;
        }
        ti.mi_row_starts[i] = fh.mi_rows;
        ti.tile_rows = @intCast(i);
        ti.tile_rows_log2 = tileLog2(1, ti.tile_rows);
    }

    if (ti.tile_cols_log2 > 0 or ti.tile_rows_log2 > 0) {
        const id_bits: u6 = @as(u6, ti.tile_rows_log2) + @as(u6, ti.tile_cols_log2);
        ti.context_update_tile_id = @truncate(try br.readDynamicBits(id_bits));
        ti.tile_size_bytes = @as(u4, @truncate(try br.readBits(2))) + 1;
    } else {
        ti.context_update_tile_id = 0;
        ti.tile_size_bytes = 0;
    }

    return ti;
}

fn parseQuantizationParams(br: *obu.BitReader, seq: *const obu.SequenceHeader) obu.ParseError!QuantizationParams {
    var qp = QuantizationParams{};
    qp.base_q_idx = @truncate(try br.readBits(8));
    qp.delta_q_y_dc = try readDeltaQ(br);

    if (seq.color_config.numPlanes() > 1) {
        qp.diff_uv_delta = if (seq.color_config.separate_uv_delta_q) try br.readBit() else false;
        qp.delta_q_u_dc = try readDeltaQ(br);
        qp.delta_q_u_ac = try readDeltaQ(br);
        if (qp.diff_uv_delta) {
            qp.delta_q_v_dc = try readDeltaQ(br);
            qp.delta_q_v_ac = try readDeltaQ(br);
        } else {
            qp.delta_q_v_dc = qp.delta_q_u_dc;
            qp.delta_q_v_ac = qp.delta_q_u_ac;
        }
    }

    qp.using_qmatrix = try br.readBit();
    if (qp.using_qmatrix) {
        qp.qm_y = @truncate(try br.readBits(4));
        qp.qm_u = @truncate(try br.readBits(4));
        qp.qm_v = if (!seq.color_config.separate_uv_delta_q) qp.qm_u else @truncate(try br.readBits(4));
    }
    return qp;
}

const segmentation_feature_bits = [SEG_LVL_MAX]u6{ 8, 6, 6, 6, 6, 3, 0, 0 };
const segmentation_feature_signed = [SEG_LVL_MAX]bool{ true, true, true, true, true, false, false, false };
const segmentation_feature_max = [SEG_LVL_MAX]i16{ 255, 63, 63, 63, 63, 7, 0, 0 };

fn parseSegmentationParams(br: *obu.BitReader, primary_ref_frame: u3) obu.ParseError!SegmentationParams {
    var sp = SegmentationParams{};
    sp.enabled = try br.readBit();
    if (!sp.enabled) return sp;

    if (primary_ref_frame == PRIMARY_REF_NONE) {
        sp.update_map = true;
        sp.temporal_update = false;
        sp.update_data = true;
    } else {
        sp.update_map = try br.readBit();
        if (sp.update_map) {
            sp.temporal_update = try br.readBit();
        }
        sp.update_data = try br.readBit();
    }

    if (sp.update_data) {
        for (0..MAX_SEGMENTS) |i| {
            for (0..SEG_LVL_MAX) |j| {
                const enabled = try br.readBit();
                sp.feature_enabled[i][j] = enabled;
                if (enabled) {
                    const bits = segmentation_feature_bits[j];
                    const limit = segmentation_feature_max[j];
                    if (bits > 0) {
                        if (segmentation_feature_signed[j]) {
                            const val: i32 = try br.readSu(bits + 1);
                            sp.feature_data[i][j] = @intCast(std.math.clamp(val, -@as(i32, limit), @as(i32, limit)));
                        } else {
                            const val: i32 = @intCast(try br.readDynamicBits(bits));
                            sp.feature_data[i][j] = @intCast(std.math.clamp(val, 0, @as(i32, limit)));
                        }
                    } else {
                        sp.feature_data[i][j] = 0;
                    }
                }
            }
        }
    }
    return sp;
}

fn computeCodedLossless(qp: *const QuantizationParams, sp: *const SegmentationParams) bool {
    if (qp.delta_q_y_dc != 0 or qp.delta_q_u_dc != 0 or qp.delta_q_u_ac != 0 or
        qp.delta_q_v_dc != 0 or qp.delta_q_v_ac != 0)
    {
        return false;
    }
    if (!sp.enabled) return qp.base_q_idx == 0;
    for (0..MAX_SEGMENTS) |seg| {
        var qindex: i32 = qp.base_q_idx;
        if (sp.feature_enabled[seg][0]) {
            qindex = std.math.clamp(qindex + sp.feature_data[seg][0], 0, 255);
        }
        if (qindex != 0) return false;
    }
    return true;
}

fn parseLoopFilterParams(br: *obu.BitReader, seq: *const obu.SequenceHeader, coded_lossless: bool, allow_intrabc: bool) obu.ParseError!LoopFilterParams {
    var lf = LoopFilterParams{};
    if (coded_lossless or allow_intrabc) return lf;

    lf.loop_filter_level[0] = @truncate(try br.readBits(6));
    lf.loop_filter_level[1] = @truncate(try br.readBits(6));
    if (seq.color_config.numPlanes() > 1) {
        if (lf.loop_filter_level[0] != 0 or lf.loop_filter_level[1] != 0) {
            lf.loop_filter_level[2] = @truncate(try br.readBits(6));
            lf.loop_filter_level[3] = @truncate(try br.readBits(6));
        }
    }
    lf.loop_filter_sharpness = @truncate(try br.readBits(3));
    lf.loop_filter_delta_enabled = try br.readBit();
    if (lf.loop_filter_delta_enabled) {
        lf.loop_filter_delta_update = try br.readBit();
        if (lf.loop_filter_delta_update) {
            for (0..NUM_REF_FRAMES) |i| {
                if (try br.readBit()) {
                    lf.loop_filter_ref_deltas[i] = @intCast(try br.readSu(7));
                }
            }
            for (0..2) |i| {
                if (try br.readBit()) {
                    lf.loop_filter_mode_deltas[i] = @intCast(try br.readSu(7));
                }
            }
        }
    }
    return lf;
}

fn parseCdefParams(br: *obu.BitReader, seq: *const obu.SequenceHeader, coded_lossless: bool, allow_intrabc: bool) obu.ParseError!CdefParams {
    var cdef = CdefParams{};
    if (coded_lossless or allow_intrabc or !seq.enable_cdef) {
        return cdef;
    }

    cdef.cdef_damping = @as(u4, @truncate(try br.readBits(2))) + 3;
    cdef.cdef_bits = @truncate(try br.readBits(2));
    const count: usize = @as(usize, 1) << cdef.cdef_bits;
    for (0..count) |i| {
        cdef.cdef_y_pri_strength[i] = @truncate(try br.readBits(4));
        const y_sec: u4 = @truncate(try br.readBits(2));
        cdef.cdef_y_sec_strength[i] = if (y_sec == 3) 4 else y_sec;
        if (seq.color_config.numPlanes() > 1) {
            cdef.cdef_uv_pri_strength[i] = @truncate(try br.readBits(4));
            const uv_sec: u4 = @truncate(try br.readBits(2));
            cdef.cdef_uv_sec_strength[i] = if (uv_sec == 3) 4 else uv_sec;
        }
    }
    return cdef;
}

fn parseLrParams(br: *obu.BitReader, seq: *const obu.SequenceHeader, all_lossless: bool, allow_intrabc: bool) obu.ParseError!LoopRestorationParams {
    var lr = LoopRestorationParams{};
    if (all_lossless or allow_intrabc or !seq.enable_restoration) {
        return lr;
    }

    const num_planes = seq.color_config.numPlanes();
    var uses_chroma_lr = false;
    for (0..num_planes) |p| {
        const lr_type: FrameRestorationType = @enumFromInt(@as(u2, @truncate(try br.readBits(2))));
        lr.frame_restoration_type[p] = lr_type;
        if (lr_type != .none) {
            lr.uses_lr = true;
            if (p > 0) uses_chroma_lr = true;
        }
    }

    if (lr.uses_lr) {
        var lr_unit_shift: u4 = 0;
        if (seq.use_128x128_superblock) {
            lr_unit_shift = if (try br.readBit()) 2 else 1;
        } else {
            lr_unit_shift = if (try br.readBit()) 1 else 0;
            if (lr_unit_shift != 0) {
                if (try br.readBit()) lr_unit_shift += 1;
            }
        }
        lr.loop_restoration_size[0] = @as(u16, 64) << @intCast(lr_unit_shift);
        const lr_uv_shift: u4 = if (seq.color_config.subsampling_x and seq.color_config.subsampling_y and uses_chroma_lr)
            (if (try br.readBit()) 1 else 0)
        else
            0;
        lr.loop_restoration_size[1] = lr.loop_restoration_size[0] >> @intCast(lr_uv_shift);
        lr.loop_restoration_size[2] = lr.loop_restoration_size[1];
    }
    return lr;
}

/// Parses an AV1 `OBU_FRAME_HEADER` (or the header prefix of `OBU_FRAME`) per AV1 Spec Section 5.9.2.
pub fn parseFrameHeader(payload: []const u8, seq: *const obu.SequenceHeader) obu.ParseError!FrameHeader {
    var br = obu.BitReader{ .bytes = payload };
    var fh = FrameHeader{};

    const id_len: u6 = if (seq.frame_id_numbers_present)
        @as(u6, seq.additional_frame_id_length_minus_1) + @as(u6, seq.delta_frame_id_length_minus_2) + 3
    else
        0;
    const all_frames: u8 = 0xFF;

    var frame_is_intra: bool = true;

    if (seq.reduced_still_picture_header) {
        fh.show_existing_frame = false;
        fh.frame_type = .key_frame;
        frame_is_intra = true;
        fh.show_frame = true;
        fh.showable_frame = false;
        fh.error_resilient_mode = true;
    } else {
        fh.show_existing_frame = try br.readBit();
        if (fh.show_existing_frame) {
            fh.frame_to_show_map_idx = @truncate(try br.readBits(3));
            if (seq.decoder_model_info_present and !seq.timing_info.equal_picture_interval) {
                const n: u6 = @as(u6, seq.decoder_model_info.frame_presentation_time_length_minus_1) + 1;
                _ = try br.readDynamicBits(n);
            }
            if (seq.frame_id_numbers_present) {
                _ = try br.readDynamicBits(id_len);
            }
            fh.header_bit_len = br.bit_pos;
            fh.tile_group_offset = br.byteOffset();
            return fh;
        }

        fh.frame_type = @enumFromInt(@as(u2, @truncate(try br.readBits(2))));
        frame_is_intra = (fh.frame_type == .key_frame or fh.frame_type == .intra_only_frame);
        fh.show_frame = try br.readBit();
        if (fh.show_frame and seq.decoder_model_info_present and !seq.timing_info.equal_picture_interval) {
            const n: u6 = @as(u6, seq.decoder_model_info.frame_presentation_time_length_minus_1) + 1;
            _ = try br.readDynamicBits(n);
        }
        if (fh.show_frame) {
            fh.showable_frame = (fh.frame_type != .key_frame);
        } else {
            fh.showable_frame = try br.readBit();
        }
        if (fh.frame_type == .switch_frame or (fh.frame_type == .key_frame and fh.show_frame)) {
            fh.error_resilient_mode = true;
        } else {
            fh.error_resilient_mode = try br.readBit();
        }
    }

    fh.disable_cdf_update = try br.readBit();
    if (seq.seq_force_screen_content_tools == obu.SELECT_SCREEN_CONTENT_TOOLS) {
        fh.allow_screen_content_tools = try br.readBit();
    } else {
        fh.allow_screen_content_tools = (seq.seq_force_screen_content_tools != 0);
    }
    if (fh.allow_screen_content_tools) {
        if (seq.seq_force_integer_mv == obu.SELECT_INTEGER_MV) {
            fh.force_integer_mv = try br.readBit();
        } else {
            fh.force_integer_mv = (seq.seq_force_integer_mv != 0);
        }
    } else {
        fh.force_integer_mv = false;
    }
    if (frame_is_intra) {
        fh.force_integer_mv = true;
    }

    if (seq.frame_id_numbers_present) {
        fh.current_frame_id = try br.readDynamicBits(id_len);
    }

    if (fh.frame_type == .switch_frame) {
        fh.frame_size_override_flag = true;
    } else if (seq.reduced_still_picture_header) {
        fh.frame_size_override_flag = false;
    } else {
        fh.frame_size_override_flag = try br.readBit();
    }

    fh.order_hint = @truncate(try br.readDynamicBits(seq.order_hint_bits));
    if (frame_is_intra or fh.error_resilient_mode) {
        fh.primary_ref_frame = PRIMARY_REF_NONE;
    } else {
        fh.primary_ref_frame = @truncate(try br.readBits(3));
    }

    if (seq.decoder_model_info_present) {
        const buffer_removal_time_present = try br.readBit();
        if (buffer_removal_time_present) {
            const n: u6 = @as(u6, seq.decoder_model_info.buffer_removal_time_length_minus_1) + 1;
            var op_num: usize = 0;
            while (op_num < seq.operating_points_cnt) : (op_num += 1) {
                if (seq.operating_points[op_num].decoder_model_present) {
                    _ = try br.readDynamicBits(n);
                }
            }
        }
    }

    if (fh.frame_type == .switch_frame or (fh.frame_type == .key_frame and fh.show_frame)) {
        fh.refresh_frame_flags = all_frames;
    } else {
        fh.refresh_frame_flags = @truncate(try br.readBits(8));
    }

    if (!frame_is_intra or fh.refresh_frame_flags != all_frames) {
        if (fh.error_resilient_mode and seq.enable_order_hint) {
            for (0..NUM_REF_FRAMES) |i| {
                fh.ref_order_hint[i] = @truncate(try br.readDynamicBits(seq.order_hint_bits));
            }
        }
    }

    if (frame_is_intra) {
        try parseFrameSize(&br, seq, &fh);
        try parseRenderSize(&br, &fh);
        if (fh.allow_screen_content_tools and fh.upscaled_width == fh.frame_width) {
            fh.allow_intrabc = try br.readBit();
        }
    } else {
        const frame_refs_short_signaling = if (seq.enable_order_hint) try br.readBit() else false;
        if (frame_refs_short_signaling) {
            _ = try br.readBits(3); // last_frame_idx
            _ = try br.readBits(3); // gold_frame_idx
        }
        for (0..REFS_PER_FRAME) |i| {
            if (!frame_refs_short_signaling) {
                fh.ref_frame_idx[i] = @truncate(try br.readBits(3));
            }
            if (seq.frame_id_numbers_present) {
                const n: u6 = @as(u6, seq.delta_frame_id_length_minus_2) + 2;
                _ = try br.readDynamicBits(n);
            }
        }

        if (fh.frame_size_override_flag and !fh.error_resilient_mode) {
            var found_ref = false;
            for (0..REFS_PER_FRAME) |_| {
                found_ref = try br.readBit();
                if (found_ref) break;
            }
            if (!found_ref) {
                try parseFrameSize(&br, seq, &fh);
                try parseRenderSize(&br, &fh);
            } else {
                fh.frame_width = seq.max_frame_width;
                fh.frame_height = seq.max_frame_height;
                try parseSuperresAndImageSize(&br, seq, &fh);
                fh.render_width = fh.upscaled_width;
                fh.render_height = fh.frame_height;
            }
        } else {
            try parseFrameSize(&br, seq, &fh);
            try parseRenderSize(&br, &fh);
        }

        fh.allow_high_precision_mv = if (fh.force_integer_mv) false else try br.readBit();
        const is_filter_switchable = try br.readBit();
        fh.interpolation_filter = if (is_filter_switchable)
            .switchable
        else
            @enumFromInt(@as(u3, @truncate(try br.readBits(2))));
        fh.is_motion_mode_switchable = try br.readBit();
        fh.use_ref_frame_mvs = if (fh.error_resilient_mode or !seq.enable_ref_frame_mvs)
            false
        else
            try br.readBit();
    }

    if (seq.reduced_still_picture_header or fh.disable_cdf_update) {
        fh.disable_frame_end_update_cdf = true;
    } else {
        fh.disable_frame_end_update_cdf = try br.readBit();
    }

    fh.tile_info = try parseTileInfo(&br, seq, &fh);
    fh.quantization = try parseQuantizationParams(&br, seq);
    fh.segmentation = try parseSegmentationParams(&br, fh.primary_ref_frame);

    if (fh.quantization.base_q_idx > 0) {
        fh.delta_q.delta_q_present = try br.readBit();
        if (fh.delta_q.delta_q_present) {
            fh.delta_q.delta_q_res = @truncate(try br.readBits(2));
        }
    }
    if (fh.delta_q.delta_q_present) {
        if (!fh.allow_intrabc) {
            fh.delta_lf.delta_lf_present = try br.readBit();
        }
        if (fh.delta_lf.delta_lf_present) {
            fh.delta_lf.delta_lf_res = @truncate(try br.readBits(2));
            fh.delta_lf.delta_lf_multi = try br.readBit();
        }
    }

    fh.coded_lossless = computeCodedLossless(&fh.quantization, &fh.segmentation);
    fh.all_lossless = fh.coded_lossless and (fh.frame_width == fh.upscaled_width);

    fh.loop_filter = try parseLoopFilterParams(&br, seq, fh.coded_lossless, fh.allow_intrabc);
    fh.cdef = try parseCdefParams(&br, seq, fh.coded_lossless, fh.allow_intrabc);
    fh.lr = try parseLrParams(&br, seq, fh.all_lossless, fh.allow_intrabc);

    if (fh.coded_lossless) {
        fh.tx_mode = .only_4x4;
    } else {
        fh.tx_mode = if (try br.readBit()) .select else .largest;
    }

    fh.reference_select = if (frame_is_intra) false else try br.readBit();

    if (frame_is_intra or fh.error_resilient_mode or !seq.enable_warped_motion) {
        fh.allow_warped_motion = false;
    } else {
        fh.allow_warped_motion = try br.readBit();
    }

    fh.reduced_tx_set = try br.readBit();

    fh.header_bit_len = br.bit_pos;
    fh.tile_group_offset = br.byteOffset();
    return fh;
}

test "FrameHeader reduced still picture key frame with tiles, quant, loop filter, and CDEF" {
    const seq = obu.SequenceHeader{
        .seq_profile = 0,
        .still_picture = true,
        .reduced_still_picture_header = true,
        .frame_width_bits = 10,
        .frame_height_bits = 10,
        .max_frame_width = 640,
        .max_frame_height = 480,
        .use_128x128_superblock = false,
        .enable_cdef = true,
        .enable_restoration = true,
        .color_config = .{ .bit_depth = 8, .mono_chrome = false, .separate_uv_delta_q = true },
    };

    var bw = obu.TestBitWriter{};
    bw.writeBit(false); // disable_cdf_update
    bw.writeBit(false); // allow_screen_content_tools
    bw.writeBit(true); // render_and_frame_size_different
    bw.writeBits(1279, 16); // render_width = 1280
    bw.writeBits(719, 16); // render_height = 720
    // tile_info: 640x480 -> sbCols=10, sbRows=8 (64x64 SB). uniform=1, cols_log2=1 (2 cols), rows_log2=0 (1 row)
    bw.writeBit(true); // uniform_tile_spacing
    bw.writeBit(true); // increment tile_cols_log2 -> 1
    bw.writeBit(false); // stop cols_log2
    bw.writeBit(false); // stop rows_log2 (0)
    bw.writeBits(1, 1); // context_update_tile_id = 1 (1 bit = 1+0)
    bw.writeBits(2, 2); // tile_size_bytes_minus_1 = 2 -> 3 bytes
    // quantization_params
    bw.writeBits(128, 8); // base_q_idx = 128
    bw.writeBit(true); // delta_q_y_dc present
    bw.writeSu(-4, 7); // delta_q_y_dc = -4
    bw.writeBit(true); // diff_uv_delta = true
    bw.writeBit(true); // delta_q_u_dc present
    bw.writeSu(2, 7);
    bw.writeBit(false); // delta_q_u_ac = 0
    bw.writeBit(false); // delta_q_v_dc = 0
    bw.writeBit(true); // delta_q_v_ac present
    bw.writeSu(-3, 7);
    bw.writeBit(true); // using_qmatrix
    bw.writeBits(5, 4); // qm_y
    bw.writeBits(6, 4); // qm_u
    bw.writeBits(7, 4); // qm_v
    // segmentation_params
    bw.writeBit(false); // segmentation_enabled = false
    // delta_q / delta_lf
    bw.writeBit(false); // delta_q_present = false
    // loop_filter_params
    bw.writeBits(12, 6); // level[0]
    bw.writeBits(14, 6); // level[1]
    bw.writeBits(8, 6); // level[2]
    bw.writeBits(9, 6); // level[3]
    bw.writeBits(3, 3); // sharpness
    bw.writeBit(true); // delta_enabled
    bw.writeBit(true); // delta_update
    // 8 ref deltas: update only ref 0 to 2
    bw.writeBit(true);
    bw.writeSu(2, 7);
    for (1..8) |_| bw.writeBit(false);
    // 2 mode deltas: update mode 1 to -1
    bw.writeBit(false);
    bw.writeBit(true);
    bw.writeSu(-1, 7);
    // cdef_params
    bw.writeBits(2, 2); // cdef_damping = 2 + 3 = 5
    bw.writeBits(1, 2); // cdef_bits = 1 -> 2 strengths
    bw.writeBits(9, 4); // y_pri[0]
    bw.writeBits(3, 2); // y_sec[0] -> decoded 4
    bw.writeBits(5, 4); // uv_pri[0]
    bw.writeBits(1, 2); // uv_sec[0] -> 1
    bw.writeBits(3, 4); // y_pri[1]
    bw.writeBits(2, 2); // y_sec[1] -> 2
    bw.writeBits(2, 4); // uv_pri[1]
    bw.writeBits(0, 2); // uv_sec[1] -> 0
    // lr_params: plane 0=wiener, plane 1=none, plane 2=none
    bw.writeBits(1, 2);
    bw.writeBits(0, 2);
    bw.writeBits(0, 2);
    bw.writeBit(true); // lr_unit_shift = 1
    bw.writeBit(true); // lr_unit_extra_shift = 1 -> shift = 2 -> size 256
    // tx_mode
    bw.writeBit(true); // select
    // reduced_tx_set
    bw.writeBit(true);

    const fh = try parseFrameHeader(bw.bytes(), &seq);
    try std.testing.expectEqual(FrameType.key_frame, fh.frame_type);
    try std.testing.expect(fh.show_frame);
    try std.testing.expect(fh.error_resilient_mode);
    try std.testing.expect(!fh.disable_cdf_update);
    try std.testing.expectEqual(@as(u32, 640), fh.frame_width);
    try std.testing.expectEqual(@as(u32, 480), fh.frame_height);
    try std.testing.expectEqual(@as(u32, 1280), fh.render_width);
    try std.testing.expectEqual(@as(u32, 720), fh.render_height);
    try std.testing.expectEqual(@as(u8, 2), fh.tile_info.tile_cols);
    try std.testing.expectEqual(@as(u8, 1), fh.tile_info.tile_rows);
    try std.testing.expectEqual(@as(u4, 1), fh.tile_info.tile_cols_log2);
    try std.testing.expectEqual(@as(u4, 0), fh.tile_info.tile_rows_log2);
    try std.testing.expectEqual(@as(u4, 3), fh.tile_info.tile_size_bytes);
    try std.testing.expectEqual(@as(u8, 128), fh.quantization.base_q_idx);
    try std.testing.expectEqual(@as(i8, -4), fh.quantization.delta_q_y_dc);
    try std.testing.expectEqual(@as(i8, 2), fh.quantization.delta_q_u_dc);
    try std.testing.expectEqual(@as(i8, -3), fh.quantization.delta_q_v_ac);
    try std.testing.expectEqual(@as(u4, 7), fh.quantization.qm_v);
    try std.testing.expectEqual(@as(u6, 12), fh.loop_filter.loop_filter_level[0]);
    try std.testing.expectEqual(@as(u6, 9), fh.loop_filter.loop_filter_level[3]);
    try std.testing.expectEqual(@as(i8, 2), fh.loop_filter.loop_filter_ref_deltas[0]);
    try std.testing.expectEqual(@as(i8, -1), fh.loop_filter.loop_filter_mode_deltas[1]);
    try std.testing.expectEqual(@as(u4, 5), fh.cdef.cdef_damping);
    try std.testing.expectEqual(@as(u2, 1), fh.cdef.cdef_bits);
    try std.testing.expectEqual(@as(u4, 9), fh.cdef.cdef_y_pri_strength[0]);
    try std.testing.expectEqual(@as(u4, 4), fh.cdef.cdef_y_sec_strength[0]);
    try std.testing.expectEqual(@as(u4, 2), fh.cdef.cdef_uv_pri_strength[1]);
    try std.testing.expectEqual(FrameRestorationType.wiener, fh.lr.frame_restoration_type[0]);
    try std.testing.expectEqual(@as(u16, 256), fh.lr.loop_restoration_size[0]);
    try std.testing.expectEqual(TxMode.select, fh.tx_mode);
    try std.testing.expect(fh.reduced_tx_set);
}

test "FrameHeader inter frame and show_existing_frame" {
    const seq = obu.SequenceHeader{
        .seq_profile = 0,
        .still_picture = false,
        .reduced_still_picture_header = false,
        .frame_width_bits = 9,
        .frame_height_bits = 9,
        .max_frame_width = 320,
        .max_frame_height = 240,
        .enable_order_hint = true,
        .order_hint_bits = 6,
        .enable_warped_motion = true,
        .enable_ref_frame_mvs = true,
        .enable_cdef = false,
        .enable_restoration = false,
        .color_config = .{ .bit_depth = 8, .mono_chrome = true },
    };

    // show_existing_frame = true, map_idx = 5
    var bw_exist = obu.TestBitWriter{};
    bw_exist.writeBit(true);
    bw_exist.writeBits(5, 3);
    const fh_exist = try parseFrameHeader(bw_exist.bytes(), &seq);
    try std.testing.expect(fh_exist.show_existing_frame);
    try std.testing.expectEqual(@as(u3, 5), fh_exist.frame_to_show_map_idx);

    // inter_frame
    var bw = obu.TestBitWriter{};
    bw.writeBit(false); // show_existing_frame
    bw.writeBits(1, 2); // inter_frame
    bw.writeBit(true); // show_frame
    bw.writeBit(false); // error_resilient_mode
    bw.writeBit(false); // disable_cdf_update
    bw.writeBit(false); // allow_screen_content_tools
    bw.writeBit(false); // frame_size_override_flag
    bw.writeBits(17, 6); // order_hint = 17
    bw.writeBits(2, 3); // primary_ref_frame = 2
    bw.writeBits(0x01, 8); // refresh_frame_flags
    bw.writeBit(false); // frame_refs_short_signaling
    for (0..7) |i| bw.writeBits(@intCast(i), 3); // ref_frame_idx
    bw.writeBit(false); // render_and_frame_size_different
    bw.writeBit(true); // allow_high_precision_mv
    bw.writeBit(true); // is_filter_switchable -> switchable
    bw.writeBit(true); // is_motion_mode_switchable
    bw.writeBit(true); // use_ref_frame_mvs
    bw.writeBit(false); // disable_frame_end_update_cdf
    // tile_info: 320x240 -> 5x4 SBs, uniform, 1x1 tile
    bw.writeBit(true);
    bw.writeBit(false); // cols_log2 = 0
    bw.writeBit(false); // rows_log2 = 0
    // quant: monochrome, base_q_idx = 64, delta_y_dc = 0, no qmatrix
    bw.writeBits(64, 8);
    bw.writeBit(false);
    bw.writeBit(false);
    // segmentation = false
    bw.writeBit(false);
    // delta_q = false
    bw.writeBit(false);
    // loop_filter: 0, 0, sharp=0, delta_enabled=false
    bw.writeBits(0, 6);
    bw.writeBits(0, 6);
    bw.writeBits(0, 3);
    bw.writeBit(false);
    // tx_mode = largest (0)
    bw.writeBit(false);
    // reference_select = true
    bw.writeBit(true);
    // allow_warped_motion = true
    bw.writeBit(true);
    // reduced_tx_set = false
    bw.writeBit(false);

    const fh = try parseFrameHeader(bw.bytes(), &seq);
    try std.testing.expectEqual(FrameType.inter_frame, fh.frame_type);
    try std.testing.expectEqual(@as(u8, 17), fh.order_hint);
    try std.testing.expectEqual(@as(u3, 2), fh.primary_ref_frame);
    try std.testing.expectEqual(@as(u3, 6), fh.ref_frame_idx[6]);
    try std.testing.expect(fh.allow_high_precision_mv);
    try std.testing.expectEqual(InterpolationFilter.switchable, fh.interpolation_filter);
    try std.testing.expect(fh.use_ref_frame_mvs);
    try std.testing.expect(fh.reference_select);
    try std.testing.expect(fh.allow_warped_motion);
    try std.testing.expectEqual(@as(u8, 1), fh.tile_info.tile_cols);
    try std.testing.expectEqual(@as(u8, 1), fh.tile_info.tile_rows);
}
