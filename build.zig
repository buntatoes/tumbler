// SPDX-License-Identifier: BlueOak-1.0.0
// Copyright (c) 2026 buntatoes

const std = @import("std");
const builtin = @import("builtin");

fn applyPortableX86Baseline(query: std.Target.Query) std.Target.Query {
    var out = query;
    const arch = out.cpu_arch orelse builtin.cpu.arch;
    if (arch == .x86_64 and out.cpu_model == .determined_by_arch_os) {
        out.cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v2 };
    }
    return out;
}

pub fn build(b: *std.Build) void {
    const target_query = applyPortableX86Baseline(b.standardTargetOptionsQueryOnly(.{}));
    const target = b.resolveTargetQuery(target_query);
    const optimize = b.standardOptimizeOption(.{});
    const glibc_compat = b.option(bool, "glibc-compat", "Target glibc 2.31 for broad Linux compatibility (default: true in Release builds)") orelse (optimize != .debug);

    const eff_target = if (glibc_compat and target.result.os.tag == .linux and target.result.abi.isGnu()) blk: {
        var compat_query = target_query;
        compat_query.cpu_arch = target.result.cpu.arch;
        compat_query.os_tag = .linux;
        compat_query.abi = .gnu;
        compat_query.glibc_version = .{ .major = 2, .minor = 31, .patch = 0 };
        break :blk b.resolveTargetQuery(compat_query);
    } else target;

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
