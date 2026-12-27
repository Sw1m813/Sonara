import 'dart:io';
import 'dart:typed_data';

import 'package:ypm_extensions_core/ypm_extensions_core.dart';

/// Build legacy packages in memory. They are no longer shipped as assets.
Uint8List themeFixture(String id, {bool fonts = false}) {
  final manifest = switch (id) {
    BuiltinThemes.minimalGlassId => BuiltinThemes.minimalGlassManifest,
    BuiltinThemes.warmPaperId => BuiltinThemes.warmPaperManifest,
    BuiltinThemes.vinylNoirId => BuiltinThemes.vinylNoirManifest,
    BuiltinThemes.editorialSharpId => BuiltinThemes.editorialSharpManifest,
    BuiltinThemes.lyricsVinylStageId => BuiltinThemes.lyricsVinylStageManifest,
    BuiltinThemes.lyricsNeonImmersiveId =>
      BuiltinThemes.lyricsNeonImmersiveManifest,
    _ => throw ArgumentError.value(id, 'id'),
  };
  return YpmThemePackageBuilder.build(
    manifest: manifest(includeBundledFonts: fonts),
    assets: {
      if (fonts)
        for (final weight in [400, 600, 700])
          'assets/Archivo-$weight.ttf': File('assets/fonts/Archivo-$weight.ttf')
              .readAsBytesSync(),
    },
  );
}
