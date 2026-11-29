// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 buntatoes

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const glibc_compat = b.option(bool, "glibc-compat", "Target glibc 2.31 for broad Linux compatibility") orelse false;

    const eff_target = if (glibc_compat and target.result.os.tag == .linux)
        b.resolveTargetQuery(.{
            .cpu_arch = target.result.cpu.arch,
            .os_tag = .linux,
            .abi = .gnu,
            .glibc_version = .{ .major = 2, .minor = 31, .patch = 0 },
        })
    else
        target;

    const tumbler_mod = b.createModule(.{
        .root_source_file = b.path("src/root.zig"),
        .target = eff_target,
        .optimize = optimize,
        .link_libc = true,
        .strip = (optimize != .debug),
    });

    // C-ABI compatibility shared library for GStreamer and native C consumers.
    const dav1d_so = b.addLibrary(.{
        .name = "dav1d",
        .root_module = tumbler_mod,
        .linkage = .dynamic,
        .version = .{ .major = 7, .minor = 0, .patch = 0 },
    });
    b.installArtifact(dav1d_so);

    // Static library for direct Zig/C embedding.
    const tumbler_static = b.addLibrary(.{
        .name = "tumbler",
        .root_module = tumbler_mod,
        .linkage = .static,
    });
    b.installArtifact(tumbler_static);

    // Install C headers and relocatable pkg-config file.
    b.installDirectory(.{
        .source_dir = b.path("include"),
        .install_dir = .header,
        .install_subdir = "",
    });
    b.installFile("pkgconfig/dav1d.pc", "lib/pkgconfig/dav1d.pc");
    b.installFile("LICENSE", "share/doc/tumbler/LICENSE");
    b.installFile("PATENTS.AV1", "share/doc/tumbler/PATENTS.AV1");

    const test_step = b.step("test", "Run Tumbler AV1 decoder unit tests");
    const unit_tests = b.addTest(.{ .root_module = tumbler_mod });
    test_step.dependOn(&b.addRunArtifact(unit_tests).step);
}
