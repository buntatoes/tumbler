// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: Drop-in libdav1d C ABI surface for GStreamer (gst-plugins-rs) and native consumers.

const std = @import("std");
const obu = @import("obu.zig");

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
    packets_seen: u64 = 0,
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
}

export fn dav1d_send_data(ctx: *Dav1dContext, in_data: *Dav1dData) callconv(.c) c_int {
    const ptr = in_data.data orelse return -22; // -EINVAL
    if (in_data.sz == 0) return -11; // -EAGAIN
    const slice = ptr[0..in_data.sz];
    var pos: usize = 0;
    while (pos < slice.len) {
        const hdr = obu.parseObu(slice[pos..]) catch return -22;
        if (hdr.obu_type == .sequence_header) {
            if (obu.parseSequenceHeader(hdr.payload)) |sh| {
                ctx.last_seq_hdr = sh;
            } else |_| {}
        }
        pos += hdr.total_bytes;
    }
    ctx.packets_seen += 1;
    in_data.data = null;
    in_data.sz = 0;
    return 0;
}

export fn dav1d_get_picture(_: *Dav1dContext, _: *Dav1dPicture) callconv(.c) c_int {
    // Entropy/symbol decode, inverse transform, and loop filters are implemented incrementally.
    return -11; // -EAGAIN
}

export fn dav1d_picture_unref(p: *Dav1dPicture) callconv(.c) void {
    p.* = .{};
}

export fn dav1d_data_unref(d: *Dav1dData) callconv(.c) void {
    d.* = .{};
}
