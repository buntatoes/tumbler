// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 buntatoes
//
// Tumbler independent AV1 decoder (C-ABI compatibility layer, not affiliated with VideoLAN or dav1d).

const std = @import("std");
const obu = @import("obu.zig");
const frame = @import("frame.zig");

const c_alloc = std.heap.c_allocator;

pub const Dav1dSettings = extern struct {
    n_threads: c_int = 0,
    max_frame_delay: c_int = 0,
    apply_grain: c_int = 1,
    operating_point: c_int = 0,
    all_layers: c_int = 1,
    frame_size_limit: c_uint = 0,
    strict_std_compliance: c_int = 0,
    output_invisible_frames: c_int = 0,
    inloop_filters: c_uint = 0x7,
    decode_frame_type: c_uint = 0,
};

pub const Dav1dData = extern struct {
    data: ?[*]const u8 = null,
    sz: usize = 0,
    ref: ?*anyopaque = null,
    m_timestamp: i64 = -1,
    m_duration: i64 = 0,
    m_offset: i64 = -1,
    m_size: usize = 0,
    m_user_data: ?*anyopaque = null,
};

pub const Dav1dPicture = extern struct {
    seq_hdr: ?*anyopaque = null,
    frame_hdr: ?*anyopaque = null,
    data: [3]?*anyopaque = .{ null, null, null },
    stride: [2]isize = .{ 0, 0 },
    width: c_int = 0,
    height: c_int = 0,
    bpc: c_int = 8,
};

pub const Dav1dContext = struct {
    settings: Dav1dSettings,
    last_seq_hdr: ?obu.SequenceHeader = null,
    last_frame_hdr: ?frame.FrameHeader = null,
    packets_seen: u64 = 0,
    frames_parsed: u64 = 0,
};

export fn dav1d_version() callconv(.c) [*:0]const u8 {
    return "0.1.0-tumbler";
}

export fn dav1d_default_settings(s: *Dav1dSettings) callconv(.c) void {
    s.* = .{};
}

export fn dav1d_open(c_out: *?*Dav1dContext, s: *const Dav1dSettings) callconv(.c) c_int {
    const ctx = c_alloc.create(Dav1dContext) catch return -12; // -ENOMEM
    ctx.* = .{ .settings = s.* };
    c_out.* = ctx;
    return 0;
}

export fn dav1d_close(c_out: *?*Dav1dContext) callconv(.c) void {
    if (c_out.*) |ctx| {
        c_alloc.destroy(ctx);
        c_out.* = null;
    }
}

export fn dav1d_flush(ctx: *Dav1dContext) callconv(.c) void {
    ctx.packets_seen = 0;
    ctx.frames_parsed = 0;
    ctx.last_frame_hdr = null;
}

export fn dav1d_send_data(ctx: *Dav1dContext, in_data: *Dav1dData) callconv(.c) c_int {
    const ptr = in_data.data orelse return -22; // -EINVAL
    if (in_data.sz == 0) return -11; // -EAGAIN
    const slice = ptr[0..in_data.sz];
    var pos: usize = 0;
    while (pos < slice.len) {
        const hdr = obu.parseObu(slice[pos..]) catch return -22;
        switch (hdr.obu_type) {
            .sequence_header => {
                if (obu.parseSequenceHeader(hdr.payload)) |sh| {
                    ctx.last_seq_hdr = sh;
                } else |_| return -22;
            },
            .frame_header, .frame => {
                if (ctx.last_seq_hdr) |*sh| {
                    if (frame.parseFrameHeader(hdr.payload, sh)) |fh| {
                        ctx.last_frame_hdr = fh;
                        ctx.frames_parsed += 1;
                    } else |_| return -22;
                }
            },
            else => {},
        }
        pos += hdr.total_bytes;
    }
    ctx.packets_seen += 1;
    in_data.data = null;
    in_data.sz = 0;
    return 0;
}

export fn dav1d_get_picture(_: *Dav1dContext, _: *Dav1dPicture) callconv(.c) c_int {
    // Full tile reconstruction pipeline is wired incrementally.
    return -11; // -EAGAIN
}

export fn dav1d_picture_unref(p: *Dav1dPicture) callconv(.c) void {
    p.* = .{};
}

export fn dav1d_data_unref(d: *Dav1dData) callconv(.c) void {
    d.* = .{};
}

test "C-ABI dav1d_send_data parses sequence header and frame header OBUs" {
    var settings: Dav1dSettings = undefined;
    dav1d_default_settings(&settings);

    var ctx_opt: ?*Dav1dContext = null;
    try std.testing.expectEqual(@as(c_int, 0), dav1d_open(&ctx_opt, &settings));
    defer dav1d_close(&ctx_opt);
    const ctx = ctx_opt.?;

    // Build an OBU_SEQUENCE_HEADER (reduced still picture 16x16) + OBU_FRAME_HEADER
    var fh_bw = obu.TestBitWriter{};
    fh_bw.writeBit(false); // disable_cdf_update
    fh_bw.writeBit(false); // allow_screen_content_tools
    fh_bw.writeBit(false); // render_and_frame_size_different
    fh_bw.writeBit(true); // uniform_tile_spacing (16x16 -> 1x1 SB -> 1x1 tile, no extra tile bits)
    fh_bw.writeBits(100, 8); // base_q_idx = 100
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
    fh_bw.writeBit(false); // tx_mode_select
    fh_bw.writeBit(false); // reduced_tx_set
    const fh_bytes = fh_bw.bytes();

    var pkt: [64]u8 = undefined;
    const seq_obu = [_]u8{ 0x0A, 0x06, 0x18, 0x1D, 0xC3, 0xC3, 0xC0, 0x00 };
    @memcpy(pkt[0..seq_obu.len], &seq_obu);
    var pos: usize = seq_obu.len;
    pkt[pos] = (3 << 3) | 2; // OBU_FRAME_HEADER, has_size_field = 1
    pos += 1;
    pkt[pos] = @intCast(fh_bytes.len);
    pos += 1;
    @memcpy(pkt[pos .. pos + fh_bytes.len], fh_bytes);
    pos += fh_bytes.len;

    var data = Dav1dData{ .data = &pkt, .sz = pos };
    try std.testing.expectEqual(@as(c_int, 0), dav1d_send_data(ctx, &data));
    try std.testing.expect(ctx.last_seq_hdr != null);
    try std.testing.expect(ctx.last_frame_hdr != null);
    try std.testing.expectEqual(@as(u64, 1), ctx.frames_parsed);
    try std.testing.expectEqual(@as(u32, 16), ctx.last_frame_hdr.?.frame_width);
    try std.testing.expectEqual(@as(u8, 100), ctx.last_frame_hdr.?.quantization.base_q_idx);

    var pic = Dav1dPicture{};
    try std.testing.expectEqual(@as(c_int, -11), dav1d_get_picture(ctx, &pic));
}
