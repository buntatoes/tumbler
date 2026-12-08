// SPDX-License-Identifier: BlueOak-1.0.0
// Copyright (c) 2026 buntatoes
//
// Tumbler independent AV1 decoder (libdav1d v7 C-ABI compatibility layer, not affiliated with VideoLAN or dav1d).

const std = @import("std");
const obu = @import("obu.zig");
const frame = @import("frame.zig");
const recon = @import("recon.zig");
const tile = @import("tile.zig");

const c_alloc = std.heap.c_allocator;

// POSIX negated error codes matching DAV1D_ERR(e) on Linux/Unix.
pub const ERR_ENOENT: c_int = -2;
pub const ERR_EAGAIN: c_int = -11;
pub const ERR_ENOMEM: c_int = -12;
pub const ERR_EINVAL: c_int = -22;

pub const DAV1D_API_VERSION_MAJOR: c_uint = 7;
pub const DAV1D_API_VERSION_MINOR: c_uint = 0;
pub const DAV1D_API_VERSION_PATCH: c_uint = 0;

pub const DAV1D_MAX_CDEF_STRENGTHS: usize = 8;
pub const DAV1D_MAX_OPERATING_POINTS: usize = 32;
pub const DAV1D_MAX_TILE_COLS: usize = 64;
pub const DAV1D_MAX_TILE_ROWS: usize = 64;
pub const DAV1D_MAX_SEGMENTS: usize = 8;
pub const DAV1D_NUM_REF_FRAMES: usize = 8;
pub const DAV1D_PRIMARY_REF_NONE: usize = 7;
pub const DAV1D_REFS_PER_FRAME: usize = 7;
pub const DAV1D_TOTAL_REFS_PER_FRAME: usize = DAV1D_REFS_PER_FRAME + 1;

pub const DAV1D_MAX_THREADS: c_int = 256;
pub const DAV1D_MAX_FRAME_DELAY: c_int = 256;
pub const DAV1D_PICTURE_ALIGNMENT: usize = 64;

pub const DAV1D_PIXEL_LAYOUT_I400: c_uint = 0;
pub const DAV1D_PIXEL_LAYOUT_I420: c_uint = 1;
pub const DAV1D_PIXEL_LAYOUT_I422: c_uint = 2;
pub const DAV1D_PIXEL_LAYOUT_I444: c_uint = 3;

pub const DAV1D_INLOOPFILTER_NONE: c_uint = 0;
pub const DAV1D_INLOOPFILTER_DEBLOCK: c_uint = 1;
pub const DAV1D_INLOOPFILTER_CDEF: c_uint = 2;
pub const DAV1D_INLOOPFILTER_RESTORATION: c_uint = 4;
pub const DAV1D_INLOOPFILTER_ALL: c_uint = 7;

pub const DAV1D_DECODEFRAMETYPE_ALL: c_uint = 0;
pub const DAV1D_DECODEFRAMETYPE_REFERENCE: c_uint = 1;
pub const DAV1D_DECODEFRAMETYPE_INTRA: c_uint = 2;
pub const DAV1D_DECODEFRAMETYPE_KEY: c_uint = 3;

pub const DAV1D_EVENT_FLAG_NEW_SEQUENCE: c_uint = 1 << 0;
pub const DAV1D_EVENT_FLAG_NEW_OP_PARAMS_INFO: c_uint = 1 << 1;

pub const FreeCallback = *const fn (buf: ?[*]const u8, cookie: ?*anyopaque) callconv(.c) void;
pub const AllocPictureCallback = *const fn (pic: *Dav1dPicture, cookie: ?*anyopaque) callconv(.c) c_int;
pub const ReleasePictureCallback = *const fn (pic: *Dav1dPicture, cookie: ?*anyopaque) callconv(.c) void;

// ============================================================================
// Reference Counting
// ============================================================================

pub const Dav1dRef = struct {
    ref_count: std.atomic.Value(usize),
    alloc: std.mem.Allocator,
    data: ?*anyopaque,
    cookie: ?*anyopaque,
    destroy_fn: *const fn (alloc: std.mem.Allocator, data: ?*anyopaque, cookie: ?*anyopaque) void,

    fn create(
        alloc: std.mem.Allocator,
        data: ?*anyopaque,
        cookie: ?*anyopaque,
        destroy_fn: *const fn (alloc: std.mem.Allocator, data: ?*anyopaque, cookie: ?*anyopaque) void,
    ) !*Dav1dRef {
        const r = try alloc.create(Dav1dRef);
        r.* = .{
            .ref_count = std.atomic.Value(usize).init(1),
            .alloc = alloc,
            .data = data,
            .cookie = cookie,
            .destroy_fn = destroy_fn,
        };
        return r;
    }

    pub fn retain(self: *Dav1dRef) *Dav1dRef {
        _ = self.ref_count.fetchAdd(1, .monotonic);
        return self;
    }

    pub fn release(self: *Dav1dRef) void {
        if (self.ref_count.fetchSub(1, .acq_rel) == 1) {
            const alloc = self.alloc;
            self.destroy_fn(alloc, self.data, self.cookie);
            alloc.destroy(self);
        }
    }
};

fn retainOpt(r: ?*Dav1dRef) ?*Dav1dRef {
    return if (r) |ptr| ptr.retain() else null;
}

fn releaseOpt(r: *?*Dav1dRef) void {
    if (r.*) |ptr| {
        ptr.release();
        r.* = null;
    }
}

// ============================================================================
// C-ABI Struct Definitions (exact libdav1d v7 layout)
// ============================================================================

pub const Dav1dUserData = extern struct {
    data: ?[*]const u8 = null,
    ref: ?*Dav1dRef = null,
};

pub const Dav1dDataProps = extern struct {
    timestamp: i64 = std.math.minInt(i64),
    duration: i64 = 0,
    offset: i64 = -1,
    size: usize = 0,
    user_data: Dav1dUserData = .{},
};

pub const Dav1dData = extern struct {
    data: ?[*]const u8 = null,
    sz: usize = 0,
    ref: ?*Dav1dRef = null,
    m: Dav1dDataProps = .{},
};

pub const Dav1dWarpedMotionParamsUP = extern struct {
    alpha: i16 = 0,
    beta: i16 = 0,
    gamma: i16 = 0,
    delta: i16 = 0,
};

pub const Dav1dWarpedMotionParamsU = extern union {
    p: Dav1dWarpedMotionParamsUP,
    abcd: [4]i16,
};

pub const Dav1dWarpedMotionParams = extern struct {
    type: c_uint = 0,
    matrix: [6]i32 = .{ 0, 0, 0, 0, 0, 0 },
    u: Dav1dWarpedMotionParamsU = .{ .abcd = .{ 0, 0, 0, 0 } },
};

pub const Dav1dContentLightLevel = extern struct {
    max_content_light_level: c_int = 0,
    max_frame_average_light_level: c_int = 0,
};

pub const Dav1dMasteringDisplay = extern struct {
    primaries: [3][2]u16 = @splat(.{ 0, 0 }),
    white_point: [2]u16 = .{ 0, 0 },
    max_luminance: u32 = 0,
    min_luminance: u32 = 0,
};

pub const Dav1dITUTT35 = extern struct {
    country_code: u8 = 0,
    country_code_extension_byte: u8 = 0,
    payload_size: usize = 0,
    payload: ?[*]u8 = null,
};

pub const Dav1dSequenceHeaderOperatingPoint = extern struct {
    major_level: c_int = 0,
    minor_level: c_int = 0,
    initial_display_delay: c_int = 0,
    idc: c_int = 0,
    tier: c_int = 0,
    decoder_model_param_present: c_int = 0,
    display_model_param_present: c_int = 0,
};

pub const Dav1dSequenceHeaderOperatingParameterInfo = extern struct {
    decoder_buffer_delay: c_int = 0,
    encoder_buffer_delay: c_int = 0,
    low_delay_mode: c_int = 0,
};

pub const Dav1dSequenceHeader = extern struct {
    profile: c_int = 0,
    max_width: c_int = 0,
    max_height: c_int = 0,
    layout: c_uint = DAV1D_PIXEL_LAYOUT_I420,
    pri: c_uint = 2,
    trc: c_uint = 2,
    mtrx: c_uint = 2,
    chr: c_uint = 0,
    hbd: c_int = 0,
    color_range: c_int = 0,

    num_operating_points: c_int = 1,
    operating_points: [DAV1D_MAX_OPERATING_POINTS]Dav1dSequenceHeaderOperatingPoint = @splat(.{}),

    still_picture: c_int = 0,
    reduced_still_picture_header: c_int = 0,
    timing_info_present: c_int = 0,
    num_units_in_tick: c_int = 0,
    time_scale: c_int = 0,
    equal_picture_interval: c_int = 0,
    num_ticks_per_picture: c_uint = 0,
    decoder_model_info_present: c_int = 0,
    encoder_decoder_buffer_delay_length: c_int = 0,
    num_units_in_decoding_tick: c_int = 0,
    buffer_removal_delay_length: c_int = 0,
    frame_presentation_delay_length: c_int = 0,
    display_model_info_present: c_int = 0,
    width_n_bits: c_int = 0,
    height_n_bits: c_int = 0,
    frame_id_numbers_present: c_int = 0,
    delta_frame_id_n_bits: c_int = 0,
    frame_id_n_bits: c_int = 0,
    sb128: c_int = 0,
    filter_intra: c_int = 0,
    intra_edge_filter: c_int = 0,
    inter_intra: c_int = 0,
    masked_compound: c_int = 0,
    warped_motion: c_int = 0,
    dual_filter: c_int = 0,
    order_hint: c_int = 0,
    jnt_comp: c_int = 0,
    ref_frame_mvs: c_int = 0,
    screen_content_tools: c_uint = 2,
    force_integer_mv: c_uint = 2,
    order_hint_n_bits: c_int = 0,
    super_res: c_int = 0,
    cdef: c_int = 0,
    restoration: c_int = 0,
    ss_hor: c_int = 1,
    ss_ver: c_int = 1,
    monochrome: c_int = 0,
    color_description_present: c_int = 0,
    separate_uv_delta_q: c_int = 0,
    film_grain_present: c_int = 0,

    operating_parameter_info: [DAV1D_MAX_OPERATING_POINTS]Dav1dSequenceHeaderOperatingParameterInfo = @splat(.{}),
};

pub const Dav1dSegmentationData = extern struct {
    delta_q: c_int = 0,
    delta_lf_y_v: c_int = 0,
    delta_lf_y_h: c_int = 0,
    delta_lf_u: c_int = 0,
    delta_lf_v: c_int = 0,
    ref: c_int = -1,
    skip: c_int = 0,
    globalmv: c_int = 0,
};

pub const Dav1dSegmentationDataSet = extern struct {
    d: [DAV1D_MAX_SEGMENTS]Dav1dSegmentationData = @splat(.{}),
    preskip: c_int = 0,
    last_active_segid: c_int = 0,
};

pub const Dav1dLoopfilterModeRefDeltas = extern struct {
    mode_delta: [2]c_int = .{ 0, 0 },
    ref_delta: [DAV1D_TOTAL_REFS_PER_FRAME]c_int = .{ 1, 0, 0, 0, -1, 0, -1, -1 },
};

pub const Dav1dFilmGrainData = extern struct {
    seed: c_uint = 0,
    num_y_points: c_int = 0,
    y_points: [14][2]u8 = @splat(.{ 0, 0 }),
    chroma_scaling_from_luma: c_int = 0,
    num_uv_points: [2]c_int = .{ 0, 0 },
    uv_points: [2][10][2]u8 = @splat(@splat(.{ 0, 0 })),
    scaling_shift: c_int = 0,
    ar_coeff_lag: c_int = 0,
    ar_coeffs_y: [24]i8 = @splat(0),
    ar_coeffs_uv: [2][28]i8 = @splat(@splat(0)),
    ar_coeff_shift: u64 = 0,
    grain_scale_shift: c_int = 0,
    uv_mult: [2]c_int = .{ 0, 0 },
    uv_luma_mult: [2]c_int = .{ 0, 0 },
    uv_offset: [2]c_int = .{ 0, 0 },
    overlap_flag: c_int = 0,
    clip_to_restricted_range: c_int = 0,
};

pub const Dav1dFrameHeaderFilmGrain = extern struct {
    data: Dav1dFilmGrainData = .{},
    present: c_int = 0,
    update: c_int = 0,
};

pub const Dav1dFrameHeaderOperatingPoint = extern struct {
    buffer_removal_time: c_int = 0,
};

pub const Dav1dFrameHeaderSuperRes = extern struct {
    width_scale_denominator: c_int = 8,
    enabled: c_int = 0,
};

pub const Dav1dFrameHeaderTiling = extern struct {
    uniform: c_int = 1,
    n_bytes: c_uint = 0,
    min_log2_cols: c_int = 0,
    max_log2_cols: c_int = 0,
    log2_cols: c_int = 0,
    cols: c_int = 1,
    min_log2_rows: c_int = 0,
    max_log2_rows: c_int = 0,
    log2_rows: c_int = 0,
    rows: c_int = 1,
    col_start_sb: [DAV1D_MAX_TILE_COLS + 1]u16 = @splat(0),
    row_start_sb: [DAV1D_MAX_TILE_ROWS + 1]u16 = @splat(0),
    update: c_int = 0,
};

pub const Dav1dFrameHeaderQuant = extern struct {
    yac: c_int = 0,
    ydc_delta: c_int = 0,
    udc_delta: c_int = 0,
    uac_delta: c_int = 0,
    vdc_delta: c_int = 0,
    vac_delta: c_int = 0,
    qm: c_int = 0,
    qm_y: c_int = 15,
    qm_u: c_int = 15,
    qm_v: c_int = 15,
};

pub const Dav1dFrameHeaderSegmentation = extern struct {
    enabled: c_int = 0,
    update_map: c_int = 0,
    temporal: c_int = 0,
    update_data: c_int = 0,
    seg_data: Dav1dSegmentationDataSet = .{},
    lossless: [DAV1D_MAX_SEGMENTS]c_int = @splat(0),
    qidx: [DAV1D_MAX_SEGMENTS]c_int = @splat(0),
};

pub const Dav1dDeltaQ = extern struct {
    present: c_int = 0,
    res_log2: c_int = 0,
};

pub const Dav1dDeltaLF = extern struct {
    present: c_int = 0,
    res_log2: c_int = 0,
    multi: c_int = 0,
};

pub const Dav1dFrameHeaderDelta = extern struct {
    q: Dav1dDeltaQ = .{},
    lf: Dav1dDeltaLF = .{},
};

pub const Dav1dFrameHeaderLoopfilter = extern struct {
    level_y: [2]c_int = .{ 0, 0 },
    level_u: c_int = 0,
    level_v: c_int = 0,
    mode_ref_delta_enabled: c_int = 0,
    mode_ref_delta_update: c_int = 0,
    mode_ref_deltas: Dav1dLoopfilterModeRefDeltas = .{},
    sharpness: c_int = 0,
};

pub const Dav1dFrameHeaderCDef = extern struct {
    damping: c_int = 3,
    n_bits: c_int = 0,
    y_strength: [DAV1D_MAX_CDEF_STRENGTHS]c_int = @splat(0),
    uv_strength: [DAV1D_MAX_CDEF_STRENGTHS]c_int = @splat(0),
};

pub const Dav1dFrameHeaderRestoration = extern struct {
    type: [3]c_uint = .{ 0, 0, 0 },
    unit_size: [2]c_int = .{ 256, 256 },
};

pub const Dav1dFrameHeader = extern struct {
    film_grain: Dav1dFrameHeaderFilmGrain = .{},
    frame_type: c_uint = 0,
    width: [2]c_int = .{ 0, 0 },
    height: c_int = 0,
    frame_offset: c_int = 0,
    temporal_id: c_int = 0,
    spatial_id: c_int = 0,
    show_existing_frame: c_int = 0,
    existing_frame_idx: c_int = 0,
    frame_id: c_int = 0,
    frame_presentation_delay: c_int = 0,
    show_frame: c_int = 1,
    showable_frame: c_int = 0,
    error_resilient_mode: c_int = 0,
    disable_cdf_update: c_int = 0,
    allow_screen_content_tools: c_int = 0,
    force_integer_mv: c_int = 0,
    frame_size_override: c_int = 0,
    primary_ref_frame: c_int = DAV1D_PRIMARY_REF_NONE,
    buffer_removal_time_present: c_int = 0,
    operating_points: [DAV1D_MAX_OPERATING_POINTS]Dav1dFrameHeaderOperatingPoint = @splat(.{}),
    refresh_frame_flags: c_int = 0,
    render_width: c_int = 0,
    render_height: c_int = 0,
    super_res: Dav1dFrameHeaderSuperRes = .{},
    have_render_size: c_int = 0,
    allow_intrabc: c_int = 0,
    frame_ref_short_signaling: c_int = 0,
    refidx: [DAV1D_REFS_PER_FRAME]c_int = @splat(0),
    hp: c_int = 0,
    subpel_filter_mode: c_uint = 0,
    switchable_motion_mode: c_int = 0,
    use_ref_frame_mvs: c_int = 0,
    refresh_context: c_int = 0,
    tiling: Dav1dFrameHeaderTiling = .{},
    quant: Dav1dFrameHeaderQuant = .{},
    segmentation: Dav1dFrameHeaderSegmentation = .{},
    delta: Dav1dFrameHeaderDelta = .{},
    all_lossless: c_int = 0,
    loopfilter: Dav1dFrameHeaderLoopfilter = .{},
    cdef: Dav1dFrameHeaderCDef = .{},
    restoration: Dav1dFrameHeaderRestoration = .{},
    txfm_mode: c_uint = 1,
    switchable_comp_refs: c_int = 0,
    skip_mode_allowed: c_int = 0,
    skip_mode_enabled: c_int = 0,
    skip_mode_refs: [2]c_int = .{ 0, 0 },
    warp_motion: c_int = 0,
    reduced_txtp_set: c_int = 0,
    gmv: [DAV1D_REFS_PER_FRAME]Dav1dWarpedMotionParams = @splat(.{}),
};

pub const Dav1dPictureParameters = extern struct {
    w: c_int = 0,
    h: c_int = 0,
    layout: c_uint = DAV1D_PIXEL_LAYOUT_I420,
    bpc: c_int = 8,
};

pub const Dav1dPicture = extern struct {
    seq_hdr: ?*Dav1dSequenceHeader = null,
    frame_hdr: ?*Dav1dFrameHeader = null,
    data: [3]?*anyopaque = .{ null, null, null },
    stride: [2]isize = .{ 0, 0 },
    p: Dav1dPictureParameters = .{},
    m: Dav1dDataProps = .{},
    content_light: ?*Dav1dContentLightLevel = null,
    mastering_display: ?*Dav1dMasteringDisplay = null,
    itut_t35: ?*Dav1dITUTT35 = null,
    n_itut_t35: usize = 0,
    reserved: [3]usize = .{ 0, 0, 0 },
    frame_hdr_ref: ?*Dav1dRef = null,
    seq_hdr_ref: ?*Dav1dRef = null,
    content_light_ref: ?*Dav1dRef = null,
    mastering_display_ref: ?*Dav1dRef = null,
    itut_t35_ref: ?*Dav1dRef = null,
    reserved_ref: [4]usize = .{ 0, 0, 0, 0 },
    ref: ?*Dav1dRef = null,
    allocator_data: ?*anyopaque = null,
};

pub const Dav1dPicAllocator = extern struct {
    cookie: ?*anyopaque = null,
    alloc_picture_callback: ?AllocPictureCallback = null,
    release_picture_callback: ?ReleasePictureCallback = null,
};

pub const Dav1dLogger = extern struct {
    cookie: ?*anyopaque = null,
    callback: ?*anyopaque = null,
};

pub const Dav1dSettings = extern struct {
    n_threads: c_int = 0,
    max_frame_delay: c_int = 0,
    apply_grain: c_int = 1,
    operating_point: c_int = 0,
    all_layers: c_int = 1,
    frame_size_limit: c_uint = 0,
    allocator: Dav1dPicAllocator = .{},
    logger: Dav1dLogger = .{},
    strict_std_compliance: c_int = 0,
    output_invisible_frames: c_int = 0,
    inloop_filters: c_uint = DAV1D_INLOOPFILTER_ALL,
    decode_frame_type: c_uint = DAV1D_DECODEFRAMETYPE_ALL,
    reserved: [16]u8 = @splat(0),
};

// ============================================================================
// Default Aligned Picture Allocator & Ref Destructors
// ============================================================================

inline fn alignUp(val: usize, alignment: usize) usize {
    return (val + alignment - 1) & ~(alignment - 1);
}

const DefaultPicBuffer = struct {
    alloc: std.mem.Allocator,
    raw: []align(DAV1D_PICTURE_ALIGNMENT) u8,
};

fn defaultAllocPicture(pic: *Dav1dPicture, cookie: ?*anyopaque) callconv(.c) c_int {
    const alloc: std.mem.Allocator = if (cookie) |ck|
        @as(*const std.mem.Allocator, @ptrCast(@alignCast(ck))).*
    else
        c_alloc;

    if (pic.p.w <= 0 or pic.p.h <= 0) return ERR_EINVAL;
    const w: usize = @intCast(pic.p.w);
    const h: usize = @intCast(pic.p.h);
    const bps: usize = if (pic.p.bpc > 8) 2 else 1;

    const aligned_w = alignUp(w, 64);
    const aligned_h = alignUp(h, 64);
    const y_stride = alignUp(aligned_w * bps, DAV1D_PICTURE_ALIGNMENT);
    const y_bytes = y_stride * aligned_h;

    var uv_stride: usize = 0;
    var uv_bytes: usize = 0;
    switch (pic.p.layout) {
        DAV1D_PIXEL_LAYOUT_I400 => {},
        DAV1D_PIXEL_LAYOUT_I420 => {
            const uv_w = alignUp((w + 1) >> 1, 32);
            const uv_h = alignUp((h + 1) >> 1, 32);
            uv_stride = alignUp(uv_w * bps, DAV1D_PICTURE_ALIGNMENT);
            uv_bytes = uv_stride * uv_h;
        },
        DAV1D_PIXEL_LAYOUT_I422 => {
            const uv_w = alignUp((w + 1) >> 1, 32);
            uv_stride = alignUp(uv_w * bps, DAV1D_PICTURE_ALIGNMENT);
            uv_bytes = uv_stride * aligned_h;
        },
        DAV1D_PIXEL_LAYOUT_I444 => {
            uv_stride = y_stride;
            uv_bytes = y_bytes;
        },
        else => return ERR_EINVAL,
    }

    const total = y_bytes + 2 * uv_bytes + DAV1D_PICTURE_ALIGNMENT;
    const raw = alloc.alignedAlloc(u8, .fromByteUnits(DAV1D_PICTURE_ALIGNMENT), total) catch return ERR_ENOMEM;
    @memset(raw, 0);

    const holder = alloc.create(DefaultPicBuffer) catch {
        alloc.free(raw);
        return ERR_ENOMEM;
    };
    holder.* = .{ .alloc = alloc, .raw = raw };

    pic.data[0] = raw.ptr;
    pic.stride[0] = @intCast(y_stride);
    if (uv_bytes > 0) {
        pic.data[1] = raw.ptr + y_bytes;
        pic.data[2] = raw.ptr + y_bytes + uv_bytes;
        pic.stride[1] = @intCast(uv_stride);
    } else {
        pic.data[1] = null;
        pic.data[2] = null;
        pic.stride[1] = 0;
    }
    pic.allocator_data = holder;
    return 0;
}

fn defaultReleasePicture(pic: *Dav1dPicture, _: ?*anyopaque) callconv(.c) void {
    if (pic.allocator_data) |ptr| {
        const holder: *DefaultPicBuffer = @ptrCast(@alignCast(ptr));
        const alloc = holder.alloc;
        alloc.free(holder.raw);
        alloc.destroy(holder);
        pic.allocator_data = null;
    }
}

const PicReleaseState = struct {
    release_cb: ReleasePictureCallback,
    cookie: ?*anyopaque,
    pic_snapshot: Dav1dPicture,
};

fn destroyPicBuffer(alloc: std.mem.Allocator, data: ?*anyopaque, _: ?*anyopaque) void {
    if (data) |ptr| {
        const st: *PicReleaseState = @ptrCast(@alignCast(ptr));
        st.release_cb(&st.pic_snapshot, st.cookie);
        alloc.destroy(st);
    }
}

fn destroyOwnedSlice(alloc: std.mem.Allocator, data: ?*anyopaque, cookie: ?*anyopaque) void {
    if (data) |ptr| {
        const sz: usize = @intFromPtr(cookie);
        const bytes: [*]u8 = @ptrCast(ptr);
        alloc.free(bytes[0..sz]);
    }
}

const WrappedCallbackState = struct {
    buf: ?[*]const u8,
    cb: ?FreeCallback,
    cookie: ?*anyopaque,
};

fn destroyWrappedData(alloc: std.mem.Allocator, data: ?*anyopaque, _: ?*anyopaque) void {
    if (data) |ptr| {
        const st: *WrappedCallbackState = @ptrCast(@alignCast(ptr));
        if (st.cb) |cb| cb(st.buf, st.cookie);
        alloc.destroy(st);
    }
}

fn destroySeqHdr(alloc: std.mem.Allocator, data: ?*anyopaque, _: ?*anyopaque) void {
    if (data) |ptr| {
        const sh: *Dav1dSequenceHeader = @ptrCast(@alignCast(ptr));
        alloc.destroy(sh);
    }
}

fn destroyFrameHdr(alloc: std.mem.Allocator, data: ?*anyopaque, _: ?*anyopaque) void {
    if (data) |ptr| {
        const fh: *Dav1dFrameHeader = @ptrCast(@alignCast(ptr));
        alloc.destroy(fh);
    }
}

// ============================================================================
// Header Conversion Helpers (Zig -> libdav1d v7 C structs)
// ============================================================================

fn layoutFromColorConfig(cc: obu.ColorConfig) c_uint {
    if (cc.mono_chrome) return DAV1D_PIXEL_LAYOUT_I400;
    if (cc.subsampling_x and cc.subsampling_y) return DAV1D_PIXEL_LAYOUT_I420;
    if (cc.subsampling_x and !cc.subsampling_y) return DAV1D_PIXEL_LAYOUT_I422;
    return DAV1D_PIXEL_LAYOUT_I444;
}

fn fillCSeqHdr(out: *Dav1dSequenceHeader, sh: *const obu.SequenceHeader) void {
    out.* = .{};
    out.profile = sh.seq_profile;
    out.max_width = @intCast(sh.max_frame_width);
    out.max_height = @intCast(sh.max_frame_height);
    out.layout = layoutFromColorConfig(sh.color_config);
    out.pri = sh.color_config.color_primaries;
    out.trc = sh.color_config.transfer_characteristics;
    out.mtrx = sh.color_config.matrix_coefficients;
    out.chr = @intFromEnum(sh.color_config.chroma_sample_position);
    out.hbd = switch (sh.color_config.bit_depth) {
        10 => 1,
        12 => 2,
        else => 0,
    };
    out.color_range = @intFromBool(sh.color_config.color_range);
    out.num_operating_points = sh.operating_points_cnt;
    for (0..@min(@as(usize, sh.operating_points_cnt), DAV1D_MAX_OPERATING_POINTS)) |i| {
        const op = sh.operating_points[i];
        out.operating_points[i] = .{
            .major_level = 2 + @as(c_int, op.seq_level_idx >> 2),
            .minor_level = @as(c_int, op.seq_level_idx & 3),
            .initial_display_delay = if (op.initial_display_delay_present) @as(c_int, op.initial_display_delay_minus_1) + 1 else 0,
            .idc = op.idc,
            .tier = op.seq_tier,
            .decoder_model_param_present = @intFromBool(op.decoder_model_present),
            .display_model_param_present = @intFromBool(op.initial_display_delay_present),
        };
        out.operating_parameter_info[i] = .{
            .decoder_buffer_delay = @intCast(op.decoder_buffer_delay),
            .encoder_buffer_delay = @intCast(op.encoder_buffer_delay),
            .low_delay_mode = @intFromBool(op.low_delay_mode_flag),
        };
    }
    out.still_picture = @intFromBool(sh.still_picture);
    out.reduced_still_picture_header = @intFromBool(sh.reduced_still_picture_header);
    out.timing_info_present = @intFromBool(sh.timing_info_present);
    out.num_units_in_tick = @intCast(sh.timing_info.num_units_in_display_tick);
    out.time_scale = @intCast(sh.timing_info.time_scale);
    out.equal_picture_interval = @intFromBool(sh.timing_info.equal_picture_interval);
    out.num_ticks_per_picture = if (sh.timing_info.equal_picture_interval)
        sh.timing_info.num_ticks_per_picture_minus_1 +| 1
    else
        0;
    out.decoder_model_info_present = @intFromBool(sh.decoder_model_info_present);
    out.encoder_decoder_buffer_delay_length = @as(c_int, sh.decoder_model_info.buffer_delay_length_minus_1) + 1;
    out.num_units_in_decoding_tick = @intCast(sh.decoder_model_info.num_units_in_decoding_tick);
    out.buffer_removal_delay_length = @as(c_int, sh.decoder_model_info.buffer_removal_time_length_minus_1) + 1;
    out.frame_presentation_delay_length = @as(c_int, sh.decoder_model_info.frame_presentation_time_length_minus_1) + 1;
    out.display_model_info_present = @intFromBool(sh.initial_display_delay_present);
    out.width_n_bits = sh.frame_width_bits;
    out.height_n_bits = sh.frame_height_bits;
    out.frame_id_numbers_present = @intFromBool(sh.frame_id_numbers_present);
    out.delta_frame_id_n_bits = @as(c_int, sh.delta_frame_id_length_minus_2) + 2;
    out.frame_id_n_bits = @as(c_int, sh.additional_frame_id_length_minus_1) + @as(c_int, sh.delta_frame_id_length_minus_2) + 3;
    out.sb128 = @intFromBool(sh.use_128x128_superblock);
    out.filter_intra = @intFromBool(sh.enable_filter_intra);
    out.intra_edge_filter = @intFromBool(sh.enable_intra_edge_filter);
    out.inter_intra = @intFromBool(sh.enable_interintra_compound);
    out.masked_compound = @intFromBool(sh.enable_masked_compound);
    out.warped_motion = @intFromBool(sh.enable_warped_motion);
    out.dual_filter = @intFromBool(sh.enable_dual_filter);
    out.order_hint = @intFromBool(sh.enable_order_hint);
    out.jnt_comp = @intFromBool(sh.enable_jnt_comp);
    out.ref_frame_mvs = @intFromBool(sh.enable_ref_frame_mvs);
    out.screen_content_tools = sh.seq_force_screen_content_tools;
    out.force_integer_mv = sh.seq_force_integer_mv;
    out.order_hint_n_bits = sh.order_hint_bits;
    out.super_res = @intFromBool(sh.enable_superres);
    out.cdef = @intFromBool(sh.enable_cdef);
    out.restoration = @intFromBool(sh.enable_restoration);
    out.ss_hor = @intFromBool(sh.color_config.subsampling_x);
    out.ss_ver = @intFromBool(sh.color_config.subsampling_y);
    out.monochrome = @intFromBool(sh.color_config.mono_chrome);
    out.color_description_present = @intFromBool(sh.color_config.color_description_present);
    out.separate_uv_delta_q = @intFromBool(sh.color_config.separate_uv_delta_q);
    out.film_grain_present = @intFromBool(sh.film_grain_params_present);
}

fn fillCFrameHdr(out: *Dav1dFrameHeader, fh: *const frame.FrameHeader, temporal_id: u3, spatial_id: u2) void {
    out.* = .{};
    out.frame_type = @intFromEnum(fh.frame_type);
    out.width[0] = @intCast(fh.frame_width);
    out.width[1] = @intCast(fh.upscaled_width);
    out.height = @intCast(fh.frame_height);
    out.frame_offset = fh.order_hint;
    out.temporal_id = temporal_id;
    out.spatial_id = spatial_id;
    out.show_existing_frame = @intFromBool(fh.show_existing_frame);
    out.existing_frame_idx = fh.frame_to_show_map_idx;
    out.frame_id = @intCast(fh.current_frame_id);
    out.show_frame = @intFromBool(fh.show_frame);
    out.showable_frame = @intFromBool(fh.showable_frame);
    out.error_resilient_mode = @intFromBool(fh.error_resilient_mode);
    out.disable_cdf_update = @intFromBool(fh.disable_cdf_update);
    out.allow_screen_content_tools = @intFromBool(fh.allow_screen_content_tools);
    out.force_integer_mv = @intFromBool(fh.force_integer_mv);
    out.frame_size_override = @intFromBool(fh.frame_size_override_flag);
    out.primary_ref_frame = fh.primary_ref_frame;
    out.refresh_frame_flags = fh.refresh_frame_flags;
    out.render_width = @intCast(fh.render_width);
    out.render_height = @intCast(fh.render_height);
    out.super_res.width_scale_denominator = fh.superres_denom;
    out.super_res.enabled = @intFromBool(fh.superres_denom != 8);
    out.allow_intrabc = @intFromBool(fh.allow_intrabc);
    for (0..DAV1D_REFS_PER_FRAME) |i| out.refidx[i] = fh.ref_frame_idx[i];
    out.hp = @intFromBool(fh.allow_high_precision_mv);
    out.subpel_filter_mode = @intFromEnum(fh.interpolation_filter);
    out.switchable_motion_mode = @intFromBool(fh.is_motion_mode_switchable);
    out.use_ref_frame_mvs = @intFromBool(fh.use_ref_frame_mvs);
    out.refresh_context = @intFromBool(!fh.disable_frame_end_update_cdf);
    out.tiling.uniform = @intFromBool(fh.tile_info.uniform_tile_spacing);
    out.tiling.n_bytes = fh.tile_info.tile_size_bytes;
    out.tiling.log2_cols = fh.tile_info.tile_cols_log2;
    out.tiling.cols = fh.tile_info.tile_cols;
    out.tiling.log2_rows = fh.tile_info.tile_rows_log2;
    out.tiling.rows = fh.tile_info.tile_rows;
    out.tiling.update = fh.tile_info.context_update_tile_id;
    out.quant.yac = fh.quantization.base_q_idx;
    out.quant.ydc_delta = fh.quantization.delta_q_y_dc;
    out.quant.udc_delta = fh.quantization.delta_q_u_dc;
    out.quant.uac_delta = fh.quantization.delta_q_u_ac;
    out.quant.vdc_delta = fh.quantization.delta_q_v_dc;
    out.quant.vac_delta = fh.quantization.delta_q_v_ac;
    out.quant.qm = @intFromBool(fh.quantization.using_qmatrix);
    out.quant.qm_y = fh.quantization.qm_y;
    out.quant.qm_u = fh.quantization.qm_u;
    out.quant.qm_v = fh.quantization.qm_v;
    out.delta.q.present = @intFromBool(fh.delta_q.delta_q_present);
    out.delta.q.res_log2 = fh.delta_q.delta_q_res;
    out.delta.lf.present = @intFromBool(fh.delta_lf.delta_lf_present);
    out.delta.lf.res_log2 = fh.delta_lf.delta_lf_res;
    out.delta.lf.multi = @intFromBool(fh.delta_lf.delta_lf_multi);
    out.all_lossless = @intFromBool(fh.all_lossless);
    out.loopfilter.level_y[0] = fh.loop_filter.loop_filter_level[0];
    out.loopfilter.level_y[1] = fh.loop_filter.loop_filter_level[1];
    out.loopfilter.level_u = fh.loop_filter.loop_filter_level[2];
    out.loopfilter.level_v = fh.loop_filter.loop_filter_level[3];
    out.loopfilter.sharpness = fh.loop_filter.loop_filter_sharpness;
    out.cdef.damping = fh.cdef.cdef_damping;
    out.cdef.n_bits = fh.cdef.cdef_bits;
    out.txfm_mode = @intFromEnum(fh.tx_mode);
    out.warp_motion = @intFromBool(fh.allow_warped_motion);
    out.reduced_txtp_set = @intFromBool(fh.reduced_tx_set);
}

// ============================================================================
// Decoder Context & Picture Output FIFO Queue
// ============================================================================

const PicQueueNode = struct {
    pic: Dav1dPicture,
    next: ?*PicQueueNode = null,
};

pub const Dav1dContext = struct {
    alloc: std.mem.Allocator,
    settings: Dav1dSettings,
    last_seq_hdr: ?obu.SequenceHeader = null,
    c_seq_hdr: ?*Dav1dSequenceHeader = null,
    c_seq_hdr_ref: ?*Dav1dRef = null,
    last_frame_hdr: ?frame.FrameHeader = null,
    c_frame_hdr: ?*Dav1dFrameHeader = null,
    c_frame_hdr_ref: ?*Dav1dRef = null,
    last_temporal_id: u3 = 0,
    last_spatial_id: u2 = 0,
    out_head: ?*PicQueueNode = null,
    out_tail: ?*PicQueueNode = null,
    out_count: usize = 0,
    ref_pics: [DAV1D_NUM_REF_FRAMES]?Dav1dPicture = @splat(null),
    event_flags: c_uint = 0,
    last_err_props: Dav1dDataProps = .{},
    packets_seen: u64 = 0,
    frames_parsed: u64 = 0,

    fn pushPicture(self: *Dav1dContext, pic: Dav1dPicture) !void {
        const node = try self.alloc.create(PicQueueNode);
        node.* = .{ .pic = pic, .next = null };
        if (self.out_tail) |tail| {
            tail.next = node;
            self.out_tail = node;
        } else {
            self.out_head = node;
            self.out_tail = node;
        }
        self.out_count += 1;
    }

    fn popPicture(self: *Dav1dContext) ?Dav1dPicture {
        const node = self.out_head orelse return null;
        self.out_head = node.next;
        if (self.out_head == null) self.out_tail = null;
        self.out_count -= 1;
        const pic = node.pic;
        self.alloc.destroy(node);
        return pic;
    }

    fn drainQueue(self: *Dav1dContext) void {
        while (self.popPicture()) |pic_val| {
            var p = pic_val;
            dav1d_picture_unref(&p);
        }
    }

    fn clearRefs(self: *Dav1dContext) void {
        for (&self.ref_pics) |*slot| {
            if (slot.*) |pic_val| {
                var p = pic_val;
                dav1d_picture_unref(&p);
                slot.* = null;
            }
        }
    }

    fn clonePictureRef(src: *const Dav1dPicture) Dav1dPicture {
        var dst = src.*;
        dst.ref = retainOpt(src.ref);
        dst.seq_hdr_ref = retainOpt(src.seq_hdr_ref);
        dst.frame_hdr_ref = retainOpt(src.frame_hdr_ref);
        dst.content_light_ref = retainOpt(src.content_light_ref);
        dst.mastering_display_ref = retainOpt(src.mastering_display_ref);
        dst.itut_t35_ref = retainOpt(src.itut_t35_ref);
        dst.m.user_data.ref = retainOpt(src.m.user_data.ref);
        return dst;
    }

    fn allocatePicture(
        self: *Dav1dContext,
        sh: *const obu.SequenceHeader,
        fh: *const frame.FrameHeader,
        props: Dav1dDataProps,
    ) error{ Invalid, NoMem }!Dav1dPicture {
        const w: c_int = @intCast(fh.frame_width);
        const h: c_int = @intCast(fh.frame_height);
        if (w <= 0 or h <= 0) return error.Invalid;
        if (self.settings.frame_size_limit != 0 and
            (@as(u64, fh.frame_width) * @as(u64, fh.frame_height)) > self.settings.frame_size_limit)
        {
            return error.Invalid;
        }

        var pic = Dav1dPicture{
            .seq_hdr = self.c_seq_hdr,
            .frame_hdr = self.c_frame_hdr,
            .p = .{
                .w = w,
                .h = h,
                .layout = layoutFromColorConfig(sh.color_config),
                .bpc = sh.color_config.bit_depth,
            },
            .m = props,
            .seq_hdr_ref = retainOpt(self.c_seq_hdr_ref),
            .frame_hdr_ref = retainOpt(self.c_frame_hdr_ref),
        };
        pic.m.user_data.ref = retainOpt(props.user_data.ref);

        const use_custom = (self.settings.allocator.alloc_picture_callback != null and
            self.settings.allocator.release_picture_callback != null);
        const alloc_cb: AllocPictureCallback = if (use_custom)
            self.settings.allocator.alloc_picture_callback.?
        else
            defaultAllocPicture;
        const release_cb: ReleasePictureCallback = if (use_custom)
            self.settings.allocator.release_picture_callback.?
        else
            defaultReleasePicture;
        const cb_cookie: ?*anyopaque = if (use_custom)
            self.settings.allocator.cookie
        else
            @ptrCast(&self.alloc);

        const rc = alloc_cb(&pic, cb_cookie);
        if (rc < 0) {
            releaseOpt(&pic.seq_hdr_ref);
            releaseOpt(&pic.frame_hdr_ref);
            releaseOpt(&pic.m.user_data.ref);
            return error.NoMem;
        }

        const rel_state = self.alloc.create(PicReleaseState) catch {
            release_cb(&pic, cb_cookie);
            releaseOpt(&pic.seq_hdr_ref);
            releaseOpt(&pic.frame_hdr_ref);
            releaseOpt(&pic.m.user_data.ref);
            return error.NoMem;
        };
        rel_state.* = .{
            .release_cb = release_cb,
            .cookie = if (use_custom) self.settings.allocator.cookie else null,
            .pic_snapshot = pic,
        };

        const pic_ref = Dav1dRef.create(self.alloc, rel_state, null, destroyPicBuffer) catch {
            release_cb(&pic, cb_cookie);
            self.alloc.destroy(rel_state);
            releaseOpt(&pic.seq_hdr_ref);
            releaseOpt(&pic.frame_hdr_ref);
            releaseOpt(&pic.m.user_data.ref);
            return error.NoMem;
        };
        pic.ref = pic_ref;
        return pic;
    }

    fn decodeIntoPicture(
        self: *Dav1dContext,
        tg_payload: []const u8,
        sh: *const obu.SequenceHeader,
        fh: *const frame.FrameHeader,
        props: Dav1dDataProps,
    ) c_int {
        var pic = self.allocatePicture(sh, fh, props) catch |err| {
            return switch (err) {
                error.NoMem => ERR_ENOMEM,
                error.Invalid => ERR_EINVAL,
            };
        };

        const y_ptr: [*]u8 = @ptrCast(pic.data[0].?);
        const y_stride: usize = @intCast(pic.stride[0]);
        const bd: u8 = sh.color_config.bit_depth;
        var planes = tile.FramePlanes{
            .y = .{
                .ptr = y_ptr,
                .stride_bytes = y_stride,
                .width = fh.frame_width,
                .height = fh.frame_height,
                .bit_depth = bd,
            },
        };
        if (!sh.color_config.mono_chrome and pic.data[1] != null and pic.data[2] != null) {
            const uv_w: usize = if (sh.color_config.subsampling_x) (fh.frame_width + 1) >> 1 else fh.frame_width;
            const uv_h: usize = if (sh.color_config.subsampling_y) (fh.frame_height + 1) >> 1 else fh.frame_height;
            const uv_stride: usize = @intCast(pic.stride[1]);
            planes.u = .{
                .ptr = @ptrCast(pic.data[1].?),
                .stride_bytes = uv_stride,
                .width = uv_w,
                .height = uv_h,
                .bit_depth = bd,
            };
            planes.v = .{
                .ptr = @ptrCast(pic.data[2].?),
                .stride_bytes = uv_stride,
                .width = uv_w,
                .height = uv_h,
                .bit_depth = bd,
            };
        }

        if (tg_payload.len > 0) {
            _ = tile.decodeTileGroup(tg_payload, sh, fh, &planes) catch {
                dav1d_picture_unref(&pic);
                return ERR_EINVAL;
            };
        }

        // Update reference picture slots according to refresh_frame_flags.
        for (0..DAV1D_NUM_REF_FRAMES) |slot_idx| {
            if ((fh.refresh_frame_flags & (@as(u8, 1) << @intCast(slot_idx))) != 0) {
                if (self.ref_pics[slot_idx]) |old_pic| {
                    var tmp = old_pic;
                    dav1d_picture_unref(&tmp);
                }
                self.ref_pics[slot_idx] = clonePictureRef(&pic);
            }
        }

        if (fh.show_frame or self.settings.output_invisible_frames != 0) {
            self.pushPicture(pic) catch {
                dav1d_picture_unref(&pic);
                return ERR_ENOMEM;
            };
        } else {
            dav1d_picture_unref(&pic);
        }

        return 0;
    }

    fn recordDecodeError(self: *Dav1dContext, props: Dav1dDataProps) void {
        dav1d_data_props_unref(&self.last_err_props);
        self.last_err_props = props;
        self.last_err_props.user_data.ref = retainOpt(props.user_data.ref);
    }
};

/// Internal helper allowing tests to run the full decoder lifecycle with `std.testing.allocator`.
pub fn openWithAllocator(alloc: std.mem.Allocator, c_out: *?*Dav1dContext, s: *const Dav1dSettings) c_int {
    if (s.n_threads < 0 or s.n_threads > DAV1D_MAX_THREADS) return ERR_EINVAL;
    if (s.max_frame_delay < 0 or s.max_frame_delay > DAV1D_MAX_FRAME_DELAY) return ERR_EINVAL;
    if (s.operating_point < 0 or s.operating_point >= DAV1D_MAX_OPERATING_POINTS) return ERR_EINVAL;

    const ctx = alloc.create(Dav1dContext) catch return ERR_ENOMEM;
    ctx.* = .{
        .alloc = alloc,
        .settings = s.*,
    };
    c_out.* = ctx;
    return 0;
}

// ============================================================================
// Exported libdav1d v7 C-ABI Functions
// ============================================================================

export fn dav1d_version() callconv(.c) [*:0]const u8 {
    return "1.4.3-tumbler";
}

export fn dav1d_version_api() callconv(.c) c_uint {
    return (DAV1D_API_VERSION_MAJOR << 16) |
        (DAV1D_API_VERSION_MINOR << 8) |
        DAV1D_API_VERSION_PATCH;
}

export fn dav1d_default_settings(s: *Dav1dSettings) callconv(.c) void {
    s.* = .{
        .n_threads = 0,
        .max_frame_delay = 0,
        .apply_grain = 1,
        .operating_point = 0,
        .all_layers = 1,
        .frame_size_limit = 0,
        .allocator = .{
            .cookie = null,
            .alloc_picture_callback = null,
            .release_picture_callback = null,
        },
        .logger = .{
            .cookie = null,
            .callback = null,
        },
        .strict_std_compliance = 0,
        .output_invisible_frames = 0,
        .inloop_filters = DAV1D_INLOOPFILTER_ALL,
        .decode_frame_type = DAV1D_DECODEFRAMETYPE_ALL,
        .reserved = @splat(0),
    };
}

export fn dav1d_get_frame_delay(s: ?*const Dav1dSettings) callconv(.c) c_int {
    const settings = s orelse return ERR_EINVAL;
    if (settings.n_threads < 0 or settings.n_threads > DAV1D_MAX_THREADS) return ERR_EINVAL;
    if (settings.max_frame_delay < 0 or settings.max_frame_delay > DAV1D_MAX_FRAME_DELAY) return ERR_EINVAL;
    return if (settings.max_frame_delay > 0) settings.max_frame_delay else 1;
}

export fn dav1d_open(c_out: ?*?*Dav1dContext, s: ?*const Dav1dSettings) callconv(.c) c_int {
    const out = c_out orelse return ERR_EINVAL;
    const settings = s orelse return ERR_EINVAL;
    return openWithAllocator(c_alloc, out, settings);
}

export fn dav1d_close(c_out: ?*?*Dav1dContext) callconv(.c) void {
    const out = c_out orelse return;
    if (out.*) |ctx| {
        ctx.drainQueue();
        ctx.clearRefs();
        releaseOpt(&ctx.c_seq_hdr_ref);
        ctx.c_seq_hdr = null;
        releaseOpt(&ctx.c_frame_hdr_ref);
        ctx.c_frame_hdr = null;
        dav1d_data_props_unref(&ctx.last_err_props);
        const alloc = ctx.alloc;
        alloc.destroy(ctx);
        out.* = null;
    }
}

export fn dav1d_flush(c: ?*Dav1dContext) callconv(.c) void {
    const ctx = c orelse return;
    ctx.drainQueue();
    ctx.clearRefs();
    ctx.last_frame_hdr = null;
    releaseOpt(&ctx.c_frame_hdr_ref);
    ctx.c_frame_hdr = null;
    ctx.event_flags = 0;
    dav1d_data_props_unref(&ctx.last_err_props);
}

export fn dav1d_parse_sequence_header(
    out: ?*Dav1dSequenceHeader,
    buf: ?[*]const u8,
    sz: usize,
) callconv(.c) c_int {
    const dst = out orelse return ERR_EINVAL;
    const ptr = buf orelse return ERR_EINVAL;
    if (sz == 0) return ERR_ENOENT;

    const slice = ptr[0..sz];
    var pos: usize = 0;
    var found = false;
    var last_sh: obu.SequenceHeader = undefined;
    while (pos < slice.len) {
        const hdr = obu.parseObu(slice[pos..]) catch return ERR_EINVAL;
        if (hdr.obu_type == .sequence_header) {
            last_sh = obu.parseSequenceHeader(hdr.payload) catch return ERR_EINVAL;
            found = true;
        }
        pos += hdr.total_bytes;
    }
    if (!found) return ERR_ENOENT;
    fillCSeqHdr(dst, &last_sh);
    return 0;
}

export fn dav1d_data_props_unref(props: ?*Dav1dDataProps) callconv(.c) void {
    const p = props orelse return;
    releaseOpt(&p.user_data.ref);
    p.* = .{};
}

export fn dav1d_data_create(data: ?*Dav1dData, sz: usize) callconv(.c) ?[*]u8 {
    const d = data orelse return null;
    const alloc_sz = sz + DAV1D_PICTURE_ALIGNMENT;
    const buf = c_alloc.alloc(u8, alloc_sz) catch return null;
    @memset(buf[sz..alloc_sz], 0);

    const r = Dav1dRef.create(c_alloc, buf.ptr, @ptrFromInt(alloc_sz), destroyOwnedSlice) catch {
        c_alloc.free(buf);
        return null;
    };
    d.* = .{
        .data = buf.ptr,
        .sz = sz,
        .ref = r,
        .m = .{
            .timestamp = std.math.minInt(i64),
            .duration = 0,
            .offset = -1,
            .size = sz,
            .user_data = .{},
        },
    };
    return buf.ptr;
}

export fn dav1d_data_wrap(
    data: ?*Dav1dData,
    buf: ?[*]const u8,
    sz: usize,
    free_callback: ?FreeCallback,
    cookie: ?*anyopaque,
) callconv(.c) c_int {
    const d = data orelse return ERR_EINVAL;
    const ptr = buf orelse return ERR_EINVAL;

    const st = c_alloc.create(WrappedCallbackState) catch return ERR_ENOMEM;
    st.* = .{
        .buf = ptr,
        .cb = free_callback,
        .cookie = cookie,
    };
    const r = Dav1dRef.create(c_alloc, st, null, destroyWrappedData) catch {
        c_alloc.destroy(st);
        return ERR_ENOMEM;
    };
    d.* = .{
        .data = ptr,
        .sz = sz,
        .ref = r,
        .m = .{
            .timestamp = std.math.minInt(i64),
            .duration = 0,
            .offset = -1,
            .size = sz,
            .user_data = .{},
        },
    };
    return 0;
}

export fn dav1d_data_wrap_user_data(
    data: ?*Dav1dData,
    user_data: ?[*]const u8,
    free_callback: ?FreeCallback,
    cookie: ?*anyopaque,
) callconv(.c) c_int {
    const d = data orelse return ERR_EINVAL;
    const st = c_alloc.create(WrappedCallbackState) catch return ERR_ENOMEM;
    st.* = .{
        .buf = user_data,
        .cb = free_callback,
        .cookie = cookie,
    };
    const r = Dav1dRef.create(c_alloc, st, null, destroyWrappedData) catch {
        c_alloc.destroy(st);
        return ERR_ENOMEM;
    };
    releaseOpt(&d.m.user_data.ref);
    d.m.user_data = .{
        .data = user_data,
        .ref = r,
    };
    return 0;
}

export fn dav1d_data_unref(data: ?*Dav1dData) callconv(.c) void {
    const d = data orelse return;
    releaseOpt(&d.ref);
    dav1d_data_props_unref(&d.m);
    d.* = .{};
}

export fn dav1d_send_data(c: ?*Dav1dContext, in_data: ?*Dav1dData) callconv(.c) c_int {
    const ctx = c orelse return ERR_EINVAL;
    const d = in_data orelse return ERR_EINVAL;
    const ptr = d.data orelse return ERR_EINVAL;
    if (d.sz == 0) {
        dav1d_data_unref(d);
        return 0;
    }

    var pkt_props = d.m;
    if (pkt_props.size == 0) pkt_props.size = d.sz;

    const slice = ptr[0..d.sz];
    var pos: usize = 0;
    while (pos < slice.len) {
        const hdr = obu.parseObu(slice[pos..]) catch {
            ctx.recordDecodeError(pkt_props);
            return ERR_EINVAL;
        };

        switch (hdr.obu_type) {
            .temporal_delimiter => {
                ctx.last_frame_hdr = null;
                releaseOpt(&ctx.c_frame_hdr_ref);
                ctx.c_frame_hdr = null;
            },
            .sequence_header => {
                const sh = obu.parseSequenceHeader(hdr.payload) catch {
                    ctx.recordDecodeError(pkt_props);
                    return ERR_EINVAL;
                };
                const c_sh = ctx.alloc.create(Dav1dSequenceHeader) catch return ERR_ENOMEM;
                fillCSeqHdr(c_sh, &sh);
                const sh_ref = Dav1dRef.create(ctx.alloc, c_sh, null, destroySeqHdr) catch {
                    ctx.alloc.destroy(c_sh);
                    return ERR_ENOMEM;
                };
                releaseOpt(&ctx.c_seq_hdr_ref);
                ctx.last_seq_hdr = sh;
                ctx.c_seq_hdr = c_sh;
                ctx.c_seq_hdr_ref = sh_ref;
                ctx.event_flags |= DAV1D_EVENT_FLAG_NEW_SEQUENCE;
            },
            .frame_header, .redundant_frame_header => {
                if (ctx.last_seq_hdr) |*sh| {
                    const fh = frame.parseFrameHeader(hdr.payload, sh) catch {
                        ctx.recordDecodeError(pkt_props);
                        return ERR_EINVAL;
                    };
                    const c_fh = ctx.alloc.create(Dav1dFrameHeader) catch return ERR_ENOMEM;
                    fillCFrameHdr(c_fh, &fh, hdr.temporal_id, hdr.spatial_id);
                    const fh_ref = Dav1dRef.create(ctx.alloc, c_fh, null, destroyFrameHdr) catch {
                        ctx.alloc.destroy(c_fh);
                        return ERR_ENOMEM;
                    };
                    releaseOpt(&ctx.c_frame_hdr_ref);
                    ctx.last_frame_hdr = fh;
                    ctx.c_frame_hdr = c_fh;
                    ctx.c_frame_hdr_ref = fh_ref;
                    ctx.last_temporal_id = hdr.temporal_id;
                    ctx.last_spatial_id = hdr.spatial_id;
                    ctx.frames_parsed += 1;

                    if (fh.show_existing_frame) {
                        if (ctx.ref_pics[fh.frame_to_show_map_idx]) |*ref_p| {
                            var cloned = Dav1dContext.clonePictureRef(ref_p);
                            releaseOpt(&cloned.m.user_data.ref);
                            cloned.m = pkt_props;
                            cloned.m.user_data.ref = retainOpt(pkt_props.user_data.ref);
                            ctx.pushPicture(cloned) catch {
                                dav1d_picture_unref(&cloned);
                                return ERR_ENOMEM;
                            };
                        }
                    }
                }
            },
            .tile_group => {
                if (ctx.last_seq_hdr) |*sh| {
                    if (ctx.last_frame_hdr) |*fh| {
                        const rc = ctx.decodeIntoPicture(hdr.payload, sh, fh, pkt_props);
                        if (rc < 0) {
                            ctx.recordDecodeError(pkt_props);
                            return rc;
                        }
                    }
                }
            },
            .frame => {
                if (ctx.last_seq_hdr) |*sh| {
                    const fh = frame.parseFrameHeader(hdr.payload, sh) catch {
                        ctx.recordDecodeError(pkt_props);
                        return ERR_EINVAL;
                    };
                    const c_fh = ctx.alloc.create(Dav1dFrameHeader) catch return ERR_ENOMEM;
                    fillCFrameHdr(c_fh, &fh, hdr.temporal_id, hdr.spatial_id);
                    const fh_ref = Dav1dRef.create(ctx.alloc, c_fh, null, destroyFrameHdr) catch {
                        ctx.alloc.destroy(c_fh);
                        return ERR_ENOMEM;
                    };
                    releaseOpt(&ctx.c_frame_hdr_ref);
                    ctx.last_frame_hdr = fh;
                    ctx.c_frame_hdr = c_fh;
                    ctx.c_frame_hdr_ref = fh_ref;
                    ctx.last_temporal_id = hdr.temporal_id;
                    ctx.last_spatial_id = hdr.spatial_id;
                    ctx.frames_parsed += 1;

                    const tg_slice = if (fh.tile_group_offset <= hdr.payload.len)
                        hdr.payload[fh.tile_group_offset..]
                    else
                        &[_]u8{};
                    const rc = ctx.decodeIntoPicture(tg_slice, sh, &fh, pkt_props);
                    if (rc < 0) {
                        ctx.recordDecodeError(pkt_props);
                        return rc;
                    }
                }
            },
            else => {},
        }
        pos += hdr.total_bytes;
    }

    ctx.packets_seen += 1;
    dav1d_data_unref(d);
    return 0;
}

export fn dav1d_get_picture(c: ?*Dav1dContext, out: ?*Dav1dPicture) callconv(.c) c_int {
    const ctx = c orelse return ERR_EINVAL;
    const dst = out orelse return ERR_EINVAL;
    const pic = ctx.popPicture() orelse return ERR_EAGAIN;
    dst.* = pic;
    return 0;
}

export fn dav1d_picture_unref(p: ?*Dav1dPicture) callconv(.c) void {
    const pic = p orelse return;
    releaseOpt(&pic.ref);
    releaseOpt(&pic.frame_hdr_ref);
    releaseOpt(&pic.seq_hdr_ref);
    releaseOpt(&pic.content_light_ref);
    releaseOpt(&pic.mastering_display_ref);
    releaseOpt(&pic.itut_t35_ref);
    dav1d_data_props_unref(&pic.m);
    pic.* = .{};
}

export fn dav1d_apply_grain(
    c: ?*Dav1dContext,
    out: ?*Dav1dPicture,
    in_pic: ?*const Dav1dPicture,
) callconv(.c) c_int {
    _ = c orelse return ERR_EINVAL;
    const dst = out orelse return ERR_EINVAL;
    const src = in_pic orelse return ERR_EINVAL;
    if (src.data[0] == null) return ERR_EINVAL;
    dst.* = Dav1dContext.clonePictureRef(src);
    return 0;
}

export fn dav1d_get_event_flags(c: ?*Dav1dContext, flags: ?*c_uint) callconv(.c) c_int {
    const ctx = c orelse return ERR_EINVAL;
    const out = flags orelse return ERR_EINVAL;
    out.* = ctx.event_flags;
    ctx.event_flags = 0;
    return 0;
}

export fn dav1d_get_decode_error_data_props(c: ?*Dav1dContext, out: ?*Dav1dDataProps) callconv(.c) c_int {
    const ctx = c orelse return ERR_EINVAL;
    const dst = out orelse return ERR_EINVAL;
    dst.* = ctx.last_err_props;
    ctx.last_err_props = .{};
    return 0;
}

// ============================================================================
// ABI Layout Assertions & End-to-End Tests
// ============================================================================

comptime {
    if (@sizeOf(usize) == 8) {
        // Verify exact byte offsets matching libdav1d v7 and dav1d-sys-0.7.1 on 64-bit targets.
        std.debug.assert(@sizeOf(Dav1dSettings) == 96);
        std.debug.assert(@offsetOf(Dav1dSettings, "allocator") == 24);
        std.debug.assert(@offsetOf(Dav1dSettings, "logger") == 48);
        std.debug.assert(@offsetOf(Dav1dSettings, "strict_std_compliance") == 64);
        std.debug.assert(@offsetOf(Dav1dSettings, "inloop_filters") == 72);
        std.debug.assert(@offsetOf(Dav1dSettings, "decode_frame_type") == 76);

        std.debug.assert(@sizeOf(Dav1dDataProps) == 48);
        std.debug.assert(@sizeOf(Dav1dData) == 72);
        std.debug.assert(@offsetOf(Dav1dData, "m") == 24);

        std.debug.assert(@sizeOf(Dav1dPicture) == 264);
        std.debug.assert(@offsetOf(Dav1dPicture, "data") == 16);
        std.debug.assert(@offsetOf(Dav1dPicture, "stride") == 40);
        std.debug.assert(@offsetOf(Dav1dPicture, "p") == 56);
        std.debug.assert(@offsetOf(Dav1dPicture, "m") == 72);
        std.debug.assert(@offsetOf(Dav1dPicture, "ref") == 248);
        std.debug.assert(@offsetOf(Dav1dPicture, "allocator_data") == 256);
    }
}

fn buildReducedFrameHeader16x16(base_q_idx: u8) obu.TestBitWriter {
    var fh_bw = obu.TestBitWriter{};
    fh_bw.writeBit(false); // disable_cdf_update
    fh_bw.writeBit(false); // allow_screen_content_tools
    fh_bw.writeBit(false); // render_and_frame_size_different
    fh_bw.writeBit(true); // uniform_tile_spacing (16x16 -> 1x1 SB -> 1x1 tile)
    fh_bw.writeBits(base_q_idx, 8); // base_q_idx
    fh_bw.writeBit(false); // delta_q_y_dc
    fh_bw.writeBit(false); // delta_q_u_dc
    fh_bw.writeBit(false); // delta_q_u_ac
    fh_bw.writeBit(false); // using_qmatrix
    fh_bw.writeBit(false); // segmentation_enabled
    fh_bw.writeBit(false); // delta_q_present
    fh_bw.writeBits(0, 6); // lf level 0
    fh_bw.writeBits(0, 6); // lf level 1
    fh_bw.writeBits(0, 3); // lf sharpness
    fh_bw.writeBit(false); // lf delta_enabled
    fh_bw.writeBit(false); // tx_mode = largest
    fh_bw.writeBit(false); // reduced_tx_set
    return fh_bw;
}

test "C-ABI end-to-end synthetic AV1 OBU_FRAME decode with metadata propagation and leak-free unref" {
    const testing_alloc = std.testing.allocator;

    try std.testing.expectEqual((DAV1D_API_VERSION_MAJOR << 16), dav1d_version_api());

    var settings: Dav1dSettings = undefined;
    dav1d_default_settings(&settings);
    try std.testing.expectEqual(@as(c_int, 1), dav1d_get_frame_delay(&settings));

    var ctx_opt: ?*Dav1dContext = null;
    try std.testing.expectEqual(@as(c_int, 0), openWithAllocator(testing_alloc, &ctx_opt, &settings));
    defer dav1d_close(&ctx_opt);
    const ctx = ctx_opt.?;

    // Sequence header OBU (reduced still picture 16x16, profile 0, 8-bit I420)
    const seq_obu = [_]u8{ 0x0A, 0x06, 0x18, 0x1D, 0xC3, 0xC3, 0xC0, 0x00 };

    // Verify dav1d_parse_sequence_header standalone API
    var parsed_sh = Dav1dSequenceHeader{};
    try std.testing.expectEqual(@as(c_int, 0), dav1d_parse_sequence_header(&parsed_sh, &seq_obu, seq_obu.len));
    try std.testing.expectEqual(@as(c_int, 16), parsed_sh.max_width);
    try std.testing.expectEqual(@as(c_int, 16), parsed_sh.max_height);
    try std.testing.expectEqual(DAV1D_PIXEL_LAYOUT_I420, parsed_sh.layout);
    try std.testing.expectEqual(@as(c_int, 0), parsed_sh.hbd);

    // Build OBU_FRAME = FrameHeader (base_q_idx = 40) + byte-aligned TileGroup payload
    var fh_bw = buildReducedFrameHeader16x16(40);
    const fh_bytes = fh_bw.bytes();
    var tile_raw: [512]u8 = undefined;
    const tile_bytes = tile.encodeSingle16x16TileForTest(&tile_raw, .dc, .dc, 64, -16, 16, false);

    const frame_payload_len = fh_bytes.len + tile_bytes.len;
    try std.testing.expect(frame_payload_len < 128);

    var pkt: [1024]u8 = undefined;
    var pos: usize = 0;
    // OBU_TEMPORAL_DELIMITER (type=2, has_size=1, size=0)
    pkt[pos] = (2 << 3) | 2;
    pkt[pos + 1] = 0;
    pos += 2;
    // OBU_SEQUENCE_HEADER
    @memcpy(pkt[pos .. pos + seq_obu.len], &seq_obu);
    pos += seq_obu.len;
    // OBU_FRAME (type=6, has_size=1)
    pkt[pos] = (6 << 3) | 2;
    pkt[pos + 1] = @intCast(frame_payload_len);
    pos += 2;
    @memcpy(pkt[pos .. pos + fh_bytes.len], fh_bytes);
    pos += fh_bytes.len;
    @memcpy(pkt[pos .. pos + tile_bytes.len], tile_bytes);
    pos += tile_bytes.len;

    // Test dav1d_data_wrap callback invocation on consume
    const CallbackFlag = struct {
        var freed: bool = false;
        fn freeCb(_: ?[*]const u8, cookie: ?*anyopaque) callconv(.c) void {
            const flag: *bool = @ptrCast(@alignCast(cookie.?));
            flag.* = true;
        }
    };
    var freed_flag = false;
    var data = Dav1dData{};
    try std.testing.expectEqual(@as(c_int, 0), dav1d_data_wrap(&data, &pkt, pos, CallbackFlag.freeCb, &freed_flag));
    data.m.timestamp = 90000;
    data.m.duration = 3000;
    data.m.offset = 42;

    try std.testing.expectEqual(@as(c_int, 0), dav1d_send_data(ctx, &data));
    try std.testing.expect(freed_flag);
    try std.testing.expectEqual(@as(usize, 0), data.sz);

    // Event flags should report NEW_SEQUENCE and then clear.
    var ev_flags: c_uint = 0;
    try std.testing.expectEqual(@as(c_int, 0), dav1d_get_event_flags(ctx, &ev_flags));
    try std.testing.expectEqual(DAV1D_EVENT_FLAG_NEW_SEQUENCE, ev_flags);
    try std.testing.expectEqual(@as(c_int, 0), dav1d_get_event_flags(ctx, &ev_flags));
    try std.testing.expectEqual(@as(c_uint, 0), ev_flags);

    // Retrieve decoded picture from FIFO queue.
    var pic = Dav1dPicture{};
    try std.testing.expectEqual(@as(c_int, 0), dav1d_get_picture(ctx, &pic));
    defer dav1d_picture_unref(&pic);

    try std.testing.expect(pic.data[0] != null);
    try std.testing.expect(pic.data[1] != null);
    try std.testing.expect(pic.data[2] != null);
    try std.testing.expect(pic.stride[0] >= 16);
    try std.testing.expect(pic.stride[1] >= 8);
    try std.testing.expectEqual(@as(c_int, 16), pic.p.w);
    try std.testing.expectEqual(@as(c_int, 16), pic.p.h);
    try std.testing.expectEqual(@as(c_int, 8), pic.p.bpc);
    try std.testing.expectEqual(DAV1D_PIXEL_LAYOUT_I420, pic.p.layout);
    try std.testing.expect(pic.seq_hdr != null);
    try std.testing.expectEqual(@as(c_int, 0), pic.seq_hdr.?.hbd);
    try std.testing.expect(pic.frame_hdr != null);
    try std.testing.expectEqual(@as(c_int, 40), pic.frame_hdr.?.quant.yac);
    try std.testing.expectEqual(@as(i64, 90000), pic.m.timestamp);
    try std.testing.expectEqual(@as(i64, 3000), pic.m.duration);
    try std.testing.expectEqual(@as(i64, 42), pic.m.offset);
    try std.testing.expectEqual(pos, pic.m.size);

    // Inspect decoded Y, U, V pixel planes.
    const y_plane: [*]const u8 = @ptrCast(pic.data[0].?);
    const u_plane: [*]const u8 = @ptrCast(pic.data[1].?);
    const v_plane: [*]const u8 = @ptrCast(pic.data[2].?);
    const y_stride: usize = @intCast(pic.stride[0]);
    const uv_stride: usize = @intCast(pic.stride[1]);
    for (0..16) |r| {
        for (0..16) |c_col| {
            const px = y_plane[r * y_stride + c_col];
            try std.testing.expect(px >= 147 and px <= 151);
        }
    }
    for (0..8) |r| {
        for (0..8) |c_col| {
            const upx = u_plane[r * uv_stride + c_col];
            const vpx = v_plane[r * uv_stride + c_col];
            try std.testing.expect(upx >= 116 and upx <= 120);
            try std.testing.expect(vpx >= 136 and vpx <= 140);
        }
    }

    // Verify dav1d_apply_grain returns a valid independent picture reference.
    var grain_pic = Dav1dPicture{};
    try std.testing.expectEqual(@as(c_int, 0), dav1d_apply_grain(ctx, &grain_pic, &pic));
    try std.testing.expectEqual(pic.data[0], grain_pic.data[0]);
    dav1d_picture_unref(&grain_pic);

    // Queue is now empty -> dav1d_get_picture must return -EAGAIN (-11).
    var empty_pic = Dav1dPicture{};
    try std.testing.expectEqual(ERR_EAGAIN, dav1d_get_picture(ctx, &empty_pic));

    // Send another frame and verify dav1d_flush drains queued frames cleanly without leaks.
    var data2 = Dav1dData{ .data = &pkt, .sz = pos };
    try std.testing.expectEqual(@as(c_int, 0), dav1d_send_data(ctx, &data2));
    try std.testing.expectEqual(@as(usize, 1), ctx.out_count);
    dav1d_flush(ctx);
    try std.testing.expectEqual(@as(usize, 0), ctx.out_count);
    try std.testing.expectEqual(ERR_EAGAIN, dav1d_get_picture(ctx, &empty_pic));
}

test "C-ABI separate OBU_FRAME_HEADER + OBU_TILE_GROUP and dav1d_data_create" {
    const testing_alloc = std.testing.allocator;
    var settings: Dav1dSettings = undefined;
    dav1d_default_settings(&settings);

    var ctx_opt: ?*Dav1dContext = null;
    try std.testing.expectEqual(@as(c_int, 0), openWithAllocator(testing_alloc, &ctx_opt, &settings));
    defer dav1d_close(&ctx_opt);
    const ctx = ctx_opt.?;

    const seq_obu = [_]u8{ 0x0A, 0x06, 0x18, 0x1D, 0xC3, 0xC3, 0xC0, 0x00 };
    var fh_bw = buildReducedFrameHeader16x16(100);
    const fh_bytes = fh_bw.bytes();
    var tile_raw: [512]u8 = undefined;
    const tile_bytes = tile.encodeSingle16x16TileForTest(&tile_raw, .dc, .dc, 0, 0, 0, false);

    const total_len = seq_obu.len + 2 + fh_bytes.len + 2 + tile_bytes.len;
    var d = Dav1dData{};
    const buf_opt = dav1d_data_create(&d, total_len);
    try std.testing.expect(buf_opt != null);
    const buf = buf_opt.?[0..total_len];

    var pos: usize = 0;
    @memcpy(buf[pos .. pos + seq_obu.len], &seq_obu);
    pos += seq_obu.len;
    // OBU_FRAME_HEADER (type=3, has_size=1)
    buf[pos] = (3 << 3) | 2;
    buf[pos + 1] = @intCast(fh_bytes.len);
    pos += 2;
    @memcpy(buf[pos .. pos + fh_bytes.len], fh_bytes);
    pos += fh_bytes.len;
    // OBU_TILE_GROUP (type=4, has_size=1)
    buf[pos] = (4 << 3) | 2;
    buf[pos + 1] = @intCast(tile_bytes.len);
    pos += 2;
    @memcpy(buf[pos .. pos + tile_bytes.len], tile_bytes);
    pos += tile_bytes.len;

    d.m.offset = 7;
    try std.testing.expectEqual(@as(c_int, 0), dav1d_send_data(ctx, &d));

    var pic = Dav1dPicture{};
    try std.testing.expectEqual(@as(c_int, 0), dav1d_get_picture(ctx, &pic));
    defer dav1d_picture_unref(&pic);
    try std.testing.expectEqual(@as(i64, 7), pic.m.offset);
    try std.testing.expectEqual(@as(c_int, 16), pic.p.w);
    try std.testing.expectEqual(@as(c_int, 16), pic.p.h);
    const y_plane: [*]const u8 = @ptrCast(pic.data[0].?);
    try std.testing.expectEqual(@as(u8, 128), y_plane[0]);
}
