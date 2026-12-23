import 'package:flutter_test/flutter_test.dart';
import 'package:sonara/music/models.dart';

void main() {
  test('images tiers fill in a missing imageUrl with the largest one', () {
    expect(
      Album.fromJson({
        'id': '1',
        'name': 'x',
        'images': {'small': 's', 'medium': 'm'},
      }).imageUrl,
      'm',
    );
    expect(
      Artist.fromJson({
        'id': '1',
        'name': 'x',
        'images': {'small': 's', 'large': 'l'},
      }).imageUrl,
      'l',
    );
    expect(
      Playlist.fromJson({
        'id': '1',
        'name': 'x',
        'imageUrl': 'full',
        'images': {'large': 'l'},
      }).imageUrl,
      'full',
    );
    expect(Album.fromJson({'id': '1', 'name': 'x'}).imageUrl, '');
  });
}
