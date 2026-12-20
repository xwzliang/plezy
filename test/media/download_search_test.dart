import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/download_search.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_kind.dart';

import '../test_helpers/media_items.dart';

void main() {
  final index = DownloadSearchIndex([
    testMediaItem(
      id: 'episode',
      kind: MediaKind.episode,
      title: 'Pilot',
      grandparentTitle: 'Orbit',
      parentIndex: 2,
      index: 3,
    ),
    testMediaItem(
      id: 'track',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.track,
      title: 'Into Orbit',
      parentTitle: 'Space Walk',
      grandparentTitle: 'Café Duo',
      originalTitle: 'Guest Singer',
    ),
    testMediaItem(id: 'prefix', title: 'Orbit: Return'),
    testMediaItem(id: 'movie', backend: MediaBackend.emby, title: 'Orbit', year: 2024, originalTitle: '軌道'),
  ]);

  Iterable<String> ids(String query) => index.search(query).map((item) => item.id);

  test('exact and prefix titles outrank partial titles and related metadata', () {
    expect(ids(' ORBIT '), ['movie', 'prefix', 'track', 'episode']);
    expect(ids('orbit: 2024'), ['movie']);
    expect(ids('軌道'), ['movie']);
    expect(ids('---'), isEmpty);
  });

  test('tokens can span show, episode title and padded or short episode codes', () {
    expect(ids('orbit s02e03'), ['episode']);
    expect(ids('s2e3 pilot'), ['episode']);
    expect(ids('s02e04'), isEmpty);
    final episodes = DownloadSearchIndex([
      for (final number in [3, 30]) testMediaItem(kind: MediaKind.episode, parentIndex: 2, index: number),
    ]);
    expect(episodes.search('s02e3').single.index, 3);
  });

  test('matches album, artist and performer using normalized Unicode', () {
    expect(ids('walk cafe\u0301'), ['track']);
    expect(ids('guest orbit'), ['track']);
    expect(ids('guest pilot'), isEmpty);
  });
}
