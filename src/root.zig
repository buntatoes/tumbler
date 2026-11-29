// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 buntatoes
//
// Tumbler: From-scratch Zig + Assembly AV1 video decoder (`libdav1d` C-ABI drop-in).

const std = @import("std");

pub const obu = @import("obu.zig");
pub const c_abi = @import("c_abi.zig");

comptime {
    _ = c_abi;
}

test "AV1 LEB128 and OBU_SEQUENCE_HEADER parsing" {
    // OBU_SEQUENCE_HEADER (type=1), has_size_field=1 -> (1<<3)|2 = 0x0A
    // Reduced still picture header: profile=0 (3b), still=1 (1b), reduced=1 (1b), level=0 (5b)
    // w_bits-1 = 7 (8 bits -> 0111), h_bits-1 = 7 (8 bits -> 0111), width-1 = 15 (16px), height-1 = 15 (16px)
    // Bits: 000 1 1 00000 0111 0111 00001111 00001111 -> 34 bits -> 5 bytes
    // Byte0: 0001_1000 = 0x18
    // Byte1: 0001_1101 = 0x1D
    // Byte2: 1100_0011 = 0xC3
    // Byte3: 1100_0011 = 0xC3
    // Byte4: 1100_0000 = 0xC0
    const pkt = [_]u8{ 0x0A, 0x05, 0x18, 0x1D, 0xC3, 0xC3, 0xC0 };
    const hdr = try obu.parseObu(&pkt);
    try std.testing.expectEqual(obu.ObuType.sequence_header, hdr.obu_type);
    try std.testing.expectEqual(@as(usize, 5), hdr.payload.len);

    const sh = try obu.parseSequenceHeader(hdr.payload);
    try std.testing.expectEqual(@as(u3, 0), sh.seq_profile);
    try std.testing.expect(sh.still_picture);
    try std.testing.expect(sh.reduced_still_picture_header);
    try std.testing.expectEqual(@as(u32, 16), sh.max_frame_width);
    try std.testing.expectEqual(@as(u32, 16), sh.max_frame_height);
}
