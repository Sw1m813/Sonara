// Scene-aware image sizes: plugins may send images: { small, medium, large }
// next to imageUrl; desktop renderers pick the smallest tier covering pixel width.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/data.dart' as d;
import 'package:sonara/music/images.dart';
import 'package:sonara/music/models.dart';
import 'package:sonara/ui/icons.dart';

const _all = ImageSet(small: 's', medium: 'm', large: 'l');

void main() {
  setUp(ImageVariants.clear);

  test('picks smallest tier covering pixel width', () {
    expect(_all.pick(120, original: 'o'), 's');
    expect(_all.pick(256, original: 'o'), 's');
    expect(_all.pick(257, original: 'o'), 'm');
    expect(_all.pick(512, original: 'o'), 'm');
    expect(_all.pick(513, original: 'o'), 'l');
    expect(_all.pick(null, original: 'o'), 'o');
  });

  test('models register image variants via parseImage', () {
    final a = Album.fromJson({
      'id': '1',
      'name': 'A',
      'imageUrl': 'orig',
      'images': {'small': 's', 'medium': 'm', 'large': 'l'},
    });
    expect(a.imageUrl, 'orig');
    expect(ImageVariants.lookup('orig'), _all);
    expect(ImageVariants.resolve('orig', 180), 's');
    expect(ImageVariants.resolve('orig', 600), 'l');
  });

  test('without imageUrl the largest variant becomes canonical URL', () {
    final p = Playlist.fromJson({
      'id': '1',
      'name': 'P',
      'images': {'small': 's', 'medium': 'm'},
    });
    expect(p.imageUrl, 'm');
    expect(ImageVariants.resolve('m', 100), 's');
  });

  test('coverImage resolves variant for requested pixel width', () {
    ImageVariants.register(
      'https://example.com/orig.jpg',
      const ImageSet(
        small: 'https://example.com/small.jpg',
        medium: 'https://example.com/med.jpg',
        large: 'https://example.com/large.jpg',
      ),
    );
    expect(
      d.coverImage('https://example.com/orig.jpg', px: 160),
      isA<ImageProvider>(),
    );
    expect(
      ImageVariants.resolve('https://example.com/orig.jpg', 160),
      'https://example.com/small.jpg',
    );
  });

  testWidgets('Cover widget builds cleanly with image variants', (
    tester,
  ) async {
    ImageVariants.register('https://example.com/o.jpg', _all);
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Cover('https://example.com/o.jpg', w: 64, h: 64),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
