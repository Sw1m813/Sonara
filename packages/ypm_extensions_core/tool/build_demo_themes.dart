// Copyright (c) 2026 Sw1m813
// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:ypm_extensions_core/ypm_extensions_core.dart';

void main() {
  final root = Directory.current.parent.parent;
  final fontDir = Directory('${root.path}/apps/desktop/assets/fonts');
  Uint8List readFont(String name) =>
      File('${fontDir.path}/$name').readAsBytesSync();

  final assets = <String, Uint8List>{
    'assets/Archivo-400.ttf': readFont('Archivo-400.ttf'),
    'assets/Archivo-600.ttf': readFont('Archivo-600.ttf'),
    'assets/Archivo-700.ttf': readFont('Archivo-700.ttf'),
  };

  final minimalZip = YpmThemePackageBuilder.build(
    manifest: BuiltinThemes.minimalGlassManifest(includeBundledFonts: true),
    assets: assets,
  );
  final warmZip = YpmThemePackageBuilder.build(
    manifest: BuiltinThemes.warmPaperManifest(includeBundledFonts: true),
    assets: assets,
  );

  for (final app in ['desktop', 'android']) {
    final outDir = Directory('${root.path}/apps/$app/assets/themes');
    outDir.createSync(recursive: true);
    File('${outDir.path}/minimal_glass.ypmtheme').writeAsBytesSync(minimalZip);
    File('${outDir.path}/warm_paper.ypmtheme').writeAsBytesSync(warmZip);
    stdout.writeln(
      '$app: minimal_glass=${minimalZip.length}B, warm_paper=${warmZip.length}B',
    );
  }
}
