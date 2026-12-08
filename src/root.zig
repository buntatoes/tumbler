// SPDX-License-Identifier: BlueOak-1.0.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: Independent from-scratch Zig + Assembly AV1 video decoder.

const std = @import("std");

pub const obu = @import("obu.zig");
pub const frame = @import("frame.zig");
pub const entropy = @import("entropy.zig");
pub const itx = @import("itx.zig");
pub const recon = @import("recon.zig");
pub const tile = @import("tile.zig");
pub const c_abi = @import("c_abi.zig");

comptime {
    _ = c_abi;
}

test {
    _ = obu;
    _ = frame;
    _ = entropy;
    _ = itx;
    _ = recon;
    _ = tile;
    _ = c_abi;
}

test "AV1 LEB128 and complete OBU_SEQUENCE_HEADER parsing" {
    // OBU_SEQUENCE_HEADER (type=1), has_size_field=1 -> (1<<3)|2 = 0x0A
    // Reduced still picture header: profile=0 (3b), still=1 (1b), reduced=1 (1b), level=0 (5b),
    // w_bits-1=7 (4b), h_bits-1=7 (4b), max_w-1=15 (8b), max_h-1=15 (8b),
    // sb128=0, filter_intra=0, intra_edge=0, superres=0, cdef=0, restoration=0 (6b),
    // high_bitdepth=0, mono=0, color_desc=0, range=0, csp=0 (2b), sep_uv=0, film_grain=0 (8b)
    // Total = 48 bits = 6 bytes.
    const pkt = [_]u8{ 0x0A, 0x06, 0x18, 0x1D, 0xC3, 0xC3, 0xC0, 0x00 };
    const hdr = try obu.parseObu(&pkt);
    try std.testing.expectEqual(obu.ObuType.sequence_header, hdr.obu_type);
    try std.testing.expectEqual(@as(usize, 6), hdr.payload.len);

    const sh = try obu.parseSequenceHeader(hdr.payload);
    try std.testing.expectEqual(@as(u3, 0), sh.seq_profile);
    try std.testing.expect(sh.still_picture);
    try std.testing.expect(sh.reduced_still_picture_header);
    try std.testing.expectEqual(@as(u32, 16), sh.max_frame_width);
    try std.testing.expectEqual(@as(u32, 16), sh.max_frame_height);
    try std.testing.expectEqual(@as(u8, 8), sh.color_config.bit_depth);
    try std.testing.expect(!sh.color_config.mono_chrome);
}
