// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'plugin_media.dart' show checkedAudioType, pcmWaveHeader;

const _limit = 256 << 20;
const _timeout = Duration(seconds: 18);

/// Do not search PATH or execute scripts. An explicit local absolute path is
/// authoritative, including when a previously configured binary is removed.
String? _decoder() {
  if (!Platform.isLinux && !Platform.isWindows && !Platform.isMacOS) {
    return null;
  }
  final configured = Platform.environment['SONARA_FFMPEG_PATH'];
  final paths = [
    if (configured != null)
      configured
    else if (Platform.isWindows) ...[
      p.join(p.dirname(Platform.resolvedExecutable), 'ffmpeg.exe'),
      for (final env in ['ProgramFiles', 'ProgramW6432'])
        if (Platform.environment[env] case final root?) ...[
          p.join(root, 'ffmpeg', 'bin', 'ffmpeg.exe'),
          p.join(root, 'ffmpeg', 'ffmpeg.exe'),
        ],
    ] else ...[
      if (Platform.isMacOS) '/opt/homebrew/bin/ffmpeg',
      '/usr/bin/ffmpeg',
      '/usr/local/bin/ffmpeg',
    ],
  ];
  for (final path in paths) {
    if (!p.isAbsolute(path) || path.contains('\x00')) continue;
    if (Platform.isWindows &&
        (!RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path) ||
            p.extension(path).toLowerCase() != '.exe')) {
      continue;
    }
    final stat = File(path).statSync();
    if (stat.type == FileSystemEntityType.file &&
        (Platform.isWindows || stat.mode & 0x49 != 0)) {
      return path;
    }
  }
  return null;
}

bool get hasDesktopDecoder => _decoder() != null;

/// Local, authorized data only. Copy the checked file into a private directory
/// under a fixed name. This keeps private paths out of process arguments and
/// gives the MOV demuxer a seekable input for files with a trailing moov box.
Future<void> decodeDesktopWave(String inputPath, String outputPath) async {
  final binary = _decoder();
  if (binary == null) throw UnsupportedError('FFmpeg unavailable');
  if (await FileSystemEntity.type(inputPath, followLinks: false) !=
      FileSystemEntityType.file) {
    throw const FormatException('Expected a local audio file');
  }
  final clock = Stopwatch()..start();
  final temp = await Directory.systemTemp.createTemp('sonara-pcm-');
  try {
    final staged = File(p.join(temp.path, 'input.bin'));
    final source = await File(inputPath).open();
    late String type;
    try {
      final copy = await staged.open(mode: FileMode.writeOnly);
      try {
        var remaining = await source.length();
        if (remaining > _limit) throw RangeError('Source exceeds 256 MiB');
        while (remaining > 0) {
          if (clock.elapsed >= _timeout) throw TimeoutException('Audio copy');
          final chunk = await source.read(remaining.clamp(1, 128 << 10));
          if (chunk.isEmpty) throw const FormatException('Truncated audio');
          await copy.writeFrom(chunk);
          remaining -= chunk.length;
        }
      } finally {
        await copy.close();
      }
    } finally {
      await source.close();
    }

    // Validate the exact bytes FFmpeg will read even if the source plugin
    // modifies its cache in place while we copy it.
    final checked = await staged.open();
    try {
      type = await checkedAudioType(checked);
    } finally {
      await checked.close();
    }
    final demuxer = switch (type) {
      'audio/mpeg' => 'mp3',
      'audio/mp4' => 'mov',
      'audio/aac' => 'aac',
      'audio/aiff' => 'aiff',
      'audio/flac' => 'flac',
      'audio/wav' => 'wav',
      _ => throw const FormatException('Unsupported audio'),
    };
    final target = File(outputPath);
    await target.create(exclusive: true);
    try {
      final sink = await target.open(mode: FileMode.writeOnly);
      try {
        await _convert(binary, temp, demuxer, sink, _timeout - clock.elapsed);
      } finally {
        await sink.close();
      }
    } catch (_) {
      if (await FileSystemEntity.type(target.path, followLinks: false) ==
          FileSystemEntityType.file) {
        await target.delete();
      }
      rethrow;
    }
  } finally {
    await temp.delete(recursive: true);
  }
}

Future<void> _convert(
  String binary,
  Directory temp,
  String demuxer,
  RandomAccessFile output,
  Duration budget,
) async {
  if (budget <= Duration.zero) throw TimeoutException('Audio conversion');
  await output.writeFrom(pcmWaveHeader(2, 0));
  // Force the demuxer selected by the container checks. Never probe a
  // playlist, resolve an external reference, or forward tags or headers.
  final process = await Process.start(
    binary,
    [
      '-nostdin',
      '-hide_banner',
      '-loglevel',
      'error',
      '-xerror',
      '-max_alloc',
      '67108864',
      '-protocol_whitelist',
      'file',
      '-format_whitelist',
      demuxer == 'mov' ? 'mov,mp4,m4a,3gp,3g2,mj2' : demuxer,
      if (demuxer == 'mov') ...[
        '-enable_drefs',
        '0',
        '-use_absolute_path',
        '0',
      ],
      '-f',
      demuxer,
      '-i',
      'input.bin',
      '-map',
      '0:a:0',
      '-vn',
      '-sn',
      '-dn',
      '-map_metadata',
      '-1',
      '-ar',
      '48000',
      '-ac',
      '2',
      '-c:a',
      'pcm_s16le',
      '-protocol_whitelist',
      'pipe',
      '-f',
      's16le',
      'pipe:1',
    ],
    workingDirectory: temp.path,
    includeParentEnvironment: false,
    environment: {
      if (Platform.isWindows && Platform.environment['SystemRoot'] != null)
        'SystemRoot': Platform.environment['SystemRoot']!,
    },
  );
  var timedOut = false;
  var exited = false;
  final timer = Timer(budget, () {
    timedOut = true;
    process.kill(ProcessSignal.sigkill);
  });
  final diagnostics = process.stderr.drain<void>();
  try {
    await process.stdin.close();
    var bytes = 0;
    await for (final chunk in process.stdout) {
      if (bytes + chunk.length > _limit - 44) {
        throw RangeError('PCM exceeds 256 MiB');
      }
      await output.writeFrom(chunk);
      bytes += chunk.length;
    }
    final exit = await process.exitCode;
    exited = true;
    timer.cancel();
    if (timedOut) throw TimeoutException('Audio conversion');
    if (exit != 0 || bytes == 0 || bytes % 4 != 0) {
      throw const FormatException('Failed to decode audio');
    }
    await output.setPosition(0);
    await output.writeFrom(pcmWaveHeader(2, bytes));
  } finally {
    timer.cancel();
    if (!exited) {
      process.kill(ProcessSignal.sigkill);
      await process.exitCode;
    }
    await diagnostics;
  }
}
