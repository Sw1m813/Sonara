// Compile the shared runtime into each app under its existing asset ID.
// Each platform keeps its own audio tap and build flags.

import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;
    final os = input.config.code.targetOS;
    const shared = '../../packages/sonara_native';
    await CBuilder.library(
      name: 'ypm_qjs',
      assetName: 'qjs',
      sources: [
        '$shared/qjs_shim.c',
        '$shared/quickjs/quickjs-amalgam.c',
        // 热重启时清 mpv 回调，见文件头注释。
        '$shared/mpv_guard.c',
        // Windows and Android ship without the spectrum or audio capture.
        if (os == OS.macOS || os == OS.linux) ...[
          'native/audio_tap.c',
          '$shared/spectrum.c',
        ],
        // Main window geometry; the runners include the header, this only
        // exports test entry points (test/app/window_placement_test.dart).
        if (os != OS.iOS) '$shared/window_placement.c',
      ],
      includes: ['native', shared],
      // MSVC 只认 c11/c17，没有 gnu11
      std: os == OS.windows ? 'c11' : 'gnu11',
      // 不定义 QJS_BUILD_LIBC：插件拿不到 std/os 模块，没有文件和进程能力。
      defines: {
        '_GNU_SOURCE': null,
        // 和 quickjs-ng 自己的 CMakeLists.txt 一致
        if (os == OS.windows) ...{
          'WIN32_LEAN_AND_MEAN': null,
          '_WIN32_WINNT': '0x0601',
        },
      },
      libraries: [if (os == OS.linux || os == OS.android) 'm'],
      frameworks: [
        'Foundation',
        if (os == OS.macOS) ...['AudioToolbox', 'AudioUnit'],
      ],
      // MSVC：quickjs-ng 用 <stdatomic.h>，要显式打开 C11 原子操作；
      // 源码注释是 UTF-8 中文，按 UTF-8 读免得在中文系统上报 C4819。
      flags: os == OS.windows
          ? ['/experimental:c11atomics', '/utf-8']
          : ['-fvisibility=hidden', '-Wno-everything'],
    ).run(
      input: input,
      output: output,
      logger: Logger('')
        ..level = Level.WARNING
        ..onRecord.listen((r) => stderr.writeln(r.message)),
    );
  });
}
