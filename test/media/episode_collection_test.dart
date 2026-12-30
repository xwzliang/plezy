import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/episode_collection.dart';
import 'package:plezy/media/media_kind.dart';

import '../test_helpers/media_items.dart';

void main() {
  group('selectEpisodeKeysInRange', () {
    final episodes = [
      testMediaItem(id: 'ep0', kind: MediaKind.episode, index: 0, title: 'Special'),
      testMediaItem(id: 'ep1', kind: MediaKind.episode, index: 1, title: 'One'),
      testMediaItem(id: 'ep2', kind: MediaKind.episode, index: 2, title: 'Two'),
      testMediaItem(id: 'ep3', kind: MediaKind.episode, index: 3, title: 'Three'),
      testMediaItem(id: 'ep4', kind: MediaKind.episode, index: 4, title: 'Four'),
      testMediaItem(id: 'ep5', kind: MediaKind.episode, index: 5, title: 'Five'),
      testMediaItem(id: 'ep_unindexed', kind: MediaKind.episode, title: 'Unindexed'),
      testMediaItem(id: 'movie_in_list', kind: MediaKind.movie, index: 3, title: 'Not an episode'),
    ];

    test('selects episodes inclusively within range', () {
      final keys = selectEpisodeKeysInRange(episodes, start: 2, end: 4);
      expect(keys, {episodes[2].globalKey, episodes[3].globalKey, episodes[4].globalKey});
    });

    test('normalizes reversed start and end bounds', () {
      final keys = selectEpisodeKeysInRange(episodes, start: 4, end: 2);
      expect(keys, {episodes[2].globalKey, episodes[3].globalKey, episodes[4].globalKey});
    });

    test('supports single-episode and zero-indexed special ranges', () {
      expect(selectEpisodeKeysInRange(episodes, start: 3, end: 3), {episodes[3].globalKey});
      expect(selectEpisodeKeysInRange(episodes, start: 0, end: 1), {episodes[0].globalKey, episodes[1].globalKey});
    });

    test('skips unindexed episodes and non-episode items', () {
      final keys = selectEpisodeKeysInRange(episodes, start: 0, end: 10);
      expect(keys, {
        episodes[0].globalKey,
        episodes[1].globalKey,
        episodes[2].globalKey,
        episodes[3].globalKey,
        episodes[4].globalKey,
        episodes[5].globalKey,
      });
    });

    test('returns empty set when no episode falls in range', () {
      expect(selectEpisodeKeysInRange(episodes, start: 10, end: 20), isEmpty);
    });
  });
}
