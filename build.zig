const std = @import("std");

/// Build configuration for DemoForge.
///
/// Produces a single native binary that composites screen recordings
/// into polished product demos. Phase 2 adds screen capture via Swift.
///
/// Build strategy for Swift interop:
///   1. swiftc compiles capture_bridge.swift into a .dylib (handles Swift runtime)
///   2. Zig links against the .dylib + macOS frameworks
///   This avoids manually resolving Swift runtime symbols.
pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // ---------------------------------------------------------------
    // Swift capture bridge — compile into dynamic library
    // swiftc handles Swift runtime linking automatically
    // ---------------------------------------------------------------
    const swift_compile = b.addSystemCommand(&.{
        "swiftc",
        "-emit-library",
        "-parse-as-library",
        "-O",
        "-module-name",
        "CaptureEngine",
        "-Xlinker",
        "-install_name",
        "-Xlinker",
        "@rpath/libcapture.dylib",
        "-import-objc-header",
    });
    swift_compile.addFileArg(b.path("swift/capture_bridge.h"));
    swift_compile.addArg("-o");
    const swift_dylib = swift_compile.addOutputFileArg("libcapture.dylib");
    swift_compile.addFileArg(b.path("swift/capture_bridge.swift"));

    // ---------------------------------------------------------------
    // Main executable
    // ---------------------------------------------------------------
    const exe_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    const exe = b.addExecutable(.{
        .name = "demoforge",
        .root_module = exe_module,
    });

    // Link the Swift capture dylib
    exe.addObjectFile(swift_dylib);

    // Set rpath so the binary finds libcapture.dylib next to itself at runtime
    exe.addRPath(.{ .cwd_relative = "@executable_path" });
    exe.addRPath(swift_dylib.dirname());

    // macOS frameworks required by ScreenCaptureKit
    exe.linkFramework("ScreenCaptureKit");
    exe.linkFramework("CoreGraphics");
    exe.linkFramework("CoreMedia");
    exe.linkFramework("AVFoundation");
    exe.linkFramework("AppKit");
    exe.linkFramework("Foundation");
    exe.linkLibC();

    b.installArtifact(exe);

    // Also install the dylib next to the binary
    const install_dylib = b.addInstallFile(swift_dylib, "bin/libcapture.dylib");
    b.getInstallStep().dependOn(&install_dylib.step);

    // `zig build run -- <args>` for quick dev iteration
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| {
        run_cmd.addArgs(args);
    }
    const run_step = b.step("run", "Run DemoForge");
    run_step.dependOn(&run_cmd.step);

    // ---------------------------------------------------------------
    // Unit tests — no Swift linking needed
    // ---------------------------------------------------------------
    const test_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    const unit_tests = b.addTest(.{
        .root_module = test_module,
    });
    const run_tests = b.addRunArtifact(unit_tests);

    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_tests.step);
}
