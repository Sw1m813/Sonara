import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Scrollable;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/state.dart';

Finder iconPreview(int id) {
  final loader = SvgAssetLoader('assets/app_icons/$id.svg');
  return find.byWidgetPredicate(
    (w) => w is SvgPicture && w.bytesLoader == loader,
  );
}

Future<void> selectIcon(WidgetTester t, AppState app, int id) async {
  final option = iconPreview(id);
  // Keep the full icon outside the settings list's edge fade.
  await Scrollable.ensureVisible(t.element(option), alignment: 0.5);
  await t.pump();
  await t.tap(option);
  await t.pump();
  expect(app.appIcon, id);
}

/// Render the SVG independently of the widget tree and native icon channel.
Future<ByteData> iconPixels(String asset, int size) async {
  final source = await vg.loadPicture(SvgAssetLoader(asset), null);
  try {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..scale(size / source.size.width, size / source.size.height)
      ..drawPicture(source.picture);
    final scaled = recorder.endRecording();
    try {
      final image = await scaled.toImage(size, size);
      try {
        return (await image.toByteData())!;
      } finally {
        image.dispose();
      }
    } finally {
      scaled.dispose();
    }
  } finally {
    source.picture.dispose();
  }
}
